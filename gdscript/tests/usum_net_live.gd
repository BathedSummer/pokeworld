extends Node
## G2 live network test against the REAL Java WebSocket server.
##
## Default endpoint: ws://127.0.0.1:7777 (override with env PW_SERVER_URL).
## The test is graceful when no server is running: it prints SKIP lines and
## exits 0 after a short (~3 s) connect timeout.
##
## Scenario: connect -> auth.login (live_user_<random>) -> auth.ok ->
## world.enter area_3070 -> world.snapshot (self present) -> send_move small
## step (no error) -> send_chat "hello from godot" -> chat.message echoes our
## text -> ping/pong -> world.map_change to area_3070 (tolerate world.map_changed
## OR an error such as UNKNOWN_MAP / MAP_CHANGE_REJECTED — both logged).
##
## Run (once the server is up):
##   godot_run_headless(project_path="D:\\Code\\pokeworld",
##     scene="gdscript/tests/usum_net_live.tscn", timeout_ms=60000)
## PW_SERVER_URL override is read from the process environment.

const ClientScript = preload("res://gdscript/net/usum_net_client.gd")
const DEFAULT_URL := "ws://127.0.0.1:7777"
const CHAT_TEXT := "hello from godot"

var _client = null
var _rec: Dictionary = {}
var _passes: int = 0
var _fails: int = 0
var _skips: int = 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	var url: String = DEFAULT_URL
	var env_url: String = OS.get_environment("PW_SERVER_URL").strip_edges()
	if env_url != "":
		url = env_url
	print("INFO live server url = %s" % url)

	_client = ClientScript.new()
	_client.name = "LiveNetClient"
	add_child(_client)
	_client.auto_reconnect = false
	_client.connect_timeout = 3.0
	_rec = {
		"states": [], "connected": 0, "disconnected": [], "auth_ok": [],
		"snapshots": [], "player_moved": [], "map_changed": [], "chat": [],
		"errors": [], "pong": [], "responses": [],
	}
	_client.connection_state_changed.connect(_rec_state)
	_client.connected.connect(_rec_connected)
	_client.disconnected.connect(_rec_disconnected)
	_client.auth_ok.connect(_rec_auth_ok)
	_client.world_snapshot.connect(_rec_snapshot)
	_client.player_moved.connect(_rec_player_moved)
	_client.map_changed.connect(_rec_map_changed)
	_client.chat_message.connect(_rec_chat)
	_client.server_error.connect(_rec_error)
	_client.pong.connect(_rec_pong)
	_client.response.connect(_rec_response)

	_client.connect_to_server(url)
	var ok: bool = await _wait_until(4.0, func(): return _client.get_state() == "connected" or _client.get_state() == "failed")
	if not ok or _client.get_state() != "connected":
		_skips += 1
		print("SKIP live.server_unreachable - state=%s reason=%s url=%s" % [_client.get_state(), _client.get_last_disconnect_reason(), url])
		_finish()
		return

	# --- auth ---------------------------------------------------------------
	var username := "live_user_%d" % (randi() % 100000000)
	var login_ret: bool = _client.login(username, "password")
	_check("auth_login.sent", login_ret)
	ok = await _wait_until(5.0, func(): return _rec["auth_ok"].size() >= 1 or not _rec["errors"].is_empty() or _client.get_state() == "disconnected" or _client.get_state() == "failed")
	if not ok or _rec["auth_ok"].is_empty():
		_check("auth_ok.received", false, "state=%s errors=%s disconnected=%s" % [_client.get_state(), str(_rec["errors"]), str(_rec["disconnected"])])
		_close_quietly()
		_finish()
		return
	var character: Dictionary = _rec["auth_ok"][0]
	_check("auth_ok.received", true)
	_check("auth_ok.character_fields", int(character.get("id", -1)) > 0 and str(character.get("name", "")) != "" and str(character.get("mapId", "")) != "", "character=%s" % str(character))
	_check("auth_ok.token_present", _client.get_token() != "")
	print("INFO auth.ok character.id=%d name=%s token_len=%d" % [int(character.get("id", -1)), str(character.get("name", "")), _client.get_token().length()])

	# --- world.enter / world.snapshot ----------------------------------------
	var enter_ret: bool = _client.enter_world("area_3070", "")
	_check("world_enter.sent", enter_ret)
	ok = await _wait_until(8.0, func(): return _rec["snapshots"].size() >= 1 or not _rec["errors"].is_empty() or _client.get_state() == "disconnected" or _client.get_state() == "failed")
	if not ok or _rec["snapshots"].is_empty():
		_check("world_snapshot.received", false, "state=%s errors=%s disconnected=%s" % [_client.get_state(), str(_rec["errors"]), str(_rec["disconnected"])])
		_close_quietly()
		_finish()
		return
	var snap: Dictionary = _rec["snapshots"][0]
	_check("world_snapshot.received", true)
	var self_v = snap.get("self", null)
	_check("world_snapshot.self_present", self_v is Dictionary and int((self_v as Dictionary).get("characterId", -1)) > 0, "self=%s" % str(self_v))
	_check("world_snapshot.map_id", str(snap.get("mapId", "")) == "area_3070", "mapId=%s" % str(snap.get("mapId", "")))
	_check("world_snapshot.players_is_array", snap.get("players", null) is Array, "players=%s" % str(snap.get("players", null)))
	_check("state.in_world", _client.get_state() == "in_world", "state=%s" % _client.get_state())
	print("INFO world.snapshot mapId=%s self=%s players=%d" % [str(snap.get("mapId", "")), str(self_v), (snap.get("players", []) as Array).size() if snap.get("players", []) is Array else -1])

	# --- send_move small step: no error ---------------------------------------
	var self_pos := Vector3.ZERO
	if self_v is Dictionary:
		var pv = (self_v as Dictionary).get("pos", {})
		if pv is Dictionary:
			self_pos = Vector3(float(pv.get("x", 0.0)), float(pv.get("y", 0.0)), float(pv.get("z", 0.0)))
	var errors_before: int = _rec["errors"].size()
	var move_id: String = _client.send_move(self_pos + Vector3(0.1, 0.0, 0.0), 0.0)
	_check("move.sent", move_id != "")
	await _sleep(0.6)
	_check("move.no_error", _rec["errors"].size() == errors_before, "new_errors=%s" % str(_rec["errors"].slice(errors_before)))

	# --- chat round-trip ------------------------------------------------------
	var our_cid: int = int((self_v as Dictionary).get("characterId", -1)) if self_v is Dictionary else -1
	var chat_id: String = _client.send_chat(CHAT_TEXT)
	_check("chat.sent", chat_id != "")
	ok = await _wait_until(5.0, func(): return _chat_echo_count() >= 1 or not _rec["errors"].is_empty())
	var echo: Array = _chat_echoes()
	_check("chat.message_echo_received", ok and echo.size() >= 1, "errors=%s" % str(_rec["errors"]))
	if echo.size() >= 1:
		var cm: Dictionary = echo[0]
		var from_v = cm.get("from", {})
		_check("chat.message_fields", str(cm.get("text", "")) == CHAT_TEXT and str(cm.get("channel", "")) == "map" and from_v is Dictionary and int((from_v as Dictionary).get("characterId", -1)) == our_cid, "message=%s our_cid=%d" % [str(cm), our_cid])

	# --- ping / pong ------------------------------------------------------------
	var nonce := "godot-%d" % (randi() % 100000)
	var ping_id: String = _client.send_ping(nonce)
	_check("ping.sent", ping_id != "")
	ok = await _wait_until(5.0, func(): return _rec["pong"].size() >= 1)
	_check("pong.received", ok and _rec["pong"].size() >= 1, "state=%s" % _client.get_state())
	if _rec["pong"].size() >= 1:
		var pong_payload: Dictionary = _rec["pong"][0]
		_check("pong.echoes_nonce", not pong_payload.has("nonce") or str(pong_payload.get("nonce", "")) == nonce, "pong=%s nonce=%s" % [str(pong_payload), nonce])

	# --- world.map_change (tolerate map_changed OR error) ----------------------
	var mc_errors_before: int = _rec["errors"].size()
	var mc_id: String = _client.send_map_change("area_3070", "south")
	_check("map_change.sent", mc_id != "")
	ok = await _wait_until(6.0, func(): return _rec["map_changed"].size() >= 1 or _rec["errors"].size() > mc_errors_before or _client.get_state() == "disconnected")
	var got_changed: bool = _rec["map_changed"].size() >= 1
	var got_error: bool = _rec["errors"].size() > mc_errors_before
	_check("map_change.responded", ok and (got_changed or got_error), "state=%s" % _client.get_state())
	if got_changed:
		print("INFO map_change result: world.map_changed payload=%s" % str(_rec["map_changed"][0]))
	else:
		var err_v: Array = _rec["errors"][mc_errors_before] if got_error else ["", "", ""]
		print("INFO map_change result: server_error code=%s message=%s (tolerated)" % [str(err_v[0]), str(err_v[1])])

	_close_quietly()
	_finish()


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _finish() -> void:
	print("LIVE RESULT: pass=%d fail=%d skip=%d" % [_passes, _fails, _skips])
	print("SUMMARY pass=%d fail=%d skip=%d" % [_passes, _fails, _skips])
	get_tree().quit(0 if _fails == 0 else 1)


func _close_quietly() -> void:
	if _client != null:
		_client.disconnect_from_server()
	await get_tree().process_frame


func _check(name: String, cond: bool, detail: String = "") -> void:
	if cond:
		_passes += 1
		print("PASS %s" % name)
	else:
		_fails += 1
		if detail == "":
			print("FAIL %s" % name)
		else:
			print("FAIL %s - %s" % [name, detail])


func _wait_until(timeout_s: float, pred: Callable) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if pred.call():
			return true
	return false


func _sleep(seconds: float) -> void:
	await _wait_until(seconds, func(): return false)


func _chat_echoes() -> Array:
	var out: Array = []
	for m in _rec["chat"]:
		if str(m.get("text", "")) == CHAT_TEXT:
			out.append(m)
	return out


func _chat_echo_count() -> int:
	return _chat_echoes().size()


func _rec_state(state: String) -> void:
	_rec["states"].append(state)
	print("INFO state -> %s" % state)


func _rec_connected() -> void:
	_rec["connected"] = int(_rec["connected"]) + 1


func _rec_disconnected(reason: String) -> void:
	_rec["disconnected"].append(reason)
	print("INFO disconnected: %s" % reason)


func _rec_auth_ok(character: Dictionary) -> void:
	_rec["auth_ok"].append(character)


func _rec_snapshot(snapshot: Dictionary) -> void:
	_rec["snapshots"].append(snapshot)


func _rec_player_moved(state: Dictionary) -> void:
	_rec["player_moved"].append(state)


func _rec_map_changed(payload: Dictionary) -> void:
	_rec["map_changed"].append(payload)


func _rec_chat(payload: Dictionary) -> void:
	_rec["chat"].append(payload)


func _rec_error(code: String, message: String, ref_id: String) -> void:
	_rec["errors"].append([code, message, ref_id])
	print("INFO server_error: code=%s message=%s refId=%s" % [code, message, ref_id])


func _rec_pong(payload: Dictionary) -> void:
	_rec["pong"].append(payload)


func _rec_response(request_id: String, msg_type: String, payload: Dictionary) -> void:
	_rec["responses"].append([request_id, msg_type, payload])
