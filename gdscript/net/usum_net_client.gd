class_name UsumNetClient
extends Node
## PokeWorld G2 network client — protocol v1 over WebSocket (text JSON frames).
##
## Envelope: {"v":1,"id":"c-000001","type":"...","payload":{...}}
## Frame pumping: add this node to the tree (its _process calls poll(delta)),
## or call poll(delta) manually when running outside the SceneTree.
##
## State machine (connection_state_changed, get_state())
## -----------------------------------------------------
##   disconnected --connect_to_server()--> connecting
##   connecting   --WS open------------->  connected   (emits connected)
##   connected    --login()------------->  authenticating (auth.login sent)
##   authenticating --auth.ok, no world-->  connected
##   authenticating --auth.ok + world.enter auto-sent, then world.snapshot--> in_world
##   connected    --world.snapshot------>  in_world
##   connected / authenticating / in_world --unexpected socket close-->
##                                          reconnecting (emits disconnected once)
##   reconnecting --world.snapshot------>  in_world (attempts reset)
##   reconnecting --auth.ok, no world--->  connected
##   reconnecting --attempts exhausted-->  failed ("reconnect_failed")
##   connecting   --connect timeout----->  failed
##   any          --disconnect_from_server()--> disconnected
##   reconnecting --stop_reconnect()---->  disconnected
##
## Reconnect: after an unexpected drop, while credentials are held in memory
## (or a world was requested) and auto_reconnect is on, the client retries
## every backoff delay: base * 2^(attempt-1), capped at backoff_max
## (0.5, 1, 2, 4, 8, 8 ... s by default). After each successful WebSocket open
## it re-sends auth.login, then (after auth.ok) world.enter for the stored
## current map, and emits connected / auth_ok again as responses arrive.
##
## Pending requests: every outbound envelope id ("c-NNNNNN") is tracked and a
## later response (auth.ok / world.snapshot / world.map_changed / pong / error
## with refId) is paired with it and reported via the `response` signal.
## Pairing tries: exact id, "s-X" <-> "c-X" suffix, then the oldest pending
## request of the matching request type.

signal connected
signal disconnected(reason: String)
signal auth_ok(character: Dictionary)
signal world_snapshot(snapshot: Dictionary)
signal player_moved(state: Dictionary)
signal map_changed(payload: Dictionary)
signal chat_message(payload: Dictionary)
signal server_error(code: String, message: String, refId: String)
signal connection_state_changed(state: String)
signal pong(payload: Dictionary)
signal response(request_id: String, msg_type: String, payload: Dictionary)
signal message_received(msg_type: String, payload: Dictionary)
signal battle_started(payload: Dictionary)
signal battle_event(payload: Dictionary)
signal battle_ended(payload: Dictionary)

const PROTOCOL_VERSION := 1

const STATE_DISCONNECTED := "disconnected"
const STATE_CONNECTING := "connecting"
const STATE_CONNECTED := "connected"
const STATE_AUTHENTICATING := "authenticating"
const STATE_IN_WORLD := "in_world"
const STATE_RECONNECTING := "reconnecting"
const STATE_FAILED := "failed"

## Inbound response type -> outbound request type it answers.
const RESPONSE_REQUEST_TYPE := {
	"auth.ok": "auth.login",
	"world.snapshot": "world.enter",
	"world.map_changed": "world.map_change",
	"pong": "ping",
}

const MAX_STATE_HISTORY := 64
const MAX_PACKETS_PER_POLL := 512
const MAX_PENDING_REQUESTS := 256

## Default server endpoint (LAN dev server). Override per call or before connecting.
@export var server_url: String = "ws://127.0.0.1:7777"
## Reconnect attempts before giving up (state "failed" + disconnected).
var max_reconnect_attempts: int = 6
## First reconnect delay in seconds; doubles per attempt.
var reconnect_backoff_base: float = 0.5
## Upper bound of one reconnect delay in seconds.
var reconnect_backoff_max: float = 8.0
## Seconds a single TCP/WebSocket handshake may stay in CONNECTING.
var connect_timeout: float = 5.0
## Automatically reconnect after an unexpected close.
var auto_reconnect: bool = true
## Seconds the socket may stay in CLOSING before it is treated as closed.
var close_state_timeout: float = 2.0
## Seconds an unanswered outbound request stays in the pending table.
var pending_timeout: float = 60.0

var _peer: WebSocketPeer = null
var _peer_announced_open: bool = false
var _state: String = STATE_DISCONNECTED
var _state_history: Array[String] = []
var _last_disconnect_reason: String = ""

var _clock: float = 0.0
var _connect_deadline_left: float = 0.0
var _close_deadline_left: float = 0.0
var _pending_prune_timer: float = 0.0

var _id_counter: int = 0
var _seq: int = 0
var _pending: Dictionary = {}

# Session memory (in-process only; never written to disk or logged).
var _username: String = ""
var _password: String = ""
var _has_credentials: bool = false
var _token: String = ""
var _authed: bool = false
var _auth_sent_this_conn: bool = false
var _world_enter_sent_this_conn: bool = false
var _world_desired: bool = false
var _current_map_id: String = ""
var _current_entrance_id: String = ""

# Reconnect loop.
var _manual_close: bool = false
var _reconnecting: bool = false
var _reconnect_attempts: int = 0
var _reconnect_pending: bool = false
var _reconnect_delay_left: float = 0.0
var _total_reconnect_attempts: int = 0

# Diagnostics.
## G3 battle: current battleId ("" when not in a battle) and last event seq.
var _battle_id: String = ""
var _battle_last_seq: int = -1

var _send_count: int = 0
var _receive_count: int = 0
var _bad_frame_count: int = 0
var _unknown_type_count: int = 0
var _binary_frame_count: int = 0
var _connect_count: int = 0


func _ready() -> void:
	set_process(true)


func _process(delta: float) -> void:
	poll(delta)


func _exit_tree() -> void:
	_manual_close = true
	_reconnect_pending = false
	_reconnecting = false
	_abort_peer(false)
	_peer = null


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Start a fresh connection. Aborts any previous socket/reconnect loop silently.
## Returns false when the URL could not be used to initiate a connection.
func connect_to_server(url: String = "") -> bool:
	var target := url if url != "" else server_url
	if target == "":
		_mark_failed("empty_server_url")
		return false
	server_url = target
	_reconnecting = false
	_reconnect_pending = false
	_reconnect_attempts = 0
	_reconnect_delay_left = 0.0
	_manual_close = false
	_authed = false
	_auth_sent_this_conn = false
	_world_enter_sent_this_conn = false
	_pending.clear()
	_abort_peer(false)
	_set_state(STATE_CONNECTING)
	if not _open_socket(target):
		_mark_failed("connect_failed")
		return false
	_connect_deadline_left = connect_timeout
	return true


## Close the connection, cancel reconnect, clear credentials/token/world wish.
func disconnect_from_server() -> void:
	var was_active: bool = _peer != null or _state != STATE_DISCONNECTED
	_manual_close = true
	_reconnecting = false
	_reconnect_pending = false
	_reconnect_attempts = 0
	_reconnect_delay_left = 0.0
	_abort_peer(true)
	_authed = false
	_auth_sent_this_conn = false
	_world_enter_sent_this_conn = false
	_pending.clear()
	_world_desired = false
	_has_credentials = false
	_username = ""
	_password = ""
	_token = ""
	_clear_battle_state()
	_last_disconnect_reason = "manual_disconnect"
	_set_state(STATE_DISCONNECTED)
	if was_active:
		disconnected.emit("manual_disconnect")


## Stop the reconnect loop now. If the client is currently reconnecting it
## aborts the pending attempt and falls back to "disconnected"; subsequent
## drops will not auto-reconnect until connect_to_server()/login() is called.
func stop_reconnect() -> void:
	_manual_close = true
	_reconnect_pending = false
	_reconnect_delay_left = 0.0
	if _reconnecting:
		_reconnecting = false
		_reconnect_attempts = 0
		_abort_peer(false)
		_authed = false
		_auth_sent_this_conn = false
		_world_enter_sent_this_conn = false
		_pending.clear()
		_last_disconnect_reason = "reconnect_stopped"
		_set_state(STATE_DISCONNECTED)


## Send auth.login. Credentials are kept in memory (for reconnect) and never
## logged. If the socket is not open, they are stored and sent once it opens;
## while disconnected/failed this also starts a connection (login implies
## connect). Returns true when the request was sent or queued.
func login(username: String, password: String) -> bool:
	_username = username
	_password = password
	_has_credentials = true
	_manual_close = false
	if is_socket_open():
		_send_auth_login()
		return true
	if _state == STATE_DISCONNECTED or _state == STATE_FAILED:
		return connect_to_server(server_url)
	return true


## Send world.enter (or queue it until auth.ok / reconnect). Remembers the map
## and entrance so a reconnect can re-enter the same place.
func enter_world(map_id: String, entrance_id: String = "") -> bool:
	_current_map_id = map_id
	_current_entrance_id = entrance_id
	_world_desired = true
	if is_socket_open() and _authed:
		_send_world_enter()
		return true
	return false


## Report our position. Returns the envelope id, or "" when not sent.
func send_move(pos: Vector3, yaw: float) -> String:
	var payload := {
		"seq": _seq,
		"pos": {"x": pos.x, "y": pos.y, "z": pos.z},
		"yaw": yaw,
	}
	var id := send_message("player.move", payload)
	if id != "":
		_seq += 1
	return id


## Request a map change through an entrance. The server confirms with
## world.map_changed (or answers with error).
func send_map_change(to_map_id: String, entrance_id: String) -> String:
	return send_message("world.map_change", {"toMapId": to_map_id, "entranceId": entrance_id})


## Send a map chat line (1..200 chars, enforced by the server).
func send_chat(text: String) -> String:
	return send_message("chat.send", {"text": text})


## Send a heartbeat ping. An empty nonce sends an empty payload.
func send_ping(nonce: String = "") -> String:
	var payload: Dictionary = {}
	if nonce != "":
		payload["nonce"] = nonce
	return send_message("ping", payload)


## G3: send a battle action. Only the player's CHOICE is sent — never any
## damage / HP value; the server stays authoritative.
##   action "move" -> payload {battleId, action:"move", moveId}
##   action "item" -> payload {battleId, action:"item", itemId}
##   action "run"  -> payload {battleId, action:"run"}
## Returns the envelope id, or "" when not in a battle / missing option / not sent.
func send_battle_action(action: String, opts: Dictionary = {}) -> String:
	if _battle_id == "":
		return ""
	var clean_action := action.strip_edges()
	var payload: Dictionary = {"battleId": _battle_id, "action": clean_action}
	match clean_action:
		"move":
			var move_id := str(opts.get("moveId", ""))
			if move_id == "":
				return ""
			payload["moveId"] = move_id
		"item":
			var item_id := str(opts.get("itemId", ""))
			if item_id == "":
				return ""
			payload["itemId"] = item_id
		"run":
			pass
		_:
			return ""
	return send_message("battle.action", payload)


## G3: current battleId, "" when no battle is active.
func get_battle_id() -> String:
	return _battle_id


## G3: true while a battle is considered active on this client.
func has_active_battle() -> bool:
	return _battle_id != ""


## G3: highest battle.event seq seen for the current battle (-1 at start).
func get_battle_last_seq() -> int:
	return _battle_last_seq


## Low-level: wrap `payload` in a v1 envelope and send it as a text frame.
## Returns the envelope id, or "" when the socket is not open / the send failed.
func send_message(msg_type: String, payload: Dictionary) -> String:
	if not is_socket_open():
		return ""
	var id := _next_id()
	var envelope := {
		"v": PROTOCOL_VERSION,
		"id": id,
		"type": msg_type,
		"payload": payload,
	}
	var text := JSON.stringify(envelope)
	var err: int = _peer.send_text(text)
	if err != OK:
		push_warning("UsumNetClient: send_text failed (%d) for '%s'" % [err, msg_type])
		return ""
	_track_pending(id, msg_type)
	_send_count += 1
	return id


## Pump the WebSocket: progress connect/reconnect timers, read and dispatch
## frames. Called from _process(delta); safe to call manually as well.
func poll(delta: float) -> void:
	_clock += delta
	_pending_prune_timer -= delta
	if _pending_prune_timer <= 0.0:
		_pending_prune_timer = 2.0
		_prune_pending()

	if _reconnect_pending and _peer == null:
		_reconnect_delay_left -= delta
		if _reconnect_delay_left <= 0.0:
			_reconnect_pending = false
			_start_reconnect_attempt()

	if _peer == null:
		return
	if not is_instance_valid(_peer):
		_peer = null
		_peer_announced_open = false
		_handle_socket_closed("invalid_peer")
		return

	_peer.poll()
	if not is_instance_valid(_peer):
		_peer = null
		_peer_announced_open = false
		_handle_socket_closed("invalid_peer")
		return
	var st: int = _peer.get_ready_state()
	if st == WebSocketPeer.STATE_CONNECTING:
		if _peer_announced_open:
			return
		_connect_deadline_left -= delta
		if _connect_deadline_left <= 0.0:
			_handle_connect_failure("connect_timeout")
	elif st == WebSocketPeer.STATE_OPEN:
		if not _peer_announced_open:
			_peer_announced_open = true
			_on_open()
		_read_packets()
	elif st == WebSocketPeer.STATE_CLOSING:
		_close_deadline_left -= delta
		if _close_deadline_left <= 0.0:
			_handle_socket_closed(_describe_close())
	elif st == WebSocketPeer.STATE_CLOSED:
		if _peer_announced_open:
			_handle_socket_closed(_describe_close())
		else:
			_handle_connect_failure("connect_failed")


# ---------------------------------------------------------------------------
# Getters (state / diagnostics)
# ---------------------------------------------------------------------------

func get_state() -> String:
	return _state


func get_state_history() -> Array[String]:
	return _state_history.duplicate()


func get_last_disconnect_reason() -> String:
	return _last_disconnect_reason


func get_reconnect_attempts() -> int:
	return _reconnect_attempts


func get_total_reconnect_attempts() -> int:
	return _total_reconnect_attempts


func is_reconnecting() -> bool:
	return _reconnecting


func is_authenticated() -> bool:
	return _authed


func get_username() -> String:
	return _username


## Session token from the last auth.ok (in memory only — do not log).
func get_token() -> String:
	return _token


func get_current_map_id() -> String:
	return _current_map_id


func get_current_entrance_id() -> String:
	return _current_entrance_id


func get_pending_count() -> int:
	return _pending.size()


func get_send_count() -> int:
	return _send_count


func get_receive_count() -> int:
	return _receive_count


func get_bad_frame_count() -> int:
	return _bad_frame_count


func get_unknown_type_count() -> int:
	return _unknown_type_count


func get_binary_frame_count() -> int:
	return _binary_frame_count


func get_connect_count() -> int:
	return _connect_count


## Exact backoff delay (seconds) used before reconnect attempt number
## `attempt` (1-based): min(base * 2^(attempt-1), max).
func reconnect_delay_for_attempt(attempt: int) -> float:
	var n := maxi(attempt, 1) - 1
	var d: float = reconnect_backoff_base * pow(2.0, float(n))
	return minf(d, reconnect_backoff_max)


func is_socket_open() -> bool:
	return _peer != null and is_instance_valid(_peer) and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN


# ---------------------------------------------------------------------------
# Internals — sending
# ---------------------------------------------------------------------------

func _next_id() -> String:
	_id_counter += 1
	return "c-%06d" % _id_counter


func _open_socket(url: String) -> bool:
	var peer := WebSocketPeer.new()
	var err: int = peer.connect_to_url(url)
	if err != OK:
		push_warning("UsumNetClient: connect_to_url('%s') failed (%d)" % [url, err])
		return false
	_peer = peer
	_peer_announced_open = false
	_connect_deadline_left = connect_timeout
	_close_deadline_left = close_state_timeout
	return true


func _abort_peer(send_close: bool) -> void:
	if _peer != null and is_instance_valid(_peer):
		if send_close and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
			_peer.close(1000, "client_disconnect")
			_peer.poll()
	_peer = null
	_peer_announced_open = false


func _send_auth_login() -> void:
	var id := send_message("auth.login", {"username": _username, "password": _password})
	if id == "":
		return
	_auth_sent_this_conn = true
	if not _reconnecting:
		_set_state(STATE_AUTHENTICATING)


func _send_world_enter() -> void:
	var payload := {"mapId": _current_map_id}
	if _current_entrance_id != "":
		payload["entranceId"] = _current_entrance_id
	var id := send_message("world.enter", payload)
	if id != "":
		_world_enter_sent_this_conn = true


func _track_pending(id: String, msg_type: String) -> void:
	if _pending.size() >= MAX_PENDING_REQUESTS:
		var oldest = _pending.keys()[0]
		_pending.erase(oldest)
	_pending[id] = {"type": msg_type, "time": _clock}


func _prune_pending() -> void:
	if _pending.is_empty():
		return
	var cutoff := _clock - pending_timeout
	var stale: Array = []
	for k in _pending:
		if float(_pending[k]["time"]) < cutoff:
			stale.append(k)
	for k in stale:
		_pending.erase(k)


# ---------------------------------------------------------------------------
# Internals — state machine
# ---------------------------------------------------------------------------

func _set_state(new_state: String) -> void:
	if _state == new_state:
		return
	_state = new_state
	_state_history.append(new_state)
	if _state_history.size() > MAX_STATE_HISTORY:
		_state_history.pop_front()
	connection_state_changed.emit(new_state)


func _on_open() -> void:
	_connect_deadline_left = 0.0
	_close_deadline_left = close_state_timeout
	_authed = false
	_auth_sent_this_conn = false
	_world_enter_sent_this_conn = false
	_connect_count += 1
	if not _reconnecting:
		_set_state(STATE_CONNECTED)
	connected.emit()
	if _has_credentials:
		# First connect: login() already sent auth.login (or queued it), so
		# this is a no-op only if it was already sent for this socket.
		if not _auth_sent_this_conn:
			_send_auth_login()
	elif _world_desired and _current_map_id != "":
		_send_world_enter()
	elif _reconnecting:
		_reconnecting = false
		_reconnect_attempts = 0
		_reconnect_pending = false
		_set_state(STATE_CONNECTED)


func _on_auth_ok(payload: Dictionary) -> void:
	_authed = true
	var token := str(payload.get("token", ""))
	if token != "":
		_token = token
	var character: Dictionary = {}
	if payload.get("character") is Dictionary:
		character = payload["character"]
	auth_ok.emit(character)
	if _world_desired and _current_map_id != "":
		# _on_auth_ok may run before the caller reacts to auth_ok; world.enter
		# carries the map remembered by enter_world().
		_send_world_enter()
		return
	if _reconnecting:
		_reconnecting = false
		_reconnect_attempts = 0
		_reconnect_pending = false
		_reconnect_delay_left = 0.0
	_set_state(STATE_CONNECTED)


func _on_world_snapshot(payload: Dictionary) -> void:
	_reconnecting = false
	_reconnect_attempts = 0
	_reconnect_pending = false
	_reconnect_delay_left = 0.0
	_authed = true
	var map_id := str(payload.get("mapId", ""))
	if map_id != "":
		_current_map_id = map_id
	_set_state(STATE_IN_WORLD)
	world_snapshot.emit(payload)


func _on_map_changed(payload: Dictionary) -> void:
	_reconnecting = false
	_reconnect_attempts = 0
	_reconnect_pending = false
	_reconnect_delay_left = 0.0
	_authed = true
	var map_id := str(payload.get("mapId", ""))
	if map_id != "":
		_current_map_id = map_id
	var entrance_id := str(payload.get("entranceId", ""))
	if entrance_id != "":
		_current_entrance_id = entrance_id
	_set_state(STATE_IN_WORLD)
	map_changed.emit(payload)


func _handle_connect_failure(detail: String) -> void:
	var reason := "connect_timeout" if detail == "connect_timeout" else "connect_failed"
	_abort_peer(false)
	_authed = false
	if _reconnecting:
		_on_reconnect_attempt_failed(reason)
	else:
		_mark_failed(reason)


func _handle_socket_closed(reason: String) -> void:
	_peer = null
	_peer_announced_open = false
	_authed = false
	_auth_sent_this_conn = false
	_world_enter_sent_this_conn = false
	_pending.clear()
	_last_disconnect_reason = reason
	if _manual_close:
		_set_state(STATE_DISCONNECTED)
		_clear_battle_state()
		disconnected.emit(reason)
	elif _reconnecting:
		disconnected.emit(reason)
		_on_reconnect_attempt_failed(reason)
	elif _can_reconnect():
		_begin_reconnect()
		disconnected.emit(reason)
	else:
		_set_state(STATE_DISCONNECTED)
		_clear_battle_state()
		disconnected.emit(reason)


func _can_reconnect() -> bool:
	if not auto_reconnect or max_reconnect_attempts <= 0:
		return false
	var active_state: bool = _state == STATE_IN_WORLD or _state == STATE_CONNECTED or _state == STATE_AUTHENTICATING
	return active_state and (_has_credentials or _world_desired)


func _mark_failed(reason: String) -> void:
	_last_disconnect_reason = reason
	_set_state(STATE_FAILED)
	_clear_battle_state()
	disconnected.emit(reason)


func _begin_reconnect() -> void:
	_reconnecting = true
	_reconnect_attempts = 0
	_reconnect_pending = true
	_reconnect_delay_left = reconnect_delay_for_attempt(1)
	_set_state(STATE_RECONNECTING)


func _start_reconnect_attempt() -> void:
	if _reconnect_attempts >= max_reconnect_attempts:
		_give_up_reconnect()
		return
	_reconnect_attempts += 1
	_total_reconnect_attempts += 1
	if not _open_socket(server_url):
		_on_reconnect_attempt_failed("connect_failed")
		return
	_connect_deadline_left = connect_timeout


## A reconnect attempt failed (refused, timed out, or the socket closed again
## before returning to in_world). Schedules the next attempt or gives up.
func _on_reconnect_attempt_failed(_reason: String) -> void:
	_authed = false
	_auth_sent_this_conn = false
	_world_enter_sent_this_conn = false
	_pending.clear()
	if _reconnect_attempts >= max_reconnect_attempts or not auto_reconnect:
		_give_up_reconnect()
	else:
		_reconnect_pending = true
		_reconnect_delay_left = reconnect_delay_for_attempt(_reconnect_attempts + 1)


func _give_up_reconnect() -> void:
	_reconnecting = false
	_reconnect_pending = false
	_reconnect_delay_left = 0.0
	_abort_peer(false)
	_authed = false
	_pending.clear()
	_last_disconnect_reason = "reconnect_failed"
	_set_state(STATE_FAILED)
	disconnected.emit("reconnect_failed")


func _describe_close() -> String:
	var code := 0
	var reason := ""
	if _peer != null and is_instance_valid(_peer):
		code = _peer.get_close_code()
		reason = _peer.get_close_reason()
	if code > 0:
		return "connection_closed (code=%d%s)" % [code, "" if reason == "" else " reason=" + reason]
	return "connection_closed"


# ---------------------------------------------------------------------------
# Internals — receiving
# ---------------------------------------------------------------------------

func _read_packets() -> void:
	if _peer == null or not is_instance_valid(_peer):
		return
	var guard := 0
	while _peer.get_available_packet_count() > 0 and guard < MAX_PACKETS_PER_POLL:
		guard += 1
		var pkt: PackedByteArray = _peer.get_packet()
		# was_string_packet() describes the packet just fetched by get_packet(),
		# so it must be read after get_packet().
		var was_string: bool = _peer.was_string_packet()
		if not was_string:
			_binary_frame_count += 1
			continue
		_handle_text(pkt.get_string_from_utf8())


func _handle_text(text: String) -> void:
	_receive_count += 1
	# JSON.new().parse() reports errors through its return value without
	# spamming the engine error log (unlike JSON.parse_string()).
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		_bad_frame_count += 1
		server_error.emit("BAD_JSON", "client could not parse server frame as a JSON object", "")
		return
	var msg: Dictionary = json.data
	var msg_type_v = msg.get("type", null)
	var payload_v = msg.get("payload", null)
	var version_v = msg.get("v", null)
	if not (msg_type_v is String) or String(msg_type_v) == "" or not (payload_v is Dictionary) or not (version_v is float or version_v is int) or int(version_v) != PROTOCOL_VERSION:
		_bad_frame_count += 1
		server_error.emit("BAD_MESSAGE", "server frame is missing v/type/payload or has an unsupported version", str(msg.get("id", "")))
		return
	_handle_message(msg, String(msg_type_v), payload_v)


func _handle_message(msg: Dictionary, msg_type: String, payload: Dictionary) -> void:
	var msg_id := str(msg.get("id", ""))
	_resolve_pending(msg_id, msg_type, payload)
	message_received.emit(msg_type, payload)
	match msg_type:
		"auth.ok":
			_on_auth_ok(payload)
		"world.snapshot":
			_on_world_snapshot(payload)
		"player.move":
			player_moved.emit(payload)
		"world.map_changed":
			_on_map_changed(payload)
		"chat.message":
			chat_message.emit(payload)
		"pong":
			pong.emit(payload)
		"ping":
			# Server-initiated heartbeat: answer with pong echoing the nonce.
			var reply: Dictionary = {}
			if payload.has("nonce"):
				reply["nonce"] = payload.get("nonce")
			send_message("pong", reply)
		"error":
			var code := str(payload.get("code", "UNKNOWN_ERROR"))
			var message := str(payload.get("message", ""))
			var ref_id := str(payload.get("refId", ""))
			server_error.emit(code, message, ref_id)
		"battle.start":
			_on_battle_start(payload)
		"battle.event":
			_on_battle_event(payload)
		"battle.end":
			_on_battle_end(payload)
		_:
			_unknown_type_count += 1
			push_warning("UsumNetClient: ignoring unknown server message type '%s'" % msg_type)


func _clear_battle_state() -> void:
	_battle_id = ""
	_battle_last_seq = -1


## G3 battle.start (also used for resume): remember battleId and forward.
func _on_battle_start(payload: Dictionary) -> void:
	_battle_id = str(payload.get("battleId", ""))
	_battle_last_seq = int(payload.get("lastSeq", -1))
	battle_started.emit(payload)


## G3 battle.event: ignore events that belong to another battleId.
func _on_battle_event(payload: Dictionary) -> void:
	var bid := str(payload.get("battleId", ""))
	if bid != "" and _battle_id != "" and bid != _battle_id:
		return
	_battle_last_seq = maxi(_battle_last_seq, int(payload.get("seq", _battle_last_seq)))
	battle_event.emit(payload)


## G3 battle.end: clear the active battle first, then forward.
func _on_battle_end(payload: Dictionary) -> void:
	var bid := str(payload.get("battleId", ""))
	if bid != "" and _battle_id != "" and bid != _battle_id:
		return
	_clear_battle_state()
	battle_ended.emit(payload)


func _resolve_pending(inbound_id: String, msg_type: String, payload: Dictionary) -> void:
	var matched := ""
	if msg_type == "error":
		var ref_id := str(payload.get("refId", ""))
		if ref_id != "" and _pending.has(ref_id):
			matched = ref_id
	elif RESPONSE_REQUEST_TYPE.has(msg_type):
		var req_type: String = RESPONSE_REQUEST_TYPE[msg_type]
		if inbound_id != "" and _pending.has(inbound_id) and str(_pending[inbound_id]["type"]) == req_type:
			matched = inbound_id
		elif inbound_id.begins_with("s-"):
			var candidate := "c-" + inbound_id.substr(2)
			if _pending.has(candidate) and str(_pending[candidate]["type"]) == req_type:
				matched = candidate
		if matched == "":
			for k in _pending:
				if str(_pending[k]["type"]) == req_type:
					matched = String(k)
					break
	if matched != "":
		_pending.erase(matched)
		response.emit(matched, msg_type, payload)
