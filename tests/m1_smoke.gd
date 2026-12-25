extends Node
## M1 集成基线自动化冒烟测试（不依赖渲染器，可用 --headless 运行）。
## 运行（项目根目录）：
##   Godot_v4.8-stable_win64_console.exe --headless --path D:\Code\pokemworld res://tests/m1_smoke.tscn
## 覆盖：工程配置/旧场景隔离、输入映射、集成主场景结构与对外接口、未白镇挂载、灰盒清理、
##       碰撞层与掩码一致、出生可通行、玩家可见、固定斜俯视正交相机、在隔离测试平台上的
##       八方向归一化移动/冲刺可配置/平滑跟随（不继承玩家旋转）、镇界阻挡、掉落重生。
## 完整城镇可达性/建筑/树/水碰撞由 tests/littleroot_smoke.gd 覆盖。

const MAIN_SCENE_PATH := "res://scenes/main.tscn"
const WALK_SPEED := 6.0
const SPRINT_MULTIPLIER := 1.6
const MOVE_ACTIONS := ["move_left", "move_right", "move_up", "move_down", "sprint"]
const EXPECTED_CAMERA_SIZE := 27.0
const TEST_FLOOR_ORIGIN := Vector3(1000.0, 0.0, 1000.0)
const TEST_FLOOR_SIZE := 64.0
const FLOOR_SPAWN_OFFSET := Vector3(0.0, 0.05, 0.0)

var _passed := 0
var _failed := 0
var _failures: Array[String] = []
var _main
var _town: Node3D
var _player
var _rig
var _cam
var _test_floor: StaticBody3D

func _ready() -> void:
	var watchdog := get_tree().create_timer(180.0)
	watchdog.timeout.connect(_on_watchdog_timeout)
	# 等首帧场景装配完成，root 不再处于 busy setting up children 状态。
	await get_tree().process_frame
	await _run()

func _on_watchdog_timeout() -> void:
	_release_all()
	print("M1_SMOKE_RESULT: FAIL (timeout waiting for tests)")
	get_tree().quit(2)

func _check(title: String, condition: bool, detail: String = "") -> void:
	if condition:
		_passed += 1
		print("[PASS] %s%s" % [title, (" | " + detail) if detail != "" else ""])
	else:
		_failed += 1
		_failures.append(title)
		print("[FAIL] %s%s" % [title, (" | " + detail) if detail != "" else ""])

func _near(a: float, b: float, eps: float = 0.01) -> bool:
	return absf(a - b) <= eps

func _wait_physics(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame

func _wait_process(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame

func _horizontal_speed() -> float:
	if _player == null:
		return 0.0
	return Vector2(_player.velocity.x, _player.velocity.z).length()

func _release_all() -> void:
	for action in MOVE_ACTIONS:
		if InputMap.has_action(action):
			Input.action_release(action)

## 回到主场景正式出生点（未白镇广场），用于真实出生/掉落/镇界测试。
func _reset_player() -> void:
	_release_all()
	_main.respawn_player()
	await _wait_physics(3)

## 把玩家放到指定位置并让相机立即贴合（不改变场景结构）。
func _teleport_player(pos: Vector3) -> void:
	_release_all()
	_player.global_position = pos
	_player.velocity = Vector3.ZERO
	_rig.snap_to_target()
	await _wait_physics(5)

## 在独立的测试平台上重置玩家，避开城镇建筑/树木/池塘，专门验证玩家与相机机制。
func _reset_player_to_test_floor() -> void:
	await _teleport_player(TEST_FLOOR_ORIGIN + FLOOR_SPAWN_OFFSET)

func _camera_error() -> float:
	var focus: Vector3 = _player.global_position + Vector3(0.0, _rig.focus_height, 0.0)
	return _rig.global_position.distance_to(focus + _rig.follow_offset)

## 等待玩家静止且相机平滑收敛到目标；返回最终误差。
func _wait_camera_settled(max_wait_s: float = 5.0) -> float:
	var deadline := Time.get_ticks_msec() + int(max_wait_s * 1000.0)
	var err := _camera_error()
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		err = _camera_error()
		if err < 0.004 and _horizontal_speed() < 0.001:
			return err
	return err

func _action_has_key(action: StringName, keycode: int) -> bool:
	if not InputMap.has_action(action):
		return false
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var key: InputEventKey = ev
			if key.keycode == keycode or key.physical_keycode == keycode:
				return true
	return false

func _check_keys(action: StringName, keycodes: Array, labels: Array) -> void:
	var ok := true
	for code in keycodes:
		ok = ok and _action_has_key(action, code)
	_check("输入映射 %s ← %s" % [str(action), " / ".join(labels)], ok)

func _collect_static_bodies(node: Node, out: Array) -> void:
	for child in node.get_children():
		if child is StaticBody3D:
			out.append(child)
		_collect_static_bodies(child, out)

func _has_collision_shape(body: Node) -> bool:
	for child in body.get_children():
		if child is CollisionShape3D and child.shape != null and not child.disabled:
			return true
	return false

func _ground_hit() -> Dictionary:
	var space_state: PhysicsDirectSpaceState3D = _player.get_world_3d().direct_space_state
	var from: Vector3 = _player.global_position + Vector3(0.0, 0.5, 0.0)
	var to: Vector3 = _player.global_position + Vector3(0.0, -2.0, 0.0)
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.exclude = [_player.get_rid()]
	query.collision_mask = _player.collision_mask
	return space_state.intersect_ray(query)

## 创建/挂载仅用于本测试的隔离平台：顶面 y=0，中心在 TEST_FLOOR_ORIGIN，不写入任何场景文件。
func _create_test_floor() -> void:
	var body := StaticBody3D.new()
	body.name = "M1SmokeTestFloor"
	body.collision_layer = 1
	body.collision_mask = 1
	body.position = TEST_FLOOR_ORIGIN
	var shape := BoxShape3D.new()
	shape.size = Vector3(TEST_FLOOR_SIZE, 1.0, TEST_FLOOR_SIZE)
	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	col.shape = shape
	col.position = Vector3(0.0, -0.5, 0.0)
	body.add_child(col)
	_main.add_child(body)
	_test_floor = body
	await _wait_physics(3)

func _run() -> void:
	# ---------- 1. 工程配置 ----------
	_check("主场景配置为 res://scenes/main.tscn",
		str(ProjectSettings.get_setting("application/run/main_scene")) == MAIN_SCENE_PATH,
		str(ProjectSettings.get_setting("application/run/main_scene")))
	_check("旧 test.tscn 已从资源路径隔离（内容保留在 _legacy/test.tscn.bak）",
		not ResourceLoader.exists("res://test.tscn") and FileAccess.file_exists("res://_legacy/test.tscn.bak"))
	_check("保留 godot_ai 插件启用与 _mcp_game_helper 自动加载",
		ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray()).has("res://addons/godot_ai/plugin.cfg")
		and ProjectSettings.has_setting("autoload/_mcp_game_helper"),
		str(ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray())))
	_check("保留 4.8 Mobile / Jolt / D3D12 既有渲染与物理配置",
		str(ProjectSettings.get_setting("rendering/renderer/rendering_method")) == "mobile"
		and str(ProjectSettings.get_setting("physics/3d/physics_engine")) == "Jolt Physics"
		and str(ProjectSettings.get_setting("rendering/rendering_device/driver.windows")) == "d3d12",
		"renderer=%s physics=%s driver=%s" % [
			str(ProjectSettings.get_setting("rendering/renderer/rendering_method")),
			str(ProjectSettings.get_setting("physics/3d/physics_engine")),
			str(ProjectSettings.get_setting("rendering/rendering_device/driver.windows"))])

	# ---------- 2. 输入映射 ----------
	_check_keys(&"move_left", [KEY_A, KEY_LEFT], ["A", "Left"])
	_check_keys(&"move_right", [KEY_D, KEY_RIGHT], ["D", "Right"])
	_check_keys(&"move_up", [KEY_W, KEY_UP], ["W", "Up"])
	_check_keys(&"move_down", [KEY_S, KEY_DOWN], ["S", "Down"])
	_check_keys(&"sprint", [KEY_SHIFT], ["Shift"])

	# ---------- 3. 集成主场景结构 / 对外接口 / 未白镇挂载 / 灰盒清理 / 碰撞层 ----------
	var packed := load(MAIN_SCENE_PATH) as PackedScene
	_check("main.tscn 可加载为 PackedScene", packed != null)
	if packed == null:
		_finish()
		return
	_main = packed.instantiate()
	get_tree().root.add_child(_main)
	await _wait_process(2)
	await _wait_physics(30)

	_player = _main.get_player()
	_rig = _main.get_camera_rig()
	_cam = _main.get_node_or_null("CameraRig/Camera3D")
	_town = _main.get_world_mount().get_node_or_null("LittlerootTown") as Node3D
	_check("主场景结构完整：WorldRoot / PlayerSpawn / Player / CameraRig / Camera3D",
		_main.get_node_or_null("WorldRoot") is Node3D
		and _main.get_node_or_null("PlayerSpawn") is Marker3D
		and _player is CharacterBody3D
		and _rig is Node3D
		and _cam is Camera3D)

	var landmark_keys := ["player_home", "rival_home", "birch_lab", "pond", "route_101_gate"]
	var landmarks: Dictionary = _town.get_landmark_nodes() if _town != null and _town.has_method("get_landmark_nodes") else {}
	var landmarks_ok := _town != null and landmarks.size() == landmark_keys.size()
	for key in landmark_keys:
		landmarks_ok = landmarks_ok and landmarks.has(key) and is_instance_valid(landmarks[key]) and landmarks[key].is_inside_tree()
	_check("接口 get_world_mount() → WorldRoot，已挂载未白镇（LittlerootTown 提供 5 个地标/出生点 API）",
		_main.get_world_mount() == _main.get_node("WorldRoot")
		and _town != null and _town.has_method("get_spawn_point") and _town.has_method("get_landmark_nodes")
		and landmarks_ok,
		"town=%s landmarks=%s trees=%d flowers=%d" % [
			str(_town.name if _town != null else null), str(landmarks.keys()),
			_town.get_tree_count() if _town != null else -1, _town.get_flower_patch_count() if _town != null else -1])
	_check("接口 get_player_spawn() → PlayerSpawn（Marker3D），与 LittlerootTown.get_spawn_point() 对齐",
		_main.get_player_spawn() == _main.get_node("PlayerSpawn") and _main.get_player_spawn() is Marker3D
		and _town != null and _main.get_player_spawn().global_position.distance_to(_town.get_spawn_point()) <= 0.01,
		"marker=%s town_spawn=%s" % [
			str(_main.get_player_spawn().global_position), str(_town.get_spawn_point() if _town != null else Vector3.ZERO)])
	_check("接口 get_player() / get_camera_rig() 返回活动节点",
		_player == _main.get_node("Player") and _rig == _main.get_node("CameraRig"))
	_check("城镇主体节点已装配：TownGround / TownBounds / TownHUD / Landmarks / Vegetation",
		_town != null and _town.get_node_or_null("TownGround") is StaticBody3D
		and _town.get_node_or_null("TownBounds") is StaticBody3D
		and _town.get_node_or_null("TownHUD") is CanvasLayer
		and _town.get_node_or_null("Landmarks") is Node3D
		and _town.get_node_or_null("Vegetation") is Node3D
		and _town.get_tree_count() > 0 and _town.get_flower_patch_count() > 0)

	var main_text := FileAccess.get_file_as_string(MAIN_SCENE_PATH)
	_check("t1 临时灰盒已清理：无 Ground/PlayBounds/GrayboxMarkers 节点、m1_graybox 组为空、ground_grid 资源与引用已移除",
		_main.get_node_or_null("Ground") == null and _main.get_node_or_null("PlayBounds") == null
		and _main.get_node_or_null("GrayboxMarkers") == null
		and get_tree().get_nodes_in_group("m1_graybox").is_empty()
		and not main_text.contains("m1_graybox") and not main_text.contains("GrayboxMarkers")
		and not main_text.contains("ground_grid") and not main_text.contains("ShaderMaterial_ground")
		and not ResourceLoader.exists("res://shaders/ground_grid.gdshader")
		and not FileAccess.file_exists("res://shaders/ground_grid.gdshader.uid")
		and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://shaders")),
		"graybox_nodes=%d graybox_group=%d" % [
			int(_main.get_node_or_null("Ground") != null) + int(_main.get_node_or_null("PlayBounds") != null) + int(_main.get_node_or_null("GrayboxMarkers") != null),
			get_tree().get_nodes_in_group("m1_graybox").size()])

	var static_bodies: Array = []
	_collect_static_bodies(_main, static_bodies)
	var mismatched: Array[String] = []
	for body in static_bodies:
		var layer_ok: bool = (body.collision_layer & _player.collision_mask) != 0
		var mask_ok: bool = (body.collision_mask & _player.collision_layer) != 0
		if not (layer_ok and mask_ok and _has_collision_shape(body)):
			mismatched.append("%s(layer=%d,mask=%d,shape=%s)" % [str(body.name), body.collision_layer, body.collision_mask, str(_has_collision_shape(body))])
	_check("碰撞层一致：玩家 layer/mask=1；地形、建筑、树干、水面、镇界等所有 StaticBody3D 均 layer=1、mask=1 且带有效碰撞形状",
		_player.collision_layer == 1 and _player.collision_mask == 1
		and static_bodies.size() >= 10 and mismatched.is_empty(),
		"player_layer=%d player_mask=%d static_bodies=%d mismatched=%s" % [
			_player.collision_layer, _player.collision_mask, static_bodies.size(), str(mismatched)])

	# ---------- 4. 玩家可见性、出生可通行、脚下地面 ----------
	var body_mesh := _player.get_node_or_null("Visual/Body") as MeshInstance3D
	var visor_mesh := _player.get_node_or_null("Visual/Visor") as MeshInstance3D
	_check("玩家可见：胶囊占位模型与朝向标记位于场景树且可见",
		body_mesh != null and body_mesh.mesh is CapsuleMesh and body_mesh.is_visible_in_tree()
		and visor_mesh != null and visor_mesh.mesh is BoxMesh and visor_mesh.is_visible_in_tree())
	_check("玩家碰撞体为 CharacterBody3D + 胶囊体",
		_player is CharacterBody3D and _player.get_node_or_null("CollisionShape3D") is CollisionShape3D
		and (_player.get_node("CollisionShape3D").shape is CapsuleShape3D))
	var hit := _ground_hit()
	var hit_collider = hit.get("collider")
	var hit_point: Vector3 = hit.get("position", Vector3.ZERO)
	_check("出生点位于可通行地面：玩家已落地贴地，脚下射线命中未白镇 TownGround、无悬空/陷入",
		_player.is_on_floor() and absf(_player.global_position.y - 0.04) <= 0.02
		and not hit.is_empty() and hit_collider == _town.get_node_or_null("TownGround")
		and absf(hit_point.y - _player.global_position.y) <= 0.03
		and Vector2(_player.global_position.x - _main.get_player_spawn().global_position.x, _player.global_position.z - _main.get_player_spawn().global_position.z).length() <= 0.05,
		"player=%s on_floor=%s hit=%s ground_y=%.4f" % [
			str(_player.global_position), str(_player.is_on_floor()), str(hit_collider.name if hit_collider != null else null), hit_point.y])

	# ---------- 5. 固定斜俯视正交相机（出生点取景） ----------
	await _wait_camera_settled(3.0)
	_check("Camera3D 为当前正交相机，size≈27（主场景覆盖脚本默认 26），rig 参数与相机一致",
		_cam.projection == Camera3D.PROJECTION_ORTHOGONAL and _near(_cam.size, EXPECTED_CAMERA_SIZE, 0.001)
		and _near(_rig.ortho_size, EXPECTED_CAMERA_SIZE, 0.001)
		and get_tree().root.get_camera_3d() == _cam,
		"projection=%d size=%.2f rig.ortho_size=%.2f is_current=%s" % [_cam.projection, _cam.size, _rig.ortho_size, str(get_tree().root.get_camera_3d() == _cam)])
	var focus: Vector3 = _player.global_position + Vector3(0.0, _rig.focus_height, 0.0)
	var offset: Vector3 = _rig.global_position - focus
	_check("相机偏移 ≈ (0, 22, 22)", offset.distance_to(Vector3(0.0, 22.0, 22.0)) <= 0.02, "offset=%s" % str(offset))
	var up_dot: float = _rig.global_transform.basis.z.dot(Vector3.UP)
	_check("相机固定 45° 斜俯视（机位在上方后侧看向焦点）",
		_near(up_dot, sqrt(0.5), 0.005) and absf(_rig.global_transform.basis.x.dot(Vector3.UP)) < 0.005,
		"rig.basis.z·UP=%.5f（期望 0.70711）" % up_dot)
	var player_center_world: Vector3 = _player.global_position + Vector3(0.0, 0.9, 0.0)
	var viewport_rect: Rect2 = _cam.get_viewport().get_visible_rect()
	var player_center_screen: Vector2 = _cam.unproject_position(player_center_world)
	var screen_delta: Vector2 = player_center_screen - viewport_rect.size * 0.5
	_check("出生点取景：玩家位于视口内、在视锥内且投影靠近画面中心",
		viewport_rect.size.x > 0.0 and viewport_rect.has_point(player_center_screen)
		and _cam.is_position_in_frustum(player_center_world)
		and absf(screen_delta.x) <= 8.0 and absf(screen_delta.y) <= 12.0,
		"viewport=%s 屏幕坐标=(%.1f, %.1f) 偏离中心=(%.2f, %.2f)" % [
			str(viewport_rect.size), player_center_screen.x, player_center_screen.y, screen_delta.x, screen_delta.y])

	# ---------- 6. 隔离测试平台：四方向直行、减速、不穿透 ----------
	await _create_test_floor()
	await _reset_player_to_test_floor()
	_check("隔离测试平台可用（远离未白镇，不污染正式场景文件）：玩家落地于 y≈0",
		_player.is_on_floor() and _near(_player.global_position.y, 0.0, 0.03)
		and _player.global_position.distance_to(TEST_FLOOR_ORIGIN) < 0.1,
		"pos=%s on_floor=%s" % [str(_player.global_position), str(_player.is_on_floor())])
	var initial_rig_basis: Basis = _rig.global_transform.basis
	var model_pivot := _player.get_node("Visual") as Node3D
	var move_cases := [
		{"action": "move_right", "dir": Vector3(1, 0, 0), "label": "D/Right → +X（屏幕右）"},
		{"action": "move_left", "dir": Vector3(-1, 0, 0), "label": "A/Left → -X（屏幕左）"},
		{"action": "move_up", "dir": Vector3(0, 0, -1), "label": "W/Up → -Z（屏幕远）"},
		{"action": "move_down", "dir": Vector3(0, 0, 1), "label": "S/Down → +Z（屏幕近）"},
	]
	for item in move_cases:
		await _reset_player_to_test_floor()
		var start: Vector3 = _player.global_position
		Input.action_press(item["action"])
		await _wait_physics(30)
		var velocity_now: Vector3 = _player.velocity
		var displacement: Vector3 = _player.global_position - start
		displacement.y = 0.0
		var along: float = displacement.dot(item["dir"])
		var sideways: float = (displacement - item["dir"] * along).length()
		var horiz_speed := Vector2(velocity_now.x, velocity_now.z).length()
		_check("移动 %s：速度 6.0、沿轴位移、贴地不穿透" % item["label"],
			along > 1.5 and sideways < 0.05 and _near(horiz_speed, WALK_SPEED, 0.05)
			and _player.is_on_floor() and absf(_player.global_position.y) <= 0.08,
			"沿轴位移=%.3f 侧偏=%.4f 水平速度=%.3f on_floor=%s y=%.4f" % [
				along, sideways, horiz_speed, str(_player.is_on_floor()), _player.global_position.y])
		Input.action_release(item["action"])
		await _wait_physics(15)
		if item["action"] == "move_right":
			_check("松开方向键后地面减速至静止", _horizontal_speed() < 0.02, "水平速度=%.4f" % _horizontal_speed())
			var yaw_err: float = absf(wrapf(model_pivot.rotation.y - PI * 0.5, -PI, PI))
			var basis_delta: float = initial_rig_basis.get_rotation_quaternion().angle_to(_rig.global_transform.basis.get_rotation_quaternion())
			_check("模型转向移动方向，但玩家本体与相机基座朝向不变",
				yaw_err < 0.05 and _player.rotation.length() < 0.0001 and basis_delta < 0.001,
				"model_yaw=%.3f(期望≈1.571) player_rot=%s camera_basis_delta=%.6f" % [model_pivot.rotation.y, str(_player.rotation), basis_delta])

	# ---------- 7. 八方向斜向归一化 ----------
	await _reset_player_to_test_floor()
	Input.action_press("move_right")
	Input.action_press("move_up")
	await _wait_physics(30)
	var diag_velocity := Vector3(_player.velocity.x, 0.0, _player.velocity.z)
	_check("斜向（右+上）归一化：|v|≈6.0 而非 6√2，方向 (√2/2, -√2/2)",
		_near(diag_velocity.length(), WALK_SPEED, 0.05)
		and _near(diag_velocity.normalized().x, sqrt(0.5), 0.01)
		and _near(diag_velocity.normalized().z, -sqrt(0.5), 0.01),
		"velocity=%s |v|=%.4f" % [str(diag_velocity), diag_velocity.length()])
	Input.action_release("move_right")
	Input.action_release("move_up")
	await _wait_physics(15)

	await _reset_player_to_test_floor()
	Input.action_press("move_left")
	Input.action_press("move_down")
	await _wait_physics(30)
	var diag2 := Vector3(_player.velocity.x, 0.0, _player.velocity.z)
	_check("斜向（左+下）归一化：|v|≈6.0，方向 (-√2/2, √2/2)",
		_near(diag2.length(), WALK_SPEED, 0.05)
		and _near(diag2.normalized().x, -sqrt(0.5), 0.01)
		and _near(diag2.normalized().z, sqrt(0.5), 0.01),
		"velocity=%s |v|=%.4f" % [str(diag2), diag2.length()])
	Input.action_release("move_left")
	Input.action_release("move_down")
	await _wait_physics(15)

	# ---------- 8. Shift 冲刺与倍率可配置 ----------
	await _reset_player_to_test_floor()
	Input.action_press("move_right")
	Input.action_press("sprint")
	await _wait_physics(30)
	var sprint_speed := _horizontal_speed()
	_check("Shift 冲刺：速度 = 6 × 1.6 = 9.6，is_sprinting=true",
		_near(sprint_speed, WALK_SPEED * SPRINT_MULTIPLIER, 0.05) and _player.is_sprinting,
		"水平速度=%.4f is_sprinting=%s" % [sprint_speed, str(_player.is_sprinting)])
	_player.sprint_multiplier = 2.0
	await _wait_physics(15)
	var custom_speed := _horizontal_speed()
	_check("sprint_multiplier 可配置：设为 2.0 后速度 = 12.0",
		_near(custom_speed, WALK_SPEED * 2.0, 0.05), "水平速度=%.4f" % custom_speed)
	_player.sprint_multiplier = SPRINT_MULTIPLIER
	Input.action_release("sprint")
	await _wait_physics(20)
	_check("松开 Shift 后回落至步行速度 6.0",
		_near(_horizontal_speed(), WALK_SPEED, 0.05) and not _player.is_sprinting,
		"水平速度=%.4f is_sprinting=%s" % [_horizontal_speed(), str(_player.is_sprinting)])
	Input.action_release("move_right")
	await _wait_physics(15)

	# ---------- 9. 相机平滑跟随（不随玩家旋转） ----------
	await _reset_player_to_test_floor()
	var settled_err: float = await _wait_camera_settled(3.0)
	_check("静止时相机贴合焦点（误差 < 0.01）", settled_err < 0.01, "error=%.5f" % settled_err)
	var rig_before: Vector3 = _rig.global_position
	var rig_basis_before: Basis = _rig.global_transform.basis
	Input.action_press("move_right")
	await _wait_physics(36)
	var lag: float = _camera_error()
	var rig_moved: float = _rig.global_position.distance_to(rig_before)
	var rig_delta: float = rig_basis_before.get_rotation_quaternion().angle_to(_rig.global_transform.basis.get_rotation_quaternion())
	_check("移动中相机平滑跟随：存在滞后且持续位移（非硬贴合、非静止）",
		lag > 0.1 and rig_moved > 1.0,
		"跟随滞后=%.4f 相机位移=%.4f" % [lag, rig_moved])
	_check("跟随时相机朝向保持固定 45° 斜俯视（不继承模型/玩家旋转）",
		rig_delta < 0.001 and _near(_rig.global_transform.basis.z.dot(Vector3.UP), sqrt(0.5), 0.005),
		"朝向变化=%.6f rad rig.basis.z·UP=%.5f" % [rig_delta, _rig.global_transform.basis.z.dot(Vector3.UP)])
	Input.action_release("move_right")
	var caught_err: float = await _wait_camera_settled(4.0)
	_check("松开后相机平滑收敛（误差 < 0.01）", caught_err < 0.01, "error=%.5f" % caught_err)

	# ---------- 10. 掉落重生与未白镇镇界碰撞 ----------
	await _reset_player()
	_player.global_position = Vector3(3.0, -25.0, 4.0)
	await _wait_process(3)
	await _wait_physics(30)
	var spawn_pos: Vector3 = _main.get_player_spawn().global_position
	_check("掉落保护：低于 fall_reset_y 自动回到未白镇出生点并落地",
		_player.global_position.distance_to(spawn_pos) < 0.15 and _player.is_on_floor() and _horizontal_speed() < 0.05,
		"pos=%s spawn=%s on_floor=%s" % [str(_player.global_position), str(spawn_pos), str(_player.is_on_floor())])
	var respawn_err: float = _camera_error()
	_check("重生后相机立即贴合出生点", respawn_err < 0.05, "error=%.5f" % respawn_err)

	await _reset_player()
	await _teleport_player(Vector3(0.0, 0.05, -15.0))
	Input.action_press("move_up")
	await _wait_physics(90)
	var edge_pos: Vector3 = _player.global_position
	var edge_speed := _horizontal_speed()
	_check("未白镇镇界阻挡：向 -Z 持续行走 1.5s 被 TownBounds North 挡在 z≈-15.6，贴地不穿透、不越界",
		edge_pos.z > -15.7 and edge_pos.z < -15.5 and absf(edge_pos.x) < 0.1
		and edge_speed < 0.2 and _player.is_on_floor() and absf(edge_pos.y - 0.04) <= 0.05,
		"pos=%s 水平速度=%.4f on_floor=%s" % [str(edge_pos), edge_speed, str(_player.is_on_floor())])
	Input.action_release("move_up")
	await _wait_physics(15)
	await _reset_player()
	await _wait_camera_settled(3.0)

	# ---------- 11. 世界挂载点继续支持动态挂载 ----------
	var probe := Node3D.new()
	probe.name = "TownMountProbe"
	_main.get_world_mount().add_child(probe)
	_check("WorldRoot 可继续 add_child 动态挂载节点（在 LittlerootTown 之外）",
		probe.get_parent() == _main.get_world_mount() and _main.get_world_mount().get_node_or_null("LittlerootTown") != null)
	probe.queue_free()
	await _wait_process(2)

	# ---------- 11b. 固定斜俯视前景遮挡收起（建筑/北门/前景树） ----------
	var fader := _town.get_node_or_null("ForegroundOccluders") as Node
	_check("前景遮挡处理器已装配：4 个建筑/门遮挡组 + 327 棵树，出生点不误隐藏",
		fader != null and fader.has_method("get_occluder_debug_state")
		and int(fader.get_occluder_debug_state()["boxes"]) == 4
		and int(fader.get_occluder_debug_state()["trees"]) >= 300
		and (fader.get_occluder_debug_state()["hidden_boxes"] as Array).is_empty()
		and int(fader.get_occluder_debug_state()["hidden_trees"]) == 0,
		str(fader.get_occluder_debug_state()) if fader != null else "missing")
	if fader != null and fader.has_method("get_occluder_debug_state"):
		var home := _town.get_node("Landmarks/PlayerHome") as Node3D
		var rival := _town.get_node("Landmarks/RivalHome") as Node3D
		var lab := _town.get_node("Landmarks/BirchLab") as Node3D
		var gate := _town.get_node("Signs/Route101Gate") as Node3D
		var house_spots := [
			{"name": "PlayerHome", "pos": Vector3(-8.8, 0.05, -9.8), "node": home, "shape": "Collision/HouseBodyShape"},
			{"name": "RivalHome", "pos": Vector3(8.8, 0.05, -9.8), "node": rival, "shape": "Collision/HouseBodyShape"},
			{"name": "BirchLab", "pos": Vector3(-5.6, 0.05, 1.6), "node": lab, "shape": "Collision/LabBodyShape"},
		]
		var houses_ok := true
		var house_details: Array[String] = []
		for item in house_spots:
			await _teleport_player(item["pos"])
			await _wait_process(4)
			var hidden: Array = fader.get_occluder_debug_state()["hidden_boxes"]
			var node := item["node"] as Node3D
			var collision_shape := node.get_node_or_null(str(item["shape"])) as CollisionShape3D
			houses_ok = houses_ok and hidden.has(item["name"]) and not node.visible and node.is_inside_tree()
			houses_ok = houses_ok and collision_shape != null and not collision_shape.disabled and _player.is_on_floor()
			house_details.append("%s:hidden=%s collision=%s" % [item["name"], str(not node.visible), str(collision_shape != null and not collision_shape.disabled)])
		_check("玩家走到屋后时对应建筑自动收起、碰撞体仍保持启用（不穿模）", houses_ok, " ".join(house_details))

		await _teleport_player(Vector3(1.6, 0.05, -14.15))
		await _wait_process(4)
		var hidden_at_gate: Array = fader.get_occluder_debug_state()["hidden_boxes"]
		var sign_face := gate.get_node_or_null("SignFace") as Node3D
		var sign_frame := gate.get_node_or_null("SignFrame") as Node3D
		var route_zh := gate.get_node_or_null("RouteZh") as Node3D
		var top_beam := gate.get_node_or_null("TopBeam") as Node3D
		var arch_post := gate.get_node_or_null("ArchPost") as Node3D
		var gate_prompt := (_town.get_node("TownHUD/PromptPanel/PromptLabel") as Label).text
		_check("玩家走到 101 号道路拱门下方/触发点时，仅招牌与顶梁收起、立柱保留、提示与碰撞仍在",
			hidden_at_gate.has("Route101Gate") and gate.visible
			and sign_face != null and not sign_face.visible
			and sign_frame != null and not sign_frame.visible
			and route_zh != null and not route_zh.visible
			and top_beam != null and not top_beam.visible
			and arch_post != null and arch_post.visible
			and gate.get_node_or_null("Collision") is StaticBody3D
			and gate.get_node_or_null("Collision/PostWest") is CollisionShape3D
			and gate_prompt.contains("101 号道路"),
			"hidden_boxes=%s prompt=%s" % [str(hidden_at_gate), gate_prompt])

		await _teleport_player(Vector3(0.0, 0.05, 15.5))
		await _wait_process(4)
		var south_state: Dictionary = fader.get_occluder_debug_state()
		_check("玩家走到南侧镇界时遮挡前景树自动收起，玩家保持可见且贴地",
			int(south_state["hidden_trees"]) >= 1 and _player.is_on_floor() and _player.is_visible_in_tree()
			and _player.global_position.z > 15.4,
			"hidden_trees=%d pos=%s" % [int(south_state["hidden_trees"]), str(_player.global_position)])

		await _reset_player()
		await _wait_camera_settled(3.0)
		await _wait_process(4)
		var restored: Dictionary = fader.get_occluder_debug_state()
		_check("回到出生点后所有被收起的建筑/门/树恢复显示，不产生常驻隐藏",
			(restored["hidden_boxes"] as Array).is_empty() and int(restored["hidden_trees"]) == 0
			and home.visible and rival.visible and lab.visible and gate.visible
			and sign_face != null and sign_face.visible and sign_frame != null and sign_frame.visible
			and route_zh != null and route_zh.visible and top_beam != null and top_beam.visible,
			str(restored))

	_release_all()
	if _test_floor != null and is_instance_valid(_test_floor):
		_test_floor.queue_free()
		_test_floor = null
	await _wait_process(2)
	get_tree().root.remove_child(_main)
	_main.queue_free()
	_main = null
	_town = null
	_finish()

func _finish() -> void:
	print("----- M1 smoke summary: %d passed, %d failed -----" % [_passed, _failed])
	if _failed > 0:
		print("FAILED CHECKS: " + ", ".join(_failures))
	print("M1_SMOKE_RESULT: %s (%d/%d checks passed)" % ["PASS" if _failed == 0 else "FAIL", _passed, _passed + _failed])
	get_tree().quit(0 if _failed == 0 else 1)
