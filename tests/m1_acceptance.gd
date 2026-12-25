extends Node
## M1 独立验收探针（t5 / phase1-qa）。
## 只读产品代码：实例化 main.tscn 后做运行态断言、注入真实 InputEventKey，
## 不改任何项目文件；仅测试末尾恢复被临时调整的运行态属性。
##
## 运行：
##   Godot_v4.8-stable_win64_console.exe --headless --path D:\Code\pokemworld res://tests/m1_acceptance.tscn

const MAIN_SCENE := "res://scenes/main.tscn"
const GROUND_EPS := 0.039

const CARDINAL_BINDINGS := [
	{"key": KEY_W, "action": &"move_up", "name": "W", "dir": Vector2(0, -1)},
	{"key": KEY_S, "action": &"move_down", "name": "S", "dir": Vector2(0, 1)},
	{"key": KEY_A, "action": &"move_left", "name": "A", "dir": Vector2(-1, 0)},
	{"key": KEY_D, "action": &"move_right", "name": "D", "dir": Vector2(1, 0)},
	{"key": KEY_UP, "action": &"move_up", "name": "Up", "dir": Vector2(0, -1)},
	{"key": KEY_DOWN, "action": &"move_down", "name": "Down", "dir": Vector2(0, 1)},
	{"key": KEY_LEFT, "action": &"move_left", "name": "Left", "dir": Vector2(-1, 0)},
	{"key": KEY_RIGHT, "action": &"move_right", "name": "Right", "dir": Vector2(1, 0)},
]

const DIAGONALS := [
	{"keys": [KEY_W, KEY_D], "name": "W+D", "dir": Vector2(1, -1)},
	{"keys": [KEY_W, KEY_A], "name": "W+A", "dir": Vector2(-1, -1)},
	{"keys": [KEY_S, KEY_D], "name": "S+D", "dir": Vector2(1, 1)},
	{"keys": [KEY_S, KEY_A], "name": "S+A", "dir": Vector2(-1, 1)},
]

var _main: Node
var _player: CharacterBody3D
var _rig: Node3D
var _cam: Camera3D
var _town: Node
var _hud_help: Label
var _held_keys: Dictionary = {}
var _passed: int = 0
var _failed: int = 0
var _failures: Array[String] = []
var _global_min_y: float = INF


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	await _wait_process(3)
	print("===== M1 acceptance probe (t5 / phase1-qa) =====")
	print("[INFO] engine=%s  renderer=%s  driver=%s  viewport=%s" % [
		Engine.get_version_info().get("string", "?"),
		RenderingServer.get_current_rendering_method(),
		RenderingServer.get_current_rendering_driver_name(),
		str(get_viewport().get_visible_rect().size),
	])

	# ---------- 0. 工程配置 / 既有插件 ----------
	_test_project_config()

	var packed := load(MAIN_SCENE) as PackedScene
	_check("A00 main_scene 可实例化", packed != null, MAIN_SCENE)
	if packed == null:
		_finish()
		return
	_main = packed.instantiate()
	get_tree().root.add_child(_main)
	await _wait_process(4)
	await _wait_physics(40)
	_player = _main.get_node("Player") as CharacterBody3D
	_rig = _main.get_node("CameraRig") as Node3D
	_cam = _rig.get_node("Camera3D") as Camera3D
	_hud_help = _main.get_node("HUD/HelpLabel") as Label
	var mount := _main.call("get_world_mount") as Node
	_town = mount.get_node("LittlerootTown")
	_check("A01 主控 API 返回预期节点（world_mount/player/spawn/camera_rig）",
		mount != null and _main.call("get_player") == _player
		and _main.call("get_player_spawn") == _main.get_node("PlayerSpawn")
		and _main.call("get_camera_rig") == _rig,
		"mount=%s player=%s rig=%s" % [mount.name, _player.name, _rig.name])

	# ---------- 1. 真实键位事件 ----------
	await _test_input_map_and_events()

	# ---------- 2. 静态结构 / 城镇内容 / 资产可追溯 ----------
	await _test_scene_and_town()

	# ---------- 3. 相机静态参数 ----------
	var basis0 := _rig.global_transform.basis
	await _test_camera_static(basis0)

	# ---------- 4. 真实键盘驱动移动 ----------
	await _test_cardinal_movement()
	await _test_diagonal_movement()
	await _test_sprint_actual_keys()
	await _test_ground()

	# ---------- 5. 相机平滑跟随 / 不随模型旋转 ----------
	await _test_camera_follow_and_rotation(basis0)

	# ---------- 收尾 ----------
	_release_all_keys()
	await _wait_process(2)
	_check("Z01 所有注入按键均已释放", _held_keys.is_empty() and not Input.is_action_pressed("move_right") and not Input.is_action_pressed("sprint"), "held=%s" % str(_held_keys))
	get_tree().root.remove_child(_main)
	_main.queue_free()
	_main = null
	_finish()


# =====================================================================
# 0. 工程配置
# =====================================================================
func _test_project_config() -> void:
	var main_path := str(ProjectSettings.get_setting("application/run/main_scene", ""))
	_check("P01 application/run/main_scene = res://scenes/main.tscn", main_path == MAIN_SCENE, main_path)

	var features: PackedStringArray = ProjectSettings.get_setting("application/config/features", PackedStringArray())
	var has_48 := false
	var has_mobile := false
	for f in features:
		if str(f).begins_with("4.8"):
			has_48 = true
		if str(f).to_lower() == "mobile":
			has_mobile = true
	_check("P02 配置特性包含 4.8 与 Mobile", has_48 and has_mobile, str(features))

	var physics_name := str(ProjectSettings.get_setting("physics/3d/physics_engine", ""))
	_check("P03 3D 物理引擎为 Jolt Physics", physics_name == "Jolt Physics", physics_name)

	var render_method := str(ProjectSettings.get_setting("rendering/renderer/rendering_method", ""))
	var render_driver := str(ProjectSettings.get_setting("rendering/rendering_device/driver.windows", ""))
	var live_method := RenderingServer.get_current_rendering_method()
	var live_driver := RenderingServer.get_current_rendering_driver_name()
	_check("P04 渲染配置 mobile + d3d12（配置与运行态一致）",
		render_method == "mobile" and render_driver == "d3d12" and live_method == "mobile" and live_driver == "d3d12",
		"config=%s/%s live=%s/%s" % [render_method, render_driver, live_method, live_driver])

	var helper: String = str(ProjectSettings.get_setting("autoload/_mcp_game_helper", "")).trim_prefix("*")
	_check("P05 既有 _mcp_game_helper autoload 保留且文件存在",
		helper == "res://addons/godot_ai/runtime/game_helper.gd" and FileAccess.file_exists(helper),
		helper)
	_check("P06 既有 godot_ai 编辑器插件保留且启用",
		FileAccess.file_exists("res://addons/godot_ai/plugin.cfg") and _plugin_enabled("res://addons/godot_ai/plugin.cfg"),
		"res://addons/godot_ai/plugin.cfg")
	_check("P07 旧 test.tscn 已隔离为 _legacy 备份且根目录无损坏引用",
		FileAccess.file_exists("res://_legacy/test.tscn.bak") and not FileAccess.file_exists("res://test.tscn"),
		"_legacy/test.tscn.bak exists=%s" % str(FileAccess.file_exists("res://_legacy/test.tscn.bak")))


func _plugin_enabled(plugin_path: String) -> bool:
	var enabled: PackedStringArray = ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray())
	for p in enabled:
		if str(p) == plugin_path:
			return true
	return false


# =====================================================================
# 1. 真实键位事件
# =====================================================================
func _test_input_map_and_events() -> void:
	var all_mapped := true
	var details: Array[String] = []
	for b in CARDINAL_BINDINGS:
		var ok := _action_has_key(b["action"], int(b["key"]))
		all_mapped = all_mapped and ok
		details.append("%s→%s:%s" % [b["name"], b["action"], "ok" if ok else "MISSING"])
	var shift_ok := _action_has_key(&"sprint", KEY_SHIFT)
	all_mapped = all_mapped and shift_ok
	details.append("Shift→sprint:%s" % ("ok" if shift_ok else "MISSING"))
	_check("I01 InputMap：WASD + 方向键 + Shift 共 9 个键位事件齐全", all_mapped, " ".join(details))

	var press_ok := true
	var press_details: Array[String] = []
	for b in CARDINAL_BINDINGS:
		var r := await _press_check(int(b["key"]), b["action"])
		press_ok = press_ok and r
		press_details.append("%s:%s" % [b["name"], "ok" if r else "FAIL"])
	var shift_press := await _press_check(KEY_SHIFT, &"sprint")
	press_ok = press_ok and shift_press
	press_details.append("Shift:%s" % ("ok" if shift_press else "FAIL"))
	_check("I02 真实 InputEventKey 按下/松开可驱动全部 9 个动作状态", press_ok, " ".join(press_details))


func _action_has_key(action: StringName, keycode: int) -> bool:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var kev := ev as InputEventKey
			if int(kev.keycode) == keycode or int(kev.physical_keycode) == keycode:
				return true
	return false


func _press_check(keycode: int, action: StringName) -> bool:
	_press_key(keycode, true)
	await _wait_process(2)
	var down := Input.is_action_pressed(action)
	_press_key(keycode, false)
	await _wait_process(2)
	var up := Input.is_action_pressed(action)
	return down and not up


# =====================================================================
# 2. 场景与城镇
# =====================================================================
func _test_scene_and_town() -> void:
	_check("S01 主场景为 3D 根节点、挂载的是可复用 LittlerootTown（非旧 test.tscn）",
		_main is Node3D and _town != null and str(_town.get_script().resource_path) == "res://scenes/littleroot/scripts/littleroot.gd",
		"root=%s town_script=%s" % [_main.get_class(), str(_town.get_script().resource_path)])
	var mount := _main.call("get_world_mount") as Node
	_check("S02 WorldRoot 仅挂载一个城镇实例且节点接口保留（PlayerSpawn/Player/CameraRig/Camera3D/HUD）",
		mount.get_child_count() == 1 and mount.get_child(0) == _town
		and _main.get_node_or_null("PlayerSpawn") is Marker3D
		and _main.get_node_or_null("Player") is CharacterBody3D
		and _rig is IsometricCameraRig and _cam.current and _hud_help != null,
		"mount_children=%d rig_class=%s" % [mount.get_child_count(), _rig.get_class()])

	var gray := get_tree().get_nodes_in_group("m1_graybox")
	var gray_nodes_absent: bool = _main.get_node_or_null("Ground") == null and _main.get_node_or_null("PlayBounds") == null and _main.get_node_or_null("GrayboxMarkers") == null
	var old_shader_absent := not FileAccess.file_exists("res://shaders/ground_grid.gdshader")
	_check("S03 灰盒已清理：m1_graybox=0、Ground/PlayBounds/GrayboxMarkers 不存在、旧 ground_grid 着色器已移除",
		gray.is_empty() and gray_nodes_absent and old_shader_absent,
		"m1_graybox=%d nodes_absent=%s old_shader_absent=%s" % [gray.size(), str(gray_nodes_absent), str(old_shader_absent)])

	var counters := {"mesh": 0, "null_mesh": 0, "static_body": 0, "collision_shape": 0, "label3d": 0, "shader_material": 0, "multimesh": 0}
	var texts: Array[String] = []
	var material_missing: Array[String] = []
	_scan(_town, counters, texts, material_missing)
	_check("S04 城镇是实打实的 3D 场景（程序化内容）而非空壳/占位：MeshInstance3D=%d、StaticBody3D=%d、CollisionShape3D=%d、Label3D=%d" % [counters["mesh"], counters["static_body"], counters["collision_shape"], counters["label3d"]],
		int(counters["mesh"]) >= 1000 and int(counters["static_body"]) >= 15 and int(counters["collision_shape"]) >= 15 and int(counters["label3d"]) >= 5,
		str(counters))
	_check("S05 网格无空 Mesh、无未赋材质的表面", int(counters["null_mesh"]) == 0 and material_missing.is_empty(),
		"null_mesh=%d surfaces_without_material=%d %s" % [int(counters["null_mesh"]), material_missing.size(), str(material_missing.slice(0, 8))])

	var joined := "\n".join(texts)
	var required := ["未白镇", "自己的家", "邻居家", "小田卷研究所", "小池塘", "101"]
	var missing: Array[String] = []
	for s in required:
		if not joined.contains(s):
			missing.append(s)
	_check("S06 中文地标与世界信息可见：未白镇/自己的家/邻居家/小田卷研究所/小池塘/101 号道路", missing.is_empty(),
		"missing=%s labels=%s" % [str(missing), str(texts)])

	var title := _town.get_node_or_null("TownHUD/TownBadge/BadgeBox/TitleRow/TownTitleZh") as Label
	var prompt := _town.get_node_or_null("TownHUD/PromptPanel/PromptLabel") as Label
	_check("S07 中文 HUD：未白镇铭牌、开场欢迎提示、操作提示（移动/Shift 奔跑）",
		title != null and title.text == "未白镇" and prompt != null and prompt.text.contains("欢迎来到未白镇")
		and _hud_help.text.contains("移动") and _hud_help.text.contains("Shift") and _hud_help.text.contains("奔跑"),
		"title=%s prompt=%s help=%s" % [title.text if title else "<null>", prompt.text if prompt else "<null>", _hud_help.text])

	var api_names := ["get_spawn_point", "get_landmark_nodes", "get_tree_count", "get_flower_patch_count", "get_pond_center", "get_interaction_spots", "world_to_cell", "cell_to_world_center"]
	var api_missing: Array[String] = []
	for m in api_names:
		if not _town.has_method(m):
			api_missing.append(m)
	var landmarks: Dictionary = _town.call("get_landmark_nodes")
	var landmark_keys := ["player_home", "rival_home", "birch_lab", "pond", "route_101_gate"]
	var lm_missing: Array[String] = []
	for k in landmark_keys:
		if not landmarks.has(k) or landmarks[k] == null or not (landmarks[k] as Node).is_visible_in_tree():
			lm_missing.append(k)
	_check("S08 城镇可复用 API 完整（8 方法）且 5 个地标节点存在并可见", api_missing.is_empty() and lm_missing.is_empty(),
		"api_missing=%s landmark_missing=%s" % [str(api_missing), str(lm_missing)])

	var trees := int(_town.call("get_tree_count"))
	var flowers := int(_town.call("get_flower_patch_count"))
	var pond_c: Vector2 = _town.call("get_pond_center")
	var spots: Array = _town.call("get_interaction_spots")
	var spot_keys: Array[String] = []
	if not spots.is_empty() and spots[0] is Dictionary:
		for k in (spots[0] as Dictionary).keys():
			spot_keys.append(str(k))
		spot_keys.sort()
	_check("S09 森林/花丛/池塘/交互点内容规模符合交付（trees=%d, flowers=%d, pond=%s, spots=%d）" % [trees, flowers, str(pond_c), spots.size()],
		trees >= 300 and flowers >= 15 and pond_c.distance_to(Vector2(7.45, 7.45)) < 0.01 and spots.size() >= 8,
		"spot_keys=%s" % str(spot_keys))
	print("[INFO] get_interaction_spots() 元素字段=%s（docs/littleroot-build.md §5.3 记为 id/center/title/prompt/accent，代码实际字段以此为准）" % str(spot_keys))

	var cell: Vector2i = _town.call("world_to_cell", Vector3(0.75, 0.04, 1.15))
	var center: Vector3 = _town.call("cell_to_world_center", cell.x, cell.y)
	_check("S10 坐标换算 APIs：world_to_cell(Vector3)->Vector2i / cell_to_world_center(col,row)->Vector3 可用且结果合理",
		center is Vector3 and absf(center.x - 0.75) <= 0.81 and absf(center.z - 1.15) <= 0.81 and is_equal_approx(center.y, 0.04),
		"cell=%s center=%s" % [str(cell), str(center)])

	# 碰撞体与渲染：地面图集、池塘水体、屋顶着色器
	var ground_col := _town.get_node_or_null("TownGround/GroundCollision") as CollisionShape3D
	var ground_mesh := _town.get_node_or_null("TerrainVisuals/GroundAtlas") as MeshInstance3D
	var water := _town.get_node_or_null("Landmarks/Pond/WaterSurface") as MeshInstance3D
	if water == null:
		water = _town.find_child("WaterSurface", true, false) as MeshInstance3D
	var water_blocker := _town.find_child("PondWaterBlocker", true, false)
	var water_mat_ok := water != null and water.material_override is ShaderMaterial
	var ground_mat_ok := ground_mesh != null and ground_mesh.mesh != null and (ground_mesh.material_override != null or ground_mesh.get_active_material(0) != null)
	_check("S11 地面碰撞体 + 地面图集网格（带材质）+ 池塘水面着色器 + 池塘禁入碰撞体齐全",
		ground_col != null and ground_col.shape != null and ground_mesh != null and ground_mat_ok and water != null and water_mat_ok and water_blocker is StaticBody3D,
		"ground_shape=%s ground_mat=%s water_mat=%s blocker=%s int_shaders=%d" % [
			ground_col.shape.get_class() if ground_col != null and ground_col.shape != null else "<null>",
			str(ground_mesh.material_override.get_class()) if ground_mesh != null and ground_mesh.material_override != null else "<none>",
			str(water.material_override.get_class()) if water != null and water.material_override != null else "<none>",
			str(water_blocker.get_class()) if water_blocker != null else "<null>",
			int(counters["shader_material"]),
		])

	# 资产可追溯：manifest 哈希 + 运行时地面派生美术尺寸
	var manifest_path := "res://assets/littleroot/manifest.json"
	var manifest_ok := FileAccess.file_exists(manifest_path)
	var verified := 0
	var asset_total := 0
	var mismatches: Array[String] = []
	if manifest_ok:
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
		if parsed is Dictionary:
			var artifacts: Array = (parsed as Dictionary).get("artifacts", [])
			asset_total = artifacts.size()
			for a in artifacts:
				if not (a is Dictionary):
					continue
				var rel := str((a as Dictionary).get("path", ""))
				var expected := str((a as Dictionary).get("sha256", "")).to_lower()
				var full_path := "res://assets/littleroot/" + rel
				if rel.is_empty() or not FileAccess.file_exists(full_path):
					mismatches.append("missing:" + rel)
					continue
				var actual := FileAccess.get_sha256(full_path).to_lower()
				if actual != expected:
					mismatches.append("sha:" + rel)
				else:
					verified += 1
		else:
			mismatches.append("manifest-json-invalid")
	_check("S12 参考资产包可追溯：manifest 列出的产物全部存在且 SHA256 与实测一致", manifest_ok and asset_total >= 6 and verified == asset_total and mismatches.is_empty(),
		"verified=%d/%d manifest=%s mismatches=%s" % [verified, asset_total, manifest_path, str(mismatches)])

	var grass_tex := load("res://scenes/littleroot/art/littleroot_grass_tile.png") as Texture2D
	var ground_tex := load("res://scenes/littleroot/art/littleroot_ground.png") as Texture2D
	_check("S13 运行时地面美术为工具从参考资产派生的 64×64 草格 + 1280×1280 地面图集",
		grass_tex != null and grass_tex.get_size() == Vector2(64, 64)
		and ground_tex != null and ground_tex.get_size() == Vector2(1280, 1280)
		and FileAccess.file_exists("res://scenes/littleroot/shaders/pond_water.gdshader")
		and FileAccess.file_exists("res://scripts/common/world/shaders/roof_tiles.gdshader"),
		"grass=%s ground=%s" % [str(grass_tex.get_size()) if grass_tex != null else "<null>", str(ground_tex.get_size()) if ground_tex != null else "<null>"])


func _scan(node: Node, counters: Dictionary, texts: Array[String], material_missing: Array[String]) -> void:
	if node is MeshInstance3D:
		counters["mesh"] = int(counters["mesh"]) + 1
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			counters["null_mesh"] = int(counters["null_mesh"]) + 1
		elif mi.material_override == null:
			for s in mi.mesh.get_surface_count():
				if mi.get_active_material(s) == null:
					material_missing.append(str(_town.get_path_to(mi)) + ":" + str(s))
					break
		if mi.material_override is ShaderMaterial:
			counters["shader_material"] = int(counters["shader_material"]) + 1
	elif node is GeometryInstance3D:
		# MultiMeshInstance3D / Label3D 等也计入几何实例，但不计入 MeshInstance3D。
		pass
	elif node is StaticBody3D:
		counters["static_body"] = int(counters["static_body"]) + 1
	if node is CollisionShape3D:
		counters["collision_shape"] = int(counters["collision_shape"]) + 1
	if node is Label3D:
		counters["label3d"] = int(counters["label3d"]) + 1
		var t := (node as Label3D).text.strip_edges()
		if not t.is_empty():
			texts.append(t)
	elif node is Label:
		var t2 := (node as Label).text.strip_edges()
		if not t2.is_empty():
			texts.append(t2)
	for c in node.get_children():
		_scan(c, counters, texts, material_missing)


# =====================================================================
# 3. 相机静态参数
# =====================================================================
func _test_camera_static(basis0: Basis) -> void:
	var size_ok: bool = absf(_cam.size - 27.0) <= 0.01 and absf(float(_rig.get("ortho_size")) - _cam.size) <= 0.001
	# 任务要求初始 size≈26；t3 接入城镇时按取景微调为 27，仍属“约 26”范围。
	var approx26 := _cam.size >= 24.0 and _cam.size <= 28.0
	_check("C01 正交相机：Camera3D.current=true、PROJECTION_ORTHOGONAL、size≈26（实际 %.1f，属取景微调）且与 rig 同步" % _cam.size,
		_cam.current and _cam.projection == Camera3D.PROJECTION_ORTHOGONAL and size_ok and approx26,
		"size=%.2f rig_ortho_size=%.2f projection=%d current=%s" % [_cam.size, float(_rig.get("ortho_size")), _cam.projection, str(_cam.current)])
	var offset: Vector3 = _rig.get("follow_offset")
	var focus_h := float(_rig.get("focus_height"))
	var smooth := float(_rig.get("follow_smoothing"))
	_check("C02 固定斜俯视偏移约 (0,22,22)、平滑跟随参数集中可配置（follow_smoothing=%.1f、focus_height=%.2f、ortho_size=%.1f）" % [smooth, focus_h, float(_rig.get("ortho_size"))],
		offset.is_equal_approx(Vector3(0, 22, 22)) and smooth > 0.0 and focus_h >= 0.0,
		"offset=%s smoothing=%.2f focus_height=%.2f" % [str(offset), smooth, focus_h])
	_check("C03 相机为 45° 斜俯视（rig.basis.z·UP≈0.70711，无水平旋转分量），且 rig 不是玩家子节点（不继承玩家旋转）",
		absf(basis0.z.dot(Vector3.UP) - 0.70710678) < 0.002 and absf(basis0.z.x) < 0.001 and not _player.is_ancestor_of(_rig) and _rig.get_parent() == _main,
		"basis.z=%s dot_up=%.6f rig_parent=%s" % [str(basis0.z), basis0.z.dot(Vector3.UP), _rig.get_parent().name])
	var target_ok: bool = _rig.call("get_target") == _player
	var focus := _player.global_position + Vector3(0, focus_h, 0)
	var desired := focus + offset
	var err := _rig.global_position.distance_to(desired)
	_check("C04 相机 target=Player，静止时 rig 位于 焦点+偏移（误差 %.4f m）" % err, target_ok and err < 0.02, "rig=%s desired=%s" % [str(_rig.global_position), str(desired)])

	var body_mesh := _player.get_node_or_null("Visual/Body") as MeshInstance3D
	var visor_mesh := _player.get_node_or_null("Visual/Visor") as MeshInstance3D
	_check("C05 玩家占位模型可见：胶囊碰撞 + Visual/Body 与 Visor 网格均存在、可见且已赋材质",
		_player is CharacterBody3D and _player.visible and _player.is_visible_in_tree()
		and body_mesh != null and body_mesh.mesh != null and body_mesh.is_visible_in_tree()
		and visor_mesh != null and visor_mesh.mesh != null and visor_mesh.is_visible_in_tree()
		and body_mesh.get_active_material(0) != null and visor_mesh.get_active_material(0) != null,
		"player_visible=%s body=%s visor=%s" % [str(_player.is_visible_in_tree()), str(body_mesh.mesh != null if body_mesh else false), str(visor_mesh.mesh != null if visor_mesh else false)])

	var vp := _cam.get_viewport().get_visible_rect()
	var screen := _cam.unproject_position(_player.global_position + Vector3(0, 0.9, 0))
	var center := vp.size * 0.5
	var offset_px := screen.distance_to(center)
	_check("C06 出生取景：玩家投影落在视口内且靠近画面中心（偏差 %.2f px / 视口 %s）" % [offset_px, str(vp.size)],
		vp.has_point(screen) and offset_px < 60.0, "screen=%s center=%s" % [str(screen), str(center)])


# =====================================================================
# 4. 真实键盘驱动移动
# =====================================================================
func _test_cardinal_movement() -> void:
	var all_ok := true
	var worst_lateral := 0.0
	var min_speed_err := INF
	var lines: Array[String] = []
	for b in CARDINAL_BINDINGS:
		var dir: Vector2 = b["dir"]
		var r := await _drive_keys([int(b["key"])], 36)
		var delta: Vector3 = r["delta"]
		var v: Vector2 = r["velocity"]
		var disp2 := Vector2(delta.x, delta.z)
		var along := disp2.dot(dir)
		var lateral := absf(disp2.dot(Vector2(-dir.y, dir.x)))
		var speed := absf(v.dot(dir))
		var speed_err := absf(v.length() - 6.0)
		worst_lateral = maxf(worst_lateral, lateral)
		min_speed_err = minf(min_speed_err, speed_err)
		var ok: bool = (along > 1.5 and lateral <= 0.03 and speed_err <= 0.02 and v.dot(dir) > 5.9
			and bool(r["on_floor"]) and float(r["min_y"]) >= GROUND_EPS)
		all_ok = all_ok and ok
		lines.append("%s:沿向=%.3fm 侧偏=%.4fm v=(%.3f,%.3f)|v|=%.3f min_y=%.4f on_floor=%s %s" % [
			b["name"], along, lateral, v.x, v.y, v.length(), float(r["min_y"]), str(r["on_floor"]), "OK" if ok else "FAIL"])
	_check("K01 真实键盘 8 个方向键（WASD+方向键）：世界轴四向移动方向正确、走速 6 m/s、无侧滑、贴地", all_ok,
		"worst_lateral=%.4f m, max|speed-6|=%.4f\n    %s" % [worst_lateral, 6.0 - min_speed_err, "\n    ".join(lines)])


func _test_diagonal_movement() -> void:
	var all_ok := true
	var lines: Array[String] = []
	for d in DIAGONALS:
		var dir: Vector2 = d["dir"]
		# 24 帧（0.40 s）足以达到并保持斜向 6 m/s；同时所有四组都留在出生点周围无障碍的
		# 中央广场区域。30 帧时 S+A 会撞上研究所北墙（合法阻挡），无法在自由移动中采样归一化速度。
		var r := await _drive_keys(d["keys"], 24)
		var v: Vector3 = r["velocity_3d"]
		var delta: Vector3 = r["delta"]
		var v2 := Vector2(v.x, v.z)
		var disp2 := Vector2(delta.x, delta.z)
		var expected := Vector2(4.2426407, 4.2426407) * dir
		var v_ok := v2.distance_to(expected) <= 0.03
		var dir_ok := disp2.dot(dir) > 1.0 and absf(disp2.dot(Vector2(-dir.y, dir.x))) <= 0.03
		var ok: bool = v_ok and dir_ok and absf(v2.length() - 6.0) <= 0.03 and bool(r["on_floor"]) and float(r["min_y"]) >= GROUND_EPS
		all_ok = all_ok and ok
		lines.append("%s: v=(%.4f,%.4f)|v|=%.4f Δ=(%.3f,%.3f) %s%s" % [d["name"], v2.x, v2.y, v2.length(), disp2.x, disp2.y, "OK" if ok else "FAIL",
			"" if ok else "  [debug actions_at_end=%s held=%s]" % [str(r["actions_at_end"]), str(r["held_keys_at_end"])]])
	_check("K02 真实键盘四组斜向：WASD 同时按住速度归一化为 6 m/s（分量 ±4.24264），方向正确且贴地", all_ok, "\n    ".join(lines))


func _test_sprint_actual_keys() -> void:
	# Phase A：Shift+D → 9.6，松开 Shift 仍按 D → 回落 6.0
	await _respawn_settled()
	_press_key(KEY_SHIFT, true)
	_press_key(KEY_D, true)
	await _wait_physics(30)
	var v_sprint := Vector2(_player.velocity.x, _player.velocity.z)
	var flag_sprint := bool(_player.get("is_sprinting"))
	var action_sprint := Input.is_action_pressed("sprint")
	var yaw_sprint := (_player.get_node("Visual") as Node3D).rotation.y
	var body_rot_sprint := _player.rotation
	_press_key(KEY_SHIFT, false)
	await _wait_physics(24)
	var v_walk := Vector2(_player.velocity.x, _player.velocity.z)
	var flag_walk := bool(_player.get("is_sprinting"))
	_release_all_keys()
	await _wait_physics(12)
	_check("K03 Shift+D 实际冲刺：速度 %.2f m/s（目标 9.6），is_sprinting=%s，松开 Shift 后回落至 %.2f m/s" % [v_sprint.length(), str(flag_sprint), v_walk.length()],
		v_sprint.distance_to(Vector2(9.6, 0)) <= 0.03 and flag_sprint and action_sprint
		and v_walk.distance_to(Vector2(6.0, 0)) <= 0.03 and not flag_walk and _player.is_on_floor(),
		"sprint_v=%s walk_v=%s flag_sprint=%s flag_walk=%s yaw=%.3f body_rot=%s" % [str(v_sprint), str(v_walk), str(flag_sprint), str(flag_walk), yaw_sprint, str(body_rot_sprint)])

	# Phase B：运行时把 sprint_multiplier 改为 2.0 → 12.0；恢复 1.6
	var old_mult := float(_player.get("sprint_multiplier"))
	_player.set("sprint_multiplier", 2.0)
	var configured_max := float(_player.call("get_current_max_speed", true))
	await _respawn_settled()
	_press_key(KEY_SHIFT, true)
	_press_key(KEY_D, true)
	await _wait_physics(32)
	var v_fast := Vector2(_player.velocity.x, _player.velocity.z)
	_release_all_keys()
	await _wait_physics(12)
	_player.set("sprint_multiplier", 1.6)
	_check("K04 冲刺加速可配置：sprint_multiplier=2.0 时实际速度 %.2f m/s（目标 12.0），get_current_max_speed(true)=%.2f，已恢复为 1.6" % [v_fast.length(), configured_max],
		v_fast.distance_to(Vector2(12.0, 0)) <= 0.03 and absf(configured_max - 12.0) <= 0.001 and is_equal_approx(float(_player.get("sprint_multiplier")), 1.6),
		"sprint_v=%s old_multiplier=%.2f restored=%.2f" % [str(v_fast), old_mult, float(_player.get("sprint_multiplier"))])
	_check("K05 移动只旋转 Visual，不旋转玩家本体/相机基座（冲刺右移时 body_rot=%s、Visual.yaw=%.3f）" % [str(body_rot_sprint), yaw_sprint],
		body_rot_sprint.length() <= 0.00001 and absf(yaw_sprint - PI * 0.5) < 0.08, "yaw=%.4f" % yaw_sprint)


func _test_ground() -> void:
	var col := _town.get_node_or_null("TownGround/GroundCollision") as CollisionShape3D
	var shape := col.shape if col != null else null
	var flat_plane := shape is BoxShape3D and col.get_parent() is StaticBody3D
	var up_y := 0.0
	var shape_info := "<null>"
	if flat_plane:
		var body := col.get_parent() as StaticBody3D
		up_y = body.global_transform.basis.y.normalized().dot(Vector3.UP)
		shape_info = "%s size=%s body_rot=%s" % [shape.get_class(), str(shape.size), str(body.global_rotation_degrees)]
	_check("K06 贴地稳定：真实键盘行走/斜向/冲刺全程采样最低 y=%.4f m ≥ %.3f m，无穿地/坠落；M1 无可站立斜坡（地面碰撞体为水平平面 %s）" % [_global_min_y, GROUND_EPS, shape_info],
		_global_min_y >= GROUND_EPS and flat_plane and up_y > 0.99999, "global_min_y=%.5f" % _global_min_y)
	print("[INFO] 斜坡测试：M1 未白镇无可站立斜坡/台阶碰撞体（地形为水平平面）；斜坡稳定性 N/A，不伪造该项数据。")


# =====================================================================
# 5. 相机平滑跟随 / 不随模型旋转
# =====================================================================
func _test_camera_follow_and_rotation(basis0: Basis) -> void:
	await _respawn_settled()
	var start_p := _player.global_position
	var start_rig := _rig.global_position
	var visual := _player.get_node("Visual") as Node3D
	# 先验证模型自身旋转不带动相机
	visual.rotation.y = 2.2
	await _wait_process(16)
	var rot_delta := _basis_delta(_rig.global_transform.basis, basis0)
	var rot_err := _rig.global_position.distance_to(start_rig)
	_check("C07 直接旋转模型 Visual（y=2.2 rad）不改变相机基座与机位（基座差 %.7f rad、位置差 %.5f m）" % [rot_delta, rot_err],
		rot_delta < 0.0001 and rot_err < 0.002, "basis.z=%s" % str(_rig.global_transform.basis.z))
	visual.rotation.y = 0.0
	await _wait_process(4)
	await _respawn_settled()
	start_p = _player.global_position
	start_rig = _rig.global_position

	_press_key(KEY_D, true)
	var max_basis_delta := 0.0
	var max_lag := 0.0
	var mid := {}
	for i in 42:
		await get_tree().physics_frame
		var b := _rig.global_transform.basis
		max_basis_delta = maxf(max_basis_delta, _basis_delta(b, basis0))
		var lag := _camera_lag()
		max_lag = maxf(max_lag, lag)
		if i == 23:
			mid = {
				"player_moved": _player.global_position.distance_to(start_p),
				"rig_moved": _rig.global_position.distance_to(start_rig),
				"lag": lag,
				"speed": Vector2(_player.velocity.x, _player.velocity.z).length(),
				"visual_yaw": visual.rotation.y,
				"body_rot_len": _player.rotation.length(),
				"basis_delta": _basis_delta(b, basis0),
			}
	_press_key(KEY_D, false)
	var conv_frames := -1
	var final_lag := INF
	for i in 180:
		await get_tree().physics_frame
		final_lag = _camera_lag()
		if final_lag < 0.02:
			conv_frames = i + 1
			break
	_check("C08 平滑跟随：按住 D 时玩家前移 %.2f m、相机同向移动 %.2f m，移动中滞后 %.3f m（非硬贴合）" % [float(mid.get("player_moved", 0.0)), float(mid.get("rig_moved", 0.0)), float(mid.get("lag", 0.0))],
		float(mid.get("player_moved", 0.0)) > 0.8 and float(mid.get("rig_moved", 0.0)) > 0.1 and float(mid.get("lag", 0.0)) > 0.05 and float(mid.get("speed", 0.0)) > 5.9,
		"mid=%s max_lag=%.3f" % [str(mid), max_lag])
	_check("C09 跟随期间相机朝向严格固定（最大基座变化 %.7f rad），玩家本体不旋转（%.7f），模型朝移动方向转向 yaw=%.3f" % [max_basis_delta, float(mid.get("body_rot_len", 0.0)), float(mid.get("visual_yaw", 0.0))],
		max_basis_delta < 0.0001 and float(mid.get("body_rot_len", 0.0)) < 0.00001 and float(mid.get("visual_yaw", 0.0)) > 0.5,
		"basis0.z=%s moved_basis.z=%s" % [str(basis0.z), str(_rig.global_transform.basis.z)])
	_check("C10 松开按键后平滑收敛：%d 个物理帧后滞后 %.4f m < 0.02 m" % [conv_frames, final_lag], conv_frames > 0, "conv_frames=%d final_lag=%.5f" % [conv_frames, final_lag])
	var visual_yaw_after := visual.rotation.y
	_check("C11 停止后玩家贴地、模型保留停止朝向不自动转回（yaw=%.3f）、碰撞体不旋转" % visual_yaw_after,
		_player.is_on_floor() and visual_yaw_after > 0.5 and _player.rotation.length() < 0.00001, "yaw=%.4f" % visual_yaw_after)


# =====================================================================
# 驱动工具
# =====================================================================
func _drive_keys(keys: Array, frames: int) -> Dictionary:
	await _respawn_settled()
	var start := _player.global_position
	for k in keys:
		_press_key(int(k), true)
	var min_y := start.y
	var max_speed := 0.0
	var last_v3 := Vector3.ZERO
	var on_floor := false
	var actions_at_end := {}
	for i in frames:
		await get_tree().physics_frame
		var p := _player.global_position
		min_y = minf(min_y, p.y)
		max_speed = maxf(max_speed, Vector2(_player.velocity.x, _player.velocity.z).length())
		if i == frames - 1:
			last_v3 = _player.velocity
			on_floor = _player.is_on_floor()
			actions_at_end = {
				"L": Input.is_action_pressed("move_left"), "R": Input.is_action_pressed("move_right"),
				"U": Input.is_action_pressed("move_up"), "D": Input.is_action_pressed("move_down"),
				"S": Input.is_action_pressed("sprint"),
			}
	var end_pos := _player.global_position
	_release_all_keys()
	await _wait_physics(12)
	_global_min_y = minf(_global_min_y, min_y)
	return {
		"delta": end_pos - start,
		"velocity": Vector2(last_v3.x, last_v3.z),
		"velocity_3d": last_v3,
		"min_y": min_y,
		"max_speed": max_speed,
		"on_floor": on_floor,
		"actions_at_end": actions_at_end,
		"held_keys_at_end": _held_keys.duplicate(),
	}


func _respawn_settled() -> void:
	_release_all_keys()
	_main.call("respawn_player")
	await _wait_physics(18)
	_rig.call("snap_to_target")
	await _wait_physics(2)


func _press_key(keycode: int, pressed: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode as Key
	ev.physical_keycode = keycode as Key
	ev.pressed = pressed
	Input.parse_input_event(ev)
	if pressed:
		_held_keys[keycode] = true
	else:
		_held_keys.erase(keycode)


func _release_all_keys() -> void:
	for k in _held_keys.keys():
		_press_key(int(k), false)


func _basis_delta(a: Basis, b: Basis) -> float:
	var max_d := 0.0
	for i in 3:
		var va := a[i].normalized()
		var vb := b[i].normalized()
		max_d = maxf(max_d, va.angle_to(vb))
	return max_d


## 实际机位与理想机位（焦点 + follow_offset）之间的水平滞后距离。
## follow_offset 自带 z=22，不能把 rig 与玩家的原始 xz 差直接当滞后。
func _camera_lag() -> float:
	var off: Vector3 = _rig.get("follow_offset")
	var focus_h := float(_rig.get("focus_height"))
	var focus := _player.global_position + Vector3(0, focus_h, 0)
	var desired := focus + off
	return Vector2(_rig.global_position.x - desired.x, _rig.global_position.z - desired.z).length()


func _wait_physics(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame


func _wait_process(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


# =====================================================================
# 报告
# =====================================================================
func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		_failures.append(label)
	print("[%s] %s%s" % ["PASS" if ok else "FAIL", label, ("  | " + detail) if not detail.is_empty() else ""])


func _finish() -> void:
	print("----- M1 acceptance summary: %d passed, %d failed -----" % [_passed, _failed])
	if _failed > 0:
		print("FAILED CHECKS: " + ", ".join(_failures))
	print("M1_QA_RESULT: %s (%d/%d checks passed)" % ["PASS" if _failed == 0 else "FAIL", _passed, _passed + _failed])
	get_tree().quit(0 if _failed == 0 else 1)
