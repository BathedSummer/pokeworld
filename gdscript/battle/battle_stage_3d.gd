extends SubViewportContainer
## G3.5 战斗 3D 舞台：在独立 SubViewport 中展示本地 GLB 模型。
##
## 设计目标：
##  - 本地素材存在时优先加载模型（按包围盒归一化到固定高度、落地、居中）；
##  - 没有本地素材或加载失败时保留胶囊占位，不影响 G3 回归与测试；
##  - 只做表现：不计算伤害/胜负，HP 与结果仍以 BattleState 为准；
##  - 事件来自 BattleState.event_queued，由 BattleController 转发。
##
## 舞台不持有战斗状态的长期副本，只在 start_battle 时读取一次双方 speciesId。

const LocalAssets := preload("res://gdscript/assets/local_assets.gd")
const PlaceholderMaps := preload("res://gdscript/usum/usum_placeholder_maps.gd")

const SELF_HOME := Vector3(-1.35, 0.23, 0.0)
const OPP_HOME := Vector3(1.35, 0.23, 0.0)
const SELF_HEIGHT := 1.15
const OPP_HEIGHT := 0.95
const SELF_YAW := 50.0
const OPP_YAW := -50.0

const COLOR_SELF := Color(0.3, 0.55, 0.95, 1.0)
const COLOR_OPP := Color(0.95, 0.5, 0.35, 1.0)
const COLOR_STAGE := Color(0.12, 0.22, 0.33, 1.0)
const COLOR_PEDESTAL := Color(0.18, 0.31, 0.43, 1.0)

const STATUS_NAMES := {
	"par": "麻痹",
	"slp": "睡眠",
	"psn": "中毒",
	"brn": "烧伤",
	"frz": "冰冻",
	"tox": "剧毒",
}

var _built := false
var _active := false
var _viewport: SubViewport
var _world_root: Node3D
var _camera: Camera3D
var _self_holder: Node3D
var _opp_holder: Node3D
var _self_species := ""
var _opp_species := ""
var _self_fainted := false
var _opp_fainted := false
var _event_queue: Array = []
var _playing := false
var _generation := 0


func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ensure_built()
	visible = _active


# --------------------------------------------------------------------------
# 公共 API（BattleController 调用）
# --------------------------------------------------------------------------

func start_battle(state: RefCounted) -> void:
	_ensure_built()
	if state == null:
		return
	_active = true
	visible = true
	_generation += 1
	_event_queue.clear()
	_playing = false
	_self_fainted = false
	_opp_fainted = false
	_self_species = ""
	_opp_species = ""
	var raw_self: Variant = state.get("self_side")
	var raw_opp: Variant = state.get("opponent_side")
	var self_side: Dictionary = raw_self if typeof(raw_self) == TYPE_DICTIONARY else {}
	var opp_side: Dictionary = raw_opp if typeof(raw_opp) == TYPE_DICTIONARY else {}
	_populate_side(_self_holder, self_side, SELF_HOME, SELF_YAW, SELF_HEIGHT, false)
	_populate_side(_opp_holder, opp_side, OPP_HOME, OPP_YAW, OPP_HEIGHT, true)


func play_event(record: Dictionary) -> void:
	if not _active:
		return
	_event_queue.append(record.duplicate(true))
	if not _playing:
		_pump_events()


func clear_stage() -> void:
	_active = false
	_generation += 1
	_event_queue.clear()
	_playing = false
	_self_fainted = false
	_opp_fainted = false
	visible = false


func is_stage_active() -> bool:
	return _active


func get_self_species() -> String:
	return _self_species


func get_opponent_species() -> String:
	return _opp_species


# --------------------------------------------------------------------------
# 构建
# --------------------------------------------------------------------------

func _ensure_built() -> void:
	if _built:
		return
	_built = true
	_viewport = SubViewport.new()
	_viewport.name = "BattleViewport"
	_viewport.own_world_3d = true
	_viewport.transparent_bg = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.size = Vector2i(560, 720)
	add_child(_viewport)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.035, 0.06, 0.11, 1.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.72, 0.82, 1.0, 1.0)
	env.ambient_light_energy = 0.85
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	_viewport.add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.name = "StageSun"
	sun.rotation_degrees = Vector3(-50.0, -28.0, 0.0)
	sun.light_color = Color(1.0, 0.96, 0.88, 1.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	_viewport.add_child(sun)

	var fill := DirectionalLight3D.new()
	fill.name = "StageFill"
	fill.rotation_degrees = Vector3(-20.0, 140.0, 0.0)
	fill.light_color = Color(0.55, 0.72, 1.0, 1.0)
	fill.light_energy = 0.35
	_viewport.add_child(fill)

	_world_root = Node3D.new()
	_world_root.name = "StageWorld"
	_viewport.add_child(_world_root)

	_build_arena()

	_camera = Camera3D.new()
	_camera.name = "StageCamera"
	_camera.position = Vector3(0.0, 2.65, 9.4)
	_camera.fov = 42.0
	_camera.near = 0.1
	_camera.far = 80.0
	_viewport.add_child(_camera)
	_camera.look_at(Vector3(0.0, 0.86, 0.0))
	_camera.current = true

	_self_holder = _make_holder("SelfHolder", SELF_HOME, SELF_YAW)
	_opp_holder = _make_holder("OpponentHolder", OPP_HOME, OPP_YAW)
	_add_fallback(_self_holder, "?", SELF_HEIGHT, COLOR_SELF)
	_add_fallback(_opp_holder, "?", OPP_HEIGHT, COLOR_OPP)


func _build_arena() -> void:
	var disc := CylinderMesh.new()
	disc.top_radius = 4.4
	disc.bottom_radius = 4.6
	disc.height = 0.26
	disc.radial_segments = 64
	var disc_instance := MeshInstance3D.new()
	disc_instance.name = "ArenaFloor"
	disc_instance.mesh = disc
	disc_instance.position = Vector3(0.0, -0.13, 0.0)
	disc_instance.material_override = _make_material(COLOR_STAGE, 0.82)
	_world_root.add_child(disc_instance)

	for item in [
		{"name": "SelfPedestal", "pos": SELF_HOME},
		{"name": "OpponentPedestal", "pos": OPP_HOME},
	]:
		var ped := CylinderMesh.new()
		ped.top_radius = 0.78
		ped.bottom_radius = 0.86
		ped.height = 0.22
		ped.radial_segments = 48
		var ped_instance := MeshInstance3D.new()
		ped_instance.name = str(item["name"])
		ped_instance.mesh = ped
		var pos: Vector3 = item["pos"]
		ped_instance.position = Vector3(pos.x, 0.11, pos.z)
		ped_instance.material_override = _make_material(COLOR_PEDESTAL, 0.7)
		_world_root.add_child(ped_instance)


func _make_material(color: Color, roughness: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	material.metallic = 0.0
	return material


func _make_holder(node_name: String, home: Vector3, yaw: float) -> Node3D:
	var holder := Node3D.new()
	holder.name = node_name
	holder.position = home
	holder.rotation_degrees = Vector3(0.0, yaw, 0.0)
	_world_root.add_child(holder)
	return holder


# --------------------------------------------------------------------------
# 模型/占位
# --------------------------------------------------------------------------

func _populate_side(holder: Node3D, side: Dictionary, home: Vector3, yaw: float, target_height: float, is_opponent: bool) -> void:
	for child in holder.get_children():
		holder.remove_child(child)
		child.queue_free()
	holder.position = home
	holder.rotation_degrees = Vector3(0.0, yaw, 0.0)
	var species := str(side.get("speciesId", "")).strip_edges()
	if is_opponent:
		_opp_species = species
	else:
		_self_species = species
	var pivot := Node3D.new()
	pivot.name = "ModelPivot"
	holder.add_child(pivot)
	var model := LocalAssets.load_model(species)
	if model != null:
		pivot.add_child(model)
		var bounds := _bounds_of(pivot)
		if bounds.size.y > 0.001:
			var scale_factor := target_height / bounds.size.y
			pivot.scale = Vector3.ONE * scale_factor
			pivot.position = -Vector3(
				bounds.position.x + bounds.size.x * 0.5,
				bounds.position.y,
				bounds.position.z + bounds.size.z * 0.5
			) * scale_factor
			_add_name_label(holder, species, target_height + 0.34)
			return
		pivot.remove_child(model)
		model.queue_free()
	_add_fallback(holder, species, target_height, COLOR_OPP if is_opponent else COLOR_SELF)


func _bounds_of(root: Node3D) -> AABB:
	var accumulator: Array = []
	_walk_aabb(root, Transform3D.IDENTITY, accumulator)
	if accumulator.is_empty():
		return AABB()
	return accumulator[0] as AABB


func _walk_aabb(node: Node, transform: Transform3D, accumulator: Array) -> void:
	var current := transform
	if node is Node3D:
		current = transform * (node as Node3D).transform
	if node is MeshInstance3D:
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh != null:
			var box: AABB = current * mesh_instance.mesh.get_aabb()
			if accumulator.is_empty():
				accumulator.append(box)
			else:
				accumulator[0] = (accumulator[0] as AABB).merge(box)
	for child in node.get_children():
		_walk_aabb(child, current, accumulator)


func _add_fallback(holder: Node3D, species: String, target_height: float, color: Color) -> void:
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.3
	capsule.height = target_height
	var instance := MeshInstance3D.new()
	instance.name = "PlaceholderCapsule"
	instance.mesh = capsule
	instance.position = Vector3(0.0, target_height * 0.5, 0.0)
	instance.material_override = _make_material(color, 0.55)
	holder.add_child(instance)
	_add_name_label(holder, species, target_height + 0.34)


func _add_name_label(holder: Node3D, species: String, y: float) -> void:
	var label := Label3D.new()
	label.name = "NameLabel"
	label.text = LocalAssets.display_name(species) if species != "" else "?"
	label.position = Vector3(0.0, y, 0.0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.font_size = 54
	label.pixel_size = 0.0032
	label.outline_size = 8
	label.modulate = Color(0.96, 0.97, 1.0, 0.96)
	label.outline_modulate = Color(0.02, 0.03, 0.06, 0.9)
	var font := PlaceholderMaps.make_ui_font()
	if font != null:
		label.font = font
	holder.add_child(label)


# --------------------------------------------------------------------------
# 事件表现
# --------------------------------------------------------------------------

func _pump_events() -> void:
	if _playing:
		return
	_playing = true
	var generation := _generation
	while _active and generation == _generation and not _event_queue.is_empty():
		var record: Dictionary = _event_queue.pop_front()
		await _play_record(record)
	if generation == _generation:
		_playing = false


func _play_record(record: Dictionary) -> void:
	if not _active:
		return
	var event_type := str(record.get("type", "")).strip_edges()
	var raw_event: Variant = record.get("event", {})
	var event: Dictionary = raw_event if typeof(raw_event) == TYPE_DICTIONARY else {}
	match event_type:
		"move":
			var side := str(event.get("side", ""))
			var holder := _self_holder if side == "p1" else _opp_holder
			var species := _self_species if side == "p1" else _opp_species
			_play_cry(species)
			await _lunge(holder, 1.0 if side == "p1" else -1.0)
		"damage":
			var target := str(event.get("target", ""))
			var holder := _self_holder if target == "p1" else _opp_holder
			var amount := int(event.get("amount", 0))
			_show_float_text(holder, "-%d" % amount, Color(1.0, 0.42, 0.34, 1.0))
			await _shake(holder)
		"heal":
			var target := str(event.get("target", ""))
			var holder := _self_holder if target == "p1" else _opp_holder
			var amount := int(event.get("amount", 0))
			_show_float_text(holder, "+%d" % amount, Color(0.45, 0.95, 0.55, 1.0))
			await _wait(0.12)
		"status":
			var target := str(event.get("target", ""))
			var holder := _self_holder if target == "p1" else _opp_holder
			var code := str(event.get("status", ""))
			var text := str(STATUS_NAMES.get(code, code))
			if text != "":
				_show_float_text(holder, text, Color(1.0, 0.82, 0.35, 1.0))
				await _wait(0.18)
		"switch":
			var side := str(event.get("side", ""))
			var new_species := str(event.get("speciesId", ""))
			var holder := _self_holder if side == "p1" else _opp_holder
			var current := _self_species if side == "p1" else _opp_species
			if new_species != "" and new_species != current:
				_populate_side(holder, event, SELF_HOME if side == "p1" else OPP_HOME,
					SELF_YAW if side == "p1" else OPP_YAW,
					SELF_HEIGHT if side == "p1" else OPP_HEIGHT, side == "p2")
			await _wait(0.08)
		"faint":
			var target := str(event.get("target", ""))
			if target == "p1":
				await _faint(_self_holder, true)
			else:
				await _faint(_opp_holder, false)
		"end":
			var reason := str(event.get("reason", ""))
			var winner := str(event.get("winner", ""))
			var result := str(event.get("result", ""))
			if reason == "run" or reason == "capture" or result == "run" or result == "capture":
				return
			if winner == "p1" or result == "win":
				await _faint(_opp_holder, false)
			elif winner == "p2" or result == "lose":
				await _faint(_self_holder, true)
		_:
			pass


func _lunge(holder: Node3D, direction: float) -> void:
	var home := _home_for(holder)
	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(holder, "position", home + Vector3(0.85 * direction, 0.16, 0.0), 0.12)
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(holder, "position", home, 0.15)
	await tween.finished


func _shake(holder: Node3D) -> void:
	var home := _home_for(holder)
	var tween := create_tween()
	for i in 3:
		var offset := Vector3(0.12 if i % 2 == 0 else -0.12, 0.0, 0.0)
		tween.tween_property(holder, "position", home + offset, 0.045)
		tween.tween_property(holder, "position", home, 0.045)
	await tween.finished


func _faint(holder: Node3D, is_self: bool) -> void:
	if is_self and _self_fainted:
		return
	if not is_self and _opp_fainted:
		return
	if is_self:
		_self_fainted = true
	else:
		_opp_fainted = true
	var home := _home_for(holder)
	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.set_parallel(true)
	tween.tween_property(holder, "rotation_degrees:x", 72.0, 0.34)
	tween.tween_property(holder, "position", home + Vector3(0.0, -0.18, 0.0), 0.34)
	await tween.finished


func _play_cry(species: String) -> void:
	var path := LocalAssets.cry_path(species)
	if path == "" or not FileAccess.file_exists(path):
		return
	var stream := AudioStreamWAV.load_from_file(path)
	if stream == null:
		return
	var player := AudioStreamPlayer.new()
	player.name = "CryPlayer"
	player.stream = stream
	player.volume_db = -9.0
	add_child(player)
	player.finished.connect(player.queue_free)
	player.play()


func _show_float_text(holder: Node3D, text: String, color: Color) -> void:
	if text.strip_edges() == "":
		return
	var label := Label3D.new()
	label.name = "FloatText"
	label.text = text
	label.position = Vector3(0.0, 1.55, 0.0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.font_size = 64
	label.pixel_size = 0.0034
	label.outline_size = 10
	label.modulate = color
	label.outline_modulate = Color(0.02, 0.03, 0.06, 0.95)
	var font := PlaceholderMaps.make_ui_font()
	if font != null:
		label.font = font
	holder.add_child(label)
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(label, "position:y", 2.05, 0.55)
	tween.tween_property(label, "modulate:a", 0.0, 0.55)
	tween.chain().tween_callback(label.queue_free)


func _home_for(holder: Node3D) -> Vector3:
	return SELF_HOME if holder == _self_holder else OPP_HOME


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
