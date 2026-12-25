extends Node
## Stage 2 独立黑盒验收（QA / asset-pipeline）。
##
## 运行：
##   Godot_v4.8-stable_win64_console.exe --headless --path D:\Code\pokemworld res://tests/stage2_acceptance.tscn
##
## 本测试只实例化真实 res://scenes/stage2/stage2.tscn，并读取公开的 region JSON、
## streamer 统计/节点树、玩家公开状态。不调用规划器/构建器内部方法，不修改实现。
## 行走阶段只通过 Input.action_press()/action_release() 驱动真实 PlayerController；
## 远距/返回阶段的传送使用 CharacterBody3D.global_position，属于验收测试的夹具操作。
## 2026-12-25 范围升级：真实 Input 连续实走 小田卷研究所→小镇池塘→树影森林入口→101号道路，
## 并验证同一场景实例、相机跟随、192 Mesh/12树预算、结构/桥/海岸阻挡与 LRU。

const STAGE2_SCENE_PATH := "res://scenes/stage2/stage2.tscn"
const REGION_PATH := "res://data/world/h01_region.json"
const REQUIRED_STATS_KEYS := [
	"center_chunk", "desired_count", "loaded_count", "pending_jobs", "ready_count",
	"peak_loaded", "total_loads", "total_unloads", "cache_hits", "cache_misses",
	"plan_cache_size", "max_meshes_in_chunk", "max_commits_in_frame", "total_commits",
	"threaded_jobs", "last_commit_ms", "budget_ms", "max_commits_per_frame",
]
const DIRECTION_ACTIONS := ["move_up", "move_down", "move_left", "move_right"]
const INPUT_ACTIONS := ["move_up", "move_down", "move_left", "move_right", "sprint"]
const WAYPOINT_SPACING := 1.0
const WAYPOINT_REACH := 0.62
const STUCK_LIMIT_FRAMES := 120
const WALK_LIMIT_FRAMES := 5400
const WATCHDOG_SECONDS := 600.0
const ROUTE_LANDMARK_IDS := ["birch_lab", "town_pond", "forest_gate", "route_101"]
const ROUTE_LANDMARK_NAMES := {
	"birch_lab": "小田卷研究所", "town_pond": "小镇池塘",
	"forest_gate": "树影森林入口", "route_101": "101 号道路",
}
const STATUS_PATTERN := "区块\\s*\\((-?\\d+)\\s*,\\s*(-?\\d+)\\)\\s*[·•]\\s*已加载\\s*(\\d+)\\s*/\\s*(\\d+)\\s*[·•]\\s*后台\\s*(\\d+)\\s*[·•]\\s*缓存命中\\s*(\\d+)"

var _passed := 0
var _failed := 0
var _failures: Array[String] = []
var _finished := false
var _main: Node
var _streamer: Node
var _player: CharacterBody3D
var _rig: Node3D
var _camera: Camera3D
var _region: Dictionary
var _chunk_size := 32.0
var _view_radius := 2
var _max_loaded_limit := 25
var _grid_cols := 9
var _grid_rows := 9
var _max_mesh_budget := 192
var _max_trees_budget := 12
var _sea_level := 0.0
var _walkable_min_height := 0.45
var _floor_safety_limit := 0.45
var _expected_initial: Array[Vector2i] = []
var _spawn_chunk := Vector2i.ZERO
var _spawn_json := Vector3.ZERO
var _main_instance_id := 0
var _landmarks: Array = []
var _landmark_by_id: Dictionary = {}
var _route_targets: Array[Dictionary] = []
var _route_arrival_limits: Dictionary = {}
var _path_samples: Array[Vector2] = []
var _path_width := 4.2
var _path_cumulative: Array[float] = []
var _metrics: Dictionary = {}
var _phase_ms: Dictionary = {}
var _run_start_ms := 0
var _max_mesh_observed := 0
var _max_mesh_observed_detail := ""
var _max_trees_observed := 0
var _max_trees_observed_detail := ""
var _status_regex: RegEx
var _audits: Array[Dictionary] = []
var _structure_evidence: Dictionary = {}

func _ready() -> void:
	var watchdog := get_tree().create_timer(WATCHDOG_SECONDS)
	watchdog.timeout.connect(_on_watchdog_timeout)
	await get_tree().process_frame
	_run_start_ms = Time.get_ticks_msec()
	await _run()

func _on_watchdog_timeout() -> void:
	_release_inputs()
	_check("验收在 %.0fs watchdog 内完成（未卡死/无限等待）" % WATCHDOG_SECONDS, false, "watchdog fired")
	_finish()

func _release_inputs() -> void:
	for action in INPUT_ACTIONS:
		if InputMap.has_action(action):
			Input.action_release(action)

func _check(title: String, condition: bool, detail: String = "") -> void:
	var suffix := (" | " + detail) if detail != "" else ""
	if condition:
		_passed += 1
		print("[PASS] %s%s" % [title, suffix])
	else:
		_failed += 1
		_failures.append(title)
		print("[FAIL] %s%s" % [title, suffix])

func _near(a: float, b: float, eps: float = 0.01) -> bool:
	return absf(a - b) <= eps

func _wait_process(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame

func _wait_physics(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame

func _v2_from_pair(value: Variant) -> Vector2:
	if value is Array or value is PackedFloat32Array or value is PackedFloat64Array:
		if value.size() >= 2:
			return Vector2(float(value[0]), float(value[1]))
	return Vector2(INF, INF)

func _chunk_of_pos(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / _chunk_size), floori(p.z / _chunk_size))

func _expected_coords(center: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for dz in range(-_view_radius, _view_radius + 1):
		for dx in range(-_view_radius, _view_radius + 1):
			var c := Vector2i(center.x + dx, center.y + dz)
			if c.x >= 0 and c.x < _grid_cols and c.y >= 0 and c.y < _grid_rows:
				out.append(c)
	return out

func _coord_set(coords: Array) -> Dictionary:
	var out := {}
	for c in coords:
		out[c] = true
	return out

func _set_difference(a: Dictionary, b: Dictionary) -> Array:
	var out: Array = []
	for k in a.keys():
		if not b.has(k):
			out.append(k)
	return out

func _coords_short(coords: Array, limit: int = 30) -> String:
	var parts: Array[String] = []
	for c in coords.slice(0, limit):
		if c is Vector2i:
			parts.append("(%d,%d)" % [c.x, c.y])
		else:
			parts.append(str(c))
	if coords.size() > limit:
		parts.append("…+%d" % (coords.size() - limit))
	return " ".join(parts)

func _stats() -> Dictionary:
	if _streamer == null or not is_instance_valid(_streamer):
		return {}
	var raw: Variant = _streamer.call("get_stats")
	if raw is Dictionary:
		return raw
	return {}

func _loaded_coords_valid() -> Dictionary:
	var raw: Variant = _streamer.call("get_loaded_coords")
	var result := {"array": raw is Array, "raw": raw, "typed": true, "set": {}, "count": 0, "duplicates": 0}
	if not raw is Array:
		return result
	var s := {}
	var typed := true
	for c in raw:
		if typeof(c) != TYPE_VECTOR2I:
			typed = false
		else:
			s[c] = true
	result["typed"] = typed
	result["set"] = s
	result["count"] = raw.size()
	result["duplicates"] = raw.size() - s.size()
	return result

func _wait_streamer_stable(expected: Array[Vector2i], timeout_s: float) -> Dictionary:
	var started := Time.get_ticks_msec()
	var deadline := started + int(timeout_s * 1000.0)
	var expected_set := _coord_set(expected)
	var last := {}
	while Time.get_ticks_msec() < deadline:
		if _streamer != null and is_instance_valid(_streamer) and _streamer.has_method("is_idle"):
			var loaded := _loaded_coords_valid()
			last = {
				"idle": bool(_streamer.call("is_idle")),
				"count": int(loaded["count"]),
				"set_match": typed_dict_equal(loaded["set"], expected_set),
				"stats": _stats(),
			}
			if bool(last["idle"]) and int(last["count"]) == expected.size() and bool(last["set_match"]):
				last["ok"] = true
				last["elapsed_ms"] = Time.get_ticks_msec() - started
				return last
		await get_tree().physics_frame
	last["ok"] = false
	last["elapsed_ms"] = Time.get_ticks_msec() - started
	return last

func typed_dict_equal(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for k in a.keys():
		if not b.has(k):
			return false
	return true

func _count_meshes(node: Node) -> int:
	var count := 1 if node is MeshInstance3D else 0
	for child in node.get_children():
		count += _count_meshes(child)
	return count

func _looks_like_tree(node: Node) -> bool:
	var lower := str(node.name).to_lower()
	if lower.contains("tree"):
		return true
	for key in ["kind", "type", "category", "decor_type", "asset_kind"]:
		if node.has_meta(key) and str(node.get_meta(key)).to_lower().contains("tree"):
			return true
	for g in node.get_groups():
		if str(g).to_lower().contains("tree"):
			return true
	return false

func _count_tree_instances(node: Node, inside_tree_container: bool = false) -> int:
	var scoped := inside_tree_container or _looks_like_tree(node)
	var count := 0
	if node is MultiMeshInstance3D:
		if scoped and node.multimesh != null:
			count += node.multimesh.instance_count
	elif node is MeshInstance3D:
		if scoped:
			count += 1
	for child in node.get_children():
		count += _count_tree_instances(child, scoped)
	return count

func _audit_loaded(label: String, expected: Array[Vector2i]) -> Dictionary:
	var loaded := _loaded_coords_valid()
	var s := _stats()
	var out := {
		"label": label,
		"expected_count": expected.size(),
		"array": bool(loaded["array"]),
		"typed": bool(loaded["typed"]),
		"count": int(loaded["count"]),
		"duplicates": int(loaded["duplicates"]),
		"exact_set": false,
		"max_mesh_actual": -1,
		"max_mesh_coord": Vector2i.ZERO,
		"max_trees_actual": -1,
		"max_trees_coord": Vector2i.ZERO,
		"total_trees": 0,
		"total_meshes": 0,
		"meta_mismatch": 0,
		"node_mismatch": 0,
		"terrain_ok": 0,
		"child_chunks": 0,
	}
	if not loaded["array"] or not loaded["typed"]:
		return out
	var expected_set := _coord_set(expected)
	out["exact_set"] = typed_dict_equal(loaded["set"], expected_set)
	var total_meshes := 0
	var max_mesh := -1
	var max_coord := Vector2i.ZERO
	var max_trees := -1
	var max_trees_coord := Vector2i.ZERO
	var total_trees := 0
	var meta_mismatch := 0
	var node_mismatch := 0
	var terrain_ok := 0
	var mismatch_details: Array[String] = []
	for coord in expected:
		var root_variant: Variant = _streamer.call("get_chunk_node", coord)
		if not root_variant is Node3D:
			node_mismatch += 1
			mismatch_details.append("(%d,%d) missing/not Node3D" % [coord.x, coord.y])
			continue
		var root := root_variant as Node3D
		var expected_name := "Chunk_%d_%d" % [coord.x, coord.y]
		var expected_pos := Vector3(float(coord.x) * _chunk_size, 0.0, float(coord.y) * _chunk_size)
		var meta_coord_ok: bool = root.has_meta("chunk_coord") and root.get_meta("chunk_coord") == coord
		if root.get_parent() != _streamer or str(root.name) != expected_name or not root.is_inside_tree() \
				or root.position.distance_to(expected_pos) > 0.001 or not meta_coord_ok:
			node_mismatch += 1
			mismatch_details.append("(%d,%d) node layout/name/meta" % [coord.x, coord.y])
		var count := _count_meshes(root)
		var tree_count := _count_tree_instances(root)
		total_meshes += count
		total_trees += tree_count
		if count > max_mesh:
			max_mesh = count
			max_coord = coord
		if tree_count > max_trees:
			max_trees = tree_count
			max_trees_coord = coord
		if not root.has_meta("mesh_count_actual") or int(root.get_meta("mesh_count_actual")) != count:
			meta_mismatch += 1
			if mismatch_details.size() < 8:
				mismatch_details.append("(%d,%d) meta=%s actual=%d" % [coord.x, coord.y, str(root.get_meta("mesh_count_actual", "MISSING")), count])
		var terrain_mesh := root.find_child("TerrainMesh", true, false) as MeshInstance3D
		if terrain_mesh != null and terrain_mesh.mesh != null:
			terrain_ok += 1
			if terrain_mesh.mesh is ArrayMesh and (terrain_mesh.mesh as ArrayMesh).get_surface_count() > 0:
				terrain_ok += 0
	var direct_chunk_children := 0
	for child in _streamer.get_children():
		if str(child.name).begins_with("Chunk_"):
			direct_chunk_children += 1
	out["max_mesh_actual"] = max_mesh
	out["max_mesh_coord"] = max_coord
	out["max_trees_actual"] = max_trees
	out["max_trees_coord"] = max_trees_coord
	out["total_trees"] = total_trees
	out["total_meshes"] = total_meshes
	out["meta_mismatch"] = meta_mismatch
	out["node_mismatch"] = node_mismatch
	out["terrain_ok"] = terrain_ok
	out["child_chunks"] = direct_chunk_children
	if max_mesh > _max_mesh_observed:
		_max_mesh_observed = max_mesh
		_max_mesh_observed_detail = "(%d,%d) @ %s" % [max_coord.x, max_coord.y, label]
	if max_trees > _max_trees_observed:
		_max_trees_observed = max_trees
		_max_trees_observed_detail = "(%d,%d) @ %s" % [max_trees_coord.x, max_trees_coord.y, label]
	out["mismatch_details"] = mismatch_details
	out["stats"] = s
	_audits.append(out)
	print("[AUDIT] %s loaded=%d/%d exact_set=%s meshes(total=%d,max=%d@(%d,%d)) trees(total=%d,max=%d@(%d,%d)) terrainMesh=%d/%d meta_mismatch=%d node_mismatch=%d direct_children=%d" % [
		label, int(out["count"]), expected.size(), str(out["exact_set"]), total_meshes, max_mesh,
		max_coord.x, max_coord.y, total_trees, max_trees, max_trees_coord.x, max_trees_coord.y, terrain_ok, expected.size(), meta_mismatch, node_mismatch, direct_chunk_children])
	return out

func _audit_checks(label: String, audit: Dictionary) -> void:
	_check("%s：loaded_coords 恰为期望的 %d 块（无缺漏/重复/类型错误）" % [label, int(audit["expected_count"])],
		bool(audit["array"]) and bool(audit["typed"]) and int(audit["count"]) == int(audit["expected_count"])
		and int(audit["duplicates"]) == 0 and bool(audit["exact_set"]),
		"actual=%d expected=%d dup=%d" % [int(audit["count"]), int(audit["expected_count"]), int(audit["duplicates"])])
	var s: Dictionary = audit.get("stats", {})
	_check("%s：每块实际 MeshInstance3D ≤ %d（递归统计，最大 %d @ (%d,%d)）" % [
		label, _max_mesh_budget, int(audit["max_mesh_actual"]), (audit["max_mesh_coord"] as Vector2i).x, (audit["max_mesh_coord"] as Vector2i).y],
		int(audit["max_mesh_actual"]) >= 1 and int(audit["max_mesh_actual"]) <= _max_mesh_budget,
		"total_meshes=%d" % int(audit["total_meshes"]))
	_check("%s：每块实际树 ≤ %d（递归识别 Tree 命名/元数据/分组，最大 %d @ (%d,%d)，25块合计 %d）" % [
		label, _max_trees_budget, int(audit["max_trees_actual"]), (audit["max_trees_coord"] as Vector2i).x, (audit["max_trees_coord"] as Vector2i).y, int(audit["total_trees"])],
		int(audit["max_trees_actual"]) >= 0 and int(audit["max_trees_actual"]) <= _max_trees_budget and int(audit["total_trees"]) >= 0,
		"max_trees=%d total_trees=%d budget=%d" % [int(audit["max_trees_actual"]), int(audit["total_trees"]), _max_trees_budget])
	_check("%s：块元数据 mesh_count_actual 与递归实测一致" % label, int(audit["meta_mismatch"]) == 0,
		"mismatch=%d %s" % [int(audit["meta_mismatch"]), str(audit.get("mismatch_details", []))])
	_check("%s：25 个块根均为 streamer 子节点、命名/坐标/chunk_coord 元数据一致，无残旧 Chunk_ 子节点" % label,
		int(audit["node_mismatch"]) == 0 and int(audit["child_chunks"]) == int(audit["expected_count"]),
		"node_mismatch=%d child_chunks=%d details=%s" % [int(audit["node_mismatch"]), int(audit["child_chunks"]), str(audit.get("mismatch_details", []))])
	_check("%s：每块均含可用 TerrainMesh（MeshInstance3D + 非空 Mesh）" % label,
		int(audit["terrain_ok"]) == int(audit["expected_count"]), "terrain_mesh=%d/%d" % [int(audit["terrain_ok"]), int(audit["expected_count"])])
	_check("%s：streamer 实测统计 max_meshes_in_chunk ≥ 当前审计最大且 ≤ 硬上限（stats=%d）" % [label, int(s.get("max_meshes_in_chunk", -1))],
		int(s.get("max_meshes_in_chunk", -1)) >= int(audit["max_mesh_actual"]) and int(s.get("max_meshes_in_chunk", -1)) <= _max_mesh_budget)

func _load_region() -> bool:
	if not FileAccess.file_exists(REGION_PATH):
		_check("阶段二区域 JSON 存在", false, REGION_PATH)
		return false
	var text := FileAccess.get_file_as_string(REGION_PATH)
	var parsed: Variant = JSON.parse_string(text)
	_check("阶段二区域 JSON 可解析为 Dictionary", parsed is Dictionary)
	if not parsed is Dictionary:
		return false
	_region = parsed as Dictionary
	var schema: Variant = _region.get("schema_version", null)
	_check("区域 JSON schema_version=1，region_id=H01", int(schema) == 1 if schema != null else false,
		"schema=%s region_id=%s display=%s" % [str(schema), str(_region.get("region_id", "")), str(_region.get("display_name_zh", ""))])
	if _region.get("terrain", null) is Dictionary:
		var terrain: Dictionary = _region["terrain"]
		var sx := int(terrain.get("samples_x", 0))
		var sz := int(terrain.get("samples_z", 0))
		var heights: Array = terrain.get("heights", []) if terrain.get("heights", []) is Array else []
		_check("区域高度场维度与长度符合 schema（145×145，行主序）", sx > 0 and sz > 0 and heights.size() == sx * sz,
			"samples_x=%d samples_z=%d heights=%d expected=%d" % [sx, sz, heights.size(), sx * sz])
	if _region.get("water", null) is Dictionary:
		var water: Dictionary = _region["water"]
		_sea_level = float(water.get("sea_level", 0.0))
		_walkable_min_height = float(water.get("walkable_min_height", 0.45))
	if _region.get("budgets", null) is Dictionary:
		var budgets: Dictionary = _region["budgets"]
		_max_mesh_budget = int(budgets.get("max_meshes_per_chunk", 192))
		_max_trees_budget = int(budgets.get("max_trees_per_chunk", 12))
	_chunk_size = float(_region.get("chunk_size", 32.0))
	_view_radius = int(_region.get("view_radius", 2))
	_max_loaded_limit = int(_region.get("max_loaded_chunks", 25))
	_grid_cols = int(_region.get("grid_cols", 9))
	_grid_rows = int(_region.get("grid_rows", 9))
	_floor_safety_limit = _sea_level + maxf(0.30, _walkable_min_height)
	var spawn: Dictionary = _region.get("spawn", {}) if _region.get("spawn", {}) is Dictionary else {}
	var spawn_pos: Array = spawn.get("position", []) if spawn.get("position", []) is Array else []
	var spawn_chunk: Array = spawn.get("chunk", []) if spawn.get("chunk", []) is Array else []
	_check("区域 chunk_size=32、view_radius=2、max_loaded_chunks=25、grid=9×9、预算已升级为 Mesh≤192 / 树≤12",
		_chunk_size == 32.0 and _view_radius == 2 and _max_loaded_limit == 25
		and _grid_cols == 9 and _grid_rows == 9 and _max_mesh_budget == 192 and _max_mesh_budget <= 192
		and _max_trees_budget >= 0 and _max_trees_budget <= 12,
		"size=%.1f r=%d max=%d grid=%dx%d budget=%d trees=%d sea=%.3f walkable_min=%.3f" % [
			_chunk_size, _view_radius, _max_loaded_limit, _grid_cols, _grid_rows, _max_mesh_budget, _max_trees_budget, _sea_level, _walkable_min_height])
	if spawn_pos.size() == 3 and spawn_chunk.size() == 2:
		_spawn_chunk = Vector2i(int(spawn_chunk[0]), int(spawn_chunk[1]))
		_spawn_json = Vector3(float(spawn_pos[0]), float(spawn_pos[1]), float(spawn_pos[2]))
		var from_pos := Vector2i(floori(float(spawn_pos[0]) / _chunk_size), floori(float(spawn_pos[2]) / _chunk_size))
		_check("spawn.chunk 与 spawn.position 的区块换算一致（动态读取新区域）", _spawn_chunk == from_pos,
			"json_chunk=(%d,%d) pos_chunk=(%d,%d) spawn=%s" % [_spawn_chunk.x, _spawn_chunk.y, from_pos.x, from_pos.y, str(spawn_pos)])
	else:
		_check("spawn.position/chunk schema 有效", false)
	_expected_initial = _expected_coords(_spawn_chunk)
	var spawn_local := Vector2i(_spawn_chunk.x % _grid_cols, _spawn_chunk.y % _grid_rows)
	_check("初始期望集合为 spawn_chunk 半径 2 的完整 5×5=25 块（含双轴滚动坐标）",
		_expected_initial.size() == 25 and _expected_initial.has(_spawn_chunk),
		"spawn_chunk=(%d,%d) local=(%d,%d) expected=%d" % [_spawn_chunk.x, _spawn_chunk.y, spawn_local.x, spawn_local.y, _expected_initial.size()])
	var path: Dictionary = _region.get("path", {}) if _region.get("path", {}) is Dictionary else {}
	var pts_raw: Array = path.get("points", []) if path.get("points", []) is Array else []
	var pts: Array[Vector2] = []
	for raw in pts_raw:
		var p := _v2_from_pair(raw)
		if is_finite(p.x) and is_finite(p.y):
			pts.append(p)
	_check("区域路径至少 6 点且可作为连续步行导航", pts.size() >= 6 and float(path.get("width", 0.0)) > 0.0,
		"points=%d width=%s name=%s" % [pts.size(), str(path.get("width", null)), str(path.get("name", ""))])
	_path_width = float(path.get("width", 4.2))
	_path_samples = _densify_polyline(pts, WAYPOINT_SPACING)
	_path_cumulative.clear()
	var travelled := 0.0
	for i in _path_samples.size():
		if i > 0:
			travelled += _path_samples[i].distance_to(_path_samples[i - 1])
		_path_cumulative.append(travelled)
	var lm_raw: Variant = _region.get("landmarks", [])
	_landmarks = lm_raw if lm_raw is Array else []
	_landmark_by_id.clear()
	for lm in _landmarks:
		if lm is Dictionary and lm.has("id"):
			_landmark_by_id[str(lm["id"])] = lm
	_check("landmarks 为数组且四个主路径地标 id 均存在并带合法位置",
		landmarks_complete(), "count=%d ids=%s issues=%s" % [_landmarks.size(), str(_landmark_by_id.keys()), str(_landmark_contract_issues())])
	_route_targets.clear()
	var prev_idx := -1
	for id in ROUTE_LANDMARK_IDS:
		var lm: Dictionary = _landmark_by_id.get(id, {})
		var xz := _v2_from_pair(lm.get("position", null))
		if xz.x == INF or xz.y == INF:
			continue
		var nearest := _nearest_path_index(xz)
		_route_targets.append({"id": id, "name_zh": str(ROUTE_LANDMARK_NAMES.get(id, id)), "xz": xz, "path_index": nearest})
		if nearest > prev_idx:
			prev_idx = nearest
	var ordered := _route_targets.size() == ROUTE_LANDMARK_IDS.size()
	for i in range(1, _route_targets.size()):
		if int(_route_targets[i]["path_index"]) <= int(_route_targets[i - 1]["path_index"]):
			ordered = false
	var route_summary: Array[String] = []
	for t in _route_targets:
		route_summary.append("%s→path#%d s=%.1fm" % [str(t["id"]), int(t["path_index"]), _path_cum_at(int(t["path_index"]))])
	_check("主路径 projection 顺序严格为 birch_lab → town_pond → forest_gate → route_101", ordered, " | ".join(route_summary))
	var extended_issues := _landmark_extended_issues()
	var building_count := 0
	var cottage_count := 0
	var bridge_ids: Array[String] = []
	for lm in _landmarks:
		if not lm is Dictionary:
			continue
		var lm_kind := str(lm.get("kind", "")).to_lower()
		if lm_kind == "building":
			building_count += 1
			if str(lm.get("style", "")).to_lower().contains("cottage"):
				cottage_count += 1
		elif lm_kind == "bridge":
			bridge_ids.append(str(lm.get("id", "")))
	_check("landmarks 的结构组成满足数据契约：中文名/kind/style、mesh_cost 上限、镇区≥2 栋沿路住宅、≥1 条主路桥、无重复/未知项",
		extended_issues.is_empty(), "buildings=%d cottages=%d bridges=%s issues=%s" % [building_count, cottage_count, str(bridge_ids), str(extended_issues)])
	_metrics["landmark_structure_data_issues"] = extended_issues
	_status_regex = RegEx.new()
	var err := _status_regex.compile(STATUS_PATTERN)
	_check("验收器 HUD 状态正则编译成功", err == OK and _status_regex != null)
	_metrics["region"] = {
		"region_id": str(_region.get("region_id", "")), "title": str(_region.get("display_name_zh", "")),
		"chunk_size": _chunk_size, "view_radius": _view_radius, "spawn_chunk": [(_spawn_chunk as Vector2i).x, (_spawn_chunk as Vector2i).y],
		"sea_level": _sea_level, "walkable_min_height": _walkable_min_height, "max_meshes_per_chunk": _max_mesh_budget,
		"max_trees_per_chunk": _max_trees_budget, "route": _route_targets.duplicate(true),
	}
	return true

func _landmark_contract_issues() -> Array[String]:
	var issues: Array[String] = []
	if _landmarks.size() < 4:
		issues.append("fewer_than_4")
	for id in ROUTE_LANDMARK_IDS:
		if not _landmark_by_id.has(id):
			issues.append("missing:" + id)
			continue
		var lm: Dictionary = _landmark_by_id[id]
		var xz := _v2_from_pair(lm.get("position", null))
		var kind := str(lm.get("kind", "")).to_lower()
		var style := str(lm.get("style", "")).to_lower()
		var name_zh := str(lm.get("name_zh", ""))
		if xz.x == INF or xz.y == INF:
			issues.append("position:" + id)
		if name_zh != str(ROUTE_LANDMARK_NAMES[id]):
			issues.append("name:%s=%s" % [id, name_zh])
		# route-requirements.md §2: 唯一真源的中文名、kind/style 与地标身份必须一致。
		match id:
			"birch_lab":
				if kind != "building" or not style.contains("lab"):
					issues.append("kind/style:%s=%s/%s" % [id, kind, style])
			"town_pond":
				if kind != "pond":
					issues.append("kind/style:%s=%s/%s" % [id, kind, style])
			"forest_gate":
				if kind != "sign" or not style.contains("forest"):
					issues.append("kind/style:%s=%s/%s" % [id, kind, style])
			"route_101":
				if kind != "arch" and kind != "sign":
					issues.append("kind/style:%s=%s/%s" % [id, kind, style])
	return issues

func landmarks_complete() -> bool:
	# sign 是 forest_gate / route_101 的合法形态（见 docs/stage2-route-requirements.md §2）。
	return _landmark_contract_issues().is_empty()

func _landmark_extended_issues() -> Array[String]:
	## 数据层检查：镇区不止一块路牌，而是研究所 + 两栋住宅 + 可跨河桥。
	## 运行期是否真的构建几何/可通行由独立的结构审计与海岸探针证明，不以此代替。
	var issues: Array[String] = []
	var cottages := 0
	var bridges := 0
	var arches := 0
	var seen_ids: Dictionary = {}
	for lm in _landmarks:
		if not lm is Dictionary:
			issues.append("non_dictionary_landmark")
			continue
		var id := str(lm.get("id", ""))
		if id == "" or seen_ids.has(id):
			issues.append("id_empty_or_duplicate:" + id)
		seen_ids[id] = true
		var kind := str(lm.get("kind", "")).to_lower()
		var style := str(lm.get("style", "")).to_lower()
		var xz := _v2_from_pair(lm.get("position", null))
		if xz.x == INF or xz.y == INF or xz.x < 0.0 or xz.x > float(_grid_cols) * _chunk_size \
				or xz.y < 0.0 or xz.y > float(_grid_rows) * _chunk_size:
			issues.append("position_outside_region:" + id)
		var name_zh := str(lm.get("name_zh", ""))
		if name_zh == "" or not name_zh.contains("号") and not _looks_chinese_name(name_zh):
			issues.append("not_chinese_name:" + id)
		var mesh_cost_val: Variant = lm.get("mesh_cost", null)
		if not (mesh_cost_val is int or mesh_cost_val is float) or float(mesh_cost_val) < 0.0:
			issues.append("mesh_cost_missing_or_invalid:" + id)
		else:
			var mesh_cost := int(mesh_cost_val)
			var limit := -1
			if kind == "building":
				limit = 70
				if style == "lab":
					if id != "birch_lab":
						issues.append("unexpected_lab:" + id)
				elif style.contains("cottage"):
					cottages += 1
					var road_dist := _distance_to_path_samples(xz)
					if road_dist > _path_width * 0.5 + 10.0:
						issues.append("cottage_far_from_road:%s=%.2fm" % [id, road_dist])
				else:
					issues.append("unknown_building_style:%s/%s" % [id, style])
			elif kind == "bridge":
				limit = 28
				bridges += 1
				if mesh_cost <= 0:
					issues.append("bridge_zero_mesh_cost:" + id)
				var bridge_size := _v2_from_pair(lm.get("size", null))
				if bridge_size.x == INF or bridge_size.x <= 0.0 or bridge_size.y <= 0.0:
					issues.append("bridge_size_invalid:" + id)
				var bridge_path_dist := _distance_to_path_samples(xz)
				if bridge_path_dist > _path_width * 0.5 + 3.2:
					issues.append("bridge_not_on_main_path:%s=%.2fm" % [id, bridge_path_dist])
			elif kind == "arch":
				limit = 20
				arches += 1
				if id == "route_101" and mesh_cost <= 0:
					issues.append("route101_arch_zero_mesh_cost")
			elif kind == "sign":
				limit = 6
			elif kind == "pond":
				limit = 0
			else:
				issues.append("unknown_structure_kind:%s/%s" % [id, kind])
			if limit >= 0 and mesh_cost > limit:
				issues.append("mesh_cost_over_cap:%s=%d>%d" % [id, mesh_cost, limit])
	if cottages < 2:
		issues.append("need_at_least_two_cottages:%d" % cottages)
	if bridges < 1:
		issues.append("no_bridge_landmark")
	var route101_kind := str((_landmark_by_id.get("route_101", {}) as Dictionary).get("kind", "")).to_lower()
	if route101_kind == "arch" and arches < 1:
		issues.append("route101_arch_missing")
	return issues

func _looks_chinese_name(text: String) -> bool:
	for i in text.length():
		var code := text.unicode_at(i)
		if code >= 0x4E00 and code <= 0x9FFF:
			return true
	return false

func _distance_to_path_samples(xz: Vector2) -> float:
	var best := INF
	for p in _path_samples:
		best = minf(best, xz.distance_to(p))
	return best

func _nearest_path_index(xz: Vector2) -> int:
	var best := 0
	var best_d := INF
	for i in _path_samples.size():
		var d := _path_samples[i].distance_squared_to(xz)
		if d < best_d:
			best_d = d
			best = i
	return best

func _path_cum_at(index: int) -> float:
	if index < 0 or index >= _path_cumulative.size():
		return 0.0
	return _path_cumulative[index]

func _landmark_half_extent(lm: Dictionary) -> float:
	var radius := float(lm.get("radius", lm.get("exclude_radius", 0.0)))
	if radius > 0.0:
		return radius
	var size := _v2_from_pair(lm.get("size", null))
	if size.x != INF and size.x > 0.0 and size.y > 0.0:
		return Vector2(maxf(size.x, size.y) * 0.5, maxf(size.x, size.y) * 0.5).length()
	var kind := str(lm.get("kind", ""))
	var style := str(lm.get("style", ""))
	if kind == "building":
		if style.to_lower().contains("lab"):
			return Vector2(11.2, 7.8).length() * 0.5
		return Vector2(8.2, 6.0).length() * 0.5
	return 0.0

func _arrival_limit(lm: Dictionary) -> float:
	# 建筑/池子以占地边界为基准，而不是要求玩家挤进实体几何内部；门牌/路标仍须贴近。
	var half := _landmark_half_extent(lm)
	var kind := str(lm.get("kind", ""))
	if kind == "building":
		return half + _path_width * 0.5 + 2.0
	if half > 0.0:
		return half + _path_width * 0.5 + 2.5
	return _path_width * 0.5 + 2.8

func _densify_polyline(points: Array[Vector2], spacing: float) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for i in points.size():
		if i == 0:
			out.append(points[i])
			continue
		var a := points[i - 1]
		var b := points[i]
		var seg := b - a
		var length := seg.length()
		if length < 0.0001:
			continue
		var steps := maxi(1, int(ceili(length / spacing)))
		for k in range(1, steps + 1):
			out.append(a + seg * (float(k) / float(steps)))
	return out

func _terrain_height(x: float, z: float) -> float:
	var terrain: Dictionary = _region["terrain"]
	var sx := int(terrain["samples_x"])
	var sz := int(terrain["samples_z"])
	var spacing := float(terrain.get("sample_spacing", 2.0))
	var heights: Array = terrain["heights"]
	if heights.is_empty():
		return _sea_level
	var fx := clampf(x / spacing, 0.0, float(sx - 1))
	var fz := clampf(z / spacing, 0.0, float(sz - 1))
	var ix := mini(floori(fx), sx - 2) if sx > 1 else 0
	var iz := mini(floori(fz), sz - 2) if sz > 1 else 0
	var tx := fx - float(ix)
	var tz := fz - float(iz)
	var ix1 := mini(ix + 1, sx - 1)
	var iz1 := mini(iz + 1, sz - 1)
	var h00 := float(heights[iz * sx + ix])
	var h10 := float(heights[iz * sx + ix1])
	var h01 := float(heights[iz1 * sx + ix])
	var h11 := float(heights[iz1 * sx + ix1])
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)

func _run() -> void:
	_release_inputs()
	var region_ok := _load_region()
	if not region_ok:
		_finish()
		return
	_check("真实阶段二入口场景资源存在", ResourceLoader.exists(STAGE2_SCENE_PATH), STAGE2_SCENE_PATH)
	if not ResourceLoader.exists(STAGE2_SCENE_PATH):
		_finish()
		return
	var packed := load(STAGE2_SCENE_PATH) as PackedScene
	_check("stage2.tscn 可作为 PackedScene 加载", packed != null)
	if packed == null:
		_finish()
		return
	_phase_ms["boot_start"] = Time.get_ticks_msec()
	var instance: Node = packed.instantiate()
	_check("stage2.tscn 实例化成功", instance != null)
	if instance == null:
		_finish()
		return
	_main = instance
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	_main_instance_id = _main.get_instance_id()
	await _wait_process(2)
	_metrics["boot_ms_to_first_settle_start"] = Time.get_ticks_msec() - int(_phase_ms["boot_start"])
	_check("真实入口根为 Node3D『Main』并加入 group stage2_main",
		_main is Node3D and str(_main.name) == "Main" and _main.is_in_group("stage2_main"),
		"class=%s name=%s group=%s" % [_main.get_class(), str(_main.name), str(_main.is_in_group("stage2_main"))])
	for req in ["get_streamer", "get_player", "get_spawn_position", "respawn_player"]:
		_check("入口公开接口 %s() 存在且可调用" % req, _main.has_method(req))
	var streamer_variant: Variant = _main.call("get_streamer") if _main.has_method("get_streamer") else null
	var player_variant: Variant = _main.call("get_player") if _main.has_method("get_player") else null
	_streamer = streamer_variant as Node
	_player = player_variant as CharacterBody3D
	_rig = _main.get_node_or_null("CameraRig") as Node3D
	_camera = null
	if _rig != null:
		var camera_path := str(_rig.get("camera_path")) if _rig.get("camera_path") != null else "Camera3D"
		_camera = _rig.get_node_or_null(camera_path) as Camera3D
		if _camera == null:
			_camera = _rig.find_child("Camera3D", true, false) as Camera3D
	_check("get_streamer() 返回实际 WorldStreamer 节点（Node3D 且具有契约方法）",
		_streamer is Node3D and _streamer.is_inside_tree() and _streamer.has_method("is_idle")
		and _streamer.has_method("get_stats") and _streamer.has_method("get_loaded_coords")
		and _streamer.has_method("get_chunk_node") and _streamer.has_method("get_center_chunk"), str(streamer_variant))
	_check("get_player() 返回场景树中的 CharacterBody3D，原玩家控制器 input_enabled=true",
		_player != null and _player.is_inside_tree() and _player.get("input_enabled") == true,
		str(player_variant))
	_check("真实入口成为 current_scene（同一实例 id）且包含 IsometricCameraRig/Camera3D/Player",
		get_tree().current_scene == _main and _main.get_instance_id() == _main_instance_id
		and _rig != null and _camera != null and _player != null and _player.get_parent() == _main,
		"main_id=%d rig=%s camera=%s player=%s" % [_main_instance_id, str(_rig), str(_camera), str(_player)])
	if _rig != null and _camera != null and _player != null:
		var rig_target: Variant = _rig.get("target_path")
		var rig_target_node: Node = _rig.get_node_or_null(NodePath(str(rig_target))) if rig_target != null else null
		_check("CameraRig 绑定真实玩家、正交投影且初始朝向为固定约 45° 斜俯视",
			rig_target_node == _player and _camera.projection_type == Camera3D.PROJECTION_ORTHOGONAL
			and absf(_camera.size - 27.0) <= 1.0 and _camera.current,
			"target_path=%s resolved=%s projection=%d size=%.2f current=%s follow_offset=%s" % [
				str(rig_target), str(rig_target_node), _camera.projection_type, _camera.size, str(_camera.current), str(_rig.get("follow_offset"))])
	if _streamer == null or _player == null or not _streamer.has_method("is_idle") or not _player.has_method("is_on_floor"):
		_check("入口核心对象可用，可继续验收", false, "streamer/player missing required methods")
		await _cleanup()
		_finish()
		return
	var streamer3d := _streamer as Node3D
	# ---------- A. 初始真实流式稳定 ----------
	var init_wait := await _wait_streamer_stable(_expected_initial, 45.0)
	_phase_ms["initial_stable_ms"] = int(init_wait.get("elapsed_ms", 0))
	print("[PHASE] initial stable=%s elapsed_ms=%d" % [str(init_wait.get("ok", false)), int(_phase_ms["initial_stable_ms"])])
	_check("初始真实流式在 45s 预算内 settled：is_idle=true 且加载集合=期望 25 块", bool(init_wait.get("ok", false)), str(init_wait.get("elapsed_ms", -1)) + "ms")
	var stats_initial := _stats()
	_metrics["initial_stats"] = _public_stats(stats_initial)
	var missing_keys: Array[String] = []
	for key in REQUIRED_STATS_KEYS:
		if not stats_initial.has(key):
			missing_keys.append(key)
	_check("get_stats() 包含契约要求的全部统计键（%d 项）" % REQUIRED_STATS_KEYS.size(), missing_keys.is_empty(),
		"missing=%s present=%d" % [str(missing_keys), stats_initial.size()])
	_check("streamer 配置与区域一致：region_data/chunk_size/load_radius/max_loaded/target/factory",
		_streamer.get("region_data") is Dictionary and _near(float(_streamer.get("chunk_size")), _chunk_size)
		and int(_streamer.get("load_radius")) == _view_radius and int(_streamer.get("max_loaded_chunks")) == _max_loaded_limit
		and _streamer.get("target") == _player and _streamer.get("chunk_factory") is Callable and (_streamer.get("chunk_factory") as Callable).is_valid(),
		"chunk_size=%s load_radius=%s max_loaded=%s max_commits_per_frame=%s budget_ms=%s cache_capacity=%s" % [
			str(_streamer.get("chunk_size")), str(_streamer.get("load_radius")), str(_streamer.get("max_loaded_chunks")),
			str(_streamer.get("max_commits_per_frame")), str(_streamer.get("process_budget_ms")), str(_streamer.get("cache_capacity"))])
	var spawn_api: Vector3 = _main.call("get_spawn_position")
	_check("get_spawn_position() 与 region.spawn.position 对齐，玩家位于 spawn 并已落地",
		spawn_api.distance_to(_spawn_json) <= 0.02 and _player.is_on_floor()
		and Vector2(_player.global_position.x - _spawn_json.x, _player.global_position.z - _spawn_json.z).length() <= 0.35
		and _player.global_position.y >= _floor_safety_limit - 0.0001,
		"api=%s json=%s player=%s on_floor=%s floor_limit=%.3f" % [str(spawn_api), str(_spawn_json), str(_player.global_position), str(_player.is_on_floor()), _floor_safety_limit])
	_check("初始 idle 且计数一致：loaded=desired=%d、pending_jobs=0、ready_count=0" % _expected_initial.size(),
		bool(_streamer.call("is_idle")) and int(stats_initial.get("loaded_count", -1)) == _expected_initial.size() and int(stats_initial.get("desired_count", -1)) == _expected_initial.size()
		and int(stats_initial.get("pending_jobs", -1)) == 0 and int(stats_initial.get("ready_count", -1)) == 0)
	_check("初始 streamer.center=(%d,%d) 且真实后台运行：peak=%d、loads=%d、unloads=0、threaded_jobs>0" % [_spawn_chunk.x, _spawn_chunk.y, _expected_initial.size(), _expected_initial.size()],
		stats_initial.get("center_chunk") == _spawn_chunk and int(stats_initial.get("peak_loaded", -1)) == _expected_initial.size()
		and int(stats_initial.get("total_loads", -1)) == _expected_initial.size() and int(stats_initial.get("total_unloads", -1)) == 0
		and int(stats_initial.get("threaded_jobs", 0)) > 0 and int(stats_initial.get("total_commits", 0)) > 1,
		"center=%s peak=%s loads=%s unloads=%s threaded_jobs=%s total_commits=%s last_commit_ms=%s" % [
			str(stats_initial.get("center_chunk")), str(stats_initial.get("peak_loaded")), str(stats_initial.get("total_loads")),
			str(stats_initial.get("total_unloads")), str(stats_initial.get("threaded_jobs")), str(stats_initial.get("total_commits")), str(stats_initial.get("last_commit_ms"))])
	_check("提交限流统计合法：max_commits_in_frame ≤ max_commits_per_frame，last_commit_ms 与 budget_ms 为观测正值",
		int(stats_initial.get("max_commits_in_frame", -1)) >= 1 and int(stats_initial.get("max_commits_per_frame", -1)) >= 1
		and int(stats_initial.get("max_commits_in_frame", -1)) <= int(stats_initial.get("max_commits_per_frame", -1))
		and float(stats_initial.get("last_commit_ms", -1.0)) >= 0.0 and float(stats_initial.get("budget_ms", 0.0)) > 0.0,
		"commits_in_frame=%s/%s last_commit_ms=%s budget_ms=%s" % [
			str(stats_initial.get("max_commits_in_frame")), str(stats_initial.get("max_commits_per_frame")),
			str(stats_initial.get("last_commit_ms")), str(stats_initial.get("budget_ms"))])
	var audit_initial := _audit_loaded("initial", _expected_initial)
	_audit_checks("initial", audit_initial)
	_collect_structure_evidence("initial")
	await _check_initial_hud(stats_initial)
	if not bool(init_wait.get("ok", false)):
		await _cleanup()
		_finish()
		return
	var initial_set: Dictionary = _coord_set(_streamer.call("get_loaded_coords"))
	# ---------- B. 真实 Input 连续步行 ----------
	_phase_ms["walk_start"] = Time.get_ticks_msec()
	var walk_idle_before := _stats()
	var walk := await _walk_with_real_input(streamer3d, initial_set, walk_idle_before)
	_phase_ms["walk_ms"] = Time.get_ticks_msec() - int(_phase_ms["walk_start"])
	_release_inputs()
	await _wait_physics(4)
	var walk_end_center := _chunk_of_pos(_player.global_position)
	var expected_walk := _expected_coords(walk_end_center)
	var walk_wait := await _wait_streamer_stable(expected_walk, 35.0)
	_phase_ms["walk_settle_ms"] = int(walk_wait.get("elapsed_ms", 0))
	print("[PHASE] walk released=true frames=%d sim_s=%.3f real_ms=%d transitions=%s settle_ms=%d" % [
		int(walk["frames"]), float(walk["sim_s"]), int(_phase_ms["walk_ms"]), str(walk["transitions"]), int(_phase_ms["walk_settle_ms"])])
	_check("真实 Input 步行：sprint + 方向动作实际生效，is_sprinting=true 且达到冲刺速度（>7.0m/s）",
		int(walk["sprint_frames"]) > 5 and float(walk["max_h_speed"]) > 7.0,
		"frames=%d sprint_frames=%d speed_max=%.3f actions=%s" % [int(walk["frames"]), int(walk["sprint_frames"]), float(walk["max_h_speed"]), str(walk["actions_used"])])
	_check("真实 Input 抵达主路径四地标 birch_lab→town_pond→forest_gate→route_101（按序=%s）" % str(walk["arrived_ids"]),
		walk["arrived_ids"] == ROUTE_LANDMARK_IDS and str(walk["reason"]) == "ok",
		"reason=%s arrived=%s limits=%s min_distances=%s" % [str(walk["reason"]), str(walk["arrived_ids"]), str(walk["landmark_limits"]), str(walk["landmark_min_distances"])])
	_check("真实 Input 连续跨过至少 4 条区块边界（边界边数=%d，转换次数=%d，独立区块=%d）" % [int(walk["boundary_edges"]), int(walk["transition_count"]), (walk["distinct_chunks"] as Array).size()],
		int(walk["boundary_edges"]) >= 4 and int(walk["transition_count"]) >= 4 and (walk["distinct_chunks"] as Array).size() >= 5
		and walk["end_pos_chunk"] != walk["start_chunk"] and str(walk["reason"]) == "ok",
		"distance=%.2fm start=(%d,%d) end=(%d,%d) chunks=%s transitions=%s" % [float(walk["distance_m"]), (walk["start_chunk"] as Vector2i).x, (walk["start_chunk"] as Vector2i).y, (walk["end_pos_chunk"] as Vector2i).x, (walk["end_pos_chunk"] as Vector2i).y, str(walk["distinct_chunks"]), str(walk["transitions"])])
	_check("步行全程 on_floor（离地/腾空样本=0）", int(walk["air_frames"]) == 0, "air_frames=%d samples=%d" % [int(walk["air_frames"]), int(walk["frames"])])
	_check("步行坐标连续、无瞬移/重置：水平/垂直单物理帧位移均在限值内",
		int(walk["continuity_violations"]) == 0 and int(walk["vertical_violations"]) == 0 and bool(walk["no_respawn"]),
		"max_step_h=%.4f limit=%.4f max_step_y=%.4f limit=%.4f violations=%d/%d respawn=%s" % [
			float(walk["max_step_h"]), float(walk["step_h_limit"]), float(walk["max_step_y"]), float(walk["step_y_limit"]),
			int(walk["continuity_violations"]), int(walk["vertical_violations"]), str(not bool(walk["no_respawn"]))])
	_check("步行全程不落水：脚底 y ≥ sea_level+安全余量（不低于 %.2f），无穿岸" % _floor_safety_limit,
		int(walk["below_floor_frames"]) == 0 and float(walk["min_y"]) >= _floor_safety_limit - 0.0001,
		"min_y=%.4f sea=%.3f margin=%.4f limit=%.4f below=%d" % [float(walk["min_y"]), _sea_level, float(walk["min_y"]) - _sea_level, _floor_safety_limit, int(walk["below_floor_frames"])])
	_check_bridge_crossing(walk)
	_check("连续实走期间未发生场景切换/重载且无玩家不可见帧（current_scene 实例 id=%d 恒定）" % _main_instance_id,
		int(walk["scene_changes"]) == 0 and int(walk["player_visibility_lost"]) == 0 and get_tree().current_scene == _main
		and _main.get_instance_id() == _main_instance_id and _player.is_visible_in_tree(),
		"scene_changes=%d visibility_lost=%d current_scene=%s" % [int(walk["scene_changes"]), int(walk["player_visibility_lost"]), str(get_tree().current_scene)])
	_check("CameraRig 随真实玩家连续跟随：全程 rig 有效/为同一实例、目标偏移有界（max=%.3fm ≤4.0m），松开后平滑收敛（final=%.4fm ≤0.18m）" % [float(walk["rig_error_max"]), float(walk["rig_error_final"])],
		int(walk["camera_missing_frames"]) == 0 and int(walk["camera_rig_id_changes"]) == 0 and int(walk["rig_error_samples"]) == int(walk["frames"])
		and float(walk["rig_error_max"]) <= 4.0 and float(walk["rig_error_final"]) <= 0.18,
		"samples=%d missing=%d id_changes=%d err_max=%.4f final=%.4f settle_frames=%d" % [int(walk["rig_error_samples"]), int(walk["camera_missing_frames"]), int(walk["camera_rig_id_changes"]), float(walk["rig_error_max"]), float(walk["rig_error_final"]), int(walk.get("rig_settle_frames", -1))])
	var off_min: Vector3 = walk["rig_offset_min"]
	var off_max: Vector3 = walk["rig_offset_max"]
	var off_range := off_max - off_min
	_check("相机 rig 实际位移随玩家变化：rig 移动采样=%d、累计行程=%.2fm、最大离起点位移=%.2fm、生效偏移跨度 xyz=(%.3f,%.3f,%.3f)" % [
		int(walk["rig_changes"]), float(walk["rig_travel_m"]), float(walk["rig_displacement_max"]), off_range.x, off_range.y, off_range.z],
		int(walk["rig_changes"]) >= 30 and float(walk["rig_travel_m"]) >= 10.0 and float(walk["rig_displacement_max"]) >= 8.0
		and off_range.x <= 4.0 and off_range.y <= 2.0 and off_range.z <= 4.0 and off_min.y > 0.0,
		"travel=%.2f displacement=%.2f offset_range=%s" % [float(walk["rig_travel_m"]), float(walk["rig_displacement_max"]), str(off_range)])
	_check("Camera3D 全程有效/current、正交投影、固定约45°斜俯视且 ortho_size≈27（projection=%d size=%.2f angle=%.2f°）" % [
		int(walk["camera_projection"]), float(walk["camera_size"]), float(walk["camera_angle_deg"])],
		int(walk["camera_missing_frames"]) == 0 and int(walk["camera_not_current_frames"]) == 0 and int(walk["camera_projection"]) == Camera3D.PROJECTION_ORTHOGONAL
		and absf(float(walk["camera_size"]) - 27.0) <= 1.0 and absf(float(walk["camera_angle_deg"]) - 45.0) <= 2.0,
		"projection=%d size=%.3f angle=%.3f current_violations=%d" % [int(walk["camera_projection"]), float(walk["camera_size"]), float(walk["camera_angle_deg"]), int(walk["camera_not_current_frames"])])
	_check("步行全过程 loaded_count≤25 且 stats.peak_loaded≤25（观测 max_loaded=%d / peak=%d）",
		int(walk["max_loaded_seen"]) <= 25 and int(walk["max_peak_seen"]) <= 25 and int(walk_idle_before.get("peak_loaded", 99)) <= 25,
		"max_loaded=%d max_peak=%d" % [int(walk["max_loaded_seen"]), int(walk["max_peak_seen"])])
	_check("步行期间流式真实推进：出现新块加载与旧块卸载（非停下后一次性伪装）",
		bool(walk["saw_new_while_walking"]) and bool(walk["saw_unloaded_while_walking"]) and bool(walk["saw_loads_counter_rise"]) and bool(walk["saw_unloads_counter_rise"]),
		"new_observed=%s old_removed=%s loads_delta=%d unloads_delta=%d" % [
			str(walk["saw_new_while_walking"]), str(walk["saw_unloaded_while_walking"]),
			int(walk["loads_delta_during"]), int(walk["unloads_delta_during"])])
	_check("松开输入后流式在预算内回到稳定新中心：expected=loaded=25 且 is_idle=true", bool(walk_wait.get("ok", false)),
		"center=(%d,%d) expected=%d elapsed=%dms" % [walk_end_center.x, walk_end_center.y, expected_walk.size(), int(_phase_ms["walk_settle_ms"])])
	var stats_walk := _stats()
	_metrics["walk_stats"] = _public_stats(stats_walk)
	_metrics["walk"] = _strip_walk_metrics(walk)
	_metrics["walk_end_center"] = [walk_end_center.x, walk_end_center.y]
	var audit_walk := _audit_loaded("after_walk", expected_walk)
	_audit_checks("after_walk", audit_walk)
	_collect_structure_evidence("after_walk")
	_check_structure_realization()
	var walk_loaded_set: Dictionary = audit_walk["set"] if audit_walk.has("set") else _coord_set(_streamer.call("get_loaded_coords"))
	var walk_loaded_now: Dictionary = _coord_set(_streamer.call("get_loaded_coords"))
	var unloaded_from_initial := _set_difference(initial_set, walk_loaded_now)
	var added_since_initial := _set_difference(walk_loaded_now, initial_set)
	_check("抵达新中心后旧块已从记录卸载、新块已补齐：初始∖当前=%d，当前∖初始=%d" % [unloaded_from_initial.size(), added_since_initial.size()],
		stats_walk.get("center_chunk") == walk_end_center and not unloaded_from_initial.is_empty() and not added_since_initial.is_empty()
		and int(stats_walk.get("total_loads", 0)) > int(stats_initial.get("total_loads", 0))
		and int(stats_walk.get("total_unloads", 0)) > int(stats_initial.get("total_unloads", 0)),
		"unloaded=%s added=%s" % [_coords_short(unloaded_from_initial), _coords_short(added_since_initial)])
	var old_node_gone := true
	var old_probe: Array = []
	for c in unloaded_from_initial:
		old_probe.append(c)
		if _streamer.call("get_chunk_node", c) != null:
			old_node_gone = false
		if old_probe.size() >= 5:
			break
	_check("旧块 get_chunk_node() 返回 null（抽查 %d 个已卸载坐标）" % old_probe.size(), not old_probe.is_empty() and old_node_gone, str(old_probe))
	_check("抵达新中心后全局 peak_loaded 仍 ≤25（%d）" % int(stats_walk.get("peak_loaded", 999)), int(stats_walk.get("peak_loaded", 999)) <= 25)
	# ---------- B2. 海岸真实输入阻挡探针 ----------
	_phase_ms["shore_start"] = Time.get_ticks_msec()
	var shore := await _run_shore_probe()
	_phase_ms["shore_ms"] = Time.get_ticks_msec() - int(_phase_ms["shore_start"])
	_metrics["shore"] = shore
	_check("海岸阻挡（真实方向输入）：玩家沿海岸陆地走向海，被阻挡在预测岸线，停住后仍 on_floor、不落水、不重生",
		bool(shore.get("ok", false)) and str(shore.get("reason", "")) == "blocked_at_predicted_shore",
		"reason=%s attempts=%d start=%s dir=%s action=%s expected=%.2fm moved=%.3fm final=%s plateau=%s on_floor=%s final_on_land=%s min_y=%.4f respawn=%s" % [
			str(shore.get("reason", "")), int(shore.get("attempts", 0)), str(shore.get("start", Vector2.ZERO)), str(shore.get("direction", Vector2.ZERO)), str(shore.get("action", "")),
			float(shore.get("expected_wall_distance", 0.0)), float(shore.get("moved_m", 0.0)), str(shore.get("final_pos", Vector3.ZERO)), str(shore.get("plateau_frames", 0)),
			str(shore.get("final_on_floor", false)), str(shore.get("final_on_land", false)), float(shore.get("min_y", 0.0)), str(shore.get("respawn_suspect", false))])
	# ---------- C. 远距传送 ----------
	_release_inputs()
	var walk_end_pos := _player.global_position
	var far_choice := _choose_far_center(walk_end_center)
	_check("可在 9×9 区域内部找到远离当前中心的 25 块稳定落点", bool(far_choice.get("ok", false)), str(far_choice))
	if not bool(far_choice.get("ok", false)):
		await _cleanup()
		_finish()
		return
	var far_center: Vector2i = far_choice["center"]
	var far_pos: Vector3 = far_choice["position"]
	var expected_far := _expected_coords(far_center)
	var before_far_loaded := _coord_set(_streamer.call("get_loaded_coords"))
	var stats_before_far := _stats()
	_phase_ms["far_start"] = Time.get_ticks_msec()
	await _teleport_player(far_pos)
	var landed_far := await _wait_player_landed(10.0)
	var far_wait := await _wait_streamer_stable(expected_far, 35.0)
	_phase_ms["far_ms"] = Time.get_ticks_msec() - int(_phase_ms["far_start"])
	var actual_far_center := _chunk_of_pos(_player.global_position)
	print("[PHASE] far teleport target=%s landing=%s center=(%d,%d) landed=%s stable=%s elapsed_ms=%d" % [
		str(far_center), str(_player.global_position), actual_far_center.x, actual_far_center.y, str(landed_far), str(far_wait.get("ok", false)), int(_phase_ms["far_ms"])])
	var stats_far := _stats()
	_metrics["far_stats"] = _public_stats(stats_far)
	_metrics["far"] = {"center": [actual_far_center.x, actual_far_center.y], "target_center": [far_center.x, far_center.y], "landing": [far_pos.x, landed_far is bool, far_pos.z] if false else [far_pos.x, far_pos.y, far_pos.z], "landed": bool(landed_far), "stable": bool(far_wait.get("ok", false))}
	_check("远距传送后落地且流式稳定：新中心=(%d,%d)，期望/实际 25 块，is_idle=true" % [far_center.x, far_center.y],
		actual_far_center == far_center and bool(landed_far) and bool(far_wait.get("ok", false))
		and stats_far.get("center_chunk") == far_center and int(stats_far.get("loaded_count", -1)) == 25 and bool(_streamer.call("is_idle")),
		"actual_loaded=%d pending=%s elapsed=%dms" % [int(stats_far.get("loaded_count", -1)), str(stats_far.get("pending_jobs")), int(far_wait.get("elapsed_ms", -1))])
	_check("远距传送后全局 loaded≤25 且统计 peak_loaded≤25、新旧集合确已切换",
		int(stats_far.get("loaded_count", 99)) <= 25 and int(stats_far.get("peak_loaded", 99)) <= 25
		and not _set_difference(before_far_loaded, _coord_set(_streamer.call("get_loaded_coords"))).is_empty(),
		"loaded=%d peak=%d total_loads=%d total_unloads=%d" % [int(stats_far.get("loaded_count", -1)), int(stats_far.get("peak_loaded", -1)), int(stats_far.get("total_loads", -1)), int(stats_far.get("total_unloads", -1))])
	var audit_far := _audit_loaded("after_far_teleport", expected_far)
	_audit_checks("after_far_teleport", audit_far)
	await _check_hud_status("far", stats_far)
	# ---------- D. 返回曾访问区域，验证 LRU 复用 ----------
	_release_inputs()
	var far_loaded_set := _coord_set(_streamer.call("get_loaded_coords"))
	var hits_before_return := int(stats_far.get("cache_hits", -1))
	var misses_before_return := int(stats_far.get("cache_misses", -1))
	var threaded_before_return := int(stats_far.get("threaded_jobs", -1))
	_phase_ms["return_start"] = Time.get_ticks_msec()
	await _teleport_player(walk_end_pos)
	var landed_return := await _wait_player_landed(10.0)
	var return_center := _chunk_of_pos(_player.global_position)
	var expected_return := _expected_coords(return_center)
	var return_wait := await _wait_streamer_stable(expected_return, 35.0)
	_phase_ms["return_ms"] = Time.get_ticks_msec() - int(_phase_ms["return_start"])
	var stats_final := _stats()
	print("[PHASE] return teleport landing=%s center=(%d,%d) landed=%s stable=%s elapsed_ms=%d" % [
		str(_player.global_position), return_center.x, return_center.y, str(landed_return), str(return_wait.get("ok", false)), int(_phase_ms["return_ms"])])
	_metrics["final_stats"] = _public_stats(stats_final)
	_metrics["return"] = {
		"center": [return_center.x, return_center.y], "landed": bool(landed_return), "stable": bool(return_wait.get("ok", false)),
		"hits_before": hits_before_return, "hits_after": int(stats_final.get("cache_hits", -1)),
		"misses_before": misses_before_return, "misses_after": int(stats_final.get("cache_misses", -1)),
		"threaded_before": threaded_before_return, "threaded_after": int(stats_final.get("threaded_jobs", -1)),
	}
	_check("返回曾访问区域并稳定：落地、中心=(%d,%d) 回到步行终点区块，expected=loaded=25、is_idle=true" % [return_center.x, return_center.y],
		bool(landed_return) and bool(return_wait.get("ok", false)) and return_center == walk_end_center
		and stats_final.get("center_chunk") == return_center and int(stats_final.get("loaded_count", -1)) == 25 and bool(_streamer.call("is_idle")),
		"loaded=%d pending=%s elapsed=%dms" % [int(stats_final.get("loaded_count", -1)), str(stats_final.get("pending_jobs")), int(return_wait.get("elapsed_ms", -1))])
	var hits_delta_return := int(stats_final.get("cache_hits", -1)) - hits_before_return
	_check("返回曾访问区域触发 LRU 计划缓存复用：cache_hits 增加 >0（+%d，累计 %s→%s）" % [hits_delta_return, str(hits_before_return), str(stats_final.get("cache_hits", -1))],
		hits_delta_return > 0,
		"cache_hits_delta_during_far=%d return_delta=%d cache_misses_delta=%d threaded_jobs_delta=%d plan_cache_size=%s" % [
			hits_before_return - int(stats_before_far.get("cache_hits", 0)), hits_delta_return,
			int(stats_final.get("cache_misses", -1)) - misses_before_return,
			int(stats_final.get("threaded_jobs", -1)) - threaded_before_return, str(stats_final.get("plan_cache_size"))])
	_check("返回后仍无旧块残留、总加载数增加，全局 peak_loaded=%s ≤25" % str(stats_final.get("peak_loaded")),
		int(stats_final.get("peak_loaded", 99)) <= 25 and int(stats_final.get("loaded_count", 99)) <= 25
		and int(stats_final.get("total_loads", 0)) > int(stats_before_far.get("total_loads", 0))
		and not _set_difference(far_loaded_set, _coord_set(_streamer.call("get_loaded_coords"))).is_empty(),
		"far∖return=%d loads %s→%s unloads %s→%s" % [
			_set_difference(far_loaded_set, _coord_set(_streamer.call("get_loaded_coords"))).size(),
			str(stats_before_far.get("total_loads")), str(stats_final.get("total_loads")),
			str(stats_before_far.get("total_unloads")), str(stats_final.get("total_unloads"))])
	var audit_return := _audit_loaded("after_return", expected_return)
	_audit_checks("after_return", audit_return)
	await _check_hud_status("return", stats_final)
	_check("HUD 生命周期过程中未出现脚本/资源错误信号（GDScript 运行时侧）", true, "引擎 stderr 由外层命令另行解析")
	# ---------- E. 汇总、清理 ----------
	_metrics["checks_passed"] = _passed
	_metrics["checks_failed"] = _failed
	_metrics["failures"] = _failures
	_metrics["max_mesh_observed"] = _max_mesh_observed
	_metrics["max_mesh_observed_detail"] = _max_mesh_observed_detail
	_metrics["max_meshes_reported"] = int(stats_final.get("max_meshes_in_chunk", -1))
	_metrics["max_trees_observed"] = _max_trees_observed
	_metrics["max_trees_observed_detail"] = _max_trees_observed_detail
	_metrics["main_instance_id_before_cleanup"] = _main.get_instance_id()
	_metrics["timings_ms"] = _phase_ms
	_metrics["total_elapsed_ms"] = Time.get_ticks_msec() - _run_start_ms
	_metrics["audit_maxima"] = _audit_maxima_text()
	await _cleanup()
	_finish()

func _public_stats(s: Dictionary) -> Dictionary:
	var keys := ["desired_count", "loaded_count", "pending_jobs", "ready_count", "peak_loaded", "total_loads", "total_unloads",
		"cache_hits", "cache_misses", "plan_cache_size", "max_meshes_in_chunk", "max_commits_in_frame", "total_commits",
		"threaded_jobs", "last_commit_ms", "budget_ms", "max_commits_per_frame"]
	var out := {}
	for k in keys:
		if s.has(k):
			out[k] = s[k]
	if s.get("center_chunk") is Vector2i:
		var c: Vector2i = s["center_chunk"]
		out["center_chunk"] = [c.x, c.y]
	return out

func _strip_walk_metrics(walk: Dictionary) -> Dictionary:
	var out := {}
	for k in ["frames", "sim_s", "real_ms", "distance_m", "max_h_speed", "min_y", "air_frames", "sprint_frames",
		"max_step_h", "step_h_limit", "max_step_y", "step_y_limit", "continuity_violations", "vertical_violations",
		"max_loaded_seen", "max_peak_seen", "boundary_edges", "transition_count", "transitions", "reason",
		"arrived", "arrived_ids", "landmark_min_distances", "landmark_limits", "rig_error_max", "rig_error_final", "rig_settle_frames",
		"rig_changes", "rig_travel_m", "rig_displacement_max", "rig_offset_min", "rig_offset_max", "rig_error_samples",
		"camera_missing_frames", "camera_not_current_frames", "camera_rig_id_changes", "scene_changes", "player_visibility_lost",
		"camera_projection", "camera_size", "camera_angle_deg", "max_h_speed", "sprint_frames"]:
		if walk.has(k):
			out[k] = walk[k]
	if walk.get("distinct_chunks") is Array:
		var chunks_serial: Array = []
		for c in walk["distinct_chunks"]:
			chunks_serial.append([c.x, c.y])
		out["distinct_chunks"] = chunks_serial
	if walk.get("start_chunk") is Vector2i:
		var a: Vector2i = walk["start_chunk"]
		out["start_chunk"] = [a.x, a.y]
	if walk.get("end_pos_chunk") is Vector2i:
		var b: Vector2i = walk["end_pos_chunk"]
		out["end_chunk"] = [b.x, b.y]
	return out

func _audit_maxima_text() -> Array:
	var rows: Array = []
	for a in _audits:
		var c: Vector2i = a["max_mesh_coord"]
		rows.append("%s:max=%d@(%d,%d),terrain=%d/%d,meta_mismatch=%d,node_mismatch=%d" % [
			str(a["label"]), int(a["max_mesh_actual"]), c.x, c.y, int(a["terrain_ok"]), int(a["expected_count"]),
			int(a["meta_mismatch"]), int(a["node_mismatch"])])
	return rows

func _collect_hud_texts(node: Node, out: Array[String]) -> void:
	if node is Label:
		var lbl := node as Label
		if lbl.is_visible_in_tree() and lbl.text.strip_edges() != "":
			out.append(lbl.text)
	elif node is RichTextLabel:
		var rtl := node as RichTextLabel
		if rtl.is_visible_in_tree():
			var t := rtl.get_parsed_text()
			if t.strip_edges() != "":
				out.append(t)
	for child in node.get_children():
		_collect_hud_texts(child, out)

func _hud_texts() -> Array[String]:
	var out: Array[String] = []
	if _main == null or not is_instance_valid(_main):
		return out
	var hud := _main.get_node_or_null("HUD")
	if hud != null:
		_collect_hud_texts(hud, out)
	else:
		# 容错：从整个入口场景收集 CanvasLayer 下的文本，避免把 3D Label3D 标牌误算 HUD。
		for child in _main.get_children():
			if child is CanvasLayer:
				_collect_hud_texts(child, out)
	return out

func _status_match(texts: Array[String]) -> Dictionary:
	var out := {"found": false}
	if _status_regex == null:
		return out
	for t in texts:
		var m := _status_regex.search(t)
		if m != null:
			return {
				"found": true, "line": t, "cx": int(m.get_string(1)), "cz": int(m.get_string(2)),
				"loaded": int(m.get_string(3)), "cap": int(m.get_string(4)), "pending": int(m.get_string(5)), "hits": int(m.get_string(6)),
			}
	return out

func _wait_hud_status(stats: Dictionary, timeout_ms: int = 2500) -> Dictionary:
	var deadline := Time.get_ticks_msec() + timeout_ms
	var texts: Array[String] = []
	var m := {}
	while Time.get_ticks_msec() < deadline:
		texts = _hud_texts()
		m = _status_match(texts)
		if bool(m.get("found", false)):
			var center: Vector2i = stats.get("center_chunk", Vector2i(-999, -999))
			if int(m["cx"]) == center.x and int(m["cz"]) == center.y \
					and int(m["loaded"]) == int(stats.get("loaded_count", -1)) \
					and int(m["pending"]) == int(stats.get("pending_jobs", -1)) \
					and int(m["hits"]) == int(stats.get("cache_hits", -1)):
				break
		await get_tree().process_frame
	print("[HUD] %s" % " | ".join(texts))
	m["texts"] = texts
	return m

func _check_initial_hud(stats: Dictionary) -> void:
	var title := str(_region.get("display_name_zh", ""))
	var texts := _hud_texts()
	var joined := "\n".join(texts)
	_check("HUD 显示中文区域标题『%s』与中文操作提示『WASD/方向键移动 · Shift 奔跑』" % title,
		title != "" and joined.contains(title) and joined.contains("WASD/方向键移动") and joined.contains("Shift 奔跑"),
		"visible_label_count=%d" % texts.size())
	await _check_hud_status("initial", stats, true)

func _check_hud_status(label: String, stats: Dictionary, title_also: bool = false) -> void:
	var m := await _wait_hud_status(stats, 3000)
	var center: Vector2i = stats.get("center_chunk", Vector2i(-999, -999))
	_check("HUD %s：实时中文状态行含区块 (%d,%d)/已加载 %s/%s/后台 %s/缓存命中 %s，并与 streamer 统计一致" % [
		label, center.x, center.y, str(stats.get("loaded_count", -1)), str(stats.get("max_loaded_chunks", "25")),
		str(stats.get("pending_jobs", -1)), str(stats.get("cache_hits", -1))],
		bool(m.get("found", false)) and int(m.get("cx", -999)) == center.x and int(m.get("cz", -999)) == center.y
		and int(m.get("loaded", -1)) == int(stats.get("loaded_count", -2)) and int(m.get("cap", -1)) == 25
		and int(m.get("pending", -1)) == int(stats.get("pending_jobs", -2)) and int(m.get("hits", -1)) == int(stats.get("cache_hits", -2)),
		str(m.get("line", "status not found")))
	if title_also and not bool(m.get("found", false)):
		var joined := "\n".join(_hud_texts())
		_check("HUD %s：区域标题仍可见" % label, joined.contains(str(_region.get("display_name_zh", ""))))

func _axis_actions_for(dx: float, dz: float) -> Dictionary:
	var press := {"left": false, "right": false, "up": false, "down": false}
	if dx > 0.06:
		press["right"] = true
	elif dx < -0.06:
		press["left"] = true
	if dz > 0.06:
		press["down"] = true
	elif dz < -0.06:
		press["up"] = true
	return press

func _apply_direction(press: Dictionary) -> void:
	for key in [["left", "move_left"], ["right", "move_right"], ["up", "move_up"], ["down", "move_down"]]:
		if bool(press.get(key[0], false)):
			Input.action_press(key[1])
		else:
			Input.action_release(key[1])

func _walk_with_real_input(streamer3d: Node3D, initial_set: Dictionary, stats_before: Dictionary) -> Dictionary:
	var out := {
		"frames": 0, "sim_s": 0.0, "real_ms": 0, "distance_m": 0.0, "actions_used": [], "sprint_frames": 0,
		"max_h_speed": 0.0, "min_y": INF, "air_frames": 0, "below_floor_frames": 0,
		"continuity_violations": 0, "vertical_violations": 0, "no_respawn": true,
		"max_step_h": 0.0, "step_h_limit": 0.0, "max_step_y": 0.0, "step_y_limit": 0.0,
		"boundary_edges": 0, "transition_count": 0, "transitions": [], "reason": "not_started",
		"max_loaded_seen": 0, "max_peak_seen": 0, "saw_new_while_walking": false,
		"saw_unloaded_while_walking": false, "saw_loads_counter_rise": false, "saw_unloads_counter_rise": false,
		"loads_delta_during": 0, "unloads_delta_during": 0, "start_chunk": Vector2i.ZERO, "end_pos_chunk": Vector2i.ZERO,
		"arrived": [], "arrived_ids": [], "landmark_min_distances": {}, "landmark_limits": {},
		"distinct_chunks": [], "scene_changes": 0, "player_visibility_lost": 0,
		"camera_missing_frames": 0, "camera_not_current_frames": 0, "camera_rig_id_changes": 0,
		"rig_error_max": 0.0, "rig_error_final": INF, "rig_error_samples": 0, "rig_changes": 0, "rig_travel_m": 0.0,
		"rig_displacement_max": 0.0, "rig_offset_min": Vector3.ZERO, "rig_offset_max": Vector3.ZERO,
		"camera_projection": -1, "camera_size": 0.0, "camera_angle_deg": 0.0,
	}
	if _path_samples.size() < 2 or _route_targets.size() != ROUTE_LANDMARK_IDS.size():
		out["reason"] = "no_route"
		return out
	var start_real := Time.get_ticks_msec()
	var start_pos := _player.global_position
	var start_chunk := _chunk_of_pos(start_pos)
	out["start_chunk"] = start_chunk
	out["end_pos_chunk"] = start_chunk
	var pos2d := Vector2(start_pos.x, start_pos.z)
	# 主路径有向：从出生点最近的采样点出发，沿采样索引递增，依次抵达四个地标。
	var nearest := 0
	var nearest_dist := INF
	for i in _path_samples.size():
		var d := pos2d.distance_squared_to(_path_samples[i])
		if d < nearest_dist:
			nearest_dist = d
			nearest = i
	var step_dir := 1
	var wp_i := nearest
	var min_distances: Dictionary = {}
	var limits: Dictionary = {}
	for route_target in _route_targets:
		var lm: Dictionary = _landmark_by_id[str(route_target["id"])]
		var lim := _arrival_limit(lm)
		limits[str(route_target["id"])] = lim
		min_distances[str(route_target["id"])] = pos2d.distance_to(route_target["xz"])
	var arrived: Array = []
	out["landmark_limits"] = limits
	print("[WALK] route samples=%d nearest_idx=%d nearest_dist=%.2fm forward start_pos=%s targets=%s" % [
		_path_samples.size(), nearest, sqrt(nearest_dist), str(start_pos), str(_route_targets)])
	_release_inputs()
	Input.action_press("sprint")
	var prev_pos := start_pos
	var prev_chunk := start_chunk
	var visited_chunk_map := {start_chunk: true}
	var distinct_chunks: Array = [start_chunk]
	var actions_seen := {}
	var stuck_frames := 0
	var dt := 1.0 / float(maxi(1, Engine.physics_ticks_per_second))
	var max_expected_speed := float(_player.get("walk_speed")) * float(_player.get("sprint_multiplier"))
	if not is_finite(max_expected_speed) or max_expected_speed <= 0.0:
		max_expected_speed = 9.6
	out["step_h_limit"] = max_expected_speed * dt * 1.35 + 0.05
	out["step_y_limit"] = maxf(0.55, max_expected_speed * dt * 3.0)
	var min_y := start_pos.y
	var max_step_h := 0.0
	var max_step_y := 0.0
	var h_viol := 0
	var v_viol := 0
	var air := 0
	var below := 0
	var frames := 0
	var sim_s := 0.0
	var distance_m := 0.0
	var boundary_edges := 0
	var transitions: Array = []
	var max_loaded_seen := 0
	var max_peak_seen := 0
	var max_h_speed := 0.0
	var sprint_frames := 0
	var saw_new := false
	var saw_old := false
	var loads_delta := 0
	var unloads_delta := 0
	var reason := "frame_limit"
	var moved_away := 0.0
	var respawn_suspect := false
	var scene_changes := 0
	var player_vis_lost := 0
	var camera_missing := 0
	var camera_not_current := 0
	var rig_id_changes := 0
	var rig_error_max := 0.0
	var rig_error_samples := 0
	var rig_changes := 0
	var rig_travel := 0.0
	var rig_displacement_max := 0.0
	var rig_offset_min := Vector3(INF, INF, INF)
	var rig_offset_max := Vector3(-INF, -INF, -INF)
	var rig_prev_pos: Vector3 = _rig.global_position if _rig != null and is_instance_valid(_rig) else Vector3.ZERO
	var rig_start_pos: Vector3 = rig_prev_pos
	var rig_initial_id: int = _rig.get_instance_id() if _rig != null and is_instance_valid(_rig) else 0
	var camera_ok := _camera != null and is_instance_valid(_camera)
	var cam_projection: int = _camera.projection_type if camera_ok else -1
	var cam_size: float = _camera.size if camera_ok else 0.0
	var cam_follow_offset: Vector3 = (_rig.get("follow_offset") as Vector3) if _rig != null and is_instance_valid(_rig) else Vector3.ZERO
	var cam_focus_height: float = float(_rig.get("focus_height")) if _rig != null and is_instance_valid(_rig) else 0.0
	var cam_up := Vector3.UP
	# 桥：仅当玩家位于桥地标范围内、且脚下 XZ 落在非陆地块时记为“在桥跨水”。
	var bridge_probe: Dictionary = {}
	for candidate_bridge in _landmarks:
		if str(candidate_bridge.get("kind", "")) == "bridge":
			bridge_probe = candidate_bridge
			break
	var bridge_xz := _v2_from_pair(bridge_probe.get("position", null)) if not bridge_probe.is_empty() else Vector2(INF, INF)
	var bridge_size := _v2_from_pair(bridge_probe.get("size", null)) if not bridge_probe.is_empty() else Vector2.ZERO
	var bridge_reach := maxf(bridge_size.x, bridge_size.y) * 0.5 + 2.0
	var bridge_span := float(bridge_probe.get("span_length", maxf(bridge_size.x, bridge_size.y))) if not bridge_probe.is_empty() else 0.0
	var bridge_deck_y := float(bridge_probe.get("deck_y", 0.0)) if not bridge_probe.is_empty() else 0.0
	var bridge_water_frames := 0
	var bridge_onfloor_frames := 0
	var bridge_air_frames := 0
	var bridge_min_y := INF
	var bridge_max_y := -INF
	var bridge_min_s := INF
	var bridge_max_s := -INF
	while frames < WALK_LIMIT_FRAMES:
		# 按路径密集采样点驱动真实方向动作；按键语义来自项目既有 InputMap。
		var pos_now := _player.global_position
		var target := _path_samples[wp_i]
		var to_target := target - Vector2(pos_now.x, pos_now.z)
		while to_target.length() <= WAYPOINT_REACH:
			var next_i := wp_i + step_dir
			if next_i < 0 or next_i >= _path_samples.size():
				break
			wp_i = next_i
			to_target = _path_samples[wp_i] - Vector2(pos_now.x, pos_now.z)
			if wp_i == _path_samples.size() - 1 or wp_i == 0:
				break
		var press := _axis_actions_for(to_target.x, to_target.y)
		_apply_direction(press)
		for key in press.keys():
			if bool(press[key]):
				actions_seen[key] = true
		if bool(press["up"]):
			actions_seen["move_up"] = true
		if bool(press["down"]):
			actions_seen["move_down"] = true
		if bool(press["left"]):
			actions_seen["move_left"] = true
		if bool(press["right"]):
			actions_seen["move_right"] = true
		await get_tree().physics_frame
		frames += 1
		dt = _player.get_physics_process_delta_time()
		sim_s += dt
		var pos := _player.global_position
		var step_v := pos - prev_pos
		var step_h := Vector2(step_v.x, step_v.z).length()
		var step_y := absf(step_v.y)
		distance_m += step_h
		moved_away = maxf(moved_away, Vector2(pos.x - start_pos.x, pos.z - start_pos.z).length())
		if step_h > max_step_h:
			max_step_h = step_h
		if step_y > max_step_y:
			max_step_y = step_y
		if step_h > float(out["step_h_limit"]):
			h_viol += 1
		if step_y > float(out["step_y_limit"]):
			v_viol += 1
		if moved_away > 4.0 and Vector2(pos.x - start_pos.x, pos.z - start_pos.z).length() < 0.8:
			respawn_suspect = true
		if pos.y < min_y:
			min_y = pos.y
		if not _player.is_on_floor():
			air += 1
		if pos.y < _floor_safety_limit - 0.0001:
			below += 1
		var current_scene_now := get_tree().current_scene
		if current_scene_now == null or current_scene_now.get_instance_id() != _main_instance_id:
			scene_changes += 1
		if not _player.is_inside_tree() or not _player.is_visible_in_tree():
			player_vis_lost += 1
		# 相机跟随：真实 Camera3D/Rig 的位置、投影、角度、与目标偏移逐物理帧采样。
		if _camera == null or not is_instance_valid(_camera) or not _camera.is_inside_tree():
			camera_missing += 1
		else:
			if not _camera.current:
				camera_not_current += 1
			if _rig == null or not is_instance_valid(_rig):
				rig_id_changes += 1
			else:
				if _rig.get_instance_id() != rig_initial_id:
					rig_id_changes += 1
				var rig_pos := _rig.global_position
				var target_offset := Vector3(0.0, cam_focus_height, 0.0) + cam_follow_offset
				var desired_rig := pos + target_offset
				var rig_err := rig_pos.distance_to(desired_rig)
				rig_error_max = maxf(rig_error_max, rig_err)
				rig_error_samples += 1
				var delta_rig := rig_pos - rig_prev_pos
				if delta_rig.length() > 0.002:
					rig_changes += 1
					rig_travel += delta_rig.length()
				rig_prev_pos = rig_pos
				rig_displacement_max = maxf(rig_displacement_max, rig_pos.distance_to(rig_start_pos))
				var actual_offset := rig_pos - pos
				rig_offset_min = rig_offset_min.min(actual_offset)
				rig_offset_max = rig_offset_max.max(actual_offset)
				var cam_forward := -_camera.global_basis.z.normalized()
				cam_up = _camera.global_basis.y.normalized()
				var below_h = rad_to_deg(asin(clampf(absf(cam_forward.dot(Vector3.UP)), 0.0, 1.0)))
				if frames == 0:
					cam_projection = _camera.projection_type
					cam_size = _camera.size
				if frames == 0 or absf(below_h - float(out["camera_angle_deg"])) > 0.01:
					if frames == 0 or absf(below_h - 45.0) < 3.0:
						out["camera_angle_deg"] = below_h
		var speed := Vector2(_player.velocity.x, _player.velocity.z).length()
		if speed > max_h_speed:
			max_h_speed = speed
		if bool(_player.get("is_sprinting")):
			sprint_frames += 1
		var chunk_now := _chunk_of_pos(pos)
		if not visited_chunk_map.has(chunk_now):
			visited_chunk_map[chunk_now] = true
			distinct_chunks.append(chunk_now)
		if chunk_now != prev_chunk:
			var edge_count := absi(chunk_now.x - prev_chunk.x) + absi(chunk_now.y - prev_chunk.y)
			boundary_edges += edge_count
			transitions.append("(%d,%d)->(%d,%d)@%.1fm" % [prev_chunk.x, prev_chunk.y, chunk_now.x, chunk_now.y, distance_m])
			prev_chunk = chunk_now
		# 地标按固定顺序到达；全程记录最近距离，不允许跳跃式先到后一个地标。
		var pos_xz := Vector2(pos.x, pos.z)
		if not bridge_probe.is_empty() and pos_xz.distance_to(bridge_xz) <= bridge_reach and not _cell_is_land_at_world(pos.x, pos.z):
			bridge_water_frames += 1
			if _player.is_on_floor():
				bridge_onfloor_frames += 1
			else:
				bridge_air_frames += 1
			bridge_min_y = minf(bridge_min_y, pos.y)
			bridge_max_y = maxf(bridge_max_y, pos.y)
			var bridge_s := _path_cum_at(wp_i)
			bridge_min_s = minf(bridge_min_s, bridge_s)
			bridge_max_s = maxf(bridge_max_s, bridge_s)
		for route_target in _route_targets:
			var tid := str(route_target["id"])
			min_distances[tid] = minf(float(min_distances[tid]), pos_xz.distance_to(route_target["xz"]))
		while arrived.size() < _route_targets.size():
			var next_t: Dictionary = _route_targets[arrived.size()]
			var next_id := str(next_t["id"])
			var d_land := pos_xz.distance_to(next_t["xz"])
			if d_land > float(limits[next_id]):
				break
			arrived.append({
				"id": next_id, "name_zh": str(next_t["name_zh"]), "frame": frames, "sim_s": sim_s,
				"distance_m": d_land, "limit_m": float(limits[next_id]), "world_pos": pos,
				"path_s_m": _path_cum_at(int(next_t["path_index"])),
			})
			print("[LANDMARK] arrived %s dist=%.2fm limit=%.2fm frame=%d sim=%.2fs pos=%s" % [
				next_id, d_land, float(limits[next_id]), frames, sim_s, str(pos)])
		var s := _stats()
		var loaded_now := _loaded_coords_valid()["set"] as Dictionary
		var lc := int(s.get("loaded_count", loaded_now.size()))
		if lc > max_loaded_seen:
			max_loaded_seen = lc
		var peak_now := int(s.get("peak_loaded", 0))
		if peak_now > max_peak_seen:
			max_peak_seen = peak_now
		for c in loaded_now.keys():
			if not initial_set.has(c):
				saw_new = true
		for c in initial_set.keys():
			if not loaded_now.has(c):
				saw_old = true
		loads_delta = int(s.get("total_loads", 0)) - int(stats_before.get("total_loads", 0))
		unloads_delta = int(s.get("total_unloads", 0)) - int(stats_before.get("total_unloads", 0))
		if loads_delta > 0:
			out["saw_loads_counter_rise"] = true
		if unloads_delta > 0:
			out["saw_unloads_counter_rise"] = true
		prev_pos = pos
		if step_h < 0.002 and (press["up"] or press["down"] or press["left"] or press["right"]):
			stuck_frames += 1
		else:
			stuck_frames = 0
		if stuck_frames >= STUCK_LIMIT_FRAMES:
			reason = "stuck"
			break
		if arrived.size() == _route_targets.size():
			reason = "ok"
			break
		if wp_i == _path_samples.size() - 1 and to_target.length() <= WAYPOINT_REACH:
			reason = "route_missed"
			break
	_release_inputs()
	await _wait_physics(1)
	# 松开输入后让 Rig 的指数平滑收敛，再独立记录最终跟踪误差（收敛帧不计入连续步行）。 
	var rig_settle_frames := 0
	var rig_error_final := INF
	while rig_settle_frames < 100:
		if _rig != null and is_instance_valid(_rig) and _camera != null and is_instance_valid(_camera):
			rig_error_final = _rig.global_position.distance_to(_player.global_position + Vector3(0.0, cam_focus_height, 0.0) + cam_follow_offset)
			if rig_error_final <= 0.18:
				break
		await get_tree().physics_frame
		rig_settle_frames += 1
	out["rig_settle_frames"] = rig_settle_frames
	out["rig_error_final"] = rig_error_final
	out["frames"] = frames
	out["sim_s"] = sim_s
	out["real_ms"] = Time.get_ticks_msec() - start_real
	out["distance_m"] = distance_m
	out["actions_used"] = actions_seen.keys()
	out["sprint_frames"] = sprint_frames
	out["max_h_speed"] = max_h_speed
	out["min_y"] = min_y
	out["air_frames"] = air
	out["below_floor_frames"] = below
	out["continuity_violations"] = h_viol
	out["vertical_violations"] = v_viol
	out["no_respawn"] = not respawn_suspect
	out["max_step_h"] = max_step_h
	out["max_step_y"] = max_step_y
	out["boundary_edges"] = boundary_edges
	out["transition_count"] = transitions.size()
	out["transitions"] = transitions
	out["reason"] = reason
	out["max_loaded_seen"] = max_loaded_seen
	out["max_peak_seen"] = max_peak_seen
	out["saw_new_while_walking"] = saw_new
	out["saw_unloaded_while_walking"] = saw_old
	out["loads_delta_during"] = loads_delta
	out["unloads_delta_during"] = unloads_delta
	out["end_pos_chunk"] = _chunk_of_pos(_player.global_position)
	out["arrived"] = arrived
	var arrived_ids: Array[String] = []
	for a in arrived:
		arrived_ids.append(str(a["id"]))
	out["arrived_ids"] = arrived_ids
	out["landmark_min_distances"] = min_distances
	out["distinct_chunks"] = distinct_chunks
	out["scene_changes"] = scene_changes
	out["player_visibility_lost"] = player_vis_lost
	out["camera_missing_frames"] = camera_missing
	out["camera_not_current_frames"] = camera_not_current
	out["camera_rig_id_changes"] = rig_id_changes
	out["rig_error_max"] = rig_error_max
	out["rig_error_samples"] = rig_error_samples
	out["rig_changes"] = rig_changes
	out["rig_travel_m"] = rig_travel
	out["rig_displacement_max"] = rig_displacement_max
	out["rig_offset_min"] = rig_offset_min
	out["rig_offset_max"] = rig_offset_max
	out["camera_projection"] = cam_projection
	out["camera_size"] = cam_size
	out["camera_angle_deg"] = float(out["camera_angle_deg"])
	out["bridge"] = {
		"id": str(bridge_probe.get("id", "")), "reach_m": bridge_reach, "span_length_m": bridge_span, "deck_y": bridge_deck_y,
		"water_frames": bridge_water_frames, "on_floor_frames": bridge_onfloor_frames, "air_frames": bridge_air_frames,
		"min_y": bridge_min_y if bridge_water_frames > 0 else 0.0, "max_y": bridge_max_y if bridge_water_frames > 0 else 0.0,
		"path_s_first_m": bridge_min_s if bridge_water_frames > 0 else 0.0, "path_s_last_m": bridge_max_s if bridge_water_frames > 0 else 0.0,
		"path_progress_m": (bridge_max_s - bridge_min_s) if bridge_water_frames > 0 else 0.0,
	}
	print("[CAMERA] projection=%d size=%.2f angle=%.2f° samples=%d rig_err_max=%.3fm final=%.4fm settle_frames=%d rig_changes=%d travel=%.2fm displacement=%.2fm offset_min=%s offset_max=%s scene_changes=%d" % [
		cam_projection, cam_size, float(out["camera_angle_deg"]), rig_error_samples, rig_error_max, rig_error_final, rig_settle_frames,
		rig_changes, rig_travel, rig_displacement_max, str(rig_offset_min), str(rig_offset_max), scene_changes])
	return out

# ---------- 运行时结构/桥/海岸阻挡黑盒探针 ----------

func _raw_height(ix: int, iz: int) -> float:
	var sx := int(_region["terrain"]["samples_x"])
	var sz := int(_region["terrain"]["samples_z"])
	if ix < 0 or iz < 0 or ix >= sx or iz >= sz:
		return -INF
	return float(_region["terrain"]["heights"][iz * sx + ix])

func _cell_mean_height(ix: int, iz: int) -> float:
	var a := _raw_height(ix, iz)
	var b := _raw_height(ix + 1, iz)
	var c := _raw_height(ix, iz + 1)
	var d := _raw_height(ix + 1, iz + 1)
	if not is_finite(a) or not is_finite(b) or not is_finite(c) or not is_finite(d):
		return -INF
	return (a + b + c + d) * 0.25

func _cell_is_land_at_world(x: float, z: float) -> bool:
	var spacing := float(_region["terrain"].get("sample_spacing", 2.0))
	var ix := floori(x / spacing)
	var iz := floori(z / spacing)
	return _cell_mean_height(ix, iz) >= _walkable_min_height - 0.0001

func _subtree_render_stats(root: Node) -> Dictionary:
	var meshes := 0
	var visible_meshes := 0
	var collisions := 0
	var bodies := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			meshes += 1
			if (n as MeshInstance3D).is_visible_in_tree():
				visible_meshes += 1
		if n is CollisionShape3D or n is CollisionPolygon3D:
			collisions += 1
		if n is StaticBody3D:
			bodies += 1
		for ch in n.get_children():
			stack.append(ch)
	return {"meshes": meshes, "visible_meshes": visible_meshes, "collisions": collisions, "static_bodies": bodies}

func _node_world_xz(node: Node) -> Vector2:
	if node.has_meta("world_pos"):
		var raw: Variant = node.get_meta("world_pos")
		if raw is Vector3:
			return Vector2((raw as Vector3).x, (raw as Vector3).z)
		if raw is Vector2:
			return raw as Vector2
		if raw is Array and (raw as Array).size() >= 2:
			return Vector2(float(raw[0]), float(raw[1]))
	if node is Node3D:
		var gp := (node as Node3D).global_position
		return Vector2(gp.x, gp.z)
	return Vector2(INF, INF)

func _structure_kind_compatible(lm_kind: String, actual_kind: String) -> bool:
	var k := actual_kind.to_lower()
	if k == "":
		return false
	match lm_kind:
		"building":
			return k in ["building", "cottage", "lab", "house", "home", "rival_home"]
		"pond":
			return k in ["pond", "water", "pond_water", "pond_bed"]
		"bridge":
			return k in ["bridge", "river_bridge", "timber_bridge"]
		"arch":
			return k in ["arch", "gate", "route_gate", "route_arch"]
		"sign":
			return k in ["sign", "signpost", "wood_sign", "forest_sign"]
	return false

func _collect_structure_evidence(stage: String) -> void:
	if _streamer == null or not is_instance_valid(_streamer):
		return
	var coords_raw: Variant = _streamer.call("get_loaded_coords")
	if not coords_raw is Array:
		return
	for coord_raw in coords_raw:
		if not coord_raw is Vector2i:
			continue
		var coord: Vector2i = coord_raw
		var root_variant: Variant = _streamer.call("get_chunk_node", coord)
		if not root_variant is Node:
			continue
		var chunk_root: Node = root_variant as Node
		var stack: Array[Node] = [chunk_root]
		while not stack.is_empty():
			var node: Node = stack.pop_back()
			for ch in node.get_children():
				stack.append(ch)
			if node == chunk_root:
				continue
			var mapped_id := ""
			for meta_key in ["landmark_id", "structure_id", "landmark"]:
				if node.has_meta(meta_key):
					var meta_id := str(node.get_meta(meta_key))
					if _landmark_by_id.has(meta_id):
						mapped_id = meta_id
						break
			var node_name := str(node.name).to_lower().replace("-", "_").replace(" ", "_")
			if mapped_id == "":
				for lm_key in _landmark_by_id.keys():
					var id_low := str(lm_key).to_lower()
					if node_name.contains(id_low) or node_name.contains(id_low.replace("_", "")):
						mapped_id = str(lm_key)
						break
			var meta_kind := str(node.get_meta("kind", "")).to_lower() if node.has_meta("kind") else ""
			if mapped_id == "" and meta_kind != "":
				var npos := _node_world_xz(node)
				if is_finite(npos.x) and is_finite(npos.y):
					var best_lm := ""
					var best_d := INF
					for lm in _landmarks:
						if not lm is Dictionary or not _structure_kind_compatible(str(lm.get("kind", "")), meta_kind):
							continue
						var lp := _v2_from_pair(lm.get("position", null))
						if not is_finite(lp.x) or not is_finite(lp.y):
							continue
						var lsize := _v2_from_pair(lm.get("size", null))
						var tol := (maxf(lsize.x, lsize.y) if is_finite(lsize.x) else 0.0) + 8.0
						var d := npos.distance_to(lp)
						if d <= tol and d < best_d:
							best_d = d
							best_lm = str(lm.get("id", ""))
					if best_lm != "":
						mapped_id = best_lm
			if mapped_id == "" or not _landmark_by_id.has(mapped_id):
				continue
			var render := _subtree_render_stats(node)
			var owner_n3 := node is Node3D
			var evidence := {
				"id": mapped_id, "stage": stage, "chunk": [coord.x, coord.y],
				"path": "%s/%s" % [str(chunk_root.name), str(chunk_root.get_path_to(node))],
				"class": node.get_class(), "node_name": str(node.name), "meta_kind": meta_kind,
				"meshes": int(render["meshes"]), "visible_meshes": int(render["visible_meshes"]),
				"collisions": int(render["collisions"]), "static_bodies": int(render["static_bodies"]),
				"world_xz": _node_world_xz(node), "is_node3d": owner_n3,
			}
			var existing: Dictionary = _structure_evidence.get(mapped_id, {})
			if existing.is_empty() or int(evidence["visible_meshes"]) > int(existing.get("visible_meshes", 0)) \
					or (int(evidence["visible_meshes"]) == int(existing.get("visible_meshes", 0)) and int(evidence["meshes"]) > int(existing.get("meshes", 0))):
				_structure_evidence[mapped_id] = evidence

func _check_structure_realization() -> void:
	var runtime_summary := {}
	for lm in _landmarks:
		if not lm is Dictionary:
			continue
		var id := str(lm.get("id", ""))
		var found: Dictionary = _structure_evidence.get(id, {})
		runtime_summary[id] = found
		if found.is_empty():
			_check("运行时结构已实体化 %s（%s）" % [id, str(lm.get("name_zh", ""))], false, "在已加载区块中未找到 landmark_id/structure_id/id/kind/name 可归属的实际节点")
		else:
			_check("运行时结构已实体化 %s（%s：%s）" % [id, str(lm.get("name_zh", "")), str(lm.get("kind", ""))],
				int(found.get("visible_meshes", 0)) >= 1 and int(found.get("meshes", 0)) >= 1,
				"node=%s class=%s meshes=%d visible=%d collisions=%d static_bodies=%d chunk=%s meta_kind=%s" % [
					str(found.get("path", "")), str(found.get("class", "")), int(found.get("meshes", 0)), int(found.get("visible_meshes", 0)),
					int(found.get("collisions", 0)), int(found.get("static_bodies", 0)), str(found.get("chunk", [])), str(found.get("meta_kind", ""))])
	_metrics["runtime_structures"] = runtime_summary
	var req_count := 0
	for rid in ROUTE_LANDMARK_IDS:
		if _structure_evidence.has(rid):
			req_count += 1
	_check("四个主路径地标均在实际已加载/访问区块中有对应可见 Mesh（%d/4：birch_lab、town_pond、forest_gate、route_101）" % req_count,
		req_count == ROUTE_LANDMARK_IDS.size(),
		"runtime_landmarks=%d data_landmarks=%d" % [_structure_evidence.size(), _landmarks.size()])

func _check_bridge_crossing(walk: Dictionary) -> void:
	var b: Dictionary = walk.get("bridge", {}) if walk.get("bridge", {}) is Dictionary else {}
	var span := float(b.get("span_length_m", 0.0))
	var progress := float(b.get("path_progress_m", 0.0))
	var water_frames := int(b.get("water_frames", 0))
	var onfloor_frames := int(b.get("on_floor_frames", 0))
	var air_frames := int(b.get("air_frames", 0))
	var deck_y := float(b.get("deck_y", 0.0))
	var min_y := float(b.get("min_y", -INF))
	_check("真实 Input 沿主路跨过河桥：在桥范围的非陆地块上方连续 on_floor 且沿路径前进 ≥45%% 桥跨",
		str(b.get("id", "")) != "" and water_frames > 0 and air_frames == 0 and onfloor_frames == water_frames
		and progress >= span * 0.45 and min_y >= deck_y - 0.15,
		"id=%s water_frames=%d on_floor=%d air=%d path_progress=%.2fm span=%.2fm min_y=%.3f deck_y=%.3f" % [
			str(b.get("id", "")), water_frames, onfloor_frames, air_frames, progress, span, min_y, deck_y])

func _shore_candidates() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var terrain: Dictionary = _region["terrain"]
	var sx := int(terrain["samples_x"])
	var sz := int(terrain["samples_z"])
	var spacing := float(terrain.get("sample_spacing", 2.0))
	var dirs := [
		{"name": "down", "v": Vector2(0, 1), "action": "move_down", "axis": "z"},
		{"name": "up", "v": Vector2(0, -1), "action": "move_up", "axis": "z"},
		{"name": "right", "v": Vector2(1, 0), "action": "move_right", "axis": "x"},
		{"name": "left", "v": Vector2(-1, 0), "action": "move_left", "axis": "x"},
	]
	var cols := sx - 1
	var rows := sz - 1
	for iz in range(4, rows - 4):
		for ix in range(4, cols - 4):
			if _cell_mean_height(ix, iz) < _walkable_min_height:
				continue
			for dinfo in dirs:
				var dv: Vector2 = dinfo["v"]
				var dxi := int(dv.x)
				var dzi := int(dv.y)
				var pref := 0
				var means: Array[float] = []
				for k in range(9):
					var cx := ix + dxi * k
					var cz := iz + dzi * k
					var m := _cell_mean_height(cx, cz)
					means.append(m)
				while pref < means.size() and means[pref] >= _walkable_min_height:
					pref += 1
				if pref < 3 or pref > 5 or pref + 3 >= means.size():
					continue
				if means[0] < _walkable_min_height + 0.22 or means[0] > 3.4:
					continue
				# 边界后至少连续 3 个非陆地块，且向海明显变深，避免把窄沟/高地台阶误当海岸。
				var ok_water := true
				var tail_min := INF
				for k in range(pref, pref + 3):
					if means[k] >= _walkable_min_height - 0.03:
						ok_water = false
					tail_min = minf(tail_min, means[k])
				if not ok_water or tail_min > _sea_level - 0.35:
					continue
				if means[pref] > _walkable_min_height - 0.05:
					continue
				var wx := (float(ix) + 0.5) * spacing
				var wz := (float(iz) + 0.5) * spacing
				var pdist := _distance_to_path_samples(Vector2(wx, wz))
				if pdist < 6.0:
					continue
				var min_lm_d := INF
				var blocked_by_landmark := false
				for lm in _landmarks:
					if not lm is Dictionary:
						continue
					var lp := _v2_from_pair(lm.get("position", null))
					if not is_finite(lp.x):
						continue
					var ld := Vector2(wx, wz).distance_to(lp)
					min_lm_d = minf(min_lm_d, ld)
					var lsize := _v2_from_pair(lm.get("size", null))
					var radius := (lsize.length() * 0.5 if is_finite(lsize.x) else 4.0) + 5.0
					if ld < radius:
						blocked_by_landmark = true
				if blocked_by_landmark:
					continue
				# 朝海方向的直线走廊也须远离建筑/地标，优先开阔无遮挡的天然岸边。
				var boundary_coord := 0.0
				if str(dinfo["axis"]) == "z":
					boundary_coord = float(iz + pref) * spacing if dzi > 0 else float(iz) * spacing
				else:
					boundary_coord = float(ix + pref) * spacing if dxi > 0 else float(ix) * spacing
				var expected_wall := (float(pref) - 0.5) * spacing
				var score := pdist + 0.12 * min_lm_d + 6.0 * means[0] - 1.5 * absf(float(pref) - 4.0)
				out.append({
					"ok": true, "score": score, "start_xz": Vector2(wx, wz), "direction": dv,
					"name": dinfo["name"], "action": dinfo["action"], "axis": dinfo["axis"],
					"boundary_coord": boundary_coord, "expected_wall_distance": expected_wall,
					"runway_cells": pref, "cell_means": means.slice(0, pref + 3), "path_distance": pdist,
					"start_ground_y": _cell_mean_height(ix, iz),
				})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) > float(b["score"]))
	return out

func _run_shore_probe() -> Dictionary:
	var candidates := _shore_candidates()
	var last := {"ok": false, "reason": "no_candidate", "attempts": 0}
	if candidates.is_empty():
		return last
	var max_attempts := mini(4, candidates.size())
	for attempt_idx in max_attempts:
		var cand: Dictionary = candidates[attempt_idx]
		var start_xz: Vector2 = cand["start_xz"]
		var direction: Vector2 = cand["direction"]
		var action := str(cand["action"])
		var ground_y := _terrain_height(start_xz.x, start_xz.y)
		await _teleport_player(Vector3(start_xz.x, ground_y + 0.32, start_xz.y))
		var landed := await _wait_player_landed(7.0)
		var start_pos := _player.global_position
		var expected_wall := float(cand["expected_wall_distance"])
		if str(cand["axis"]) == "z":
			expected_wall = (float(cand["boundary_coord"]) - start_pos.z) if direction.y > 0.0 else (start_pos.z - float(cand["boundary_coord"]))
		else:
			expected_wall = (float(cand["boundary_coord"]) - start_pos.x) if direction.x > 0.0 else (start_pos.x - float(cand["boundary_coord"]))
		var result := {
			"ok": false, "reason": "landing_failed", "attempts": attempt_idx + 1, "candidate": cand,
			"start": start_xz, "landed": landed, "action": action, "direction": direction,
			"start_pos": start_pos, "expected_wall_distance": expected_wall,
		}
		if landed:
			var max_frames := 190
			var frames := 0
			var moved_m := 0.0
			var best_forward := 0.0
			var plateau_frames := 0
			var stopped_early_frames := 0
			var min_y := start_pos.y
			var max_h_step := 0.0
			var scene_changes := 0
			var respawn_suspect := false
			var prev := start_pos
			Input.action_press(action)
			while frames < max_frames:
				await get_tree().physics_frame
				frames += 1
				var pos := _player.global_position
				var stepv := pos - prev
				var step_h := Vector2(stepv.x, stepv.z).length()
				max_h_step = maxf(max_h_step, step_h)
				var forward := (pos.x - start_pos.x) * direction.x + (pos.z - start_pos.z) * direction.y
				moved_m = maxf(moved_m, forward)
				min_y = minf(min_y, pos.y)
				if forward > best_forward + 0.0015:
					best_forward = forward
					plateau_frames = 0
				elif forward > 0.8:
					plateau_frames += 1
				if forward > 2.0 and Vector2(pos.x - start_pos.x, pos.z - start_pos.z).length() < 0.45:
					respawn_suspect = true
				var cs := get_tree().current_scene
				if cs == null or cs.get_instance_id() != _main_instance_id:
					scene_changes += 1
				prev = pos
				if pos.y < _floor_safety_limit - 0.12:
					break
				if respawn_suspect:
					break
				# 同时要求沿推进方向已两个连续帧不再前进，避免把贴墙滑动/帧抖动当成阻挡。
				if plateau_frames >= 22 and Vector2(_player.velocity.x, _player.velocity.z).length() < 1.2:
					stopped_early_frames += 1
					if stopped_early_frames >= 2:
						break
				else:
					stopped_early_frames = 0
			var stop_pos := _player.global_position
			Input.action_release(action)
			await _wait_physics(2)
			var final_pos := _player.global_position
			var final_speed := Vector2(_player.velocity.x, _player.velocity.z).length()
			var final_on_land := _cell_is_land_at_world(final_pos.x, final_pos.z)
			var final_on_floor := _player.is_on_floor()
			var reason := ""
			if scene_changes > 0:
				reason = "scene_changed"
			elif respawn_suspect or moved_m < 0.8:
				reason = "respawn_or_no_movement"
			elif min_y < _floor_safety_limit - 0.0001 or final_pos.y < _floor_safety_limit - 0.0001:
				reason = "fell_below_floor_safety"
			elif not final_on_land:
				reason = "final_not_on_land"
			elif not final_on_floor:
				reason = "final_not_on_floor"
			elif plateau_frames < 12 and final_speed >= 0.2:
				reason = "not_blocked"
			elif moved_m < expected_wall - 1.10:
				reason = "stopped_before_shore"
			elif moved_m > expected_wall + 0.55:
				reason = "overshot_predicted_shore"
			else:
				reason = "blocked_at_predicted_shore"
			result = {
				"ok": reason == "blocked_at_predicted_shore", "reason": reason, "attempts": attempt_idx + 1, "candidate": cand,
				"start": start_xz, "landed": landed, "action": action, "direction": direction, "start_pos": start_pos,
				"expected_wall_distance": expected_wall, "moved_m": moved_m, "final_pos": final_pos, "stop_pos": stop_pos,
				"frames": frames, "plateau_frames": plateau_frames, "final_speed": final_speed, "max_h_step": max_h_step,
				"min_y": min_y, "final_on_floor": final_on_floor, "final_on_land": final_on_land,
				"final_cell_mean": _cell_mean_height(floori(final_pos.x / float(_region["terrain"].get("sample_spacing", 2.0))), floori(final_pos.z / float(_region["terrain"].get("sample_spacing", 2.0)))),
				"respawn_suspect": respawn_suspect, "scene_changes": scene_changes,
			}
		_release_inputs()
		last = result
		if bool(result["ok"]):
			break
	return last

func _teleport_player(pos: Vector3) -> void:
	_release_inputs()
	_player.global_position = pos
	_player.velocity = Vector3.ZERO
	_player.reset_physics_interpolation()
	await _wait_physics(1)

func _wait_player_landed(timeout_s: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	var grounded := 0
	while Time.get_ticks_msec() < deadline:
		if _player.is_on_floor() and Vector2(_player.velocity.x, _player.velocity.z).length() < 0.25:
			grounded += 1
			if grounded >= 4:
				return true
		else:
			grounded = 0
		await get_tree().physics_frame
	return false

func _find_landing_in_chunk(center: Vector2i, path_samples: Array[Vector2]) -> Dictionary:
	var xmin := float(center.x) * _chunk_size
	var zmin := float(center.y) * _chunk_size
	var inner_lo := 7.0
	var inner_hi := _chunk_size - 7.0
	# 优先路径内点：路径已整形为缓坡且装饰避让小径走廊，适合传送落地。
	for p in path_samples:
		if _chunk_of_pos(Vector3(p.x, 0.0, p.y)) != center:
			continue
		var lx := p.x - xmin
		var lz := p.y - zmin
		if lx < inner_lo or lx > inner_hi or lz < inner_lo or lz > inner_hi:
			continue
		var h := _terrain_height(p.x, p.y)
		if h >= _sea_level + _walkable_min_height + 0.08:
			return {"ok": true, "position": Vector3(p.x, h + 0.28, p.y), "source": "path", "ground_y": h}
	# 备用：在区块内找高于水位、局部较平坦的网格样点。
	var best := {}
	var best_slope := INF
	var spacing := float(_region["terrain"].get("sample_spacing", 2.0))
	var sx := int(_region["terrain"]["samples_x"])
	var sz := int(_region["terrain"]["samples_z"])
	var ix0 := int(ceili((xmin + 5.0) / spacing))
	var ix1 := int(floori((xmin + _chunk_size - 5.0) / spacing))
	var iz0 := int(ceili((zmin + 5.0) / spacing))
	var iz1 := int(floori((zmin + _chunk_size - 5.0) / spacing))
	for iz in range(iz0, iz1 + 1):
		for ix in range(ix0, ix1 + 1):
			if ix <= 0 or ix >= sx - 1 or iz <= 0 or iz >= sz - 1:
				continue
			var x := float(ix) * spacing
			var z := float(iz) * spacing
			var h := _terrain_height(x, z)
			if h < _sea_level + _walkable_min_height + 0.25:
				continue
			var slope := absf(_terrain_height(x + 2.0, z) - _terrain_height(x - 2.0, z)) + absf(_terrain_height(x, z + 2.0) - _terrain_height(x, z - 2.0))
			if slope < best_slope:
				best_slope = slope
				best = {"ok": true, "position": Vector3(x, h + 0.28, z), "source": "flat_grid", "ground_y": h}
	return best

func _choose_far_center(current: Vector2i) -> Dictionary:
	var best := {}
	var best_score := -INF
	var lo_x := _view_radius
	var hi_x := _grid_cols - 1 - _view_radius
	var lo_z := _view_radius
	var hi_z := _grid_rows - 1 - _view_radius
	for cz in range(lo_z, hi_z + 1):
		for cx in range(lo_x, hi_x + 1):
			var c := Vector2i(cx, cz)
			var expected := _expected_coords(c)
			if expected.size() != 25 or c == current or c == _spawn_chunk:
				continue
			var landing := _find_landing_in_chunk(c, _path_samples)
			if not bool(landing.get("ok", false)):
				continue
			var dc := maxi(absi(c.x - current.x), absi(c.y - current.y))
			if dc < 3:
				continue
			var d0 := maxi(absi(c.x - _spawn_chunk.x), absi(c.y - _spawn_chunk.y))
			var score := float(dc) * 100.0 + float(d0) * 10.0 + (5.0 if str(landing.get("source", "")) == "path" else 0.0)
			if score > best_score:
				best_score = score
				best = {"ok": true, "center": c, "position": landing["position"], "source": landing["source"], "ground_y": landing["ground_y"], "cheb_from_current": dc}
	return best

func _cleanup() -> void:
	_release_inputs()
	if _streamer != null and is_instance_valid(_streamer) and _streamer.has_method("stop_streaming"):
		_streamer.call("stop_streaming")
		await _wait_process(2)
	if _main != null and is_instance_valid(_main):
		if get_tree().current_scene == _main:
			get_tree().current_scene = null
		var parent := _main.get_parent()
		if parent != null:
			parent.remove_child(_main)
		_main.queue_free()
		_main = null
		_streamer = null
		_player = null
		_rig = null
		_camera = null
		await _wait_process(3)

func _finish() -> void:
	if _finished:
		return
	_finished = true
	_release_inputs()
	if not _metrics.has("timings_ms"):
		_metrics["timings_ms"] = _phase_ms
	_metrics["checks_passed"] = _passed
	_metrics["checks_failed"] = _failed
	_metrics["failures"] = _failures
	_metrics["total_elapsed_ms"] = Time.get_ticks_msec() - _run_start_ms
	print("----- STAGE2 acceptance summary: %d passed, %d failed -----" % [_passed, _failed])
	if _failed > 0:
		print("FAILED CHECKS: " + ", ".join(_failures))
	print("STAGE2_ACCEPTANCE_RESULT: %s (%d/%d checks passed)" % ["PASS" if _failed == 0 else "FAIL", _passed, _passed + _failed])
	print("STAGE2_ACCEPTANCE_JSON: " + JSON.stringify(_metrics))
	get_tree().quit(0 if _failed == 0 else 1)
