extends Node
## M1 / t3 未白镇场景验收测试。
## 直接实例化真实主场景，通过 InputMap 动作驱动 CharacterBody3D + Jolt 物理，
## 验证地标可达、建筑/树木/池塘/边界碰撞、出生点和 HUD 上下文提示。

var _main: Node
var _town: Node3D
var _player: CharacterBody3D
var _passed: int = 0
var _failed: int = 0
var _failures: Array[String] = []
var _checks: Array[String] = []


func _ready() -> void:
	call_deferred("_run")


func _check(title: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passed += 1
		print("  PASS  ", title, "" if detail == "" else "  [" + detail + "]")
	else:
		_failed += 1
		_failures.append(title)
		print("  FAIL  ", title, "" if detail == "" else "  [" + detail + "]")
	_checks.append(title)


func _release_all() -> void:
	for action in ["move_left", "move_right", "move_up", "move_down", "sprint"]:
		if Input.is_action_pressed(action):
			Input.action_release(action)


func _wait_physics(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame


func _wait_process(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


func _flat(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)


func _place_player(pos: Vector2, y: float = 0.08) -> void:
	_release_all()
	_player.velocity = Vector3.ZERO
	_player.global_position = Vector3(pos.x, y, pos.y)
	_player.reset_physics_interpolation()
	await _wait_physics(10)


func _horizontal_speed() -> float:
	return Vector2(_player.velocity.x, _player.velocity.z).length()


## 用真实输入动作沿 8 方向转向并走到目标点；远距离按住冲刺，接近目标时
## 松开冲刺、停止输入，让 PlayerController 自己的减速逻辑把角色停稳。
func _walk_to(target: Vector2, label: String, max_frames: int = 1100) -> Dictionary:
	var frames := 0
	var peak_speed := 0.0
	var min_y := INF
	var did_sprint := false
	while frames < max_frames:
		var pos3: Vector3 = _player.global_position
		var dx: float = target.x - pos3.x
		var dz: float = target.y - pos3.z
		var dist: float = sqrt(dx * dx + dz * dz)
		if dist <= 0.56:
			_release_all()
			break
		_release_all()
		if dx > 0.085:
			Input.action_press("move_right")
		elif dx < -0.085:
			Input.action_press("move_left")
		if dz > 0.085:
			Input.action_press("move_down")
		elif dz < -0.085:
			Input.action_press("move_up")
		if dist > 1.85:
			Input.action_press("sprint")
			did_sprint = true
		await get_tree().physics_frame
		frames += 1
		peak_speed = maxf(peak_speed, _horizontal_speed())
		min_y = minf(min_y, _player.global_position.y)
	_release_all()
	# Brake to rest using the controller's own deceleration (no teleport).
	var brake_frames := 0
	while brake_frames < 80 and _horizontal_speed() > 0.05:
		await get_tree().physics_frame
		frames += 1
		brake_frames += 1
		min_y = minf(min_y, _player.global_position.y)
	await _wait_physics(4)
	var final: Vector3 = _player.global_position
	var miss: float = Vector2(final.x, final.z).distance_to(target)
	print("        walk→%s: final=(%.3f, %.3f, %.3f) miss=%.3f m frames=%d peak=%.2f m/s sprint=%s" % [label, final.x, final.y, final.z, miss, frames, peak_speed, str(did_sprint)])
	return {
		"final": final,
		"miss": miss,
		"frames": frames,
		"peak_speed": peak_speed,
		"did_sprint": did_sprint,
		"min_y": min_y,
		"timeout": frames >= max_frames,
	}


## 从给定起点按住一个方向键若干物理帧，再松键停稳。用于撞墙/树/水岸/边界测试。
func _drive(action: String, frames: int, use_sprint: bool = false) -> Dictionary:
	_release_all()
	Input.action_press(action)
	if use_sprint:
		Input.action_press("sprint")
	var peak := 0.0
	var min_y := INF
	var max_speed_at_end := 0.0
	for i in frames:
		await get_tree().physics_frame
		peak = maxf(peak, _horizontal_speed())
		min_y = minf(min_y, _player.global_position.y)
		max_speed_at_end = _horizontal_speed()
	_release_all()
	var brake := 0
	while brake < 50 and _horizontal_speed() > 0.05:
		await get_tree().physics_frame
		brake += 1
	await _wait_physics(4)
	return {"final": _player.global_position, "peak": peak, "min_y": min_y}


func _count_meshes(node: Node) -> int:
	var total := 0
	if node is MeshInstance3D:
		total += 1
	for child in node.get_children():
		total += _count_meshes(child)
	return total


func _run() -> void:
	print("===== Littleroot Town (t3) smoke: real physics exploration =====")
	var packed := load("res://scenes/main.tscn") as PackedScene
	if packed == null:
		_check("主场景 res://scenes/main.tscn 可加载", false)
		_finish()
		return
	_main = packed.instantiate()
	get_tree().root.add_child(_main)
	await _wait_process(3)
	await _wait_physics(35)

	_player = _main.get_player() as CharacterBody3D
	_town = _main.get_world_mount().get_node_or_null("LittlerootTown") as Node3D
	_check("主场景已通过 t1 的 WorldRoot 挂载 LittlerootTown", _town != null and _town.get_parent() == _main.get_world_mount(), "WorldRoot children=%d" % _main.get_world_mount().get_child_count())
	_check("玩家仍为 t1 PlayerController（未替换基线控制器）", _player != null and _player.get_script() != null and String(_player.get_script().resource_path) == "res://scripts/player_controller.gd")
	_check("玩家出生在主场景设定的镇中心出生点并落在地面上", _player.is_on_floor() and absf(_player.global_position.y - 0.04) <= 0.03 and _flat(_player.global_position).distance_to(Vector2(0.75, 1.15)) <= 0.03, "pos=%s on_floor=%s" % [str(_player.global_position), str(_player.is_on_floor())])

	# ---------- 场景内容与接口 ----------
	var landmarks: Dictionary = _town.get_landmark_nodes()
	var home := landmarks.get("player_home") as Node3D
	var rival := landmarks.get("rival_home") as Node3D
	var lab := landmarks.get("birch_lab") as Node3D
	var pond := landmarks.get("pond") as Node3D
	var gate := landmarks.get("route_101_gate") as Node3D
	_check("地标接口齐全：自己家/邻居家/小田卷研究所/池塘/101号道路门", home != null and rival != null and lab != null and pond != null and gate != null)
	_check("地标位置遵循参考地图拓扑（两屋在北、研究所在西南、北侧出口居中）", home.position.distance_to(Vector3(-8.8, 0.05, -4.9)) <= 0.02 and rival.position.distance_to(Vector3(8.8, 0.05, -4.9)) <= 0.02 and lab.position.distance_to(Vector3(-5.6, 0.05, 7.2)) <= 0.02 and gate.position.distance_to(Vector3(1.6, 0.05, -13.05)) <= 0.02, "home=%s rival=%s lab=%s gate=%s" % [str(home.position), str(rival.position), str(lab.position), str(gate.position)])
	_check("地图接口：20×20 元格与 1.6 m 世界尺度可逆换算", _town.world_to_cell(_town.cell_to_world_center(0, 0)) == Vector2i(0, 0) and _town.world_to_cell(_town.cell_to_world_center(19, 19)) == Vector2i(19, 19) and _town.world_to_cell(_town.cell_to_world_center(10, 10)) == Vector2i(10, 10) and _town.cell_to_world_center(19, 19).distance_to(Vector3(15.2, 0.04, 15.2)) <= 0.001)
	var tree_count: int = _town.get_tree_count()
	var flower_count: int = _town.get_flower_patch_count()
	_check("植被已生成：参考树 + 外圈森林与 18 处参考花圃", tree_count >= 80 and flower_count == 18, "trees=%d flower_patches=%d" % [tree_count, flower_count])
	var meshes := _count_meshes(_town)
	_check("场景为有内容的 3D 场景而非空地面（程序化低模网格）", meshes >= 350, "MeshInstance3D=%d" % meshes)
	_check("地面/草坪裙边/地面图集/三栋建筑/池塘视觉/碰撞节点齐全",
		_town.get_node_or_null("TownGround/GroundCollision") is CollisionShape3D
		and _town.get_node_or_null("TerrainVisuals/GrassApron") is MeshInstance3D
		and _town.get_node_or_null("TerrainVisuals/GroundAtlas") is MeshInstance3D
		and home.get_node_or_null("Collision/HouseBodyShape") is CollisionShape3D
		and rival.get_node_or_null("Collision/HouseBodyShape") is CollisionShape3D
		and lab.get_node_or_null("Collision/LabBodyShape") is CollisionShape3D
		and lab.get_node_or_null("RoofVentilator") is Node3D
		and pond.get_node_or_null("PondWaterBlocker") is StaticBody3D
		and pond.get_node_or_null("WaterSurface") is MeshInstance3D)
	_check("HUD 就绪：未白镇铭牌与开场提示可见", _town.get_node_or_null("TownHUD/TownBadge/BadgeBox/TitleRow/TownTitleZh") is Label and (_town.get_node("TownHUD/TownBadge/BadgeBox/TitleRow/TownTitleZh") as Label).text == "未白镇" and _town.get_node_or_null("TownHUD/PromptPanel/PromptLabel") is Label, "title=%s" % (_town.get_node("TownHUD/TownBadge/BadgeBox/TitleRow/TownTitleZh") as Label).text)
	var prompt_label := _town.get_node("TownHUD/PromptPanel/PromptLabel") as Label
	_check("开场上下文提示显示欢迎语", prompt_label.text.contains("欢迎来到未白镇"), "prompt=%s" % prompt_label.text)

	# ---------- 1. 真实输入：从出生点走到自己家门口 ----------
	var r1 := await _walk_to(Vector2(-7.15, -1.15), "PlayerHome doorstep")
	_check("可达性①：从出生点真实行走/冲刺到自己家门口（交互半径内）", not r1["timeout"] and r1["miss"] <= 0.75 and r1["miss"] + 0.01 >= _flat(_player.global_position).distance_to(Vector2(-7.15, -1.15)), "miss=%.3f m, frames=%d" % [r1["miss"], r1["frames"]])
	_check("冲刺输入在真实探索中生效（峰值速度 > 步行 6 m/s）", bool(r1["did_sprint"]) and float(r1["peak_speed"]) > 7.5, "peak=%.2f m/s" % r1["peak_speed"])
	_check("行走过程始终贴地且无掉落", float(r1["min_y"]) >= 0.0 and absf((r1["final"] as Vector3).y - 0.04) <= 0.03, "min_y=%.4f final_y=%.4f" % [r1["min_y"], (r1["final"] as Vector3).y])
	await _wait_process(4)
	_check("到达自己家门口时上下文提示切换为“自己的家”", prompt_label.text.contains("自己的家"), "prompt=%s" % prompt_label.text)

	# ---------- 2. 真实输入：回中心后走到邻居家 ----------
	_player.respawn()
	await _wait_physics(24)
	var r2 := await _walk_to(Vector2(7.15, -1.15), "RivalHome doorstep")
	_check("可达性②：从出生点真实走到邻居家门口（交互半径内）", not r2["timeout"] and r2["miss"] <= 0.75 and float(r2["min_y"]) >= 0.0 and absf((r2["final"] as Vector3).y - 0.04) <= 0.03, "miss=%.3f m, final=%s" % [r2["miss"], str(r2["final"])])
	await _wait_process(4)
	_check("到达邻居家门口时上下文提示切换为“邻居家”", prompt_label.text.contains("邻居家"), "prompt=%s" % prompt_label.text)

	# ---------- 3. 真实输入：绕过研究所东侧到正门 ----------
	_player.respawn()
	await _wait_physics(24)
	var r3a := await _walk_to(Vector2(0.95, 12.80), "east side → lab front lane")
	var r3b := await _walk_to(Vector2(-3.90, 12.80), "front lane west")
	var r3c := await _walk_to(Vector2(-3.90, 11.72), "BirchLab doorstep")
	var lab_reached: bool = not r3a["timeout"] and not r3b["timeout"] and not r3c["timeout"] and float(r3c["miss"]) <= 0.65
	_check("可达性③：从出生点沿东侧小径绕行并抵达小田卷研究所正门（不是穿模进入）", lab_reached, "miss=%.3f m, final=%s" % [r3c["miss"], str(r3c["final"])])
	_check("绕行全程贴地、未进入建筑碰撞体", float(r3a["min_y"]) >= 0.0 and float(r3b["min_y"]) >= 0.0 and float(r3c["min_y"]) >= 0.0 and absf((r3c["final"] as Vector3).y - 0.04) <= 0.03)
	await _wait_process(4)
	_check("到达研究所正门时上下文提示切换为“小田卷研究所”", prompt_label.text.contains("小田卷研究所"), "prompt=%s" % prompt_label.text)

	# ---------- 4. 建筑碰撞：从正面按住方向键顶着墙 ----------
	await _place_player(Vector2(-7.0, -0.35))
	var hit_house := await _drive("move_up", 80)
	var hp: Vector3 = hit_house["final"]
	_check("碰撞①自己家墙体阻挡玩家：被挡在正面外墙之外", absf(hp.z - (-1.48)) <= 0.06 and absf(hp.y - 0.04) <= 0.03, "stopped z=%.3f (expected≈-1.480), x=%.3f" % [hp.z, hp.x])
	await _place_player(Vector2(7.0, -0.35))
	var hit_rival := await _drive("move_up", 80)
	var rp: Vector3 = hit_rival["final"]
	_check("碰撞②邻居家墙体阻挡玩家", absf(rp.z - (-1.48)) <= 0.06 and absf(rp.y - 0.04) <= 0.03, "stopped z=%.3f, x=%.3f" % [rp.z, rp.x])
	await _place_player(Vector2(0.95, 7.2))
	var hit_lab := await _drive("move_left", 80)
	var lp: Vector3 = hit_lab["final"]
	_check("碰撞③研究所东墙阻挡玩家，不能横穿大屋顶建筑", absf(lp.x - 0.40) <= 0.06 and absf(lp.y - 0.04) <= 0.03, "stopped x=%.3f (expected≈0.400), z=%.3f" % [lp.x, lp.z])

	# ---------- 5. 树木碰撞 ----------
	await _place_player(Vector2(11.8, 9.6))
	var hit_tree := await _drive("move_right", 90)
	var tp: Vector3 = hit_tree["final"]
	_check("碰撞④参考树有实体树干：玩家被挡在树冠/树干外侧", absf(tp.x - 12.98) <= 0.06 and absf(tp.y - 0.04) <= 0.03, "stopped x=%.3f (tree 14.40 - r1.02 - capsule0.40 = 12.98), z=%.3f" % [tp.x, tp.z])

	# ---------- 6. 小径 → 池塘岸边，不能进入水面 ----------
	_player.respawn()
	await _wait_physics(24)
	var r4 := await _walk_to(Vector2(4.62, 7.45), "pond west shore approach")
	_check("可达性④：从出生点沿东侧小径走到池塘西岸", not r4["timeout"] and r4["miss"] <= 0.40 and float(r4["min_y"]) >= 0.0, "final=%s miss=%.3f" % [str(r4["final"]), r4["miss"]])
	await _wait_process(4)
	_check("池塘岸边触发景观提示", prompt_label.text.contains("小镇池塘"), "prompt=%s" % prompt_label.text)
	# 对齐到池塘正西侧，消除手柄式离散转向留下的横向误差，再由真实输入顶向水面。
	var pc: Vector2 = _town.get_pond_center()
	await _place_player(Vector2(4.62, pc.y))
	var hit_pond := await _drive("move_right", 110, true)
	var pp: Vector3 = hit_pond["final"]
	var water_r := Vector2(2.20, 1.80)
	var water_norm: float = sqrt(pow((pp.x - pc.x) / water_r.x, 2.0) + pow((pp.z - pc.y) / water_r.y, 2.0))
	_check("碰撞⑤向池塘按住右+冲刺仍被水岸阻挡，停在岸边", absf(pp.z - pc.y) <= 0.06 and absf(pp.x - 4.90) <= 0.06 and absf(pp.y - 0.04) <= 0.03, "stopped=(%.3f, %.3f), expected x≈4.900, pond centre=(%.2f, %.2f)" % [pp.x, pp.z, pc.x, pc.y])
	_check("池塘禁入断言：玩家中心始终在水面椭圆之外（归一化半径 > 1）", water_norm > 1.05, "normalized water radius=%.3f (>1 means dry bank)" % water_norm)
	var water_mesh := pond.get_node("WaterSurface") as MeshInstance3D
	_check("池塘真实水位低于岸顶：水面 Mesh 位于岸顶以下、地面以上", water_mesh.position.y > 0.04 and water_mesh.position.y < 0.20, "water local y=%.3f" % water_mesh.position.y)

	# ---------- 7. 四向世界边界 + 北门可通行/门柱实体 ----------
	await _place_player(Vector2(1.6, -11.6))
	var north := await _drive("move_up", 120, true)
	var np: Vector3 = north["final"]
	_check("边界①北：经 101 号道路拱门可走入镇北林缘，但被边界截停（z≈-15.60）", absf(np.z - (-15.6)) <= 0.06 and absf(np.x - 1.6) <= 0.08 and absf(np.y - 0.04) <= 0.03, "north stop=(%.3f, %.3f)" % [np.x, np.z])
	await _place_player(Vector2(0.0, 14.2))
	var south := await _drive("move_down", 120, true)
	var sp: Vector3 = south["final"]
	_check("边界②南：被南侧世界边界截停（z≈15.60），不会掉出地面", absf(sp.z - 15.6) <= 0.06 and absf(sp.y - 0.04) <= 0.03, "south stop=(%.3f, %.3f)" % [sp.x, sp.z])
	await _place_player(Vector2(-14.1, 0.0))
	var west := await _drive("move_left", 120, true)
	var wp: Vector3 = west["final"]
	_check("边界③西：被西侧世界边界截停（x≈-15.60）", absf(wp.x - (-15.6)) <= 0.06 and absf(wp.y - 0.04) <= 0.03, "west stop=(%.3f, %.3f)" % [wp.x, wp.z])
	await _place_player(Vector2(14.1, 0.0))
	var east := await _drive("move_right", 120, true)
	var ep: Vector3 = east["final"]
	_check("边界④东：被东侧世界边界截停（x≈15.60）", absf(ep.x - 15.6) <= 0.06 and absf(ep.y - 0.04) <= 0.03, "east stop=(%.3f, %.3f)" % [ep.x, ep.z])
	await _place_player(Vector2(-0.18, -11.5))
	var post := await _drive("move_up", 80)
	var gp: Vector3 = post["final"]
	var post_stop: float = gate.position.z + 0.58
	_check("北门立柱为实体：撞上门柱时被阻挡、不会穿柱而过", absf(gp.z - post_stop) <= 0.06 and absf(gp.y - 0.04) <= 0.03, "post stop=(%.3f, %.3f), expected z≈%.3f" % [gp.x, gp.z, post_stop])
	var lows := [float(r1["min_y"]), float(r2["min_y"]), float(r3a["min_y"]), float(r3b["min_y"]), float(r3c["min_y"]), float(r4["min_y"]), float(hit_house["min_y"]), float(hit_tree["min_y"]), float(hit_pond["min_y"]), float(north["min_y"]), float(south["min_y"]), float(west["min_y"]), float(east["min_y"])]
	var lowest := INF
	for v in lows:
		lowest = minf(lowest, float(v))
	_check("全程最低脚底高度 ≥ 0.02 m（地面顶面 0.04 m，无穿地/坠落）", lowest >= 0.02, "lowest sampled y=%.4f" % lowest)

	# ---------- 收尾 ----------
	_release_all()
	await _wait_process(2)
	get_tree().root.remove_child(_main)
	_main.queue_free()
	_main = null
	_finish()


func _finish() -> void:
	print("----- Littleroot smoke summary: %d passed, %d failed -----" % [_passed, _failed])
	if _failed > 0:
		print("FAILED CHECKS: " + ", ".join(_failures))
	print("LITTLEROOT_SMOKE_RESULT: %s (%d/%d checks passed)" % ["PASS" if _failed == 0 else "FAIL", _passed, _passed + _failed])
	_release_all()
	get_tree().quit(0 if _failed == 0 else 1)
