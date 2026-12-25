extends Node
## G2 multiplayer session: wires ONE UsumNetClient + UsumNetPeerView to the
## parent UsumWorld (gdscript/usum/usum_world.gd) and adds a minimal HUD
## (connection status top-right + chat bottom-left + chat input).
##
## Usage:
##   - added as a child of the world scene (scenes/usum/usum_test.tscn has a
##     "NetSession" node using this script);
##   - auto-start: pass user args `-- --pw-net=ws://HOST:7777 --pw-user=name
##     --pw-pass=pw --pw-map=area_3070` or set env POKEWORLD_NET_URL /
##     _USER / _PASS / _MAP (used by the headless integration tests);
##   - tests call start_session(url, user, pass, map) directly.
##
## When no URL is forced and auto_connect is false the session stays idle
## (single-player) and the status label reads "联机：未启用"; nothing connects.
##
## Session flow (server protocol v1): connect -> auth.login (queued through
## client.login) -> world.enter (queued through client.enter_world) ->
## world.snapshot (teleport local player to self.pos once per connect) ->
## player.move sent at MOVE_SEND_INTERVAL when the local player moved/turned.
## On reconnect the client re-sends auth.login + world.enter by itself; the
## next snapshot again teleports the player (server-restored position).
##
## G3 battle: forwards client battle_started/battle_event/battle_ended to a
## UsumBattleUi (created as a child "BattleUi" in _setup), locks
## _world.player.input_locked while a battle is active and stops sending
## player.move during battle. battle.end unlocks only when no transition is
## running and the chat input is not focused (never overrides the transition
## lock); the world map is left untouched (no scene switch / world reset).

const NetClientScript := preload("res://gdscript/net/usum_net_client.gd")
const PeerViewScript := preload("res://gdscript/net/usum_net_peer_view.gd")
const PlaceholderMaps := preload("res://gdscript/usum/usum_placeholder_maps.gd")
const BattleUiScript := preload("res://gdscript/battle/usum_battle_ui.gd")

const MOVE_SEND_INTERVAL := 0.1
const MOVE_POS_EPSILON := 0.01
const MOVE_YAW_EPSILON := 0.02
const CHAT_LINES_MAX := 8
const STATUS_REFRESH := 0.25
const STATE_IN_WORLD := "in_world"
## After a reconnect snapshot: seconds to wait for a resume battle.start before
## closing the stale battle locally (result "abandoned").
const BATTLE_RESUME_GRACE := 2.0

signal battle_started(payload: Dictionary)
signal battle_event(payload: Dictionary)
signal battle_ended(payload: Dictionary)

@export var auto_connect := false
@export var server_url := "ws://127.0.0.1:7777"
@export var username := ""
@export var password := ""
@export var map_id := ""

var _world: Node3D
var _client: Node
var _peer_view: Node3D
var _local_id := -1
var _started := false
var _forced := false
var _need_snap := true
var _move_accum := 0.0
var _status_accum := 0.0
var _last_sent_pos := Vector3.INF
var _last_sent_yaw := 0.0
var _loading_from_server := false
var _chat_lines: Array[String] = []
var _status_label: Label
var _chat_label: Label
var _chat_input: LineEdit
var _hud: CanvasLayer
## G3 battle state: {} when not in a battle, otherwise
## {battleId, state:{self,opponent}, balls:{itemId:count}, turn, lastSeq, resume}.
var _battle: Dictionary = {}
var _battle_ui = null
var _awaiting_battle_resume := false
var _battle_resume_grace := 0.0


func _ready() -> void:
	# Children become ready before the parent world finished _build_stage()/
	# load_map(), so wire everything after the world is ready.
	_setup.call_deferred()


func _setup() -> void:
	if _client != null:
		return
	_world = get_parent() as Node3D
	if _world == null:
		push_warning("UsumNetSession: parent node must be the world")
		return
	_client = NetClientScript.new()
	_client.name = "NetClient"
	_client.auto_reconnect = true
	add_child(_client)
	_peer_view = PeerViewScript.new()
	_peer_view.name = "NetPeers"
	_peer_view.local_character_id = -1
	add_child(_peer_view)
	_build_hud()
	_wire_client()
	_build_battle_ui()
	if _world.has_signal("map_changed"):
		_world.map_changed.connect(_on_world_map_changed)
	_apply_env_and_args()
	if auto_connect or _forced:
		start_session()


func _apply_env_and_args() -> void:
	var env_keys := {
		"POKEWORLD_NET_URL": "url",
		"POKEWORLD_NET_USER": "user",
		"POKEWORLD_NET_PASS": "pass",
		"POKEWORLD_NET_MAP": "map",
	}
	for key in env_keys:
		if OS.has_environment(key):
			var v := OS.get_environment(key)
			if v != "":
				_forced = true
				match env_keys[key]:
					"url": server_url = v
					"user": username = v
					"pass": password = v
					"map": map_id = v
	for raw in OS.get_cmdline_user_args():
		var arg := str(raw)
		if arg.begins_with("--pw-net="):
			server_url = arg.trim_prefix("--pw-net=")
			_forced = true
		elif arg.begins_with("--pw-user="):
			username = arg.trim_prefix("--pw-user=")
			_forced = true
		elif arg.begins_with("--pw-pass="):
			password = arg.trim_prefix("--pw-pass=")
			_forced = true
		elif arg.begins_with("--pw-map="):
			map_id = arg.trim_prefix("--pw-map=")


## Start a multiplayer session. url/user/pass/map override the exported
## values when non-empty. When username is empty and generate_if_empty is
## true a guest name "player_<n>" is generated. Returns false when the
## client is not ready or no username is available.
func start_session(url := "", user := "", secret := "", map := "", generate_if_empty := false) -> bool:
	if _client == null:
		return false
	if url != "":
		server_url = url
	if user != "":
		username = user
	if secret != "":
		password = secret
	if map != "":
		map_id = map
	if username == "":
		if not generate_if_empty:
			return false
		username = "player_%d" % (randi() % 100000000)
	if password == "":
		password = "pw"
	var target_map := map_id
	if target_map == "" and _world != null and _world.has_method("get_map_id"):
		target_map = str(_world.get_map_id())
	if target_map == "":
		target_map = "area_3070"
	_started = true
	_need_snap = true
	_local_id = -1
	_peer_view.local_character_id = -1
	_peer_view.clear_peers()
	_client.server_url = server_url
	_client.connect_to_server(server_url)
	# login()/enter_world() while the socket is still connecting: the client
	# remembers credentials + desired map and sends auth.login / world.enter
	# automatically on open / after auth.ok (and again after a reconnect).
	_client.login(username, password)
	_client.enter_world(target_map)
	_refresh_status()
	return true


func stop_session() -> void:
	if _client == null:
		return
	if is_in_battle():
		_abandon_battle("")
	_awaiting_battle_resume = false
	_battle_resume_grace = 0.0
	_started = false
	_client.disconnect_from_server()
	if _peer_view != null:
		_peer_view.clear_peers()
	_refresh_status()


func _wire_client() -> void:
	_client.connection_state_changed.connect(_on_state_changed)
	_client.auth_ok.connect(_on_auth_ok)
	_client.world_snapshot.connect(_on_snapshot)
	_client.player_moved.connect(_on_player_moved)
	_client.map_changed.connect(_on_map_changed)
	_client.chat_message.connect(_on_chat)
	_client.server_error.connect(_on_server_error)
	_client.battle_started.connect(_on_battle_started)
	_client.battle_event.connect(_on_battle_event)
	_client.battle_ended.connect(_on_battle_ended)


## G3: create the battle UI as a child CanvasLayer and wire it to this session.
func _build_battle_ui() -> void:
	if _battle_ui != null:
		return
	_battle_ui = BattleUiScript.new()
	_battle_ui.name = "BattleUi"
	add_child(_battle_ui)
	_battle_ui.setup(self)


func _physics_process(delta: float) -> void:
	if _client == null or _world == null:
		return
	_status_accum += delta
	if _status_accum >= STATUS_REFRESH:
		_status_accum = 0.0
		_refresh_status()
	# Reconnect watch: the server must resume battle.start within the grace
	# window, otherwise the stale battle is closed locally ("abandoned").
	if _battle_resume_grace > 0.0 and is_in_battle():
		_battle_resume_grace -= delta
		if _battle_resume_grace <= 0.0:
			_awaiting_battle_resume = false
			_abandon_battle("重连后服务器未恢复战斗，战斗结束。")
	if not _started or _client.get_state() != STATE_IN_WORLD:
		return
	if _world.player == null:
		return
	if is_in_battle():
		return
	if _world.has_method("is_player_locked") and _world.is_player_locked():
		return
	_move_accum += delta
	if _move_accum < MOVE_SEND_INTERVAL:
		return
	_move_accum = 0.0
	var feet: Vector3 = _world.player.get_feet_position()
	var facing: Vector3 = _world.player.get_facing_direction()
	var yaw := atan2(-facing.x, -facing.z)
	if _last_sent_pos == Vector3.INF \
			or _last_sent_pos.distance_to(feet) > MOVE_POS_EPSILON \
			or absf(angle_difference(_last_sent_yaw, yaw)) > MOVE_YAW_EPSILON:
		_last_sent_pos = feet
		_last_sent_yaw = yaw
		_client.send_move(feet, yaw)


# --- Client signal handlers ---------------------------------------------------

func _on_state_changed(state: String) -> void:
	if _started and (state == "reconnecting" or state == "connecting"):
		_need_snap = true
		if is_in_battle():
			_awaiting_battle_resume = true
	if state == "failed":
		_append_chat("[系统] 服务器不可用：%s" % _client.get_last_disconnect_reason())
	if state == "disconnected" or state == "failed":
		_awaiting_battle_resume = false
		_battle_resume_grace = 0.0
		if is_in_battle():
			_abandon_battle("与服务器的连接已断开，战斗结束。")
	_refresh_status()


func _on_auth_ok(character: Dictionary) -> void:
	_local_id = int(character.get("id", -1))
	_peer_view.local_character_id = _local_id
	_append_chat("[系统] 已登录：%s" % str(character.get("name", "")))


func _on_snapshot(snapshot: Dictionary) -> void:
	_peer_view.on_snapshot(snapshot)
	if _awaiting_battle_resume and is_in_battle() \
			and _client != null and _client.get_state() == STATE_IN_WORLD:
		_awaiting_battle_resume = false
		_battle_resume_grace = BATTLE_RESUME_GRACE
	var snap_map := str(snapshot.get("mapId", ""))
	var self_state: Dictionary = {}
	if snapshot.get("self") is Dictionary:
		self_state = snapshot["self"]
	if _need_snap:
		_need_snap = false
		if snap_map != "" and _world.has_method("get_map_id") and str(_world.get_map_id()) != snap_map:
			_load_world_map_from_server(snap_map)
		var pos_v = self_state.get("pos", null)
		if pos_v is Dictionary:
			var p: Dictionary = pos_v
			var feet := Vector3(float(p.get("x", 0.0)), float(p.get("y", 0.0)), float(p.get("z", 0.0)))
			if _world.has_method("debug_teleport_player"):
				_world.debug_teleport_player(feet, true)
			_last_sent_pos = feet
			_last_sent_yaw = float(self_state.get("yaw", 0.0))
		var player_count := 0
		if snapshot.get("players") is Array:
			player_count = (snapshot["players"] as Array).size()
		_append_chat("[系统] 已进入 %s（在线 %d 人）" % [snap_map, player_count])


func _on_player_moved(state: Dictionary) -> void:
	_peer_view.on_player_moved(state)


func _on_map_changed(payload: Dictionary) -> void:
	_peer_view.on_map_changed(payload)
	_need_snap = true
	var target := str(payload.get("mapId", ""))
	if target != "" and _world.has_method("get_map_id") and str(_world.get_map_id()) != target:
		_load_world_map_from_server(target)


func _on_chat(payload: Dictionary) -> void:
	var from_name := ""
	if payload.get("from") is Dictionary:
		from_name = str((payload["from"] as Dictionary).get("name", ""))
	_append_chat("[%s] %s" % [from_name, str(payload.get("text", ""))])


func _on_server_error(code: String, message: String, _ref_id: String) -> void:
	_append_chat("[错误] %s：%s" % [code, message])
	if _battle_ui != null and code.begins_with("BATTLE_"):
		_battle_ui.on_server_error(code)
	_refresh_status()


# --- G3 battle ---------------------------------------------------------------

## battle.start (fresh or resume:true): remember the battle, lock the player's
## movement input, then forward so the UI rebuilds itself.
func _on_battle_started(payload: Dictionary) -> void:
	_awaiting_battle_resume = false
	_battle_resume_grace = 0.0
	var self_d: Dictionary = {}
	if payload.get("self") is Dictionary:
		self_d = (payload["self"] as Dictionary).duplicate(true)
	var opp_d: Dictionary = {}
	if payload.get("opponent") is Dictionary:
		opp_d = (payload["opponent"] as Dictionary).duplicate(true)
	var balls: Dictionary = {}
	if payload.get("balls") is Dictionary:
		var bd: Dictionary = payload["balls"]
		for key in bd:
			balls[str(key)] = int(bd[key])
	_battle = {
		"battleId": str(payload.get("battleId", "")),
		"state": {"self": self_d, "opponent": opp_d},
		"balls": balls,
		"turn": int(payload.get("turn", 1)),
		"lastSeq": int(payload.get("lastSeq", -1)),
		"resume": bool(payload.get("resume", false)),
	}
	_apply_battle_input_lock()
	_refresh_status()
	battle_started.emit(payload)


## battle.event: mirror the server-authoritative hp / status / ball count into
## _battle, then forward to the UI. Nothing is computed client-side.
func _on_battle_event(payload: Dictionary) -> void:
	if _battle.is_empty():
		return
	var my_bid := str(_battle.get("battleId", ""))
	var bid := str(payload.get("battleId", ""))
	if bid != "" and my_bid != "" and bid != my_bid:
		return
	var ev_v = payload.get("event", null)
	if ev_v is Dictionary:
		var ev: Dictionary = ev_v
		var state: Dictionary = _battle["state"]
		match str(ev.get("type", "")):
			"damage", "heal":
				var tgt := str(ev.get("target", ""))
				if tgt == "self" or tgt == "opponent":
					var sd: Dictionary = state[tgt]
					if ev.has("hp"):
						sd["hp"] = int(ev.get("hp"))
					if ev.has("maxHp"):
						sd["maxHp"] = int(ev.get("maxHp"))
			"switch":
				var side := str(ev.get("side", ""))
				if side == "self" or side == "opponent":
					var sd2: Dictionary = state[side]
					if ev.has("speciesId"):
						sd2["speciesId"] = str(ev.get("speciesId"))
					if ev.has("hp"):
						sd2["hp"] = int(ev.get("hp"))
					if ev.has("maxHp"):
						sd2["maxHp"] = int(ev.get("maxHp"))
					sd2["status"] = null
			"status":
				var side2 := str(ev.get("target", ""))
				if side2 == "self" or side2 == "opponent":
					(state[side2] as Dictionary)["status"] = str(ev.get("status", ""))
			"curestatus":
				var side3 := str(ev.get("target", ""))
				if side3 == "self" or side3 == "opponent":
					(state[side3] as Dictionary)["status"] = null
			"ball":
				var item_id := str(ev.get("itemId", ""))
				var b: Dictionary = _battle["balls"]
				if item_id != "" and b.has(item_id):
					b[item_id] = maxi(0, int(b[item_id]) - 1)
			"turn":
				if ev.has("turn"):
					_battle["turn"] = int(ev.get("turn", 1))
			_:
				pass
	var seq := int(payload.get("seq", int(_battle.get("lastSeq", -1))))
	_battle["lastSeq"] = maxi(int(_battle.get("lastSeq", -1)), seq)
	battle_event.emit(payload)


## battle.end: clear the battle, forward (the UI shows the result and closes),
## then unlock movement unless a transition or the chat input still owns input.
func _on_battle_ended(payload: Dictionary) -> void:
	_awaiting_battle_resume = false
	_battle_resume_grace = 0.0
	var had_battle := not _battle.is_empty()
	_battle = {}
	if had_battle:
		_apply_battle_input_lock()
		_refresh_status()
	battle_ended.emit(payload)


## Closes a battle that the server will no longer finish (disconnect / session
## stop / missed resume) with result "abandoned".
func _abandon_battle(reason: String) -> void:
	if _battle.is_empty():
		return
	var state_v = _battle.get("state", {})
	var state_copy: Dictionary = (state_v as Dictionary).duplicate(true) if state_v is Dictionary else {}
	var payload := {
		"battleId": str(_battle.get("battleId", "")),
		"result": "abandoned",
		"state": state_copy,
	}
	if reason != "":
		_append_chat("[系统] %s" % reason)
	_on_battle_ended(payload)


## Battle owns the player's movement input while active. Unlocking happens only
## when no chat input is focused and no world transition is running.
func _apply_battle_input_lock() -> void:
	if _world == null or _world.player == null:
		return
	if is_in_battle():
		_world.player.input_locked = true
		return
	if _chat_input != null and _chat_input.has_focus():
		return
	if _world.has_method("is_transitioning") and _world.is_transitioning():
		return
	_world.player.input_locked = false


## Server-driven map load: the resulting world map_changed signal must not be
## echoed back as a world.map_change request.
func _load_world_map_from_server(map_id: String) -> void:
	_loading_from_server = true
	_world.load_map(map_id, null, "net")
	_loading_from_server = false


func _on_world_map_changed(new_map_id: String, _display_name: String) -> void:
	if _client == null or not _started or _loading_from_server:
		return
	if _client.get_state() == STATE_IN_WORLD and new_map_id != "" \
			and new_map_id != _client.get_current_map_id():
		_client.send_map_change(new_map_id, "")
		_need_snap = true


# --- HUD ---------------------------------------------------------------------

func _build_hud() -> void:
	_hud = CanvasLayer.new()
	_hud.name = "NetHud"
	_hud.layer = 20
	add_child(_hud)
	var root := Control.new()
	root.name = "NetHudRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var theme := Theme.new()
	theme.default_font = PlaceholderMaps.make_ui_font()
	theme.default_font_size = 16
	root.theme = theme
	_hud.add_child(root)

	_status_label = Label.new()
	_status_label.name = "NetStatus"
	_status_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_status_label.offset_left = -560.0
	_status_label.offset_right = -24.0
	_status_label.offset_top = 16.0
	_status_label.offset_bottom = 44.0
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status_label.add_theme_font_size_override("font_size", 15)
	_status_label.text = "联机：未启用"
	root.add_child(_status_label)

	_chat_label = Label.new()
	_chat_label.name = "NetChatLog"
	_chat_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_chat_label.offset_left = 24.0
	_chat_label.offset_top = -280.0
	_chat_label.offset_right = 680.0
	_chat_label.offset_bottom = -96.0
	_chat_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_chat_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_chat_label.add_theme_font_size_override("font_size", 15)
	_chat_label.text = ""
	root.add_child(_chat_label)

	_chat_input = LineEdit.new()
	_chat_input.name = "NetChatInput"
	_chat_input.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_chat_input.offset_left = -260.0
	_chat_input.offset_right = 260.0
	_chat_input.offset_top = -64.0
	_chat_input.offset_bottom = -30.0
	_chat_input.placeholder_text = "输入聊天内容后按 Enter 发送，Esc 取消"
	_chat_input.max_length = 200
	_chat_input.visible = false
	_chat_input.text_submitted.connect(_on_chat_submitted)
	_chat_input.focus_entered.connect(_on_chat_focus_changed.bind(true))
	_chat_input.focus_exited.connect(_on_chat_focus_changed.bind(false))
	root.add_child(_chat_input)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key: int = (event as InputEventKey).keycode
	if key == KEY_ENTER or key == KEY_KP_ENTER:
		if _client != null and _client.get_state() == STATE_IN_WORLD \
				and not is_in_battle() \
				and _chat_input != null and not _chat_input.has_focus():
			_chat_input.show()
			_chat_input.grab_focus()
			get_viewport().set_input_as_handled()
	elif key == KEY_ESCAPE and _chat_input != null and _chat_input.has_focus():
		_chat_input.release_focus()
		get_viewport().set_input_as_handled()


func _on_chat_focus_changed(focused: bool) -> void:
	if _world == null or _world.player == null:
		return
	if focused:
		_world.player.input_locked = true
		return
	_apply_battle_input_lock()


func _on_chat_submitted(text: String) -> void:
	var trimmed := text.strip_edges()
	if trimmed != "" and _client != null and _client.get_state() == STATE_IN_WORLD:
		_client.send_chat(trimmed)
	if _chat_input != null:
		_chat_input.clear()
		_chat_input.release_focus()


func _append_chat(line: String) -> void:
	if line == "":
		return
	_chat_lines.append(line)
	while _chat_lines.size() > CHAT_LINES_MAX:
		_chat_lines.pop_front()
	if _chat_label != null:
		_chat_label.text = "\n".join(_chat_lines)


func _refresh_status() -> void:
	if _status_label == null or _client == null:
		return
	var st: String = _client.get_state()
	var text := "联机：" + st
	if not _started:
		text = "联机：未启用"
	else:
		match st:
			"disconnected":
				text = "联机：已断开"
			"connecting":
				text = "联机：连接中… %s" % server_url
			"connected":
				text = "联机：已连接 %s" % server_url
			"authenticating":
				text = "联机：认证中…"
			"reconnecting":
				text = "联机：重连中…（第 %d 次）" % _client.get_reconnect_attempts()
			"in_world":
				var peers: int = _peer_view.get_peer_count() if _peer_view != null else 0
				text = "联机：%s · 房间 %s · 在线 %d 人（Enter 聊天）" % [
					server_url, _client.get_current_map_id(), peers + 1]
				if is_in_battle():
					text += " · 战斗中"
			"failed":
				text = "联机：服务器不可用（%s）" % _client.get_last_disconnect_reason()
	_status_label.text = text
	if _chat_input != null and _chat_input.visible != (_client.get_state() == STATE_IN_WORLD or _chat_input.has_focus()):
		_chat_input.visible = _client.get_state() == STATE_IN_WORLD or _chat_input.has_focus()


# --- Accessors (tests / callers) ----------------------------------------------

func get_client() -> Node:
	return _client


func get_peer_view() -> Node3D:
	return _peer_view


func get_peer_count() -> int:
	return _peer_view.get_peer_count() if _peer_view != null else 0


func get_chat_lines() -> Array[String]:
	return _chat_lines.duplicate()


func get_status_text() -> String:
	return _status_label.text if _status_label != null else ""


func is_started() -> bool:
	return _started


## G3: the battle UI node (CanvasLayer) created in _setup; null before setup.
func get_battle_ui():
	return _battle_ui


## G3: active battle snapshot ({} when not in a battle).
func get_active_battle() -> Dictionary:
	return _battle.duplicate(true)


## G3: true while a battle is active.
func is_in_battle() -> bool:
	return not _battle.is_empty()


## G3: passthrough to the client; "" when not in battle / not sent.
func send_battle_action(action: String, opts: Dictionary = {}) -> String:
	if _client == null or not is_in_battle():
		return ""
	return str(_client.send_battle_action(action, opts))
