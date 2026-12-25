extends Node
## Online controller for the G2-3 network layer. Owned by usum_world.gd:
##   - wires the session (net_session.gd) to the UI (net_ui.gd) and remote
##     player visuals (net_remote_players.gd);
##   - polls the session every physics frame, uploads the local pose at ~10 Hz,
##     and applies snapshot / map-change results through the world's small
##     `apply_net_*` hooks;
##   - owns the "typing locks gameplay" switch (world reads is_ui_typing()).
##
## It never rewrites G1 movement / map / transition code: offline the world
## behaves exactly as before and the session simply stays DISCONNECTED.

const NetSession := preload("res://gdscript/net/net_session.gd")
const RemotePlayers := preload("res://gdscript/net/net_remote_players.gd")
const NetUI := preload("res://gdscript/net/net_ui.gd")
const BattleController := preload("res://gdscript/battle/battle_controller.gd")
const BattleStateScript := preload("res://gdscript/battle/battle_state.gd")

const DEFAULT_SERVER_URL := "ws://127.0.0.1:8765"
## Chat focus key (T) — E / Enter are the G1 interact keys.
const CHAT_FOCUS_KEY := KEY_T
## G3 wild-battle request key (only when logged in and not in battle / not typing).
const BATTLE_TRIGGER_KEY := KEY_B
const UI_REFRESH_INTERVAL := 0.25

var world: Node
var player: Node
var session: RefCounted
var remote_players: Node3D
var ui: CanvasLayer
var battle: Node

## Test seams: assign before connect; forwarded to the session.
var transport_factory: Callable = Callable()
var clock: Callable = Callable()
## When true, --server-url / --net-user / --net-pass are read from the CLI.
var read_cli_args := true

var _cli_url := ""
var _cli_user := ""
var _cli_pass := ""
var _auto_connect_pending := false
var _refresh_accum := 0.0
var _was_connected := false
var _last_state := -1


func setup(world_node: Node, player_node: Node) -> void:
	world = world_node
	player = player_node
	session = NetSession.new()
	session.url = DEFAULT_SERVER_URL
	session.map_id = _world_map_id()
	session.map_provider = Callable(self, "_world_map_id")
	session.clock = clock
	session.transport_factory = transport_factory

	remote_players = RemotePlayers.new()
	remote_players.name = "RemotePlayers"
	add_child(remote_players)

	ui = NetUI.new()
	ui.name = "NetUI"
	add_child(ui)

	# G3 battle: controller owns the state machine + overlay UI (layer 40).
	battle = BattleController.new()
	battle.name = "Battle"
	add_child(battle)
	battle.setup(Callable(self, "_send_battle_action"), Callable(self, "_send_battle_request"))
	battle.battle_begun.connect(_on_battle_begun)
	battle.battle_finished.connect(_on_battle_finished)
	battle.battle_closed.connect(_on_battle_closed)
	battle.battle_aborted.connect(_on_battle_aborted)

	session.state_changed.connect(_on_state_changed)
	session.auth_ok.connect(_on_auth_ok)
	session.snapshot_received.connect(_on_snapshot)
	session.remote_moved.connect(_on_remote_moved)
	session.chat_received.connect(_on_chat)
	session.map_changed.connect(_on_map_changed)
	session.error_received.connect(_on_error)
	session.connection_lost.connect(_on_connection_lost)
	session.latency_updated.connect(_on_latency)
	session.battle_started.connect(_on_battle_start)
	session.battle_event_received.connect(_on_battle_event)
	session.battle_ended.connect(_on_battle_end)

	ui.login_requested.connect(_on_ui_login_requested)
	ui.disconnect_requested.connect(disconnect_from_ui)
	ui.retry_requested.connect(retry_now)
	ui.chat_submitted.connect(send_chat_text)

	if read_cli_args:
		_parse_cli_args()
	ui.set_inputs(session.url, _cli_user, _cli_pass)
	ui.set_connection_state(0)
	ui.set_status(0, session.state_text())
	ui.set_counts(-1, -1)
	ui.set_character("", "")
	if _cli_user != "" and _cli_pass != "":
		_auto_connect_pending = true
		call_deferred("_run_auto_connect")


func get_session() -> RefCounted:
	return session

func get_ui() -> CanvasLayer:
	return ui

func get_remote_players_node() -> Node3D:
	return remote_players

## True while a text field owns the keyboard; the world uses this to suppress
## movement / interact input without fighting its own input_locked state.
func is_ui_typing() -> bool:
	return ui != null and is_instance_valid(ui) and ui.is_typing()


## G3: battle controller node (tests / world hooks).
func get_battle() -> Node:
	return battle


## G3: true while a battle is in progress (world locks player movement on this).
func is_battle_active() -> bool:
	return battle != null and is_instance_valid(battle) and battle.is_active()


## G3: request a wild battle. Only when logged in (session READY) and not in battle.
func request_battle() -> bool:
	if session == null or not session.is_connected_ready():
		if ui != null and is_instance_valid(ui) and not is_ui_typing():
			ui.append_system("尚未连接服务器，无法发起战斗")
		return false
	if is_battle_active():
		return false
	if battle == null or not is_instance_valid(battle):
		return false
	var sent: bool = battle.request_battle(_world_map_id())
	if sent and ui != null and is_instance_valid(ui):
		ui.append_system("已发送战斗请求…")
	return sent


func _send_battle_action(payload: Dictionary) -> bool:
	return session.send_battle_action(payload) if session != null else false


func _send_battle_request(payload: Dictionary) -> bool:
	if session == null:
		return false
	return session.send_battle_request(str(payload.get("mapId", "")), str(payload.get("encounterId", "")))


func connect_from_ui() -> bool:
	session.url = ui.get_url()
	return session.start(ui.get_username(), ui.get_password())


func disconnect_from_ui() -> void:
	if session.state == NetSession.STATE_DISCONNECTED:
		return
	session.stop()
	_clear_remote()
	ui.append_system("已断开连接")
	ui.set_counts(-1, -1)
	ui.set_character("", "")
	ui.set_connection_state(NetSession.STATE_DISCONNECTED)
	ui.set_status(NetSession.STATE_DISCONNECTED, session.state_text())
	ui.hide_banner()
	ui.release_chat_focus()


func retry_now() -> void:
	if session.state == NetSession.STATE_RECONNECTING:
		session.retry_now()
	elif session.state == NetSession.STATE_DISCONNECTED:
		connect_from_ui()


func send_chat_text(text: String) -> bool:
	var sent: bool = session.send_chat(text)
	if sent:
		# No local echo: the server broadcasts chat.message back to everyone,
		# including the sender. See docs/usum/qa/g2-client.md.
		pass
	return sent


## Called by the world after a LOCAL map change (portal / debug teleport) so
## the server can move the player and tell peers. Not sent while offline.
func on_local_map_changed(map_id: String, entrance_id: String = "entrance") -> void:
	if map_id == "":
		return
	session.map_id = map_id
	if session.is_connected_ready():
		session.send_map_change(map_id, entrance_id)


func _run_auto_connect() -> void:
	if not _auto_connect_pending:
		return
	_auto_connect_pending = false
	if session.state == NetSession.STATE_DISCONNECTED:
		connect_from_ui()


# --- Frame driving ------------------------------------------------------------------

func _physics_process(_delta: float) -> void:
	if session == null:
		return
	var now := _now()
	session.poll(now)
	if player != null and is_instance_valid(player):
		var pos: Vector3 = world.get_player_feet() if world != null and world.has_method("get_player_feet") else player.position
		session.tick_move(pos, _local_yaw(), now)
	_refresh_ui(now)


func _unhandled_input(event: InputEvent) -> void:
	if session == null:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		if key.keycode == CHAT_FOCUS_KEY and not key.ctrl_pressed and not key.alt_pressed and not key.meta_pressed:
			if not is_ui_typing():
				ui.focus_chat()
				get_viewport().set_input_as_handled()
		elif key.keycode == BATTLE_TRIGGER_KEY and not key.ctrl_pressed and not key.alt_pressed and not key.meta_pressed:
			# Only when logged in, not typing (chat focus), and not already in a battle.
			if not is_ui_typing() and not is_battle_active():
				request_battle()
				get_viewport().set_input_as_handled()


func _refresh_ui(now: float) -> void:
	if ui == null or not is_instance_valid(ui):
		return
	_refresh_accum += get_physics_process_delta_time() if get_physics_process_delta_time() > 0.0 else 0.016
	if _refresh_accum < UI_REFRESH_INTERVAL:
		return
	_refresh_accum = 0.0
	if session.state == NetSession.STATE_RECONNECTING:
		ui.show_reconnect(session.get_reconnect_attempt(), session.get_retry_delay_remaining())
	if session.is_connected_ready():
		var same_map: int = remote_players.get_remote_count() + 1
		var online := _online_count
		ui.set_counts(online if online >= 0 else same_map, same_map)


var _online_count := -1


func _now() -> float:
	if clock.is_valid():
		return float(clock.call())
	return Time.get_ticks_msec() / 1000.0


func _world_map_id() -> String:
	if world != null and is_instance_valid(world) and world.has_method("get_map_id"):
		return str(world.get_map_id())
	return ""


func _local_yaw() -> float:
	if world != null and is_instance_valid(world) and world.has_method("get_player_yaw"):
		return float(world.get_player_yaw())
	if player != null and is_instance_valid(player) and player.has_method("get_facing_direction"):
		var facing: Vector3 = player.get_facing_direction()
		return atan2(-facing.x, -facing.z)
	return 0.0


func _clear_remote() -> void:
	if remote_players != null and is_instance_valid(remote_players):
		remote_players.clear()


func _parse_cli_args() -> void:
	var args: Array = []
	args.append_array(OS.get_cmdline_user_args())
	args.append_array(OS.get_cmdline_args())
	for raw in args:
		var arg := str(raw)
		if arg.begins_with("--server-url="):
			_cli_url = arg.substr("--server-url=".length()).strip_edges()
		elif arg.begins_with("--net-user="):
			_cli_user = arg.substr("--net-user=".length()).strip_edges()
		elif arg.begins_with("--net-pass="):
			_cli_pass = arg.substr("--net-pass=".length())
	if _cli_url != "":
		session.url = _cli_url
		ui.set_inputs(_cli_url)


# --- Session signal handlers ---------------------------------------------------------

func _on_ui_login_requested(url: String, username: String, password: String) -> void:
	session.url = url.strip_edges()
	if session.start(username, password):
		ui.append_system("正在连接 %s …" % session.url)


func _on_state_changed(new_state: int) -> void:
	if battle != null and is_instance_valid(battle):
		match new_state:
			NetSession.STATE_CONNECTED:
				battle.on_reconnected()
			NetSession.STATE_RECONNECTING:
				battle.on_transport_lost()
			NetSession.STATE_DISCONNECTED:
				battle.on_disconnected()
	if ui == null or not is_instance_valid(ui):
		return
	ui.set_status(new_state, session.state_text())
	ui.set_connection_state(new_state)
	match new_state:
		NetSession.STATE_CONNECTING:
			ui.hide_banner()
			ui.append_system("正在连接服务器…")
		NetSession.STATE_CONNECTED:
			_was_connected = true
			ui.hide_banner()
			ui.append_system("已连接服务器")
		NetSession.STATE_RECONNECTING:
			_online_count = -1
			_clear_remote()
			ui.show_reconnect(session.get_reconnect_attempt(), session.get_retry_delay_remaining())
		NetSession.STATE_DISCONNECTED:
			_online_count = -1
			_clear_remote()
			ui.set_counts(-1, -1)
			ui.set_character("", "")
			ui.hide_banner()
			_was_connected = false
	_last_state = new_state


func _on_auth_ok(character: Dictionary) -> void:
	if ui == null or not is_instance_valid(ui):
		return
	ui.set_character(str(character.get("name", "")), str(character.get("mapId", "")))


func _on_snapshot(snapshot: Dictionary) -> void:
	_online_count = int(snapshot.get("online", -1))
	var map_id := str(snapshot.get("mapId", ""))
	var self_info: Dictionary = snapshot.get("self", {}) as Dictionary
	var self_id := int(self_info.get("characterId", -1))
	var pos: Vector3 = self_info.get("pos", Vector3.ZERO)
	var yaw := float(self_info.get("yaw", 0.0))
	if remote_players != null and is_instance_valid(remote_players):
		remote_players.apply_snapshot(snapshot.get("players", []) as Array, self_id)
	if world != null and is_instance_valid(world) and world.has_method("apply_net_self_snapshot"):
		world.apply_net_self_snapshot(map_id, pos, yaw)
	session.map_id = map_id
	session.reset_move_tracking()
	if ui != null and is_instance_valid(ui):
		ui.set_character(str(self_info.get("name", "")), map_id)
		var same_map: int = remote_players.get_remote_count() + 1
		ui.set_counts(_online_count if _online_count >= 0 else same_map, same_map)


func _on_remote_moved(move: Dictionary) -> void:
	if remote_players != null and is_instance_valid(remote_players):
		remote_players.apply_move(move)


func _on_chat(chat: Dictionary) -> void:
	if ui == null or not is_instance_valid(ui):
		return
	var from_info: Dictionary = chat.get("from", {}) as Dictionary
	var from_name := str(from_info.get("name", ""))
	if from_name == "":
		from_name = "玩家%d" % int(from_info.get("characterId", 0))
	var text := str(chat.get("text", ""))
	if text != "":
		ui.append_chat(from_name, text, str(chat.get("channel", "map")))


func _on_map_changed(map_id: String, entrance_id: String, spawn: Vector3, yaw: float) -> void:
	if remote_players != null and is_instance_valid(remote_players):
		remote_players.clear()
	if world != null and is_instance_valid(world) and world.has_method("apply_net_map_changed"):
		world.apply_net_map_changed(map_id, entrance_id, spawn, yaw)
	session.map_id = map_id
	session.reset_move_tracking()
	if ui != null and is_instance_valid(ui):
		var char_name := str(session.get_character().get("name", ""))
		ui.set_character(char_name, map_id)
		ui.append_system("已进入地图：%s" % map_id)
		var same_map: int = remote_players.get_remote_count() + 1
		ui.set_counts(_online_count if _online_count >= 0 else same_map, same_map)


func _on_error(code: String, message: String, _ref_id: String) -> void:
	var text := message if message != "" else code
	if battle != null and is_instance_valid(battle):
		battle.on_battle_error(code, text)
	if ui == null or not is_instance_valid(ui):
		return
	# A missed throw is normal turn feedback shown by the battle UI, not a network error.
	if code == "BATTLE_CAPTURE_MISSED":
		return
	ui.show_error("网络错误 %s：%s" % [code, text])


# --- G3 battle handlers ----------------------------------------------------------------

func _on_battle_start(payload: Dictionary) -> void:
	if battle == null or not is_instance_valid(battle):
		return
	# The battle overlay owns the keyboard while it is open.
	if ui != null and is_instance_valid(ui):
		ui.release_chat_focus()
	if not battle.handle_start(payload):
		if ui != null and is_instance_valid(ui):
			ui.show_error("战斗数据无效：%s" % battle.last_error)
		battle.last_error = ""


func _on_battle_event(payload: Dictionary) -> void:
	if battle != null and is_instance_valid(battle):
		battle.handle_event(payload)


func _on_battle_end(payload: Dictionary) -> void:
	if battle != null and is_instance_valid(battle):
		battle.handle_end(payload)


func _on_battle_begun(battle_id: String) -> void:
	if ui != null and is_instance_valid(ui):
		ui.append_system("进入战斗：%s" % battle_id)


func _on_battle_finished(battle_id: String, result: String) -> void:
	if ui != null and is_instance_valid(ui):
		ui.append_system("战斗结束（%s）：%s" % [battle_id, BattleStateScript.result_label(result)])


func _on_battle_closed(battle_id: String, _result: String) -> void:
	if ui != null and is_instance_valid(ui):
		ui.append_system("已离开战斗：%s" % battle_id)


func _on_battle_aborted(reason: String) -> void:
	if ui != null and is_instance_valid(ui):
		ui.append_system("战斗已中止：%s" % reason)


func _on_connection_lost(reason: String) -> void:
	if ui == null or not is_instance_valid(ui):
		return
	if session.state == NetSession.STATE_RECONNECTING:
		ui.append_system("与服务器断开（%s），正在重连…" % reason)


func _on_latency(latency_ms: int) -> void:
	if ui == null or not is_instance_valid(ui) or latency_ms < 0:
		return
	ui.set_status(NetSession.STATE_CONNECTED, "已连接 · %d ms" % latency_ms)


func _exit_tree() -> void:
	if session != null:
		session.stop()
