extends RefCounted
## Protocol/session state machine for the PokeWorld v1 WebSocket protocol (G2-3).
##
## Transport-agnostic: all I/O goes through a duck-typed transport
## (connect_url / poll / send_text / disconnect). The real one is
## net_ws_transport.gd (WebSocketPeer); tests inject an in-memory fake.
## Time is read through `clock` (Callable -> float seconds) so backoff, move
## throttling and chat throttling are deterministic in tests.
##
## States (exposed to the UI):
##   DISCONNECTED(0) --start()--> CONNECTING(1) --auth.ok + snapshot--> CONNECTED(2)
##   any --socket closed--> RECONNECTING(3) --backoff--> fresh socket -> auth -> enter -> snapshot -> CONNECTED
##   user disconnect()/fatal handshake error -> DISCONNECTED
##
## Login flow: socket open -> auth.login -> auth.ok -> world.enter -> world.snapshot.
## Credentials and token are kept in memory only; they are never written to disk.
##
## Fatal handshake errors: while waiting for auth.ok / world.snapshot, an `error`
## frame stops the reconnect loop and drops to DISCONNECTED so a wrong password
## does not hammer the server. Errors after that only raise error_received.

const Protocol := preload("res://gdscript/net/net_protocol.gd")
const WsTransport := preload("res://gdscript/net/net_ws_transport.gd")

const STATE_DISCONNECTED := 0
const STATE_CONNECTING := 1
const STATE_CONNECTED := 2
const STATE_RECONNECTING := 3

const PHASE_IDLE := "idle"
const PHASE_WS_CONNECTING := "ws_connecting"
const PHASE_AUTH_SENT := "auth_sent"
const PHASE_ENTER_SENT := "enter_sent"
const PHASE_READY := "ready"

## Exponential backoff in seconds: 1, 2, 4, 8, 15, 15, ...
const BACKOFF_SECONDS: Array[float] = [1.0, 2.0, 4.0, 8.0, 15.0]
const RECONNECT_NEVER := -1.0

## player.move upload: ~10 Hz, skipped when position/yaw did not change visibly.
const MOVE_INTERVAL := 0.1
const MOVE_POS_EPSILON := 0.02
const MOVE_YAW_EPSILON := 0.03

## The server allows 5 chat messages per 2 seconds. We additionally keep a
## short minimum gap so an accidental double-Enter does not burn the window.
const CHAT_WINDOW_SECONDS := 2.0
const CHAT_MAX_IN_WINDOW := 5
const CHAT_MIN_INTERVAL := 0.2

const HEARTBEAT_INTERVAL := 10.0
const PONG_TIMEOUT := 45.0

signal state_changed(state: int)
signal auth_ok(character: Dictionary)
signal snapshot_received(snapshot: Dictionary)
signal remote_moved(move: Dictionary)
signal chat_received(chat: Dictionary)
signal map_changed(map_id: String, entrance_id: String, spawn: Vector3, yaw: float)
signal error_received(code: String, message: String, ref_id: String)
signal protocol_warning(message: String)
signal connection_lost(reason: String)
signal reconnect_scheduled(attempt: int, delay: float)
signal latency_updated(latency_ms: int)
# G3 battle (docs/usum/battle/sidecar-protocol.md). Forwarded to BattleController.
signal battle_started(payload: Dictionary)
signal battle_event_received(payload: Dictionary)
signal battle_ended(payload: Dictionary)

## Server URL, e.g. ws://127.0.0.1:8765
var url := "ws://127.0.0.1:8765"
## Map requested in world.enter. Kept in sync by map_provider when set.
var map_id := "placeholder_a"
var entrance_id := ""
## Optional Callable() -> String returning the map the player is currently on.
## The controller points this at the world so a reconnect re-enters the map the
## player is actually in, not the map they logged in on.
var map_provider: Callable = Callable()
## Callable() -> float seconds. Empty = Time.get_ticks_msec() / 1000.
var clock: Callable = Callable()
## Callable() -> transport. Empty = real WebSocketPeer transport.
var transport_factory: Callable = Callable()

var state := STATE_DISCONNECTED
var character: Dictionary = {}
var token := ""
var current_map_id := ""

var _transport: RefCounted
var _phase := PHASE_IDLE
var _username := ""
var _password := ""
var _user_stopped := true
var _reconnect_index := 0
var _next_connect_at := 0.0

## A socket that neither opens nor fails within this many seconds is dropped
## and retried (SYN retries / firewalled hosts can hang far longer than the
## browser-like timeout). Overridable for tests.
var connect_timeout := 8.0
## After the socket opens, auth.ok / world.snapshot must arrive within this.
var handshake_timeout := 10.0
var _connect_started_at := 0.0
var _phase_since := 0.0
var _pending_auth_id := ""
var _pending_enter_id := ""

var _move_seq := 0
var _has_last_move := false
var _last_move_pos := Vector3.ZERO
var _last_move_yaw := 0.0
var _last_move_at := -1.0e12

var _chat_times: Array[float] = []

var _last_ping_at := -1.0e12
var _last_inbound_at := -1.0e12
var _ping_sent_at := -1.0e12
var _awaiting_pong := false
var _ping_nonce := ""
var _ping_counter := 0
var _latency_ms := -1

var _bad_message_count := 0
var _unknown_type_count := 0
var _ignored_count := 0
var _remote: Dictionary = {}


# --- Lifecycle ---------------------------------------------------------------------

## Begin (or restart) a session. Returns false and emits error_received on
## invalid input; otherwise the connection attempt starts immediately.
func start(username: String, password: String, requested_map_id: String = "", requested_entrance_id: String = "") -> bool:
	username = username.strip_edges()
	if username.is_empty() or password.is_empty():
		error_received.emit("CLIENT_INVALID_INPUT", "请输入用户名和密码", "")
		return false
	if not (url.begins_with("ws://") or url.begins_with("wss://")):
		error_received.emit("CLIENT_BAD_URL", "服务器地址必须以 ws:// 或 wss:// 开头", "")
		return false
	if _transport != null:
		_abort_transport()
	_username = username
	_password = password
	if requested_map_id != "":
		map_id = requested_map_id
	if requested_entrance_id != "" or requested_map_id != "":
		# An explicitly requested map starts at the default entrance unless one
		# is named; otherwise keep the entrance remembered from the last enter.
		entrance_id = requested_entrance_id
	_user_stopped = false
	_reconnect_index = 0
	_next_connect_at = 0.0
	_pending_auth_id = ""
	_pending_enter_id = ""
	character = {}
	token = ""
	current_map_id = ""
	_remote.clear()
	_chat_times.clear()
	_latency_ms = -1
	_reset_ping_timers()
	_set_state(STATE_CONNECTING)
	_open_transport()
	return true


## User-initiated stop: no reconnect will be attempted.
func stop() -> void:
	_user_stopped = true
	if _transport != null:
		_transport.close()
		_transport = null
	_phase = PHASE_IDLE
	_pending_auth_id = ""
	_pending_enter_id = ""
	_remote.clear()
	_set_state(STATE_DISCONNECTED)


## Skip the remaining backoff delay and try now.
func retry_now() -> bool:
	if state != STATE_RECONNECTING or _user_stopped or _transport != null:
		return false
	_next_connect_at = _now()
	_open_transport()
	return true


# --- Per-frame driving --------------------------------------------------------------

func poll(now: float = -1.0) -> void:
	var t := _now() if now < 0.0 else now
	if _transport != null:
		var tr: RefCounted = _transport
		var events: Array = tr.poll()
		for ev in events:
			# A close event drops the transport; later events belong to a dead socket.
			if _transport != tr:
				break
			if ev is Dictionary:
				_handle_event(ev as Dictionary, t)
	if _transport == null and state == STATE_RECONNECTING and not _user_stopped and t >= _next_connect_at:
		_open_transport()
	# Timeouts are keyed on the protocol phase, not on `state`: during a
	# reconnect attempt state stays RECONNECTING (the UI must keep saying
	# 重连中) until world.snapshot restores the session.
	if _transport != null and _phase == PHASE_WS_CONNECTING \
			and t - _connect_started_at >= connect_timeout:
		# TCP/WebSocket handshake never completes: drop it and back off.
		var stuck: Variant = _transport
		stuck.close()
		_handle_transport_closed("connect_timeout")
	elif _transport != null and (_phase == PHASE_AUTH_SENT or _phase == PHASE_ENTER_SENT) \
			and t - _phase_since >= handshake_timeout:
		# Socket is open but the server never answered login / enter.
		var silent: Variant = _transport
		silent.close()
		_handle_transport_closed("handshake_timeout")
	if state == STATE_CONNECTED and _phase == PHASE_READY:
		_heartbeat(t)


## Upload the local player's pose. Call this every physics frame; it is
## internally limited to ~10 Hz and skips unchanged poses.
func tick_move(pos: Vector3, yaw: float, now: float = -1.0) -> bool:
	if state != STATE_CONNECTED or _phase != PHASE_READY:
		return false
	var t := _now() if now < 0.0 else now
	if t - _last_move_at < MOVE_INTERVAL:
		return false
	if _has_last_move:
		if _last_move_pos.distance_to(pos) < MOVE_POS_EPSILON \
				and absf(angle_difference(_last_move_yaw, yaw)) < MOVE_YAW_EPSILON:
			return false
	var sent := _send("player.move", {
		"seq": _move_seq,
		"pos": Protocol.vec3_to_dict(pos),
		"yaw": yaw,
	})
	if not sent:
		return false
	_move_seq += 1
	_has_last_move = true
	_last_move_pos = pos
	_last_move_yaw = yaw
	_last_move_at = t
	return true


## Make the next tick_move send even if the pose is unchanged (after snapshot /
## map change the server has not seen the current pose yet).
func reset_move_tracking() -> void:
	_has_last_move = false
	_last_move_at = -1.0e12


## Send a chat message. Client-side throttle mirrors the server's 5 / 2 s
## limit; a throttled or invalid send raises error_received and returns false.
func send_chat(text: String) -> bool:
	if state != STATE_CONNECTED or _phase != PHASE_READY:
		error_received.emit("CLIENT_NOT_CONNECTED", "尚未连接服务器", "")
		return false
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		error_received.emit("CLIENT_CHAT_EMPTY", "聊天内容不能为空", "")
		return false
	if trimmed.length() > Protocol.CHAT_MAX_LENGTH:
		error_received.emit("CLIENT_CHAT_TOO_LONG", "聊天内容过长（最多 %d 字）" % Protocol.CHAT_MAX_LENGTH, "")
		return false
	var t := _now()
	_prune_chat_times(t)
	var throttled: bool = _chat_times.size() >= CHAT_MAX_IN_WINDOW
	if not throttled and _chat_times.size() > 0:
		if t - _chat_times[_chat_times.size() - 1] < CHAT_MIN_INTERVAL:
			throttled = true
	if throttled:
		error_received.emit("CLIENT_CHAT_THROTTLED", "聊天太快了，请稍后再试", "")
		return false
	if not _send("chat.send", {"text": trimmed}):
		return false
	_chat_times.append(t)
	return true


## Ask the server to move us to another map (sent after the local world swap).
func send_map_change(to_map_id: String, to_entrance_id: String) -> bool:
	if state != STATE_CONNECTED or _phase != PHASE_READY:
		return false
	if to_map_id.is_empty():
		return false
	var eid := to_entrance_id if not to_entrance_id.is_empty() else "entrance"
	return _send("world.map_change", {"toMapId": to_map_id, "entranceId": eid})


## G3: request a wild battle (B key). Only sent once the session is READY.
func send_battle_request(map_id_arg: String = "", encounter_id: String = "") -> bool:
	if state != STATE_CONNECTED or _phase != PHASE_READY:
		error_received.emit("CLIENT_NOT_CONNECTED", "尚未连接服务器", "")
		return false
	var raw := {}
	if not map_id_arg.strip_edges().is_empty():
		raw["mapId"] = map_id_arg.strip_edges()
	if not encounter_id.strip_edges().is_empty():
		raw["encounterId"] = encounter_id.strip_edges()
	var clean := Protocol.sanitize_battle_request(raw)
	if not clean.get("ok", false):
		error_received.emit("CLIENT_INVALID_INPUT", "无效的战斗请求", "")
		return false
	return _send("battle.request", clean["payload"] as Dictionary)


## G3: send one battle.action. The payload is whitelisted (battleId + action fields);
## the client never computes or sends hp / damage / result.
func send_battle_action(payload: Dictionary) -> bool:
	if state != STATE_CONNECTED or _phase != PHASE_READY:
		error_received.emit("CLIENT_NOT_CONNECTED", "尚未连接服务器", "")
		return false
	var clean := Protocol.sanitize_battle_action(payload)
	if not clean.get("ok", false):
		error_received.emit("CLIENT_INVALID_INPUT", "无效的战斗操作", "")
		return false
	return _send("battle.action", clean["payload"] as Dictionary)


# --- Getters -------------------------------------------------------------------------

func get_phase() -> String:
	return _phase

func get_reconnect_attempt() -> int:
	return _reconnect_index

func get_next_reconnect_at() -> float:
	return _next_connect_at

func get_retry_delay_remaining() -> float:
	if state != STATE_RECONNECTING or _transport != null or _user_stopped:
		return 0.0
	return maxf(0.0, _next_connect_at - _now())

func get_bad_message_count() -> int:
	return _bad_message_count

func get_unknown_type_count() -> int:
	return _unknown_type_count

func get_latency_ms() -> int:
	return _latency_ms

func get_move_seq() -> int:
	return _move_seq

func get_remote_players() -> Dictionary:
	return _remote

func get_token() -> String:
	return token

func get_character() -> Dictionary:
	return character

func is_connected_ready() -> bool:
	return state == STATE_CONNECTED and _phase == PHASE_READY


func state_text() -> String:
	match state:
		STATE_CONNECTING:
			return "连接中…"
		STATE_CONNECTED:
			return "已连接"
		STATE_RECONNECTING:
			return "重连中（服务器不可用）"
		_:
			return "离线"


# --- Transport plumbing --------------------------------------------------------------

func _new_transport() -> RefCounted:
	return WsTransport.new()


func _open_transport() -> void:
	var factory: Callable = transport_factory if transport_factory.is_valid() else Callable(self, "_new_transport")
	var t: Variant = factory.call()
	if t == null:
		_schedule_reconnect("no_transport")
		return
	_transport = t
	_connect_started_at = _now()
	_phase = PHASE_WS_CONNECTING
	var err := int(t.connect_url(url))
	if err != OK:
		_transport = null
		_phase = PHASE_IDLE
		if err == ERR_INVALID_PARAMETER:
			_user_stopped = true
			_set_state(STATE_DISCONNECTED)
			error_received.emit("CLIENT_BAD_URL", "无法解析服务器地址：%s" % url, "")
		else:
			_schedule_reconnect("connect_failed")


func _abort_transport() -> void:
	if _transport != null:
		_transport.close()
		_transport = null
	_phase = PHASE_IDLE
	_pending_auth_id = ""
	_pending_enter_id = ""


func _schedule_reconnect(reason: String) -> void:
	if _user_stopped:
		_set_state(STATE_DISCONNECTED)
		return
	var idx := mini(_reconnect_index, BACKOFF_SECONDS.size() - 1)
	var delay := float(BACKOFF_SECONDS[idx])
	_reconnect_index += 1
	_next_connect_at = _now() + delay
	_set_state(STATE_RECONNECTING)
	connection_lost.emit(reason)
	reconnect_scheduled.emit(_reconnect_index, delay)


func _handle_transport_closed(reason: String) -> void:
	if _transport == null:
		return
	_transport = null
	_phase = PHASE_IDLE
	_pending_auth_id = ""
	_pending_enter_id = ""
	_remote.clear()
	if _user_stopped:
		_set_state(STATE_DISCONNECTED)
		return
	_schedule_reconnect(reason)


func _handle_event(ev: Dictionary, t: float) -> void:
	match str(ev.get("type", "")):
		"open":
			_on_open()
		"message":
			_on_text(str(ev.get("text", "")), t)
		"close":
			_handle_transport_closed("ws_closed_%d" % int(ev.get("code", 0)))
		"error":
			_handle_transport_closed("ws_error")
		_:
			pass


func _send_envelope(envelope: Dictionary) -> bool:
	if _transport == null:
		return false
	var text := Protocol.encode(envelope)
	var ok := bool(_transport.send_text(text))
	if not ok:
		_handle_transport_closed("send_failed")
		return false
	return true


func _send(type: String, payload: Dictionary) -> bool:
	return _send_envelope(Protocol.make_envelope(type, payload))


# --- Handshake -------------------------------------------------------------------------

func _on_open() -> void:
	if _transport == null:
		return
	if _username.is_empty():
		return
	_send_auth()


func _send_auth() -> void:
	var eid := Protocol.next_id("c")
	_pending_auth_id = eid
	_phase = PHASE_AUTH_SENT
	_phase_since = _now()
	_send_envelope(Protocol.make_envelope("auth.login", {
		"username": _username,
		"password": _password,
	}, eid))


func _on_auth_ok(payload: Dictionary) -> void:
	var parsed := Protocol.parse_auth_ok(payload)
	if not parsed.get("ok", false):
		_protocol_bad("auth.ok: " + str(parsed.get("error", "bad")))
		return
	if _phase == PHASE_READY:
		return
	_pending_auth_id = ""
	token = str(parsed["token"])
	character = parsed["character"] as Dictionary
	auth_ok.emit(character.duplicate(true))
	var enter_map := map_id
	if map_provider.is_valid():
		var provided: Variant = map_provider.call()
		if provided is String and str(provided) != "":
			enter_map = str(provided)
	if enter_map.is_empty():
		enter_map = str(character.get("mapId", ""))
	map_id = enter_map
	var enter_payload: Dictionary = {"mapId": enter_map}
	if not entrance_id.is_empty():
		enter_payload["entranceId"] = entrance_id
	var eid := Protocol.next_id("c")
	_pending_enter_id = eid
	_phase = PHASE_ENTER_SENT
	_phase_since = _now()
	_send_envelope(Protocol.make_envelope("world.enter", enter_payload, eid))


func _on_snapshot(payload: Dictionary) -> void:
	var parsed := Protocol.parse_snapshot(payload)
	if not parsed.get("ok", false):
		_protocol_bad("world.snapshot: " + str(parsed.get("error", "bad")))
		return
	_pending_enter_id = ""
	current_map_id = str(parsed["mapId"])
	var snapshot := {
		"mapId": current_map_id,
		"self": parsed["self"],
		"players": parsed["players"],
		"serverTime": parsed["serverTime"],
		"online": parsed["online"],
	}
	_remote.clear()
	for p in (parsed["players"] as Array):
		_remote[int((p as Dictionary)["characterId"])] = p
	_phase = PHASE_READY
	_reconnect_index = 0
	_next_connect_at = 0.0
	_reset_ping_timers()
	_set_state(STATE_CONNECTED)
	snapshot_received.emit(snapshot)


# --- Server messages ------------------------------------------------------------------

func _on_text(text: String, t: float) -> void:
	_last_inbound_at = t
	var decoded := Protocol.decode_message(text)
	if not decoded.get("ok", false):
		_protocol_bad("decode: " + str(decoded.get("error", "bad")))
		return
	var env: Dictionary = decoded["envelope"]
	var type := str(env["type"])
	var payload: Dictionary = env["payload"]
	match type:
		"auth.ok":
			_on_auth_ok(payload)
		"world.snapshot":
			_on_snapshot(payload)
		"player.move":
			_on_player_move(payload, t)
		"chat.message":
			_on_chat_message(payload)
		"world.map_changed":
			_on_map_changed(payload)
		"battle.start":
			_on_battle_start(payload)
		"battle.event":
			_on_battle_event(payload)
		"battle.end":
			_on_battle_end(payload)
		"pong":
			_on_pong(payload, t)
		"ping":
			_on_ping(payload)
		"error":
			_on_error(payload)
		_:
			_unknown_type_count += 1


func _on_battle_start(payload: Dictionary) -> void:
	var parsed := Protocol.parse_battle_start(payload)
	if not parsed.get("ok", false):
		_protocol_bad("battle.start: " + str(parsed.get("error", "bad")))
		return
	battle_started.emit(parsed["payload"] as Dictionary)


func _on_battle_event(payload: Dictionary) -> void:
	var parsed := Protocol.parse_battle_event(payload)
	if not parsed.get("ok", false):
		_protocol_bad("battle.event: " + str(parsed.get("error", "bad")))
		return
	battle_event_received.emit(parsed["payload"] as Dictionary)


func _on_battle_end(payload: Dictionary) -> void:
	var parsed := Protocol.parse_battle_end(payload)
	if not parsed.get("ok", false):
		_protocol_bad("battle.end: " + str(parsed.get("error", "bad")))
		return
	battle_ended.emit(parsed["payload"] as Dictionary)


func _on_player_move(payload: Dictionary, _t: float) -> void:
	if not Protocol.is_remote_move(payload):
		# Own C->S echo or malformed: the protocol does not echo self; ignore.
		_ignored_count += 1
		return
	var cid := int(payload.get("characterId", 0))
	var prev_name := ""
	if _remote.has(cid):
		prev_name = str((_remote[cid] as Dictionary).get("name", ""))
	var parsed := Protocol.parse_move(payload, prev_name)
	if not parsed.get("ok", false):
		_protocol_bad("player.move: " + str(parsed.get("error", "bad")))
		return
	if cid == int(character.get("id", -1)):
		# Server must not echo our own movement. Drop defensively.
		_ignored_count += 1
		return
	var move := {
		"characterId": cid,
		"name": str(parsed["name"]),
		"pos": parsed["pos"] as Vector3,
		"yaw": float(parsed["yaw"]),
		"serverTime": int(parsed["serverTime"]),
	}
	_remote[cid] = {"characterId": cid, "name": move["name"], "pos": move["pos"], "yaw": move["yaw"]}
	remote_moved.emit(move)


func _on_chat_message(payload: Dictionary) -> void:
	var parsed := Protocol.parse_chat(payload)
	if not parsed.get("ok", false):
		_protocol_bad("chat.message: " + str(parsed.get("error", "bad")))
		return
	chat_received.emit({
		"channel": str(parsed["channel"]),
		"from": parsed["from"],
		"text": str(parsed["text"]),
		"serverTime": int(parsed["serverTime"]),
	})


func _on_map_changed(payload: Dictionary) -> void:
	var parsed := Protocol.parse_map_changed(payload)
	if not parsed.get("ok", false):
		_protocol_bad("world.map_changed: " + str(parsed.get("error", "bad")))
		return
	current_map_id = str(parsed["mapId"])
	map_id = current_map_id
	_remote.clear()
	map_changed.emit(current_map_id, str(parsed["entranceId"]), parsed["spawn"] as Vector3, float(parsed["yaw"]))


func _on_ping(payload: Dictionary) -> void:
	var pong_payload: Dictionary = {}
	if payload.has("nonce"):
		pong_payload["nonce"] = str(payload.get("nonce", ""))
	_send("pong", pong_payload)


func _on_pong(payload: Dictionary, t: float) -> void:
	if not _awaiting_pong:
		return
	var nonce := str(payload.get("nonce", ""))
	if nonce != _ping_nonce:
		return
	_awaiting_pong = false
	_latency_ms = roundi(maxf(0.0, t - _ping_sent_at) * 1000.0)
	latency_updated.emit(_latency_ms)


func _on_error(payload: Dictionary) -> void:
	var code := str(payload.get("code", "UNKNOWN"))
	var message := str(payload.get("message", ""))
	var ref_id := str(payload.get("refId", "")) if payload.get("refId", null) != null else ""
	error_received.emit(code, message, ref_id)
	var during_handshake := _phase == PHASE_AUTH_SENT or _phase == PHASE_ENTER_SENT
	var matches_pending := ref_id != "" and (ref_id == _pending_auth_id or ref_id == _pending_enter_id)
	if during_handshake and (ref_id == "" or matches_pending):
		# Wrong password / rejected login: stop retrying and let the user retry.
		_user_stopped = true
		_abort_transport()
		_set_state(STATE_DISCONNECTED)


func _protocol_bad(detail: String) -> void:
	_bad_message_count += 1
	protocol_warning.emit(detail)


func _heartbeat(t: float) -> void:
	# Never stack pings: a link is declared dead when one outstanding ping was
	# not answered within PONG_TIMEOUT seconds.
	if _awaiting_pong:
		if t - _ping_sent_at > PONG_TIMEOUT:
			_handle_transport_closed("pong_timeout")
		return
	if t - _last_ping_at >= HEARTBEAT_INTERVAL:
		_last_ping_at = t
		_ping_sent_at = t
		_awaiting_pong = true
		_ping_nonce = "hb-%d" % _ping_counter
		_ping_counter += 1
		_send("ping", {"nonce": _ping_nonce})


func _reset_ping_timers() -> void:
	var t := _now()
	_last_ping_at = t
	_last_inbound_at = t
	_ping_sent_at = -1.0e12
	_awaiting_pong = false
	_ping_nonce = ""


func _prune_chat_times(t: float) -> void:
	while not _chat_times.is_empty() and t - _chat_times[0] >= CHAT_WINDOW_SECONDS:
		_chat_times.pop_front()


func _set_state(new_state: int) -> void:
	if state == new_state:
		return
	state = new_state
	state_changed.emit(state)


func _now() -> float:
	if clock.is_valid():
		return float(clock.call())
	return Time.get_ticks_msec() / 1000.0
