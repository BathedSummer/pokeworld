extends Node
## Real-server smoke test for the G2 network client (headless, Godot 4.8).
##
## Needs a running PokeWorld server (java/server). Start a throwaway one first:
##   pwsh -File java/server/run.ps1 -Port <free port> -Db <temp db>
## then run:
##   godot --headless --path . res://gdscript/tests/net/net_smoke.tscn -- \
##       --server-url=ws://127.0.0.1:<port> [--net-user=...] [--net-pass=...]
##   (or via the godot_run_headless tool: scene=res://gdscript/tests/net/net_smoke.tscn and
##    put the same flags after `--`; the tool's args go onto the command line)
##
## The script boots the REAL world scene (res://scenes/usum/usum_test.tscn), so
## it exercises the same stack the game uses: NetController + NetUI +
## RemotePlayers + NetSession + WebSocketPeer, inside the USUM world.
##
## Covered: auth.login/auth.ok, world.enter/world.snapshot (self applied, players
## excludes self), local movement upload (seq increasing, no BAD_MOVE), a
## second real client appearing in the remote layer (snapshot broadcast),
## player.move relay to peers, chat send → server broadcast (sender included),
## world.map_change → world.map_changed (server spawn applied, remote layer
## refreshed) and disconnect clearing the remote layer.
##
## Exit codes: 0 = all checks passed, 1 = a check failed, 2 = server unreachable
## (skipped). Accounts are auto-registered by the server in dev mode, so the
## default throwaway names (smoke_<ticks>_a/_b) are safe; use a throwaway DB
## anyway so nothing touches a real save.

const NetSession := preload("res://gdscript/net/net_session.gd")
const WORLD_SCENE := "res://scenes/usum/usum_test.tscn"
const DEFAULT_SERVER_URL := "ws://127.0.0.1:8765"
const MAP_A := "placeholder_a"
const MAP_B := "placeholder_b"
const SPAWN_ARRIVE_B := Vector3(-9.0, 0.0, 0.0)
const SPAWN_ARRIVE_A := Vector3(9.0, 0.0, 0.0)

var _server_url := DEFAULT_SERVER_URL
var _user1 := ""
var _pass1 := ""
var _user2 := ""
var _pass2 := ""
var _timeout_s := 12.0

var _passed := 0
var _failed := 0
var _errors: Array[String] = []
var _chats: Array = []
var _snapshots: Array = []
var _c2: RefCounted


func _ready() -> void:
	_parse_args()
	_run.call_deferred()


func _physics_process(_delta: float) -> void:
	if _c2 != null:
		_c2.poll(Time.get_ticks_msec() / 1000.0)


func _parse_args() -> void:
	_load_smoke_config()
	for raw in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		var arg := str(raw)
		if arg.begins_with("--server-url="):
			_server_url = arg.substr("--server-url=".length()).strip_edges()
		elif arg.begins_with("--net-user="):
			_user1 = arg.substr("--net-user=".length()).strip_edges()
		elif arg.begins_with("--net-pass="):
			_pass1 = arg.substr("--net-pass=".length())
		elif arg.begins_with("--net-user2="):
			_user2 = arg.substr("--net-user2=".length()).strip_edges()
		elif arg.begins_with("--net-pass2="):
			_pass2 = arg.substr("--net-pass2=".length())
		elif arg.begins_with("--smoke-timeout="):
			_timeout_s = maxf(3.0, arg.substr("--smoke-timeout=".length()).to_float())


## Fallback for runners that cannot forward user args to a scene (`-- --x`):
## a small JSON file with the same knobs. Command-line args override the file.
##   %TEMP%/pw_net_smoke.json  ->  {"serverUrl": "ws://127.0.0.1:52852",
##                                  "user": "...", "pass": "...",
##                                  "user2": "...", "pass2": "...",
##                                  "timeout": 12}
func _load_smoke_config() -> void:
	var candidates: Array[String] = []
	var temp_dir := OS.get_environment("TEMP")
	if temp_dir != "":
		candidates.append(temp_dir.path_join("pw_net_smoke.json"))
	candidates.append("user://net_smoke.json")
	for path in candidates:
		if not FileAccess.file_exists(path):
			continue
		var f := FileAccess.open(path, FileAccess.READ)
		if f == null:
			continue
		var parsed: Variant = JSON.parse_string(f.get_as_text())
		f.close()
		if not (parsed is Dictionary):
			continue
		var cfg: Dictionary = parsed as Dictionary
		if cfg.has("serverUrl"):
			_server_url = str(cfg["serverUrl"]).strip_edges()
		if cfg.has("user"):
			_user1 = str(cfg["user"]).strip_edges()
		if cfg.has("pass"):
			_pass1 = str(cfg["pass"])
		if cfg.has("user2"):
			_user2 = str(cfg["user2"]).strip_edges()
		if cfg.has("pass2"):
			_pass2 = str(cfg["pass2"])
		if cfg.has("timeout"):
			_timeout_s = maxf(3.0, float(cfg["timeout"]))
		print("NET SMOKE config=%s" % path)
		return


func _run() -> void:
	await _frames(3)
	var packed := load(WORLD_SCENE) as PackedScene
	if packed == null:
		_fail("world_scene_load", "load(%s) failed" % WORLD_SCENE)
		_finish()
		return
	var world: Node = packed.instantiate()
	# The smoke test is about protocol/network behaviour, not the caller's
	# personal map cache; pin it to the built-in placeholder map so a local
	# user://usum cache (e.g. area_3070) cannot change the expected map ids.
	world.set("start_map_id", MAP_A)
	add_child(world)
	await _frames(8)

	var net: Variant = world.get("net")
	if net == null:
		_fail("world_has_net", "world.net is null")
		_finish()
		return
	_pass("world_has_net")
	var session: Variant = net.get_session()
	var remotes: Variant = net.get("remote_players")
	var ui: Variant = net.get("ui")
	if session == null or remotes == null or ui == null:
		_fail("world_net_children", "session/remote_players/ui missing")
		_finish()
		return
	_pass("world_net_children")
	session.error_received.connect(_on_error)
	session.chat_received.connect(_on_chat)
	session.snapshot_received.connect(_on_snapshot)

	# The controller already read --server-url from the command line; keep our
	# own arg in sync and generate throwaway accounts if none were passed.
	var ui_url: String = str(ui.get_url())
	if ui_url != "" and _server_url == DEFAULT_SERVER_URL:
		_server_url = ui_url
	if _user1 == "":
		_user1 = "smoke_%d_a" % (Time.get_ticks_usec() % 100000)
		_pass1 = "smoke-pass-a"
	if _pass1 == "":
		_pass1 = "smoke-pass-a"
	if _user2 == "":
		_user2 = "smoke_%d_b" % (Time.get_ticks_usec() % 100000)
		_pass2 = "smoke-pass-b"
	if _pass2 == "":
		_pass2 = "smoke-pass-b"
	print("NET SMOKE server=%s user1=%s user2=%s" % [_server_url, _user1, _user2])

	if session.state == NetSession.STATE_DISCONNECTED:
		ui.set_inputs(_server_url, _user1, _pass1)
		var started: bool = net.connect_from_ui()
		if not started:
			_fail("connect_start", "session.start() returned false")
			_finish()
			return

	var ready_ok: bool = await _wait_until(func() -> bool: return session.is_connected_ready(), _timeout_s)
	if not ready_ok:
		print("NET SMOKE SKIPPED server not reachable: %s (state=%s)" % [_server_url, session.state_text()])
		print("  start: pwsh -File java/server/run.ps1 -Port <free port> -Db <temp db>")
		print("  rerun: -- --server-url=ws://127.0.0.1:<port>")
		_cleanup(net, session)
		get_tree().quit(2)
		return
	_pass("connected_ready")
	await _frames(4)

	# --- auth + world.snapshot ---------------------------------------------------------
	_eq(str(world.call("get_map_id")), str(session.current_map_id), "snapshot_map_applied")
	_eq(str(session.current_map_id), MAP_A, "entered_map_a")
	var self_id: int = int(session.character.get("id", -1))
	_check(self_id > 0, "auth_character_id", "id=%d" % self_id)
	_check(not _snapshots.is_empty(), "snapshot_received")
	if _snapshots.is_empty():
		_cleanup(net, session)
		_finish()
		return
	var snap0: Dictionary = _snapshots[_snapshots.size() - 1]
	var self_info: Dictionary = snap0.get("self", {}) as Dictionary
	_eq(int(self_info.get("characterId", -1)), self_id, "snapshot_self_is_me")
	var self_pos: Vector3 = self_info.get("pos", Vector3.ZERO)
	var feet: Vector3 = world.call("get_player_feet")
	_check(feet.distance_to(self_pos) < 0.05, "snapshot_self_pose_applied", "world=%s snapshot=%s" % [str(feet), str(self_pos)])
	var excludes_self := true
	for p in (snap0.get("players", []) as Array):
		if int((p as Dictionary).get("characterId", -1)) == self_id:
			excludes_self = false
	_check(excludes_self, "snapshot_players_exclude_self")
	_check(not bool(remotes.call("has_remote", self_id)), "self_not_a_remote_node")
	var status_label: Label = ui.get("_status_label") as Label
	_check(status_label != null and status_label.text.contains("已连接"), "ui_status_connected", "" if status_label == null else status_label.text)

	# --- local movement upload (10 Hz, strictly increasing seq) -------------------------
	var seq_before: int = int(session.get_move_seq())
	Input.action_press("move_right")
	await _frames(30)
	Input.action_release("move_right")
	await _frames(24)
	var seq_after: int = int(session.get_move_seq())
	_check(seq_after > seq_before, "move_seq_increased", "seq %d -> %d" % [seq_before, seq_after])
	_check(not _has_error("BAD_MOVE"), "no_bad_move_error", str(_errors))

	# --- second real client: snapshot broadcast, remote node, move relay ------------------
	var id2 := -1
	var c2: RefCounted = NetSession.new()
	c2.url = _server_url
	c2.map_id = MAP_A
	_c2 = c2
	if not bool(c2.start(_user2, _pass2)):
		_fail("second_client_start", "start() returned false")
	var c2_ok: bool = await _wait_until(func() -> bool: return c2.is_connected_ready(), _timeout_s)
	_check(c2_ok, "second_client_connected", str(c2.state_text()))
	if c2_ok:
		id2 = int(c2.character.get("id", -1))
		_check(id2 > 0 and id2 != self_id, "second_client_character", "id2=%d" % id2)
		var seen: bool = await _wait_until(func() -> bool: return bool(remotes.call("has_remote", id2)), 5.0)
		_check(seen, "peer_visible_via_snapshot", "remote ids=%s" % str(remotes.call("get_remote_ids")))
		_check(not bool(remotes.call("has_remote", self_id)), "peer_snapshot_still_excludes_self")
		if seen:
			var peer_name: String = str(remotes.call("get_remote_name", id2))
			_check(peer_name != "", "peer_name_known", peer_name)
			var rn: Variant = remotes.call("get_remote_node", id2)
			_check(rn is Node3D and (rn as Node3D).is_inside_tree(), "peer_node_in_tree")
			_check(rn is Node3D and (rn as Node3D).get_parent() == (remotes as Node), "peer_node_under_remote_layer")

			var target0: Vector3 = remotes.call("get_target_position", id2)
			var moved_to := target0 + Vector3(0.3, 0.0, 0.0)
			var sent2: bool = bool(c2.tick_move(moved_to, 0.5))
			_check(sent2, "second_client_move_sent")
			var relayed: bool = await _wait_until(func() -> bool: return (remotes.call("get_target_position", id2) as Vector3).distance_to(moved_to) < 0.05, 5.0)
			_check(relayed, "peer_move_relayed", "target=%s want=%s" % [str(remotes.call("get_target_position", id2)), str(moved_to)])

		# --- chat: server broadcasts chat.message to everyone, sender included -------------
		var text2 := "smoke-from-b-%d" % (Time.get_ticks_usec() % 100000)
		var sent_chat2: bool = bool(c2.send_chat(text2))
		_check(sent_chat2, "second_client_chat_sent")
		var got2: bool = await _wait_until(func() -> bool: return _chat_has(text2, id2), 5.0)
		_check(got2, "peer_chat_relayed", str(_chats))
		var chat_log: RichTextLabel = ui.get("_chat_log") as RichTextLabel
		_check(chat_log != null and chat_log.get_parsed_text().contains(text2), "peer_chat_in_ui_log")
		var text1 := "smoke-from-a-%d" % (Time.get_ticks_usec() % 100000)
		_check(bool(net.send_chat_text(text1)), "own_chat_sent")
		var got1: bool = await _wait_until(func() -> bool: return _chat_has(text1, self_id), 5.0)
		_check(got1, "own_chat_echoed_by_server", str(_chats))

		# --- world.map_change -> world.map_changed (server spawn) --------------------------
		_check(bool(session.send_map_change(MAP_B, "to_placeholder_b")), "map_change_sent")
		var in_b: bool = await _wait_until(func() -> bool: return str(world.call("get_map_id")) == MAP_B, 8.0)
		_check(in_b, "map_change_applied_locally", str(world.call("get_map_id")))
		await _frames(4)
		var feet_b: Vector3 = world.call("get_player_feet")
		_check(feet_b.distance_to(SPAWN_ARRIVE_B) < 0.05, "map_change_spawn_applied", str(feet_b))
		_eq(str(session.current_map_id), MAP_B, "session_map_after_change")
		var peer_gone: bool = await _wait_until(func() -> bool: return not bool(remotes.call("has_remote", id2)), 3.0)
		_check(peer_gone, "old_map_peer_removed", "remote ids=%s" % str(remotes.call("get_remote_ids")))

		_check(bool(session.send_map_change(MAP_A, "to_placeholder_a")), "map_change_back_sent")
		var in_a: bool = await _wait_until(func() -> bool: return str(world.call("get_map_id")) == MAP_A, 8.0)
		_check(in_a, "map_change_back_applied", str(world.call("get_map_id")))
		await _frames(4)
		var feet_a: Vector3 = world.call("get_player_feet")
		_check(feet_a.distance_to(SPAWN_ARRIVE_A) < 0.05, "map_change_back_spawn_applied", str(feet_a))
		var peer_back: bool = await _wait_until(func() -> bool: return bool(remotes.call("has_remote", id2)), 5.0)
		_check(peer_back, "peer_visible_after_reenter", "remote ids=%s" % str(remotes.call("get_remote_ids")))

		# --- disconnect clears the remote layer and the banner -----------------------------
		net.disconnect_from_ui()
		await _frames(4)
		_eq(int(session.state), NetSession.STATE_DISCONNECTED, "disconnect_state")
		_eq(int(remotes.call("get_remote_count")), 0, "disconnect_clears_remotes")
		_check(not bool(ui.is_banner_visible()), "disconnect_hides_banner")

	_check(_errors.is_empty(), "no_server_error_frames", str(_errors))
	_cleanup(net, session)
	_finish()


func _cleanup(net: Variant, session: Variant) -> void:
	if _c2 != null:
		_c2.stop()
		_c2 = null
	if net != null and session != null and int(session.state) != NetSession.STATE_DISCONNECTED:
		net.disconnect_from_ui()


func _finish() -> void:
	print("NET SMOKE SUMMARY passed=%d failed=%d" % [_passed, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


# --- signal handlers ---------------------------------------------------------------------

func _on_error(code: String, message: String, _ref_id: String) -> void:
	_errors.append(code)
	print("NET SMOKE error frame: %s %s" % [code, message])


func _on_chat(chat: Dictionary) -> void:
	_chats.append(chat)


func _on_snapshot(snapshot: Dictionary) -> void:
	_snapshots.append(snapshot)


func _chat_has(text: String, from_id: int) -> bool:
	for raw in _chats:
		var c: Dictionary = raw as Dictionary
		var from_info: Dictionary = c.get("from", {}) as Dictionary
		if str(c.get("text", "")) == text and int(from_info.get("characterId", -1)) == from_id:
			return true
	return false


func _has_error(code: String) -> bool:
	return _errors.has(code)


# --- waiting / reporting helpers ---------------------------------------------------------

func _wait_until(pred: Callable, timeout_s: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while true:
		if bool(pred.call()):
			return true
		if Time.get_ticks_msec() >= deadline:
			return false
		await get_tree().physics_frame
	return false


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().physics_frame


func _pass(name: String) -> void:
	_passed += 1
	print("PASS ", name)


func _fail(name: String, detail: String = "") -> void:
	_failed += 1
	print("FAIL %s :: %s" % [name, detail])


func _check(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_pass(name)
	else:
		_fail(name, detail)


func _eq(actual: Variant, expected: Variant, name: String) -> void:
	if actual == expected:
		_pass(name)
	else:
		_fail(name, "got=%s want=%s" % [str(actual), str(expected)])
