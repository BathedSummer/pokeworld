extends Node3D
## USUM 2.5D world entry (G1-3: world entry; G1-4: dual-map preload + short transition).
##
## Builds the whole G1 world in code: sky/ambient, sun, the map holder with a
## built-in procedural placeholder map (or a glTF cache map from
## user://usum/maps/<mapId>/), the fixed 2.5D camera, the capsule player, camera
## occlusion fading, NPC/trigger placeholders and the HUD overlay.
##
## Preload + transition state machine (per physics frame / step_all):
##   IDLE --request_preload()--> LOADING --(loader steps)--> READY
##   READY --enter entrance--> transition (0.72 s) --> swap map --> IDLE
##     load failure or no source -> FAILED (warning recorded, no crash)
##
## Two control modes:
##   MODE_PHYSICS    : _physics_process drives step_all(delta) (normal game).
##   MODE_TEST_STEP  : the world does nothing automatically; tests call
##                     step_all / step_preload / step_entrance_logic /
##                     step_transition directly. Player physics can be driven
##                     manually too (player.set_physics_process(false) + call
##                     player._physics_process(delta)).

const PlaceholderMaps := preload("res://gdscript/usum/usum_placeholder_maps.gd")
const MapLoader := preload("res://gdscript/usum/usum_map_loader.gd")
const CameraScript := preload("res://gdscript/usum/usum_camera.gd")
const PlayerScript := preload("res://gdscript/usum/usum_player.gd")
const TransitionScript := preload("res://gdscript/usum/usum_transition.gd")
const OcclusionScript := preload("res://gdscript/usum/usum_occlusion.gd")
const NetControllerScript := preload("res://gdscript/net/net_controller.gd")

const PRELOAD_IDLE := 0
const PRELOAD_LOADING := 1
const PRELOAD_READY := 2
const PRELOAD_FAILED := 3

const MODE_PHYSICS := "physics"
const MODE_TEST_STEP := "test_step"

const PRELOAD_STEPS_PER_FRAME := 1
const ENTRANCE_GUARD_FRAMES := 2
const FALL_RESET_Y := -5.0
const NPC_INTERACT_RANGE := 2.2
const AUTO_INTERACT_INTERVAL := 0.25
const DIALOGUE_SHOW_TIME := 4.0
const STATUS_REFRESH_INTERVAL := 0.25
const FALLBACK_HEIGHT := 0.2

@export var start_map_id := ""
@export var control_mode := MODE_PHYSICS
@export var auto_trigger_enabled := true
@export var auto_interact_enabled := true

signal map_changed(map_id: String, display_name: String)
signal map_load_warning(map_id: String, message: String)
signal preload_state_changed(state: int)
signal transition_started(from_map: String, to_map: String)
signal transition_finished(map_id: String)
signal dialogue_shown(text: String)

var descriptor: Dictionary = {}
var map_root: Node3D
var map_holder: Node3D
var camera: CameraScript
var player: PlayerScript
var occlusion: OcclusionScript
var transition: TransitionScript
var hud_layer: CanvasLayer

var preload_state := PRELOAD_IDLE
var preload_map_id := ""
var preload_state_history: Array[int] = []

var warnings: Array[String] = []
var last_load_warning := ""
var spawn_reason := "entry"
var transition_swap_count := 0
var transition_completed_count := 0
var interact_count := 0
var trigger_count := 0
var heal_count := 0

var _current_spawn := Vector3.ZERO
var _staged_root: Node3D
var _staged_descriptor: Dictionary = {}
var _preload_loader: MapLoader
var _preload_map_id_for_state := ""

var _transitioning := false
var _pending_target_spawn := Vector3.ZERO
var _pending_has_target_spawn := false
var _transition_to_map := ""

var _guard_until_frame := 0
var _dialogue_label: Label
var _map_label: Label
var _status_label: Label
var _hint_label: Label
var _dialogue_timer := 0.0
var _dialogue_visible := false
var _dialogue_text := ""
var _auto_interact_accum := 0.0
var _status_accum := 0.0

## G2-3 online layer. `net` is null until `_ready` finishes setup, so every hook
## below tolerates a null controller (tests that call step_* directly, or a
## world built without the online layer).
var net: Node
## True while the online layer itself asks load_map/teleport - the resulting
## map_changed signal must not be reported back to the server as a player
## request (that would loop world.map_change -> world.map_changed forever).
var _net_applying_map := false
## Entrance id of the local portal transition, sent with world.map_change.
var _pending_net_entrance_id := "entrance"
## Last entranceId received in world.map_changed (diagnostics / tests).
var net_map_entrance_id := ""


# --- Lifecycle -----------------------------------------------------------------

func _ready() -> void:
	preload_state_history = [PRELOAD_IDLE]
	_build_stage()
	_build_ui()
	var wanted := start_map_id
	if wanted == "":
		wanted = MapLoader.discover_primary_map()
		if wanted == "":
			wanted = PlaceholderMaps.DEFAULT_MAP
	load_map(wanted)
	_setup_net()


## Create the online controller once the local player/camera/map exist. The
## controller is offline-safe: with no server it only shows the login panel and
## the G1 game keeps working unchanged.
func _setup_net() -> void:
	if net != null:
		return
	net = NetControllerScript.new()
	net.name = "Net"
	add_child(net)
	net.setup(self, player)
	if not map_changed.is_connected(_on_map_changed_for_net):
		map_changed.connect(_on_map_changed_for_net)


func _on_map_changed_for_net(_map_id: String, _display_name: String) -> void:
	if _net_applying_map or net == null:
		return
	if not _pending_net_entrance_id.is_empty():
		net.on_local_map_changed(get_map_id(), _pending_net_entrance_id)
	_pending_net_entrance_id = "entrance"


func _build_stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("8fb8d8")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("b9c6d4")
	env.ambient_light_energy = 0.7
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-55.0, 45.0, 0.0)
	sun.light_energy = 1.0
	sun.shadow_enabled = true
	add_child(sun)

	map_holder = Node3D.new()
	map_holder.name = "MapHolder"
	add_child(map_holder)

	camera = CameraScript.new()
	camera.name = "WorldCamera"
	add_child(camera)

	player = PlayerScript.new()
	player.name = "Player"
	add_child(player)
	player.blocking_filter = Callable(self, "_is_position_blocked")
	camera.setup(player)

	occlusion = OcclusionScript.new()
	occlusion.name = "Occlusion"
	add_child(occlusion)
	occlusion.camera = camera
	occlusion.exclude_rids = [player.get_rid()]

	transition = TransitionScript.new()
	transition.name = "Transition"
	add_child(transition)
	transition.camera = camera


func _build_ui() -> void:
	hud_layer = CanvasLayer.new()
	hud_layer.name = "Hud"
	hud_layer.layer = 10
	add_child(hud_layer)
	var root := Control.new()
	root.name = "HudRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var theme := Theme.new()
	theme.default_font = PlaceholderMaps.make_ui_font()
	theme.default_font_size = 18
	root.theme = theme
	hud_layer.add_child(root)

	_map_label = Label.new()
	_map_label.name = "MapLabel"
	_map_label.position = Vector2(24.0, 16.0)
	_map_label.add_theme_font_size_override("font_size", 22)
	root.add_child(_map_label)

	_hint_label = Label.new()
	_hint_label.name = "HintLabel"
	_hint_label.position = Vector2(24.0, 48.0)
	_hint_label.text = "WASD/方向键 移动 · Shift 冲刺 · 滚轮缩放 · E 交互 · 1号道路草丛遇敌（需联网）· T 聊天"
	_hint_label.add_theme_font_size_override("font_size", 15)
	root.add_child(_hint_label)

	_status_label = Label.new()
	_status_label.name = "StatusLabel"
	_status_label.position = Vector2(24.0, 72.0)
	_status_label.add_theme_font_size_override("font_size", 14)
	root.add_child(_status_label)

	_dialogue_label = Label.new()
	_dialogue_label.name = "DialogueLabel"
	_dialogue_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_dialogue_label.offset_left = 24.0
	_dialogue_label.offset_right = -24.0
	_dialogue_label.offset_top = -110.0
	_dialogue_label.offset_bottom = -24.0
	_dialogue_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dialogue_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_dialogue_label.add_theme_font_size_override("font_size", 20)
	_dialogue_label.visible = false
	root.add_child(_dialogue_label)
	_refresh_status()


func _process(delta: float) -> void:
	if _dialogue_timer > 0.0:
		_dialogue_timer -= delta
		if _dialogue_timer <= 0.0:
			_hide_dialogue_internal()
	_status_accum += delta
	if _status_accum >= STATUS_REFRESH_INTERVAL:
		_status_accum = 0.0
		_refresh_status()
	if control_mode == MODE_TEST_STEP:
		return
	if auto_interact_enabled and not _transitioning and not transition.active and not player.input_locked:
		_auto_interact_accum += delta
		if _auto_interact_accum >= AUTO_INTERACT_INTERVAL:
			_auto_interact_accum = 0.0
			if _nearest_npc() != null:
				try_interact()


func _physics_process(delta: float) -> void:
	if control_mode == MODE_TEST_STEP:
		return
	_sync_net_input_lock()
	step_all(delta)


## The only input lock owner in physics mode: transition, chat typing or an
## active G3 battle. The net layer never writes player.input_locked directly,
## so the G1 transition state machine and the UI can never unlock each other
## by accident.
func _sync_net_input_lock() -> void:
	if player == null:
		return
	var locked := _transitioning or (transition != null and transition.active)
	if net != null and net.is_ui_typing():
		locked = true
	if net != null and net.has_method("is_battle_active") and net.is_battle_active():
		locked = true
	player.input_locked = locked


# --- Stepping (physics and test modes share these) ------------------------------

func step_all(delta: float) -> void:
	_check_out_of_bounds()
	step_entrance_logic(delta)
	step_preload()
	step_transition(delta)


func step_entrance_logic(_delta: float) -> void:
	if _transitioning or transition.active:
		return
	if Engine.get_physics_frames() < _guard_until_frame:
		return
	_evaluate_entrances()


func step_preload() -> void:
	var steps := 0
	while preload_state == PRELOAD_LOADING and _preload_loader != null and steps < PRELOAD_STEPS_PER_FRAME:
		steps += 1
		if _preload_loader.advance():
			_finish_preload()


func step_transition(delta: float) -> void:
	if transition.active:
		transition.advance(delta)
	if _transitioning and not transition.active:
		_end_transition()


# --- Map loading / applying -----------------------------------------------------

func load_map(requested_map_id: String, spawn_override: Variant = null, reason: String = "entry") -> bool:
	var loader := MapLoader.new()
	loader.begin(requested_map_id)
	loader.complete_sync()
	if loader.is_failed() or not loader.has_node():
		last_load_warning = loader.warning
		_record_warning("load_map failed for '%s' (%s)" % [requested_map_id, loader.warning])
		map_load_warning.emit(requested_map_id, loader.warning)
		if requested_map_id == PlaceholderMaps.DEFAULT_MAP:
			return false
		return load_map(PlaceholderMaps.DEFAULT_MAP, spawn_override, "fallback")
	last_load_warning = loader.warning
	if loader.warning != "":
		_record_warning(loader.warning)
		map_load_warning.emit(requested_map_id, loader.warning)
	var use_override := spawn_override is Vector3
	var arrival: Vector3 = Vector3.ZERO
	if use_override:
		arrival = spawn_override as Vector3
	_apply_map(loader.descriptor, loader.node, arrival, reason if not use_override else "entrance", use_override)
	return true


func _apply_map(desc: Dictionary, node: Node3D, spawn: Vector3, reason: String, use_spawn: bool) -> void:
	occlusion.reset()
	if map_root != null and is_instance_valid(map_root):
		if map_root.get_parent() != null:
			map_root.get_parent().remove_child(map_root)
		map_root.queue_free()
	map_root = null
	descriptor = desc
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	map_holder.add_child(node)
	map_root = node
	_connect_map_triggers()

	var arrival: Vector3 = desc.get("spawn", Vector3.ZERO) as Vector3
	if use_spawn:
		arrival = spawn
	if _is_position_blocked(arrival + Vector3(0.0, 0.05, 0.0)):
		_record_warning("spawn %s is inside a blocked zone on '%s'; raised to clear it" % [str(arrival), str(desc.get("map_id", ""))])
		arrival = Vector3(arrival.x, arrival.y + FALLBACK_HEIGHT, arrival.z)
	_current_spawn = arrival
	spawn_reason = reason
	player.set_feet_position(arrival)
	player.velocity = Vector3.ZERO
	player.last_move_direction = Vector3.ZERO
	camera.snap_to_target()

	var display := str(desc.get("display_name", ""))
	var mid := str(desc.get("map_id", ""))
	_map_label.text = "%s  [%s]" % [display, mid]
	_guard_until_frame = Engine.get_physics_frames() + ENTRANCE_GUARD_FRAMES
	_refresh_status()
	map_changed.emit(mid, display)


func _connect_map_triggers() -> void:
	for area in get_tree().get_nodes_in_group("usum_trigger"):
		if area is Area3D and map_holder.is_ancestor_of(area):
			var a := area as Area3D
			var cb := Callable(self, "_on_trigger_body_entered").bind(a)
			if not a.body_entered.is_connected(cb):
				a.body_entered.connect(cb)


func _on_trigger_body_entered(body: Node3D, area: Area3D) -> void:
	if control_mode == MODE_TEST_STEP and not auto_trigger_enabled:
		return
	if body != player:
		return
	if _transitioning or player.input_locked:
		return
	_handle_trigger_area(area)


func _handle_trigger_area(area: Area3D) -> bool:
	if area == null or not is_instance_valid(area):
		return false
	if bool(area.get_meta("battle", false)):
		if net == null or not net.has_method("request_battle") or not net.has_method("is_battle_active"):
			_show_dialogue("离线模式：连接服务器后才能进行野外战斗。")
			return false
		if bool(net.is_battle_active()):
			return false
		if not bool(net.request_battle()):
			_show_dialogue("无法开始野外战斗：请先在右上角连接服务器并登录。")
			return false
		trigger_count += 1
		return true
	if area.has_meta("trigger_fired"):
		return false
	area.set_meta("trigger_fired", true)
	trigger_count += 1
	var text := str(area.get_meta("dialogue", ""))
	if text == "":
		text = "（占位触发）"
	_show_dialogue(text)
	return true


# --- Blocking (water / bounds / blocked rects) -----------------------------------

func _is_position_blocked(feet: Vector3) -> bool:
	var p := Vector2(feet.x, feet.z)
	if bool(descriptor.get("bounds_enabled", true)):
		var bounds: Rect2 = descriptor.get("bounds", PlaceholderMaps.BOUNDS_RECT) as Rect2
		if not bounds.has_point(p):
			return true
	for w in (descriptor.get("water", []) as Array):
		if (w as Rect2).has_point(p):
			return true
	for b in (descriptor.get("blocked", []) as Array):
		if (b as Rect2).has_point(p):
			return true
	return false


func is_blocked_position(feet: Vector3) -> bool:
	return _is_position_blocked(feet)


# --- Preload state machine --------------------------------------------------------

func request_preload(map_id: String) -> bool:
	if map_id == "":
		return false
	if map_id == str(descriptor.get("map_id", "")):
		return false
	if preload_state == PRELOAD_LOADING:
		return preload_map_id == map_id
	if preload_state == PRELOAD_READY:
		if preload_map_id == map_id:
			return true
		_discard_staged()
	if preload_state == PRELOAD_FAILED and preload_map_id == map_id:
		return false
	if not MapLoader.has_map_source(map_id):
		_preload_map_id_for_state = map_id
		preload_map_id = map_id
		_record_warning("preload('%s'): no cache scene and no placeholder" % map_id)
		_set_preload_state(PRELOAD_FAILED)
		return false
	_preload_loader = MapLoader.new()
	_preload_loader.begin(map_id)
	preload_map_id = map_id
	_preload_map_id_for_state = map_id
	_staged_descriptor = {}
	_staged_root = null
	_set_preload_state(PRELOAD_LOADING)
	return true


func complete_preload_sync() -> bool:
	while preload_state == PRELOAD_LOADING and _preload_loader != null:
		step_preload()
	return preload_state == PRELOAD_READY


func cancel_preload() -> void:
	_discard_staged()
	_preload_loader = null
	preload_map_id = ""
	_preload_map_id_for_state = ""
	if preload_state != PRELOAD_IDLE:
		_set_preload_state(PRELOAD_IDLE)


func _discard_staged() -> void:
	if _staged_root != null and is_instance_valid(_staged_root):
		if _staged_root.get_parent() != null:
			_staged_root.get_parent().remove_child(_staged_root)
		_staged_root.queue_free()
	_staged_root = null
	_staged_descriptor = {}


func _finish_preload() -> void:
	if _preload_loader == null:
		return
	if _preload_loader.is_failed() or not _preload_loader.has_node():
		_record_warning("preload failed for '%s': %s" % [preload_map_id, _preload_loader.warning])
		_preload_loader = null
		_staged_root = null
		_staged_descriptor = {}
		_set_preload_state(PRELOAD_FAILED)
		return
	_staged_root = _preload_loader.node
	_staged_descriptor = _preload_loader.descriptor
	if _preload_loader.warning != "":
		_record_warning(_preload_loader.warning)
	_preload_loader = null
	_set_preload_state(PRELOAD_READY)


func _set_preload_state(new_state: int) -> void:
	preload_state = new_state
	preload_state_history.append(new_state)
	_refresh_status()
	preload_state_changed.emit(new_state)


func get_preload_state() -> int:
	return preload_state


func get_preload_map_id() -> String:
	return preload_map_id


func is_preload_ready_for(map_id: String) -> bool:
	return preload_state == PRELOAD_READY and preload_map_id == map_id


func has_staged_map() -> bool:
	return _staged_root != null and is_instance_valid(_staged_root)


func get_staged_map_id() -> String:
	if preload_state == PRELOAD_READY:
		return str(_staged_descriptor.get("map_id", ""))
	return ""


func get_preload_state_history() -> Array[int]:
	return preload_state_history


func _evaluate_entrances() -> void:
	if _transitioning or transition.active:
		return
	var feet := player.get_feet_position()
	var flat := Vector2(feet.x, feet.z)
	for raw_e in (descriptor.get("entrances", []) as Array):
		var e: Dictionary = raw_e as Dictionary
		var target := str(e.get("map_id", ""))
		if target == "":
			continue
		var pos: Vector3 = e.get("position", Vector3.ZERO) as Vector3
		var d := flat.distance_to(Vector2(pos.x, pos.z))
		var enter_r := float(e.get("enter_radius", MapLoader.DEFAULT_ENTER_RADIUS))
		var preload_r := float(e.get("preload_radius", MapLoader.DEFAULT_PRELOAD_RADIUS))
		if d <= enter_r:
			if is_preload_ready_for(target):
				_begin_transition(e)
				return
			request_preload(target)
		elif d <= preload_r:
			request_preload(target)
		elif preload_state != PRELOAD_IDLE and preload_map_id == target:
			if preload_state != PRELOAD_LOADING:
				cancel_preload()


# --- Transition ------------------------------------------------------------------

func _begin_transition(entrance: Dictionary) -> bool:
	if transition.active or _transitioning:
		return false
	var target := str(entrance.get("map_id", ""))
	if preload_state != PRELOAD_READY or _staged_root == null or _staged_descriptor.is_empty():
		return false
	if target != preload_map_id:
		return false
	_transition_to_map = target
	var entrance_id := str(entrance.get("id", ""))
	_pending_net_entrance_id = entrance_id if entrance_id != "" else "entrance"
	_pending_has_target_spawn = bool(entrance.get("has_target_spawn", false))
	_pending_target_spawn = entrance.get("target_spawn", Vector3.ZERO) as Vector3
	player.input_locked = true
	player.velocity = Vector3.ZERO
	_transitioning = true
	var from_id := str(descriptor.get("map_id", ""))
	var cb := Callable(self, "_on_transition_swap")
	if not transition.start(cb):
		_transitioning = false
		player.input_locked = false
		return false
	transition_started.emit(from_id, target)
	return true


func _on_transition_swap() -> void:
	transition_swap_count += 1
	_perform_swap()


func _perform_swap() -> void:
	var target_desc := _staged_descriptor
	var target_root := _staged_root
	_staged_descriptor = {}
	_staged_root = null
	_preload_loader = null
	preload_map_id = ""
	_preload_map_id_for_state = ""
	_set_preload_state(PRELOAD_IDLE)
	if target_desc.is_empty() or target_root == null or not is_instance_valid(target_root):
		_record_warning("transition swap failed: staged map missing; staying on '%s'" % str(descriptor.get("map_id", "")))
		return
	_apply_map(target_desc, target_root, _pending_target_spawn, "entrance", _pending_has_target_spawn)


func _end_transition() -> void:
	_transitioning = false
	player.input_locked = false
	_pending_has_target_spawn = false
	_pending_target_spawn = Vector3.ZERO
	var map_id := str(descriptor.get("map_id", ""))
	_transition_to_map = ""
	_pending_net_entrance_id = "entrance"
	transition_completed_count += 1
	transition_finished.emit(map_id)


func is_transitioning() -> bool:
	return _transitioning or transition.active


func is_player_locked() -> bool:
	return player.input_locked


# --- Frame update: reset / interact / NPC ------------------------------------------

func _check_out_of_bounds() -> void:
	var feet := player.get_feet_position()
	if feet.y < FALL_RESET_Y or absf(feet.x) > PlayerScript.SAFETY_LIMIT or absf(feet.z) > PlayerScript.SAFETY_LIMIT:
		reset_player_to_spawn()


func reset_player_to_spawn() -> void:
	player.set_feet_position(_current_spawn)
	player.velocity = Vector3.ZERO
	camera.snap_to_target()


func _nearest_npc() -> Node3D:
	var feet := player.get_feet_position()
	var best: Node3D = null
	var best_d := NPC_INTERACT_RANGE
	for n in get_tree().get_nodes_in_group("usum_npc"):
		if not (n is Node3D) or not map_holder.is_ancestor_of(n):
			continue
		var n3 := n as Node3D
		var d := Vector2(feet.x - n3.global_position.x, feet.z - n3.global_position.z).length()
		if d <= best_d:
			best_d = d
			best = n3
	return best


func try_interact() -> bool:
	if _transitioning or transition.active or player.input_locked:
		return false
	var npc := _nearest_npc()
	if npc == null:
		return false
	var npc_name := str(npc.get_meta("npc_name", "NPC"))
	var dialogue := str(npc.get_meta("dialogue", "……"))
	var kind := str(npc.get_meta("interact_kind", "npc"))
	if dialogue == "":
		dialogue = "……"
	interact_count += 1
	if kind == "heal":
		heal_count += 1
		_show_dialogue("%s：你的宝可梦恢复了精神！" % npc_name)
		return true
	if kind == "sign":
		_show_dialogue("%s：%s" % [npc_name, dialogue])
		return true
	_show_dialogue("%s：%s" % [npc_name, dialogue])
	return true


## Generic action entry point (keyboard shortcut goes through _unhandled_input too).
func simulate_action(action_name: String) -> bool:
	match action_name:
		"interact":
			return try_interact()
		"dismiss", "cancel":
			if is_dialogue_visible():
				hide_dialogue()
				return true
			return false
	return false


func _unhandled_input(event: InputEvent) -> void:
	if net != null and net.is_ui_typing():
		return
	# G3: while the battle overlay is open it owns the keyboard (its own
	# _unhandled_input handles Enter/Space to dismiss the result panel).
	if net != null and net.has_method("is_battle_active") and net.is_battle_active():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		if key.keycode == KEY_E or key.keycode == KEY_ENTER:
			try_interact()
		elif key.keycode == KEY_ESCAPE:
			hide_dialogue()
	elif event is InputEventJoypadButton and event.pressed:
		var jb := event as InputEventJoypadButton
		if jb.button_index == JOY_BUTTON_A:
			try_interact()


func _show_dialogue(text: String) -> void:
	_dialogue_text = text
	_dialogue_label.text = text
	_dialogue_label.visible = true
	_dialogue_visible = true
	_dialogue_timer = DIALOGUE_SHOW_TIME
	dialogue_shown.emit(text)


func _hide_dialogue_internal() -> void:
	_dialogue_timer = 0.0
	_dialogue_visible = false
	_dialogue_label.visible = false


func hide_dialogue() -> void:
	_hide_dialogue_internal()


func is_dialogue_visible() -> bool:
	return _dialogue_visible


func get_dialogue_text() -> String:
	return _dialogue_text if _dialogue_visible else ""


# --- Queries / debug hooks ---------------------------------------------------------

func get_map_id() -> String:
	return str(descriptor.get("map_id", ""))


func get_display_name() -> String:
	return str(descriptor.get("display_name", ""))


func get_descriptor() -> Dictionary:
	return descriptor


func get_map_root() -> Node3D:
	return map_root


func get_current_spawn() -> Vector3:
	return _current_spawn


func get_spawn_reason() -> String:
	return spawn_reason


func get_map_label_text() -> String:
	return _map_label.text


func get_status_text() -> String:
	return _status_label.text


func get_hud_layer() -> CanvasLayer:
	return hud_layer


func get_player_feet() -> Vector3:
	return player.get_feet_position()


func get_map_node_count() -> int:
	if map_root == null or not is_instance_valid(map_root):
		return 0
	return _count_nodes(map_root)


func _count_nodes(n: Node) -> int:
	var c := 1
	for child in n.get_children():
		c += _count_nodes(child)
	return c


func get_warnings() -> Array[String]:
	return warnings


func get_last_load_warning() -> String:
	return last_load_warning


func debug_teleport_player(feet: Vector3, snap_camera: bool = true) -> void:
	player.set_feet_position(feet)
	player.velocity = Vector3.ZERO
	if snap_camera:
		camera.snap_to_target()


func debug_move_player_instant(offset: Vector3) -> void:
	player.set_feet_position(player.get_feet_position() + offset)
	player.velocity = Vector3.ZERO
	camera.snap_to_target()


func _record_warning(message: String) -> void:
	warnings.append(message)
	last_load_warning = message
	push_warning("[usum_world] " + message)


func _refresh_status() -> void:
	if _status_label == null:
		return
	var state_name := "IDLE"
	match preload_state:
		PRELOAD_LOADING:
			state_name = "LOADING"
		PRELOAD_READY:
			state_name = "READY"
		PRELOAD_FAILED:
			state_name = "FAILED"
	var preload_text := state_name
	if preload_map_id != "" and preload_state != PRELOAD_IDLE:
		preload_text += "(%s)" % preload_map_id
	_status_label.text = "预加载: %s" % preload_text


func get_player_yaw() -> float:
	var facing: Vector3 = player.get_facing_direction()
	return atan2(-facing.x, -facing.z)


# --- G2-3 online hooks (called by net_controller.gd) --------------------------------

## Apply world.snapshot.self (enter / reconnect). The server position is only
## written here, never on every frame, so local physics movement is never
## fought by stale snapshots. The map swap caused by this must not be reported
## back as a player-requested world.map_change.
func apply_net_self_snapshot(map_id: String, pos: Vector3, yaw: float) -> void:
	if player == null:
		return
	_net_applying_map = true
	if map_id != "" and map_id != get_map_id():
		if load_map(map_id, pos, "net"):
			_apply_net_pose(pos, yaw)
	else:
		_apply_net_pose(pos, yaw)
	_net_applying_map = false


## Apply world.map_changed (server-authoritative map + spawn for the local
## player). Same-map messages only move the player to the spawn; a different
## map is loaded first.
func apply_net_map_changed(map_id: String, entrance_id: String, spawn: Vector3, yaw: float) -> void:
	if player == null:
		return
	net_map_entrance_id = entrance_id
	_net_applying_map = true
	var target_map := map_id if map_id != "" else get_map_id()
	if target_map != get_map_id():
		if load_map(target_map, spawn, "entrance"):
			_apply_net_pose(spawn, yaw)
	else:
		_apply_net_pose(spawn, yaw)
	_net_applying_map = false


## Teleport to a server-provided feet position + facing yaw (radians, same
## convention as player._visual.rotation.y). Non-finite, out-of-bounds or
## permanently blocked positions are rejected and the local pose is kept.
func _apply_net_pose(feet: Vector3, yaw: float) -> bool:
	if not (is_finite(feet.x) and is_finite(feet.y) and is_finite(feet.z) and is_finite(yaw)):
		return false
	if absf(feet.x) > PlayerScript.SAFETY_LIMIT or absf(feet.z) > PlayerScript.SAFETY_LIMIT or feet.y < FALL_RESET_Y:
		return false
	var target := feet
	if _is_position_blocked(target + Vector3(0.0, 0.05, 0.0)):
		target = Vector3(target.x, target.y + FALLBACK_HEIGHT, target.z)
	if _is_position_blocked(target + Vector3(0.0, 0.05, 0.0)):
		return false
	_current_spawn = target
	player.set_feet_position(target)
	player.velocity = Vector3.ZERO
	player.last_move_direction = Vector3.ZERO
	var facing := Vector3(-sin(yaw), 0.0, -cos(yaw))
	if facing.length_squared() > 0.0:
		player._facing = facing
		player._visual.rotation.y = yaw
	camera.snap_to_target()
	_guard_until_frame = Engine.get_physics_frames() + ENTRANCE_GUARD_FRAMES
	return true
