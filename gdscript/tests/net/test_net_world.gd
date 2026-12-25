extends Node
## G2-3 integration test: boots the REAL G1 world scene (scenes/usum/usum_test.tscn)
## with the network layer attached, headless, with NO server:
##   - world still boots and is playable offline (net node, UI, remote layer exist)
##   - local player moves when not typing; chat focus locks movement (WASD frozen)
##   - the T key focuses chat, Esc releases it, input returns to the world
##   - world.apply_net_self_snapshot moves the local player + yaw without changing
##     the map, and apply_net_map_changed is tolerated / guarded
##   - remotes spawn/clear through the real RemotePlayers node
##   - connecting to an unreachable port lands in RECONNECTING, shows the
##     "服务器不可用" banner, keeps the player movable, and Disconnect returns to
##     DISCONNECTED with remotes cleared
##
## Run: godot --headless --path . res://gdscript/tests/net/test_net_world.tscn

const NetSession := preload("res://gdscript/net/net_session.gd")

var _passed := 0
var _failed := 0
var _failures: Array[String] = []


func _ready() -> void:
	call_deferred("_run")


func _check(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		_failures.append(name)
		print("FAIL %s%s" % [name, (" :: " + detail) if detail != "" else ""])


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _run() -> void:
	var scene: PackedScene = load("res://scenes/usum/usum_test.tscn")
	var world: Node3D = scene.instantiate()
	add_child(world)
	await _frames(3)

	# --- offline boot -----------------------------------------------------------------
	_check(world.get("net") != null, "world_has_net")
	var net: Node = world.net
	_check(net != null and net.get("session") != null, "net_has_session")
	_check(net.get("ui") != null and net.get("remote_players") != null, "net_has_ui_and_remotes")
	_check(net.session.state == NetSession.STATE_DISCONNECTED, "offline_state_disconnected")
	_check(not net.ui.is_banner_visible(), "offline_no_banner")
	_check(world.player != null and not world.player.input_locked, "offline_player_unlocked")
	_check(str(world.get_map_id()) != "", "offline_map_loaded", str(world.get_map_id()))
	_check(net.remote_players.get_remote_count() == 0, "offline_no_remotes")

	# --- movement while not typing ----------------------------------------------------
	var p0: Vector3 = world.get_player_feet()
	Input.action_press("move_right")
	await _frames(20)
	Input.action_release("move_right")
	await _frames(2)
	var p1: Vector3 = world.get_player_feet()
	_check(p1.distance_to(p0) > 0.2, "player_moves_without_typing", "moved=%.3f" % p1.distance_to(p0))

	# --- T focuses chat, movement stops, input_locked is set by the world --------------
	var t_ev := InputEventKey.new()
	t_ev.keycode = KEY_T
	t_ev.physical_keycode = KEY_T
	t_ev.pressed = true
	Input.parse_input_event(t_ev)
	await _frames(2)
	_check(net.is_ui_typing(), "t_key_focuses_chat")
	_check(net.ui.get_chat_input().text == "", "t_key_not_inserted_into_input", net.ui.get_chat_input().text)
	_check(world.player.input_locked, "player_input_locked_while_typing")
	Input.action_press("move_right")
	await _frames(20)
	Input.action_release("move_right")
	await _frames(2)
	var p2: Vector3 = world.get_player_feet()
	_check(p2.distance_to(p1) < 0.05, "no_move_while_typing", "drift=%.3f" % p2.distance_to(p1))
	# Esc releases focus, movement resumes
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	Input.parse_input_event(esc)
	await _frames(3)
	_check(not net.is_ui_typing(), "esc_releases_chat_focus")
	_check(not world.player.input_locked, "player_unlocked_after_esc")
	Input.action_press("move_right")
	await _frames(15)
	Input.action_release("move_right")
	await _frames(2)
	var p3: Vector3 = world.get_player_feet()
	_check(p3.distance_to(p2) > 0.1, "player_moves_again_after_esc", "moved=%.3f" % p3.distance_to(p2))

	# --- world hooks: snapshot self pose (same map) + yaw -----------------------------
	var here: Vector3 = world.get_player_feet()
	world.apply_net_self_snapshot(str(world.get_map_id()), here, 0.25)
	await _frames(3)
	_check(world.get_player_feet().distance_to(here) < 0.1, "snapshot_pose_applied", str(world.get_player_feet()))
	_check(absf(angle_difference(world.get_player_yaw(), 0.25)) < 0.05, "snapshot_yaw_applied", str(world.get_player_yaw()))
	# non-finite input is rejected without touching the pose
	var keep: Vector3 = world.get_player_feet()
	_check(not world._apply_net_pose(Vector3(INF, 0.0, 0.0), 0.0), "apply_net_pose_rejects_non_finite")
	_check(not world._apply_net_pose(Vector3(9999.0, 0.0, 0.0), 0.0), "apply_net_pose_rejects_far")
	await _frames(2)
	_check(world.get_player_feet().distance_to(keep) < 0.1, "rejected_pose_keeps_player")

	# --- remote players through the real node ----------------------------------------
	net.remote_players.apply_snapshot([{
		"characterId": 77, "name": "远程玩家", "pos": keep + Vector3(1.0, 0.0, 0.0), "yaw": 0.0,
	}], 11)
	_check(net.remote_players.get_remote_count() == 1, "remote_spawned")
	_check(net.remote_players.has_remote(77), "remote_has_77")
	_check(net.remote_players.get_remote_node(77).get_parent() == net.remote_players, "remote_node_parent")
	net.remote_players.apply_snapshot([], 11)
	_check(net.remote_players.get_remote_count() == 0, "remote_cleared_by_empty_snapshot")

	# --- real transport: unreachable server → RECONNECTING + banner, still movable ----
	net.ui.set_inputs("ws://127.0.0.1:1", "tester", "pw")
	# A refused/black-holed socket must not linger in CONNECTING forever: the
	# session's connect timeout is shortened here so the test stays fast.
	net.session.connect_timeout = 0.4
	_check(net.connect_from_ui(), "unreachable_connect_started")
	var saw_reconnecting := false
	for i in 240:
		await get_tree().physics_frame
		if net.session.state == NetSession.STATE_RECONNECTING:
			saw_reconnecting = true
			break
	_check(saw_reconnecting, "unreachable_enters_reconnecting", "state=%d" % net.session.state)
	_check(net.session.get_reconnect_attempt() >= 1, "unreachable_attempt_counted")
	# wait one UI refresh period (0.25 s) for the banner
	for i in 30:
		await get_tree().physics_frame
		if net.ui.is_reconnect_banner():
			break
	_check(net.ui.is_reconnect_banner(), "reconnect_banner_visible")
	_check(net.ui.get_banner_text().contains("重连") or net.ui.get_banner_text().contains("不可用"), "reconnect_banner_text", net.ui.get_banner_text())
	_check(not world.player.input_locked, "local_player_unlocked_while_reconnecting")
	var p4: Vector3 = world.get_player_feet()
	Input.action_press("move_left")
	await _frames(15)
	Input.action_release("move_left")
	await _frames(2)
	_check(world.get_player_feet().distance_to(p4) > 0.05, "local_player_moves_while_reconnecting", "moved=%.3f" % world.get_player_feet().distance_to(p4))
	# user disconnect → clean offline state, banner gone, remotes cleared
	net.remote_players.apply_snapshot([{"characterId": 78, "name": "残留", "pos": keep, "yaw": 0.0}], 11)
	net.disconnect_from_ui()
	await _frames(2)
	_check(net.session.state == NetSession.STATE_DISCONNECTED, "user_disconnect_state")
	_check(not net.ui.is_banner_visible(), "user_disconnect_hides_banner")
	_check(net.remote_players.get_remote_count() == 0, "user_disconnect_clears_remotes")
	# stays offline: no reconnect storm after a few seconds worth of frames
	await _frames(40)
	_check(net.session.state == NetSession.STATE_DISCONNECTED, "stays_disconnected_after_stop")

	remove_child(world)
	world.free()
	print("NET WORLD TEST SUMMARY passed=%d failed=%d" % [_passed, _failed])
	if _failed > 0:
		print("NET WORLD TEST FAILURES: " + ", ".join(_failures))
	get_tree().quit(1 if _failed > 0 else 0)
