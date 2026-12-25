extends Node
## G2 reconnect acceptance against the REAL Java server (run on ws://127.0.0.1:7777).
##
## The server outage is driven by a SEPARATE process (do not call PowerShell
## with OS.execute from here - a detached server child inherits the pipe and
## the blocking call never returns):
##   powershell -NoProfile -ExecutionPolicy Bypass -File gdscript/tests/tools/reconnect_outage.ps1 -Port 7777 -DownAfterSeconds 10 -DownSeconds 5
## Start that job first, then run this scene:
##   godot_run_headless(project_path="D:\\Code\\pokeworld",
##     scene="gdscript/tests/usum_net_reconnect_live.tscn", timeout_ms=240000)
##
## Flow:
##   1. world + NetSession log in (character rc_<tag>) and reach in_world.
##   2. Walk +X, then a small world-side teleport after the persist throttle
##      window so the server writes the exact spot into SQLite.
##   3. The outage job stops the server -> the client must enter a reconnecting
##      state and the world must keep running (no crash / no freeze).
##   4. The outage job starts the server again on the same DB -> the client
##      reconnects, re-enters the world and the player is restored to the
##      persisted position.
## Graceful when no server is running: SKIP lines + exit 0.

const WorldScene := preload("res://scenes/usum/usum_test.tscn")
const DEFAULT_URL := "ws://127.0.0.1:7777"
const JOIN_TIMEOUT_S := 12.0
const DOWN_TIMEOUT_S := 25.0
const RECONNECT_TIMEOUT_S := 40.0

var _world: Node = null
var _session = null
var _url: String = DEFAULT_URL
var _tag: int = 0
var _states: Array = []
var _passes: int = 0
var _fails: int = 0
var _skips: int = 0


func _ready() -> void:
	call_deferred("_run")


func _now_ms() -> int:
	return Time.get_ticks_msec()


func _check(test_name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passes += 1
		print("PASS %s" % test_name)
	else:
		_fails += 1
		print("FAIL %s %s" % [test_name, detail])


func _skip(test_name: String, detail: String = "") -> void:
	_skips += 1
	print("SKIP %s %s" % [test_name, detail])


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _wait_until(pred: Callable, timeout_s: float) -> bool:
	var deadline := _now_ms() + int(timeout_s * 1000.0)
	while _now_ms() < deadline:
		if pred.call():
			return true
		await get_tree().physics_frame
	return bool(pred.call())


func _count_chat(session, needle: String) -> int:
	var n := 0
	for line in session.get_chat_lines():
		if str(line).contains(needle):
			n += 1
	return n


func _finish(code: int) -> void:
	await _frames(2)
	print("SUMMARY pass=%d fail=%d skip=%d" % [_passes, _fails, _skips])
	get_tree().quit(code)


func _run() -> void:
	var env_url := OS.get_environment("PW_SERVER_URL").strip_edges()
	if env_url != "":
		_url = env_url
	_tag = randi() % 1000000
	print("INFO reconnect live url=%s tag=%d" % [_url, _tag])
	await get_tree().process_frame

	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	await _frames(10)
	_session = _world.get_node_or_null("NetSession")
	_check("world_built", _session != null)
	if _session == null:
		await _finish(1)
		return

	var started: bool = _session.start_session(_url, "rc_%d" % _tag, "pw123", "area_3070", false)
	_check("start_session", started)
	var client = _session.get_client()
	if client == null:
		_check("client_created", false)
		await _finish(1)
		return
	client.connection_state_changed.connect(func(state: String) -> void:
		_states.append(state)
		print("INFO state -> %s" % state))

	var joined: bool = await _wait_until(func(): return client.get_state() == "in_world", JOIN_TIMEOUT_S)
	if not joined:
		print("INFO state=%s chat=%s" % [client.get_state(), str(_session.get_chat_lines())])
		if client.get_state() == "failed":
			_skip("live.server_unreachable", "state=%s" % client.get_state())
			await _finish(0)
			return
	_check("joined.in_world", joined, client.get_state())
	if not joined:
		await _finish(1)
		return

	# Walk +X, then a small world-side teleport after the persist throttle window
	# (PERSIST_INTERVAL_MS = 500) so the server writes the exact spot to SQLite.
	_world.player.set_test_world_input(Vector3(1.0, 0.0, 0.0), false)
	await _frames(48)
	_world.player.clear_test_input()
	await _frames(48)
	var walked: Vector3 = _world.player.get_feet_position()
	_world.debug_teleport_player(walked + Vector3(0.05, 0.0, 0.0), false)
	await _frames(36)
	var feet_before: Vector3 = _world.player.get_feet_position()
	print("INFO feet_before=%s (walked to %s)" % [str(feet_before), str(walked)])
	_check("moved_before_outage", feet_before.distance_to(Vector3(0.047119140625, 2.55, -0.061714)) > 0.5,
		str(feet_before))
	var enter_before: int = _count_chat(_session, "已进入")
	print("INFO waiting for outage (state=%s)" % client.get_state())

	var saw_down: bool = await _wait_until(
		func(): return client.get_state() == "reconnecting" or client.get_state() == "failed" \
			or _states.has("reconnecting"), DOWN_TIMEOUT_S)
	print("INFO states after outage: %s  client=%s" % [str(_states), client.get_state()])
	_check("client.detects_server_down", saw_down, "states=%s" % str(_states))
	_check("client.reconnecting_state", _states.has("reconnecting") or client.get_state() == "reconnecting",
		"states=%s" % str(_states))

	# The world must keep running while the server is down (no crash / no freeze).
	await _frames(90)
	var world_alive: bool = is_instance_valid(_world) and _world.is_inside_tree() \
		and is_instance_valid(_world.player) and _world.player.is_inside_tree()
	_check("world.alive_while_down", world_alive)
	print("INFO after 1.5 s down: state=%s chat=%s" % [client.get_state(), str(_session.get_chat_lines())])

	var reconnected: bool = await _wait_until(
		func(): return client.get_state() == "in_world" and _states.count("in_world") >= 2, RECONNECT_TIMEOUT_S)
	print("INFO states after reconnect: %s  client=%s" % [str(_states), client.get_state()])
	_check("client.reconnected_in_world", reconnected, "states=%s" % str(_states))

	if reconnected:
		await _frames(30)
		var feet_after: Vector3 = _world.player.get_feet_position()
		print("INFO feet_after=%s feet_before=%s delta=%.3f" % [
			str(feet_after), str(feet_before), feet_after.distance_to(feet_before)])
		_check("position.restored_after_reconnect", feet_after.distance_to(feet_before) < 0.5,
			"before=%s after=%s" % [str(feet_before), str(feet_after)])
		var enter_after: int = _count_chat(_session, "已进入")
		_check("world_snapshot_reapplied", enter_after >= enter_before + 1,
			"before=%d after=%d chat=%s" % [enter_before, enter_after, str(_session.get_chat_lines())])
		var chat_id: String = client.send_chat("after reconnect %d" % _tag)
		_check("client_usable_after_reconnect", not chat_id.is_empty())

	_session.stop_session()
	await _frames(5)
	await _finish(1 if _fails > 0 else 0)
