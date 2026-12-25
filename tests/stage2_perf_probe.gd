extends Node
## t9 / stage2-review 独立只读性能与一致性探针（不修改任何实现）。
##
## 用法：
##   * 无头一致性审计：Godot --headless --path <project> res://tests/stage2_perf_probe.tscn -- --core-only
##   * 完整性能测量：  Godot --path <project> res://tests/stage2_perf_probe.tscn
##   探针真实实例化 res://scenes/stage2/stage2.tscn，从实例化前计时到首次 streaming_settled，
##   随后静止观察 5 秒并沿 region.path 用真实输入动作跨越多个区块，期间采样帧时间、提交预算、
##   已加载/峰值/单块网格数/计划缓存等公开统计。所有结果以 STAGE2_PERF_JSON 单行输出，
##   同时写入 user://stage2_perf_probe.json。

const REGION_PATH := "res://data/world/h01_region.json"
const STAGE2_SCENE_PATH := "res://scenes/stage2/stage2.tscn"
const ChunkMath := preload("res://scripts/world/chunk_math.gd")
const ChunkPlanner := preload("res://scripts/world/chunk_planner.gd")

const CORE_ONLY_FLAG := "--core-only"
const IDLE_OBSERVE_SEC := 5.0
const MOVE_TIME_LIMIT_SEC := 70.0
const MOVE_MIN_CHUNK_TRANSITIONS := 6
const TREE_STRUCTURE_CLEARANCE := 1.4
const DECOR_STRUCTURE_CLEARANCE := 0.6

var _result: Dictionary = {}
var _finished := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if CORE_ONLY_FLAG in OS.get_cmdline_user_args():
		var audit := _audit_core()
		print("STAGE2_CORE_AUDIT_JSON: " + JSON.stringify(audit))
		print("STAGE2_PERF_DONE: core-only")
		get_tree().quit(0)
		return
	call_deferred("_run_full_probe")


# ---------------------------------------------------------------------------
# 1) 纯数据一致性审计：真实 H01 region -> ChunkPlanner.plan_chunk（全部 81 块）
# ---------------------------------------------------------------------------

func _load_region() -> Dictionary:
	var text := FileAccess.get_file_as_string(REGION_PATH)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed
	return {}


func _audit_core() -> Dictionary:
	var out: Dictionary = {}
	var region := _load_region()
	out["region_loaded"] = not region.is_empty()
	if region.is_empty():
		out["error"] = "cannot load region"
		return out
	var validation: PackedStringArray = ChunkMath.validate_region(region)
	out["validation_errors"] = validation.size()
	var cols := int(region["grid_cols"])
	var rows := int(region["grid_rows"])
	var chunk_size := float(region["chunk_size"])
	var terrain: Dictionary = region["terrain"]
	var grid := int(terrain["subdivisions"])
	var stride := grid + 1
	var spacing := float(terrain["sample_spacing"])
	var max_mesh_budget := int(region["budgets"]["max_meshes_per_chunk"])
	var plans: Dictionary = {}
	for cz in range(rows):
		for cx in range(cols):
			var coord := Vector2i(cx, cz)
			plans[coord] = ChunkPlanner.plan_chunk(region, coord)

	out["plans"] = plans.size()
	out["expected_plans"] = cols * rows

	# --- budget / composition ---
	var max_estimated := 0
	var max_estimated_coord := Vector2i.ZERO
	var over_budget: Array = []
	var total_meshes_est := 0
	var total_trees := 0
	var total_rocks := 0
	var total_flowers := 0
	var total_structures := 0
	var total_signs := 0
	var total_shore_walls := 0
	var total_skipped_bridge_walls := 0
	var water_chunks := 0
	var world_terrain_errors := 0
	var max_world_height_err := 0.0
	var indices_not_upward := 0
	var water_flag_mismatch := 0
	var forbidden_decor_self: Array = []

	for coord_v in plans.keys():
		var coord: Vector2i = coord_v
		var plan: Dictionary = plans[coord]
		var budget: Dictionary = plan["budget"]
		var est := int(budget["estimated_meshes"])
		total_meshes_est += est
		if est > max_estimated:
			max_estimated = est
			max_estimated_coord = coord
		if est > max_mesh_budget:
			over_budget.append({"coord": str(coord), "estimated": est})
		total_trees += int(budget["tree_count"])
		total_rocks += int(budget["rock_count"])
		total_flowers += int(budget["flower_patch_count"])
		total_structures += int(budget["structure_count"])
		total_signs += int(budget["sign_count"])
		total_shore_walls += int(budget["shore_wall_count"])
		total_skipped_bridge_walls += int(plan.get("shore_walls_skipped_for_bridges", 0))
		if bool(plan["water"]["visible"]):
			water_chunks += 1
		var desired_water := false
		var tp: Dictionary = plan["terrain"]
		var verts: PackedVector3Array = tp["vertices"]
		var normals: PackedVector3Array = tp["normals"]
		var colors: PackedColorArray = tp["colors"]
		var idx: PackedInt32Array = tp["indices"]
		var origin: Vector2 = plan["world_origin"]
		var sea := float(region["water"]["sea_level"])
		for i in range(verts.size()):
			var v: Vector3 = verts[i]
			var gx := float(i % stride) * spacing
			var gz := float(i / stride) * spacing
			if absf(v.x - gx) > 1e-4 or absf(v.z - gz) > 1e-4:
				world_terrain_errors += 1
			var sampled := ChunkMath.sample_height_world(region, origin.x + v.x, origin.y + v.z)
			var err := absf(v.y - sampled)
			max_world_height_err = maxf(max_world_height_err, err)
			if v.y < sea + 0.02 - 0.0005:
				desired_water = true
		if desired_water != bool(plan["water"]["visible"]):
			water_flag_mismatch += 1
		for tri in range(0, idx.size(), 3):
			var a: Vector3 = verts[idx[tri]]
			var b: Vector3 = verts[idx[tri + 1]]
			var c: Vector3 = verts[idx[tri + 2]]
			if (b - a).cross(c - a).y <= 0.0:
				indices_not_upward += 1

	out["max_estimated_meshes"] = max_estimated
	out["max_estimated_coord"] = str(max_estimated_coord)
	out["max_mesh_budget"] = max_mesh_budget
	out["over_budget_chunks"] = over_budget
	out["total_estimated_meshes_all81"] = total_meshes_est
	out["total_trees_all81"] = total_trees
	out["total_rocks_all81"] = total_rocks
	out["total_flower_patches_all81"] = total_flowers
	out["total_structures_all81"] = total_structures
	out["total_signs_all81"] = total_signs
	out["total_shore_walls_all81"] = total_shore_walls
	out["total_bridge_exempt_walls_all81"] = total_skipped_bridge_walls
	out["water_chunks"] = water_chunks
	out["terrain_vertex_formula_errors"] = world_terrain_errors
	out["max_terrain_world_height_err"] = max_world_height_err
	out["indices_not_upward"] = indices_not_upward
	out["water_flag_mismatch"] = water_flag_mismatch

	# --- seam continuity: heights / normals / colors on shared border vertices ---
	var seam: Dictionary = {
		"pairs": 0, "vertices": 0,
		"height_max_abs_diff": 0.0,
		"normal_max_component_diff": 0.0, "normal_min_dot": 1.0,
		"color_max_abs_diff": 0.0, "color_mismatch_vertices": 0,
		"color_examples": [],
		"water_seam_mismatch": 0,
	}
	for cz in range(rows):
		for cx in range(cols):
			if cx + 1 < cols:
				_compare_seam(seam, plans[Vector2i(cx, cz)], plans[Vector2i(cx + 1, cz)], true, grid, stride, chunk_size, spacing)
			if cz + 1 < rows:
				_compare_seam(seam, plans[Vector2i(cx, cz)], plans[Vector2i(cx, cz + 1)], false, grid, stride, chunk_size, spacing)
	seam["color_mismatch_pct"] = (100.0 * float(seam["color_mismatch_vertices"]) / float(maxi(int(seam["vertices"]), 1)))
	out["seam"] = seam

	# --- terrain cross-border structure decor exclusion (planner only excludes same-chunk structures) ---
	var all_structures: Array = []
	for coord_v in plans.keys():
		var plan: Dictionary = plans[coord_v]
		for st_v in plan["structures"]:
			var st: Dictionary = st_v
			var copy: Dictionary = st.duplicate(true)
			copy["_chunk"] = coord_v
			all_structures.append(copy)
	var cross_hits: Array = []
	var cross_hit_kinds: Dictionary = {}
	for coord_v in plans.keys():
		var coord: Vector2i = coord_v
		var plan: Dictionary = plans[coord]
		var origin: Vector2 = plan["world_origin"]
		var decor_items: Array = []
		for t in plan["trees"]:
			decor_items.append({"kind": "tree", "wp": t["world_pos"], "scale": float(t["scale"]), "variant": int(t["variant"])})
		for r in plan["rocks"]:
			decor_items.append({"kind": "rock", "wp": origin + (r["local_pos"] as Vector2)})
		for f in plan["flowers"]:
			decor_items.append({"kind": "flower", "wp": f["world_pos"]})
		for di in decor_items:
			var wp: Vector2 = di["wp"]
			var margin := TREE_STRUCTURE_CLEARANCE if di["kind"] == "tree" else DECOR_STRUCTURE_CLEARANCE
			for st in all_structures:
				if st["_chunk"] == coord:
					continue
				var center: Vector2 = st["world_pos"]
				var hit := false
				var radius := -1.0
				var raw_r: Variant = st.get("exclude_radius", st.get("radius", null))
				if (raw_r is float or raw_r is int) and float(raw_r) > 0.0:
					radius = float(raw_r)
				var size: Vector2 = st["size"]
				if radius > 0.0:
					hit = wp.distance_to(center) < radius + margin
				elif size.x > 0.0 and size.y > 0.0:
					var rot := float(st["rotation_y"])
					var c := cos(rot)
					var s := sin(rot)
					var d := wp - center
					var lx := d.x * c - d.y * s
					var lz := d.x * s + d.y * c
					hit = absf(lx) <= size.x * 0.5 + margin and absf(lz) <= size.y * 0.5 + margin
				if hit:
					var kind: String = di["kind"]
					cross_hit_kinds[kind] = int(cross_hit_kinds.get(kind, 0)) + 1
					if cross_hits.size() < 24:
						cross_hits.append({
							"decor_kind": kind, "decor_chunk": str(coord), "world_pos": [snappedf(wp.x, 0.01), snappedf(wp.y, 0.01)],
							"structure_id": str(st["id"]), "structure_kind": str(st["kind"]), "structure_chunk": str(st["_chunk"]),
							"structure_center": [snappedf(center.x, 0.01), snappedf(center.y, 0.01)], "margin": margin,
							"distance_to_center": snappedf(wp.distance_to(center), 0.01),
						})
	out["cross_chunk_structure_decor_hits"] = cross_hits.size()
	out["cross_chunk_structure_decor_hit_kinds"] = cross_hit_kinds
	out["cross_chunk_structure_decor_examples"] = cross_hits

	# --- bridge shore walls: no emitted wall center may lie inside a bridge deck rect ---
	var bridges: Array = []
	for lm_v in region.get("landmarks", []):
		if lm_v is Dictionary and str(lm_v.get("kind", "")) == "bridge":
			var sz_v: Variant = lm_v.get("size", null)
			if sz_v != null and sz_v.size() >= 2 and float(sz_v[0]) > 0.0 and float(sz_v[1]) > 0.0:
				bridges.append(lm_v)
	var walls_inside_bridge := 0
	for coord_v in plans.keys():
		var plan: Dictionary = plans[coord_v]
		var origin: Vector2 = plan["world_origin"]
		for wall_v in plan["shore_walls"]:
			var wall: Dictionary = wall_v
			var wc: Vector2 = origin + (wall["local_center"] as Vector2)
			for br in bridges:
				var pos_v: Variant = br["position"]
				var center := Vector2(float(pos_v[0]), float(pos_v[1]))
				var size_v: Variant = br["size"]
				var rot := deg_to_rad(float(br.get("yaw_degrees", 0.0)))
				var c := cos(rot)
				var s := sin(rot)
				var d := wc - center
				var lx := d.x * c - d.y * s
				var lz := d.x * s + d.y * c
				if absf(lx) <= float(size_v[0]) * 0.5 and absf(lz) <= float(size_v[1]) * 0.5:
					walls_inside_bridge += 1
	out["shore_walls_with_center_inside_bridge_deck"] = walls_inside_bridge
	return out


func _compare_seam(seam: Dictionary, a: Dictionary, b: Dictionary, horizontal: bool, grid: int, stride: int, _chunk_size: float, spacing: float) -> void:
	seam["pairs"] = int(seam["pairs"]) + 1
	var ta: Dictionary = a["terrain"]
	var tb: Dictionary = b["terrain"]
	var va: PackedVector3Array = ta["vertices"]
	var vb: PackedVector3Array = tb["vertices"]
	var na: PackedVector3Array = ta["normals"]
	var nb: PackedVector3Array = tb["normals"]
	var ca: PackedColorArray = ta["colors"]
	var cb: PackedColorArray = tb["colors"]
	var origin_a: Vector2 = a["world_origin"]
	var origin_b: Vector2 = b["world_origin"]
	for k in range(grid + 1):
		var ia := 0
		var ib := 0
		if horizontal:
			ia = k * stride + grid
			ib = k * stride
		else:
			ia = grid * stride + k
			ib = k
		seam["vertices"] = int(seam["vertices"]) + 1
		var hdiff := absf(va[ia].y - vb[ib].y)
		seam["height_max_abs_diff"] = maxf(float(seam["height_max_abs_diff"]), hdiff)
		var ndiff := maxf(maxf(absf(na[ia].x - nb[ib].x), absf(na[ia].y - nb[ib].y)), absf(na[ia].z - nb[ib].z))
		seam["normal_max_component_diff"] = maxf(float(seam["normal_max_component_diff"]), ndiff)
		seam["normal_min_dot"] = minf(float(seam["normal_min_dot"]), na[ia].dot(nb[ib]))
		var col_a: Color = ca[ia]
		var col_b: Color = cb[ib]
		var cdiff := maxf(maxf(absf(col_a.r - col_b.r), absf(col_a.g - col_b.g)), absf(col_a.b - col_b.b))
		seam["color_max_abs_diff"] = maxf(float(seam["color_max_abs_diff"]), cdiff)
		if cdiff > 0.0001:
			seam["color_mismatch_vertices"] = int(seam["color_mismatch_vertices"]) + 1
			var examples: Array = seam["color_examples"]
			if examples.size() < 10:
				var world_x := origin_a.x + va[ia].x
				var world_z := origin_a.y + va[ia].z
				examples.append({
					"a": str(a["coord"]), "b": str(b["coord"]), "world_xz": [snappedf(world_x, 0.01), snappedf(origin_b.y + vb[ib].z, 0.01)],
					"color_a": [snappedf(col_a.r, 0.0001), snappedf(col_a.g, 0.0001), snappedf(col_a.b, 0.0001)],
					"color_b": [snappedf(col_b.r, 0.0001), snappedf(col_b.g, 0.0001), snappedf(col_b.b, 0.0001)],
					"max_channel_diff": snappedf(cdiff, 0.0001),
				})


# ---------------------------------------------------------------------------
# 2) 真实 stage2 入口性能测量（占位，待 t7 入口落盘后填充）
# ---------------------------------------------------------------------------

func _run_full_probe() -> void:
	print("STAGE2_PERF_PROBE: waiting for stage2 entry implementation")
	get_tree().quit(2)
