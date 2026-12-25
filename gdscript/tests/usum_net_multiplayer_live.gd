extends Node
## G2 world-level multiplayer integration test against the REAL Java server.
##
## Two (then three) UsumWorld instances from scenes/usum/usum_test.tscn (each
## with its NetSession child) log in from the same process:
##   - both reach in_world with world.snapshot self present
##   - each session's peer view shows the other player (1 remote peer)
##   - world1's player walks +X via test input; session2's peer view node
##     follows to within FORWARD_TOLERANCE of world1's feet
##   - session1 chat is received by session2 (chat log contains the text)
##   - a third client joins: all three see 2 remote peers
## Graceful when no server is running: SKIP lines + exit 0.
##
## Run (server up on ws://127.0.0.1:7777, or env PW_SERVER_URL):
##   godot_run_headless(project_path="D:\\Code\\pokeworld",
##     scene="gdscript/tests/usum_net_multiplayer_live.tscn", timeout_ms=180000)

const WorldScene := preload("res://scenes/usum/usum_test.tscn")
const DEFAULT_URL := "ws://127.0.0.1:7777"
const CHAT_TEXT := "hello from world1"
const FORWARD_TOLERANCE := 1.0
const JOIN_TIMEOUT_S := 12.0
const PEER_TIMEOUT_S := 6.0

var _worlds: Array = []
var _sessions: Array = []
var _passes: int = 0
var _fails: int = 0
var _skips: int = 0
var _tag: int = 0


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


func _add_world_session() -> int:
	var w = WorldScene.instantiate()
	add_child(w)
	_worlds.append(w)
	_sessions.append(w.get_node_or_null("NetSession"))
	return _worlds.size() - 1


func _peer_ids_of(session) -> Array:
	if session == null or session.get_peer_view() == null:
		return []
	return session.get_peer_view().get_peer_ids()


func _peer_node_of(session):
	if session == null or session.get_peer_view() == null:
		return null
	var ids: Array = session.get_peer_view().get_peer_ids()
	if ids.size() != 1:
		return null
	return session.get_peer_view().get_peer_node(int(ids[0]))


func _has_chat_line(session, text: String) -> bool:
	for line in session.get_chat_lines():
		if str(line).contains(text):
			return true
	return false


func _state_of(session) -> String:
	if session == null or session.get_client() == null:
		return "no_session"
	return str(session.get_client().get_state())


func _finish(code: int) -> void:
	await _frames(2)
	print("SUMMARY pass=%d fail=%d skip=%d" % [_passes, _fails, _skips])
	get_tree().quit(code)


func _run() -> void:
	var url := DEFAULT_URL
	var env_url := OS.get_environment("PW_SERVER_URL").strip_edges()
	if env_url != "":
		url = env_url
	_tag = randi() % 1000000
	print("INFO multiplayer live url = %s tag = %d" % [url, _tag])
	await get_tree().process_frame

	for i in 2:
		_add_world_session()
		await get_tree().process_frame
	await _frames(10)
	var sessions_ok := true
	for s in _sessions:
		if s == null:
			sessions_ok = false
	_check("worlds_built", _worlds.size() == 2 and sessions_ok)
	if not sessions_ok:
		await _finish(1)
		return
	var s1 = _sessions[0]
	var s2 = _sessions[1]
	print("INFO world maps: w1=%s w2=%s" % [str(_worlds[0].get_map_id()), str(_worlds[1].get_map_id())])

	var started := true
	started = s1.start_session(url, "mp_a_%d" % _tag, "pw123", "area_3070", false) and started
	started = s2.start_session(url, "mp_b_%d" % _tag, "pw123", "area_3070", false) and started
	_check("start_session", started)
	if not started:
		await _finish(1)
		return

	var c1 = s1.get_client()
	var c2 = s2.get_client()
	var both_in_world: bool = await _wait_until(
		func(): return c1.get_state() == "in_world" and c2.get_state() == "in_world",
		JOIN_TIMEOUT_S)
	if not both_in_world:
		print("INFO states: s1=%s s2=%s" % [c1.get_state(), c2.get_state()])
		print("INFO s1 chat: %s" % str(s1.get_chat_lines()))
		print("INFO s2 chat: %s" % str(s2.get_chat_lines()))
		if c1.get_state() == "failed" or c2.get_state() == "failed":
			_skip("live.server_unreachable", "s1=%s s2=%s" % [c1.get_state(), c2.get_state()])
			await _finish(0)
			return
	_check("both.in_world", both_in_world, "s1=%s s2=%s" % [c1.get_state(), c2.get_state()])
	if not both_in_world:
		await _finish(1)
		return
	_check("client1.map", c1.get_current_map_id() == "area_3070", c1.get_current_map_id())

	var feet1: Vector3 = _worlds[0].player.get_feet_position()
	var feet2: Vector3 = _worlds[1].player.get_feet_position()
	print("INFO after snapshot feet: w1=%s w2=%s" % [str(feet1), str(feet2)])
	_check("teleport.to_server_spawn", feet1.distance_to(feet2) < 1.0, "%s vs %s" % [str(feet1), str(feet2)])

	var peers_visible: bool = await _wait_until(
		func(): return s1.get_peer_count() == 1 and s2.get_peer_count() == 1, PEER_TIMEOUT_S)
	_check("peers.each_see_one", peers_visible, "p1=%d p2=%d" % [s1.get_peer_count(), s2.get_peer_count()])
	print("INFO peer ids: s1=%s s2=%s" % [str(_peer_ids_of(s1)), str(_peer_ids_of(s2))])

	# --- walk world1's local player and watch it on session2's peer view ---------
	var start_feet: Vector3 = _worlds[0].player.get_feet_position()
	_worlds[0].player.set_test_world_input(Vector3(1.0, 0.0, 0.0), false)
	await _frames(48)
	_worlds[0].player.clear_test_input()
	await _frames(6)
	var end_feet: Vector3 = _worlds[0].player.get_feet_position()
	var moved: float = end_feet.distance_to(start_feet)
	print("INFO world1 walked %.2f m (%s -> %s)" % [moved, str(start_feet), str(end_feet)])
	_check("local.move", moved > 0.5, "moved=%.2f" % moved)

	var follow_ok: bool = await _wait_until(
		func():
			var node = _peer_node_of(s2)
			if node == null:
				return false
			return node.position.distance_to(_worlds[0].player.get_feet_position()) < FORWARD_TOLERANCE,
		PEER_TIMEOUT_S)
	var peer_node = _peer_node_of(s2)
	if peer_node != null:
		print("INFO w2 peer node pos=%s target(w1 feet)=%s" % [
			str(peer_node.position), str(_worlds[0].player.get_feet_position())])
	_check("peer.follows_moved_player", follow_ok,
		"peer=%s target=%s" % [str(peer_node.position) if peer_node != null else "null",
			str(_worlds[0].player.get_feet_position())])

	# --- chat ---------------------------------------------------------------------
	_check("chat.send_ok", c1.send_chat(CHAT_TEXT) != "")
	var chat_ok: bool = await _wait_until(func(): return _has_chat_line(s2, CHAT_TEXT), PEER_TIMEOUT_S)
	_check("chat.received_by_peer", chat_ok)
	var chat_echo: bool = _has_chat_line(s1, CHAT_TEXT)
	_check("chat.echo_to_sender", chat_echo)
	print("INFO session2 chat lines: %s" % str(s2.get_chat_lines()))

	# --- third client joins ---------------------------------------------------------
	_add_world_session()
	await get_tree().process_frame
	await _frames(10)
	var s3 = _sessions[2]
	_check("third.world_built", s3 != null)
	if s3 != null:
		_check("third.start", s3.start_session(url, "mp_c_%d" % _tag, "pw123", "area_3070", false))
		var c3 = s3.get_client()
		var three_in: bool = await _wait_until(
			func(): return c1.get_state() == "in_world" and c2.get_state() == "in_world" \
				and c3.get_state() == "in_world", JOIN_TIMEOUT_S)
		_check("third.in_world", three_in, "s3=%s" % c3.get_state())
		if three_in:
			var all_see_two: bool = await _wait_until(
				func(): return s1.get_peer_count() == 2 and s2.get_peer_count() == 2 \
					and s3.get_peer_count() == 2, PEER_TIMEOUT_S)
			print("INFO peer counts: p1=%d p2=%d p3=%d" % [
				s1.get_peer_count(), s2.get_peer_count(), s3.get_peer_count()])
			_check("third.all_see_two_peers", all_see_two)
			print("INFO third chat lines: %s" % str(s3.get_chat_lines()))

	for s in _sessions:
		if s != null:
			s.stop_session()
	await _finish(1 if _fails > 0 else 0)
