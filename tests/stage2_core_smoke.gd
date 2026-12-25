extends Node
## Stage 2 core smoke — chunk math, planner budgets/structures/bridge
## exemptions, and WorldStreamer scheduling/caching/cleanup.
##
## Run as a scene (tests/stage2_core_smoke.tscn); this node quits the tree with
## exit code 0 on success or 1 on any failed check.
## Internal harness only — not part of the player build.

const ChunkMath = preload("res://scripts/world/chunk_math.gd")
const ChunkPlanner = preload("res://scripts/world/chunk_planner.gd")
const WorldStreamer = preload("res://scripts/world/world_streamer.gd")

const REGION_FILE := "res://data/world/h01_region.json"
const TREE_COST := 12
const ROCK_COST := 2
const FLOWER_COST := 22
const SIGN_COST := 6
const SLOPE_LIMIT := 0.72
const PATH_CLEARANCE := 1.2
const SPAWN_CLEARANCE := 4.0
const LANDMARK_CLEARANCE := 2.5
const TREE_STRUCTURE_CLEARANCE := 1.4
const DECOR_STRUCTURE_CLEARANCE := 0.6
const WATER_EPS := 0.0005


class FakeChunk extends Node3D:
	var plan: Dictionary = {}
	var mesh_count: int = 0

	func _init(p_plan: Dictionary = {}) -> void:
		plan = p_plan
		var budget: Dictionary = p_plan.get("budget", {})
		mesh_count = int(budget.get("estimated_meshes", 0))
		var holder := Node3D.new()
		holder.name = "FakeGeometry"
		add_child(holder)
		for i in range(mesh_count):
			var mesh := MeshInstance3D.new()
			mesh.name = "Mesh_%03d" % i
			holder.add_child(mesh)


var _checks: int = 0
var _checks_before_group: int = 0
var _failures: Array[String] = []
var _group: String = ""
var _start_ms: int = 0
var _streamers: Array = []
var _pair_counter: int = 0


func _ready() -> void:
	_start_ms = Time.get_ticks_msec()
	call_deferred("_run_all")


func _run_all() -> void:
	await get_tree().process_frame
	var groups: Array = [
		["real_region_json", Callable(self, "_test_real_region_file")],
		["chunk_math", Callable(self, "_test_chunk_math")],
		["planner_terrain_boundaries", Callable(self, "_test_planner_terrain")],
		["planner_shore_wall_corner_avg", Callable(self, "_test_shore_wall_corner_avg")],
		["planner_budget_structures_bridge", Callable(self, "_test_planner_budget_structures_bridge")],
		["streamer_initial_cache_reconfigure", Callable(self, "_test_streamer_initial_cache_reconfigure")],
		["streamer_inflight_stop_restart", Callable(self, "_test_streamer_inflight_stop_restart")],
		["streamer_sync_mode", Callable(self, "_test_streamer_sync_mode")],
		["streamer_commit_cap", Callable(self, "_test_streamer_commit_cap")],
		["streamer_time_budget", Callable(self, "_test_streamer_time_budget")],
		["streamer_max_loaded_cap", Callable(self, "_test_streamer_max_loaded_cap")],
		["streamer_stale_inflight_cache", Callable(self, "_test_streamer_stale_inflight_cache")],
	]
	for entry in groups:
		_group = str(entry[0])
		_checks_before_group = _checks
		var before_failures := _failures.size()
		await (entry[1] as Callable).call()
		var new_failures := _failures.size() - before_failures
		var group_checks := _checks - _checks_before_group
		if new_failures == 0:
			print("[PASS] %s (%d checks)" % [_group, group_checks])
		else:
			print("[FAIL] %s (%d failures / %d checks)" % [_group, new_failures, group_checks])

	# Emergency cleanup for any streamer left behind; every scenario also
	# disposes its own pair at the end.
	for streamer_v in _streamers:
		if is_instance_valid(streamer_v):
			streamer_v.stop_streaming()
			streamer_v.queue_free()
	_streamers.clear()
	await get_tree().process_frame
	await get_tree().process_frame

	var duration_ms := Time.get_ticks_msec() - _start_ms
	var summary := {
		"checks": _checks,
		"failures": _failures.size(),
		"duration_ms": duration_ms,
		"failed_sample": _failures.slice(0, 12),
	}
	print("STAGE2_CORE_SMOKE_RESULT " + JSON.stringify(summary))
	if _failures.is_empty():
		print("STAGE2_CORE_SMOKE_ALL_PASS")
	else:
		print("STAGE2_CORE_SMOKE_FAILED")
	print("STAGE2_CORE_SMOKE_EXIT_CODE=%d" % (0 if _failures.is_empty() else 1))
	get_tree().quit(0 if _failures.is_empty() else 1)


# ---------------------------------------------------------------------------
# Generic test helpers
# ---------------------------------------------------------------------------

func _fail(message: String) -> void:
	var full := "[%s] %s" % [_group, message]
	_failures.append(full)
	if _failures.size() <= 60:
		print("[FAIL] " + full)


func _check(condition: bool, message: String) -> bool:
	_checks += 1
	if not condition:
		_fail(message)
	return condition


func _check_eq(actual: Variant, expected: Variant, message: String) -> bool:
	_checks += 1
	if actual != expected:
		_fail("%s (actual=%s expected=%s)" % [message, str(actual), str(expected)])
		return false
	return true


func _approx(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol


func _is_num(v: Variant) -> bool:
	return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT


func _lm_xz(lm: Dictionary) -> Vector2:
	var p: Variant = lm.get("position", [0.0, 0.0])
	if p is Vector2:
		return p
	if (p is Array or p is PackedFloat32Array or p is PackedFloat64Array) and p.size() >= 2:
		return Vector2(float(p[0]), float(p[1]))
	return Vector2.ZERO


func _inside_rotated_rect(delta: Vector2, size: Vector2, rotation_y: float, margin: float) -> bool:
	var c := cos(rotation_y)
	var s := sin(rotation_y)
	var lx := delta.x * c - delta.y * s
	var lz := delta.x * s + delta.y * c
	return absf(lx) <= size.x * 0.5 + margin and absf(lz) <= size.y * 0.5 + margin


func _decor_violates_structure(st: Dictionary, wp: Vector2, margin: float) -> bool:
	var center: Vector2 = st.get("world_pos", Vector2.ZERO)
	var radius_v: Variant = st.get("exclude_radius", st.get("radius", null))
	if _is_num(radius_v) and float(radius_v) > 0.0:
		return wp.distance_to(center) < float(radius_v) + margin - 0.002
	var size_v: Variant = st.get("size", Vector2.ZERO)
	if size_v is Vector2 and (size_v as Vector2).x > 0.0 and (size_v as Vector2).y > 0.0:
		return _inside_rotated_rect(wp - center, size_v, float(st.get("rotation_y", 0.0)), margin - 0.002)
	return false


func _load_region_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text := file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed
	return {}


func _make_region(options: Dictionary = {}) -> Dictionary:
	var cols := int(options.get("grid_cols", 5))
	var rows := int(options.get("grid_rows", 5))
	var chunk_size := float(options.get("chunk_size", 32.0))
	var subdivisions := int(options.get("subdivisions", 16))
	var spacing := chunk_size / float(subdivisions)
	var sx := cols * subdivisions + 1
	var sz := rows * subdivisions + 1
	var with_river := bool(options.get("river", true))
	var heights: Array = []
	heights.resize(sx * sz)
	for iz in range(sz):
		var wz := float(iz) * spacing
		for ix in range(sx):
			var wx := float(ix) * spacing
			var idx := iz * sx + ix
			if with_river and wx >= 80.0 and wx <= 88.0:
				# A 4-sample-wide low river band along Z (land banks at x≈78/90).
				heights[idx] = snappedf(-1.6 + 0.02 * sin(wz * 0.21), 0.001)
			else:
				var h := 2.4 + 0.35 * sin(wx * 0.07 + 0.3) * cos(wz * 0.065) + 0.2 * sin((wx + wz) * 0.045)
				heights[idx] = snappedf(h, 0.001)
	var default_points: Array = [[6.0, 10.0], [34.0, 50.0], [90.0, 96.0], [146.0, 150.0]]
	var path_points_v: Variant = options.get("path_points", default_points)
	var path_width := float(options.get("path_width", 4.0))
	var noise := float(options.get("path_noise", 1.6))
	var region := {
		"schema_version": "2.0",
		"region_id": "stage2_core_smoke_synthetic",
		"display_name_zh": "核心烟测合成区",
		"seed": int(options.get("seed", 424242)),
		"chunk_size": chunk_size,
		"grid_cols": cols,
		"grid_rows": rows,
		"view_radius": int(options.get("view_radius", 2)),
		"max_loaded_chunks": int(options.get("max_loaded_chunks", 25)),
		"terrain": {
			"sample_spacing": spacing,
			"samples_x": sx,
			"samples_z": sz,
			"subdivisions": subdivisions,
			"heights": heights,
		},
		"water": {"sea_level": 0.0, "walkable_min_height": 0.45},
		"path": {"name": "test_path", "width": path_width, "points": path_points_v, "noise": noise},
		"spawn": {"position": [18.0, 2.4, 18.0], "chunk": [0, 0], "yaw_degrees": 0.0},
		"landmarks": options.get("landmarks", []),
		"budgets": options.get("budgets", {
			"max_trees_per_chunk": 6,
			"max_rocks_per_chunk": 4,
			"max_flower_patches_per_chunk": 1,
			"max_meshes_per_chunk": 256,
		}),
	}
	return region


func _expected_water_visible(region: Dictionary, coord: Vector2i) -> bool:
	var cs := float(region["chunk_size"])
	var origin := ChunkMath.chunk_origin(coord, cs)
	var sub := int(region["terrain"]["subdivisions"])
	var spacing := float(region["terrain"]["sample_spacing"])
	var threshold := float(region["water"]["sea_level"]) + 0.02
	for lz in range(sub + 1):
		for lx in range(sub + 1):
			var wx := origin.x + float(lx) * spacing
			var wz := origin.y + float(lz) * spacing
			if ChunkMath.sample_height_world(region, wx, wz) < threshold - WATER_EPS:
				return true
	return false


# Independent land predicate for shore walls: a 2 m cell is land iff the mean
# of its four global grid corner heights is >= walkable_min_height. Cells
# outside the region grid are non-land. Global cell = coord * subdivisions +
# local cell index.
func _cell_is_land_avg(region: Dictionary, coord: Vector2i, nx: int, nz: int) -> bool:
	var terrain: Dictionary = region["terrain"]
	var sub := int(terrain["subdivisions"])
	var sx := int(terrain["samples_x"])
	var heights: Array = terrain["heights"]
	var cols := int(region["grid_cols"])
	var rows := int(region["grid_rows"])
	var gx := coord.x * sub + nx
	var gz := coord.y * sub + nz
	if gx < 0 or gz < 0 or gx >= cols * sub or gz >= rows * sub:
		return false
	var i00 := gz * sx + gx
	var mean := (float(heights[i00]) + float(heights[i00 + 1]) + float(heights[i00 + sx]) + float(heights[i00 + sx + 1])) * 0.25
	return mean >= float(region["water"]["walkable_min_height"])


func _expected_shore_walls(region: Dictionary, coord: Vector2i) -> Array:
	var cs := float(region["chunk_size"])
	var sub := int(region["terrain"]["subdivisions"])
	var cell := cs / float(sub)
	var origin := ChunkMath.chunk_origin(coord, cs)
	var sea := float(region["water"]["sea_level"])
	var walls: Array = []
	for gz in range(sub):
		for gx in range(sub):
			if not _cell_is_land_avg(region, coord, gx, gz):
				continue
			for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				if _cell_is_land_avg(region, coord, gx + dir.x, gz + dir.y):
					continue
				var center_local := Vector2((float(gx) + 0.5) * cell, (float(gz) + 0.5) * cell)
				center_local += Vector2(float(dir.x), float(dir.y)) * (cell * 0.5)
				var size := Vector3(cell + 0.06, 6.0, 0.30) if dir.x != 0 else Vector3(0.30, 6.0, cell + 0.06)
				walls.append({
					"local_center": center_local,
					"world_center": origin + center_local,
					"size": size,
					"center_y": sea + 2.5,
				})
	return walls


func _assert_walls_match_brute(plan: Dictionary, expected: Array, label: String) -> void:
	var actual: Array = plan["shore_walls"]
	_check_eq(actual.size(), expected.size(), "%s: shore wall count matches brute-force four-corner avg" % label)
	if actual.size() != expected.size():
		return
	for i in range(actual.size()):
		var a: Dictionary = actual[i]
		var e: Dictionary = expected[i]
		var origin: Vector2 = plan["world_origin"]
		var a_world: Vector2 = origin + (a["local_center"] as Vector2)
		if not (a_world.is_equal_approx(e["world_center"]) and (a["size"] as Vector3).is_equal_approx(e["size"]) and _approx(float(a["center_y"]), float(e["center_y"]), 1e-5)):
			_check(false, "%s: wall %d differs from brute-force expected (actual %s %s y=%s, expected %s %s y=%s)" % [
				label, i, str(a["local_center"]), str(a["size"]), str(a["center_y"]),
				str(e["world_center"]), str(e["size"]), str(e["center_y"])])
			return
		_check(true, "%s: wall %d matches brute-force geometry" % [label, i])


func _budget_formula_ok(plan: Dictionary) -> bool:
	if not plan.has("budget") or not plan.has("terrain") or not plan.has("water"):
		return false
	var b: Dictionary = plan["budget"]
	var expected := 1
	if bool((plan["water"] as Dictionary).get("visible", false)):
		expected += 1
	expected += (plan["trees"] as Array).size() * TREE_COST
	expected += (plan["rocks"] as Array).size() * ROCK_COST
	expected += (plan["flowers"] as Array).size() * FLOWER_COST
	expected += (plan["signs"] as Array).size() * SIGN_COST
	for st in (plan["structures"] as Array):
		expected += int((st as Dictionary).get("mesh_cost", -1))
	if expected != int(b.get("estimated_meshes", -2)):
		return false
	if int(b.get("tree_count", -1)) != (plan["trees"] as Array).size():
		return false
	if int(b.get("rock_count", -1)) != (plan["rocks"] as Array).size():
		return false
	if int(b.get("flower_patch_count", -1)) != (plan["flowers"] as Array).size():
		return false
	if int(b.get("sign_count", -1)) != (plan["signs"] as Array).size():
		return false
	if int(b.get("structure_count", -1)) != (plan["structures"] as Array).size():
		return false
	if int(b.get("shore_wall_count", -1)) != (plan["shore_walls"] as Array).size():
		return false
	return true


## Deep semantic validation of a single plan against its region and contract.
func _validate_plan(region: Dictionary, plan: Dictionary, label: String) -> void:
	if not _check(plan is Dictionary and not plan.is_empty(), "%s: plan is empty" % label):
		return
	var coord_v: Variant = plan.get("coord", null)
	if not _check(coord_v is Vector2i, "%s: plan.coord missing" % label):
		return
	var coord: Vector2i = coord_v
	var cs := float(region["chunk_size"])
	var origin := ChunkMath.chunk_origin(coord, cs)
	_check(_approx(float(plan.get("chunk_size", -1.0)), cs, 1e-6), "%s: chunk_size mismatch" % label)
	_check(plan.get("world_origin", null) == origin, "%s: world_origin mismatch" % label)

	var terrain: Dictionary = plan["terrain"]
	var sub := int(region["terrain"]["subdivisions"])
	var vertex_count := (sub + 1) * (sub + 1)
	for key in ["vertices", "normals", "colors", "uvs"]:
		_check(terrain.has(key) and terrain[key] != null and terrain[key].size() == vertex_count, "%s: terrain.%s size" % [label, key])
	_check(terrain.get("indices", null) is PackedInt32Array and terrain["indices"].size() == sub * sub * 6, "%s: terrain.indices size" % label)
	_check(int(terrain.get("triangle_count", -1)) == sub * sub * 2, "%s: terrain.triangle_count" % label)

	var b: Dictionary = plan["budget"]
	var max_meshes := int(region["budgets"]["max_meshes_per_chunk"])
	_check(_budget_formula_ok(plan), "%s: budget formula/count mismatch" % label)
	_check(int(b.get("max_meshes_per_chunk", -1)) == max_meshes, "%s: budget.max_meshes_per_chunk" % label)
	_check(int(b.get("estimated_meshes", 0)) >= 1 and int(b.get("estimated_meshes", 999999)) <= max_meshes, "%s: estimated_meshes %d > hard budget %d" % [label, int(b.get("estimated_meshes", -1)), max_meshes])

	# Water visibility truth from terrain vertices.
	var water: Dictionary = plan["water"]
	var sea := float(water.get("sea_level", 0.0))
	var any_wet := false
	for v in (terrain["vertices"] as PackedVector3Array):
		if v.y < sea + 0.02 - WATER_EPS:
			any_wet = true
			break
	_check(bool(water.get("visible", false)) == any_wet, "%s: water.visible mismatch" % label)
	_check(_approx(float(water.get("chunk_size", -1.0)), cs, 1e-6), "%s: water.chunk_size" % label)

	# Shore walls: dimensions, center height, local bounds.
	var spacing := float(region["terrain"]["sample_spacing"])
	var cell := cs / float(maxi(sub, 1))
	for wall_v in (plan["shore_walls"] as Array):
		var wall: Dictionary = wall_v
		var local_center: Vector2 = wall.get("local_center", Vector2(-999, -999))
		var size: Vector3 = wall.get("size", Vector3.ZERO)
		_check(local_center.x >= -0.001 and local_center.x <= cs + 0.001 and local_center.y >= -0.001 and local_center.y <= cs + 0.001, "%s: shore wall center outside chunk %s" % [label, str(local_center)])
		_check(_approx(float(wall.get("center_y", -999.0)), sea + 2.5, 1e-4), "%s: shore wall center_y" % label)
		_check(_approx(size.y, 6.0, 1e-4), "%s: shore wall height" % label)
		var horizontal := maxf(size.x, size.z)
		var vertical := minf(size.x, size.z)
		_check(_approx(vertical, 0.30, 1e-4), "%s: shore wall thickness" % label)
		_check(_approx(horizontal, cell + 0.06, 1e-4), "%s: shore wall length" % label)
	_check(plan.get("shore_walls_skipped_for_bridges", null) is int and int(plan.get("shore_walls_skipped_for_bridges", -1)) >= 0, "%s: bridge skip count field" % label)
	_check(plan.get("shore_wall_skipped_indices", null) is PackedInt32Array and (plan["shore_wall_skipped_indices"] as PackedInt32Array).size() == int(plan.get("shore_walls_skipped_for_bridges", -1)), "%s: bridge skip indices field" % label)

	# Landmarks: location/rotation/ground and clean passthrough counts.
	for st_v in (plan["structures"] as Array):
		var st: Dictionary = st_v
		_check(st.get("world_pos", null) is Vector2 and st.get("local_pos", null) is Vector2, "%s: structure %s placement types" % [label, str(st.get("id", "?"))])
		var wp: Vector2 = st["world_pos"]
		var lp: Vector2 = st["local_pos"]
		_check((wp - origin).is_equal_approx(lp), "%s: structure %s local/world mismatch" % [label, str(st.get("id", "?"))])
		_check(ChunkMath.world_to_chunk(wp, cs) == coord, "%s: structure %s in wrong chunk" % [label, str(st.get("id", "?"))])
		var gy := ChunkMath.sample_height_world(region, wp.x, wp.y)
		_check(_approx(float(st.get("ground_y", 999999.0)), gy, 0.002), "%s: structure %s ground_y mismatch" % [label, str(st.get("id", "?"))])
		_check(_approx(float(st.get("rotation_y", 999.0)), deg_to_rad(float(st.get("yaw_degrees", 0.0))), 1e-5), "%s: structure %s rotation_y mismatch" % [label, str(st.get("id", "?"))])
		_check(_is_num(st.get("mesh_cost", null)) and float(st["mesh_cost"]) >= 0.0 and float(st["mesh_cost"]) == floorf(float(st["mesh_cost"])), "%s: structure %s mesh_cost" % [label, str(st.get("id", "?"))])
		_check(st.get("size", null) is Vector2 and (st["size"] as Vector2).x >= 0.0 and (st["size"] as Vector2).y >= 0.0, "%s: structure %s size" % [label, str(st.get("id", "?"))])
	for sign_v in (plan["signs"] as Array):
		var sign_data: Dictionary = sign_v
		_check(sign_data.get("world_pos", null) is Vector2 and sign_data.get("local_pos", null) is Vector2, "%s: sign placement types" % label)
		var swp: Vector2 = sign_data["world_pos"]
		var slp: Vector2 = sign_data["local_pos"]
		_check((swp - origin).is_equal_approx(slp), "%s: sign %s local/world mismatch" % [label, str(sign_data.get("id", "?"))])
		_check(ChunkMath.world_to_chunk(swp, cs) == coord, "%s: sign %s in wrong chunk" % [label, str(sign_data.get("id", "?"))])
		_check(_approx(float(sign_data.get("ground_y", 999999.0)), ChunkMath.sample_height_world(region, swp.x, swp.y), 0.002), "%s: sign %s ground_y" % [label, str(sign_data.get("id", "?"))])
		_check(_approx(float(sign_data.get("rotation_y", 999.0)), deg_to_rad(float(region_sign_yaw(region, sign_data))), 1e-5), "%s: sign %s rotation_y" % [label, str(sign_data.get("id", "?"))])

	# Decor exclusion rules.
	var walkable := float(region["water"]["walkable_min_height"])
	var spawn_arr: Array = (region["spawn"] as Dictionary)["position"]
	var spawn_xz := Vector2(float(spawn_arr[0]), float(spawn_arr[2]))
	var path_points := ChunkMath.path_points(region)
	var path_width := float((region["path"] as Dictionary).get("width", 0.0))
	var has_path := path_points.size() >= 2 and path_width > 0.0
	var landmark_positions: Array = []
	for lm_v in (region["landmarks"] as Array):
		if lm_v is Dictionary:
			landmark_positions.append(_lm_xz(lm_v))

	for tree_v in (plan["trees"] as Array):
		var tree: Dictionary = tree_v
		var lp: Vector2 = tree["local_pos"]
		var wp: Vector2 = tree["world_pos"]
		var tag := "%s tree %s" % [label, str(lp)]
		_check(wp.is_equal_approx(origin + lp), "%s: world_pos != origin+local_pos" % tag)
		_check(lp.x >= 0.0 and lp.x <= cs and lp.y >= 0.0 and lp.y <= cs, "%s: local_pos outside chunk" % tag)
		var gy := ChunkMath.sample_height_world(region, wp.x, wp.y)
		_check(_approx(float(tree["ground_y"]), gy, 0.003), "%s: ground_y mismatch" % tag)
		_check(gy >= walkable + WATER_EPS - 0.002, "%s: placed below walkable height (h=%.3f)" % [tag, gy])
		var normal := ChunkMath.terrain_normal_world(region, wp.x, wp.y)
		_check(1.0 - clampf(normal.y, 0.0, 1.0) <= SLOPE_LIMIT + 0.10, "%s: too steep (1-ny=%.3f)" % [tag, 1.0 - normal.y])
		_check_clearance(tag, wp, spawn_xz, landmark_positions, path_points, path_width, has_path)
		_check_tree_shape(tree, tag)
		for st_v in (plan["structures"] as Array):
			_check(not _decor_violates_structure(st_v, wp, TREE_STRUCTURE_CLEARANCE), "%s: violates structure %s footprint" % [tag, str((st_v as Dictionary).get("id", "?"))])

	for rock_v in (plan["rocks"] as Array):
		var rock: Dictionary = rock_v
		var lp: Vector2 = rock["local_pos"]
		var wp := origin + lp
		var tag := "%s rock %s" % [label, str(lp)]
		_check(lp.x >= 0.0 and lp.x <= cs and lp.y >= 0.0 and lp.y <= cs, "%s: local_pos outside chunk" % tag)
		var gy := ChunkMath.sample_height_world(region, wp.x, wp.y)
		_check(_approx(float(rock["ground_y"]), gy, 0.003), "%s: ground_y mismatch" % tag)
		_check(gy >= walkable + WATER_EPS - 0.002, "%s: placed below walkable height (h=%.3f)" % [tag, gy])
		var normal := ChunkMath.terrain_normal_world(region, wp.x, wp.y)
		_check(1.0 - clampf(normal.y, 0.0, 1.0) <= SLOPE_LIMIT + 0.10, "%s: too steep" % tag)
		_check_clearance(tag, wp, spawn_xz, landmark_positions, path_points, path_width, has_path)
		var scale: Vector3 = rock.get("scale", Vector3.ZERO)
		_check(scale.x > 0.0 and scale.y > 0.0 and scale.z > 0.0, "%s: scale must be positive" % tag)
		_check(is_finite(float(rock.get("rotation_y", NAN))), "%s: rotation_y finite" % tag)
		var col: Variant = rock.get("color", null)
		_check(col is Color and _approx((col as Color).a, 1.0, 1e-4), "%s: color" % tag)
		for st_v in (plan["structures"] as Array):
			_check(not _decor_violates_structure(st_v, wp, DECOR_STRUCTURE_CLEARANCE), "%s: violates structure %s footprint" % [tag, str((st_v as Dictionary).get("id", "?"))])

	for flower_v in (plan["flowers"] as Array):
		var flower: Dictionary = flower_v
		var lp: Vector2 = flower["local_pos"]
		var wp: Vector2 = flower["world_pos"]
		var tag := "%s flower %s" % [label, str(lp)]
		_check(wp.is_equal_approx(origin + lp), "%s: world_pos != origin+local_pos" % tag)
		_check(lp.x >= 0.0 and lp.x <= cs and lp.y >= 0.0 and lp.y <= cs, "%s: local_pos outside chunk" % tag)
		var gy := ChunkMath.sample_height_world(region, wp.x, wp.y)
		_check(_approx(float(flower["ground_y"]), gy, 0.003), "%s: ground_y mismatch" % tag)
		_check(gy >= walkable + WATER_EPS - 0.002, "%s: placed below walkable height (h=%.3f)" % [tag, gy])
		var normal := ChunkMath.terrain_normal_world(region, wp.x, wp.y)
		_check(1.0 - clampf(normal.y, 0.0, 1.0) <= SLOPE_LIMIT + 0.10, "%s: too steep" % tag)
		_check_clearance(tag, wp, spawn_xz, landmark_positions, path_points, path_width, has_path)
		_check(int(flower.get("count", -1)) == 2, "%s: count != 2" % tag)
		_check(int(flower.get("style", -1)) >= 0 and int(flower.get("style", -1)) <= 2, "%s: style out of range" % tag)
		for st_v in (plan["structures"] as Array):
			_check(not _decor_violates_structure(st_v, wp, DECOR_STRUCTURE_CLEARANCE), "%s: violates structure %s footprint" % [tag, str((st_v as Dictionary).get("id", "?"))])


func region_sign_yaw(region: Dictionary, sign_data: Dictionary) -> float:
	for lm_v in (region["landmarks"] as Array):
		if lm_v is Dictionary and str((lm_v as Dictionary).get("id", "")) == str(sign_data.get("id", "")) and str((lm_v as Dictionary).get("kind", "")) == "sign":
			return float((lm_v as Dictionary).get("yaw_degrees", 0.0))
	return 0.0


func _check_clearance(tag: String, wp: Vector2, spawn_xz: Vector2, landmark_positions: Array, path_points: PackedVector2Array, path_width: float, has_path: bool) -> void:
	if has_path:
		var d := ChunkMath.distance_to_polyline(wp, path_points)
		_check(d >= path_width * 0.5 + PATH_CLEARANCE - 0.002, "%s: violates path clearance (d=%.3f)" % [tag, d])
	_check(wp.distance_to(spawn_xz) >= SPAWN_CLEARANCE - 0.002, "%s: violates spawn clearance" % tag)
	for lm_pos_v in landmark_positions:
		var lm_pos: Vector2 = lm_pos_v
		if wp.distance_to(lm_pos) < LANDMARK_CLEARANCE - 0.002:
			_fail("%s: violates 2.5m landmark apron around %s" % [tag, str(lm_pos)])
			_checks += 1
			return
	_checks += 1


func _check_tree_shape(tree: Dictionary, tag: String) -> void:
	_check(tree.get("local_pos", null) is Vector2 and tree.get("world_pos", null) is Vector2, "%s: vector fields" % tag)
	var scale := float(tree.get("scale", -1.0))
	_check(scale >= 0.85 - 1e-5 and scale <= 1.3 + 1e-5, "%s: scale out of range" % tag)
	var variant := int(tree.get("variant", -99))
	_check(variant >= 0 and variant <= 2, "%s: variant out of range" % tag)
	var cr := float(tree.get("collision_radius", -1.0))
	_check(cr > 0.0 and _approx(cr, 0.42 * scale, 1e-4), "%s: collision_radius mismatch" % tag)
	var shift := int(tree.get("color_shift", -99))
	_check(shift >= -1 and shift <= 1, "%s: color_shift out of range" % tag)


# ---------------------------------------------------------------------------
# A. Real region JSON
# ---------------------------------------------------------------------------

func _test_real_region_file() -> void:
	var region := _load_region_file(REGION_FILE)
	if not _check(not region.is_empty(), "could not load/parse %s as a JSON object" % REGION_FILE):
		return
	var errors := ChunkMath.validate_region(region)
	_check(errors.is_empty(), "validate_region failed on real dataset: %s" % "; ".join(errors))
	if not errors.is_empty():
		return
	var cs := float(region["chunk_size"])
	var cols := int(region["grid_cols"])
	var rows := int(region["grid_rows"])
	var spawn_arr: Array = (region["spawn"] as Dictionary)["position"]
	var spawn_coord := ChunkMath.world_to_chunk(Vector2(float(spawn_arr[0]), float(spawn_arr[2])), cs)
	var spawn_plan := ChunkPlanner.plan_chunk(region, spawn_coord)
	_check(spawn_plan is Dictionary and spawn_plan.get("coord", null) == spawn_coord, "real dataset spawn chunk plan missing")
	if spawn_plan is Dictionary and not (spawn_plan as Dictionary).is_empty():
		_validate_plan(region, spawn_plan, "real_spawn")

	# Plan every real chunk: budget hard cap, counts, structure/sign coverage.
	var total_structures := 0
	var total_signs := 0
	var total_decor := 0
	var all_ok := true
	for cz in range(rows):
		for cx in range(cols):
			var p := ChunkPlanner.plan_chunk(region, Vector2i(cx, cz))
			var label := "real(%d,%d)" % [cx, cz]
			if not _budget_formula_ok(p):
				all_ok = false
				_fail("%s: budget formula failed" % label)
			var max_meshes := int(region["budgets"]["max_meshes_per_chunk"])
			if int(p["budget"]["estimated_meshes"]) > max_meshes:
				all_ok = false
				_fail("%s: estimated %d > max %d" % [label, int(p["budget"]["estimated_meshes"]), max_meshes])
			total_structures += (p["structures"] as Array).size()
			total_signs += (p["signs"] as Array).size()
			total_decor += (p["trees"] as Array).size() + (p["rocks"] as Array).size() + (p["flowers"] as Array).size()
			# Full semantic validation (decor exclusions/bridge skips etc.).
			_validate_plan(region, p, label)
	var input_signs := 0
	var input_structures := 0
	for lm_v in (region["landmarks"] as Array):
		if lm_v is Dictionary:
			if str((lm_v as Dictionary).get("kind", "")) == "sign":
				input_signs += 1
			else:
				input_structures += 1
	_check(all_ok, "real dataset budget check failed in at least one chunk")
	_check_eq(total_signs, input_signs, "real dataset: every sign must appear in exactly one chunk's plan.signs")
	_check_eq(total_structures, input_structures, "real dataset: every non-sign landmark must appear in exactly one chunk's plan.structures")
	_check(total_decor > 0, "real dataset should place some decor across the region")


# ---------------------------------------------------------------------------
# B. ChunkMath
# ---------------------------------------------------------------------------

func _test_chunk_math() -> void:
	var region := _make_region({"river": false})
	var errors := ChunkMath.validate_region(region)
	_check(errors.is_empty(), "synthetic region should validate: %s" % "; ".join(errors))

	# world_to_chunk: floor semantics at zero/positive/negative and exact edges.
	_check_eq(ChunkMath.world_to_chunk(Vector2(0.0, 0.0), 32.0), Vector2i(0, 0), "world_to_chunk(0,0)")
	_check_eq(ChunkMath.world_to_chunk(Vector2(31.999, 0.0), 32.0), Vector2i(0, 0), "world_to_chunk(31.999,0)")
	_check_eq(ChunkMath.world_to_chunk(Vector2(32.0, 0.0), 32.0), Vector2i(1, 0), "world_to_chunk(32,0)")
	_check_eq(ChunkMath.world_to_chunk(Vector2(-0.01, 64.0), 32.0), Vector2i(-1, 2), "world_to_chunk(-0.01,64)")
	_check_eq(ChunkMath.world_to_chunk(Vector2(-32.0, -32.0), 32.0), Vector2i(-1, -1), "world_to_chunk(-32,-32)")
	_check_eq(ChunkMath.world_to_chunk(Vector2(95.9, 31.9), 32.0), Vector2i(2, 0), "world_to_chunk(95.9,31.9)")
	_check_eq(ChunkMath.world_to_chunk(Vector2(100.0, -0.001)), Vector2i(3, -1), "world_to_chunk default chunk size")
	_check_eq(ChunkMath.chunk_origin(Vector2i(2, -1), 32.0), Vector2(64.0, -32.0), "chunk_origin")
	_check_eq(ChunkMath.chunk_center_world(Vector2i(2, -1), 32.0), Vector2(80.0, -16.0), "chunk_center_world")
	_check_eq(ChunkMath.chunk_rect(Vector2i(1, 2), 32.0), Rect2(32.0, 64.0, 32.0, 32.0), "chunk_rect")
	_check_eq(ChunkMath.world_to_local(Vector2(70.0, -20.0), Vector2i(2, -1), 32.0), Vector2(6.0, 12.0), "world_to_local")
	_check_eq(ChunkMath.local_to_world(Vector2(6.0, 12.0), Vector2i(2, -1), 32.0), Vector2(70.0, -20.0), "local_to_world roundtrip")
	_check_eq(ChunkMath.chunk_chebyshev(Vector2i(-3, 4), Vector2i(2, 0)), 5, "chunk_chebyshev")
	_check(ChunkMath.is_chunk_in_region(Vector2i(0, 0), region), "is_chunk_in_region origin")
	_check(ChunkMath.is_chunk_in_region(Vector2i(4, 4), region), "is_chunk_in_region last")
	_check(not ChunkMath.is_chunk_in_region(Vector2i(-1, 0), region), "is_chunk_in_region negative")
	_check(not ChunkMath.is_chunk_in_region(Vector2i(5, 4), region), "is_chunk_in_region past max")

	# desired_coords ordering, clipping, capping.
	var all5 := ChunkMath.desired_coords(Vector2i(2, 2), 2, region, -1)
	_check_eq(all5.size(), 25, "desired_coords 5x5 full count")
	if all5.size() == 25:
		_check_eq(all5[0], Vector2i(2, 2), "desired_coords center first")
		_check_eq(all5[24], Vector2i(4, 4), "desired_coords deterministic last tie-break")
		var seen: Dictionary = {}
		var last_cheb := 0
		var ordered := true
		for c_v in all5:
			var c: Vector2i = c_v
			seen[c] = true
			var d := ChunkMath.chunk_chebyshev(c, Vector2i(2, 2))
			if d < last_cheb:
				ordered = false
			last_cheb = d
		_check(seen.size() == 25, "desired_coords unique")
		_check(ordered, "desired_coords nondecreasing Chebyshev distance")
	var capped := ChunkMath.desired_coords(Vector2i(2, 2), 2, region, 7)
	_check_eq(capped.size(), 7, "desired_coords max_chunks cap")
	if capped.size() == 7 and all5.size() >= 7:
		_check_eq(capped, all5.slice(0, 7), "desired_coords cap keeps priority prefix")
	var corner := ChunkMath.desired_coords(Vector2i(0, 0), 2, region, -1)
	_check_eq(corner.size(), 9, "desired_coords corner clip count")
	if corner.size() == 9:
		_check_eq(corner[0], Vector2i(0, 0), "desired_coords corner center first")
		var all_region := true
		for c_v in corner:
			var c: Vector2i = c_v
			if c.x < 0 or c.y < 0 or c.x > 2 or c.y > 2:
				all_region = false
		_check(all_region, "desired_coords corner stays inside region and radius")
	_check_eq(ChunkMath.desired_coords(Vector2i(2, 2), 0, region, -1), [Vector2i(2, 2)], "desired_coords radius 0")
	_check_eq(ChunkMath.desired_coords(Vector2i(-10, -10), 2, region, -1).size(), 0, "desired_coords outside region empty")
	_check_eq(ChunkMath.desired_coords(Vector2i(0, 0), 2, region, 0), [], "desired_coords max_chunks 0")

	# Height / normal sampling and bilinear interpolation.
	var sp := float(region["terrain"]["sample_spacing"])
	var sx := int(region["terrain"]["samples_x"])
	var heights: Array = region["terrain"]["heights"]
	_check(_approx(ChunkMath.sample_height_grid(region, -5, -5), float(heights[0]), 1e-6), "sample_height_grid clamps low")
	_check(_approx(ChunkMath.sample_height_grid(region, sx + 20, 9999), float(heights[heights.size() - 1]), 1e-6), "sample_height_grid clamps high")
	var h00 := float(heights[0])
	var h10 := float(heights[1])
	var h01 := float(heights[sx])
	var h11 := float(heights[sx + 1])
	_check(_approx(ChunkMath.sample_height_world(region, 1.0, 1.0), (h00 + h10 + h01 + h11) * 0.25, 1e-5), "sample_height_world midpoint bilinear")
	_check(_approx(ChunkMath.sample_height_world(region, 2.0, 4.0), float(heights[2 * sx + 1]), 1e-6), "sample_height_world exact node")
	_check(_approx(ChunkMath.sample_height_world(region, -100.0, -100.0), h00, 1e-6), "sample_height_world clamps low")
	_check(_approx(ChunkMath.sample_height_world(region, 9999.0, 9999.0), float(heights[heights.size() - 1]), 1e-6), "sample_height_world clamps high")
	var n_node := ChunkMath.sample_normal_grid(region, 20, 20)
	_check(_approx(n_node.length(), 1.0, 1e-4) and n_node.y > 0.0, "sample_normal_grid unit + up")
	_check(ChunkMath.terrain_normal_world(region, 40.0, 40.0).is_equal_approx(ChunkMath.sample_normal_grid(region, 20, 20)), "terrain_normal_world maps to grid node")
	_check(ChunkMath.terrain_normal_world(region, 0.0, 0.0).is_equal_approx(ChunkMath.sample_normal_grid(region, 0, 0)), "terrain_normal_world border clamp")
	_check(ChunkMath.slope_at_world(region, 40.0, 40.0) >= 0.0, "slope_at_world non-negative")

	# Validator accepts extra forest_zones but rejects malformed inputs.
	var with_forest := region.duplicate(true)
	with_forest["forest_zones"] = [{"center": [84.0, 80.0], "radius": 12.0}]
	_check(ChunkMath.validate_region(with_forest).is_empty(), "extra forest_zones field must be ignored")
	var bad := region.duplicate(true)
	bad["water"] = {}
	_check(not ChunkMath.validate_region(bad).is_empty(), "validator rejects missing water")
	bad = region.duplicate(true)
	(bad["terrain"] as Dictionary)["heights"].pop_back()
	_check(not ChunkMath.validate_region(bad).is_empty(), "validator rejects wrong heights length")
	bad = region.duplicate(true)
	(bad["terrain"] as Dictionary)["sample_spacing"] = 2.5
	_check(not ChunkMath.validate_region(bad).is_empty(), "validator rejects spacing*subdiv mismatch")
	bad = region.duplicate(true)
	bad["grid_cols"] = 0
	_check(not ChunkMath.validate_region(bad).is_empty(), "validator rejects grid_cols 0")
	bad = region.duplicate(true)
	(bad["budgets"] as Dictionary)["max_meshes_per_chunk"] = 20
	bad["landmarks"] = [{"id": "big_lab", "kind": "building", "style": "lab", "position": [40.0, 40.0], "mesh_cost": 70, "size": [11.2, 7.8], "yaw_degrees": 0.0}]
	_check(not ChunkMath.validate_region(bad).is_empty(), "validator rejects infeasible mandatory structure budget")
	bad = region.duplicate(true)
	bad["landmarks"] = [{"id": "frac", "kind": "building", "style": "lab", "position": [40.0, 40.0], "mesh_cost": 2.5}]
	_check(not ChunkMath.validate_region(bad).is_empty(), "validator rejects fractional mesh_cost")
	bad = region.duplicate(true)
	bad["landmarks"] = [{"id": "bad_size", "kind": "building", "style": "lab", "position": [40.0, 40.0], "mesh_cost": 10, "size": [-1.0, 4.0]}]
	_check(not ChunkMath.validate_region(bad).is_empty(), "validator rejects non-positive structure size")
	_check(not ChunkMath.validate_region({}).is_empty(), "validator rejects empty region")


# ---------------------------------------------------------------------------
# C. Planner terrain, boundaries, determinism, colors
# ---------------------------------------------------------------------------

func _test_planner_terrain() -> void:
	var region := _make_region({"river": true})
	var errors := ChunkMath.validate_region(region)
	_check(errors.is_empty(), "terrain region valid: %s" % "; ".join(errors))

	var p00 := ChunkPlanner.plan_chunk(region, Vector2i(0, 0))
	var p10 := ChunkPlanner.plan_chunk(region, Vector2i(1, 0))
	var p01 := ChunkPlanner.plan_chunk(region, Vector2i(0, 1))
	var p22 := ChunkPlanner.plan_chunk(region, Vector2i(2, 2))
	var p11_no_path_region := region.duplicate(true)
	(p11_no_path_region["path"] as Dictionary)["width"] = 0.0
	var p11_with_path := ChunkPlanner.plan_chunk(region, Vector2i(1, 1))
	var p11_no_path := ChunkPlanner.plan_chunk(p11_no_path_region, Vector2i(1, 1))

	for p_v in [p00, p10, p01, p22, p11_with_path]:
		_validate_plan(region, p_v, "terrain")

	var sub := int(region["terrain"]["subdivisions"])
	var spacing := float(region["terrain"]["sample_spacing"])
	var stride := sub + 1
	var cs := float(region["chunk_size"])
	var origin00 := ChunkMath.chunk_origin(Vector2i(0, 0), cs)
	var t: Dictionary = p00["terrain"]
	var vertices: PackedVector3Array = t["vertices"]
	var normals: PackedVector3Array = t["normals"]
	var colors: PackedColorArray = t["colors"]
	var uvs: PackedVector2Array = t["uvs"]
	var indices: PackedInt32Array = t["indices"]
	_check_eq(vertices.size(), stride * stride, "terrain vertex count")
	_check_eq(vertices.size(), 289, "terrain 16x16 => 289 vertices")
	_check_eq(indices.size(), sub * sub * 6, "terrain index count")
	_check_eq(indices.size(), 1536, "terrain 16x16 => 1536 indices")
	_check_eq(int(t["triangle_count"]), 512, "terrain 16x16 => 512 triangles")
	_check_eq(int(p00["budget"]["shore_wall_count"]), (p00["shore_walls"] as Array).size(), "budget shore_wall_count matches array")

	var vertex_error_found := false
	var normal_error_found := false
	var color_error_found := false
	var height_min := INF
	for lz in range(stride):
		for lx in range(stride):
			var idx := lz * stride + lx
			var v: Vector3 = vertices[idx]
			var lp := Vector2(float(lx) * spacing, float(lz) * spacing)
			var wp := origin00 + lp
			var expected_h := ChunkMath.sample_height_world(region, wp.x, wp.y)
			height_min = minf(height_min, v.y)
			if not (_approx(v.x, lp.x, 1e-5) and _approx(v.z, lp.y, 1e-5) and _approx(v.y, expected_h, 1e-4)):
				vertex_error_found = true
			var expected_n := ChunkMath.terrain_normal_world(region, wp.x, wp.y)
			if not (normals[idx].is_equal_approx(expected_n) or (normals[idx] - expected_n).length() < 1e-5):
				normal_error_found = true
			if not (_approx(normals[idx].length(), 1.0, 1e-4) and normals[idx].y > 0.0):
				normal_error_found = true
			var expected_uv := Vector2(float(lx) * spacing / spacing, float(lz) * spacing / spacing)
			if not uvs[idx].is_equal_approx(expected_uv):
				vertex_error_found = true
			if not (is_finite(colors[idx].r) and is_finite(colors[idx].g) and is_finite(colors[idx].b) and _approx(colors[idx].a, 1.0, 1e-5)):
				color_error_found = true
	_check(not vertex_error_found, "terrain vertex/uv mismatch vs height field")
	_check(not normal_error_found, "terrain normals mismatch or non-unit")
	_check(not color_error_found, "terrain colors invalid/alpha != 1")
	_check(not bool(p00["water"]["visible"]) and height_min >= 0.45, "chunk (0,0) should be dry land above walkable height")

	# Winding: Godot front faces are clockwise, so right-hand geometric normal
	# points downward while the front normal points up.
	var winding_ok := true
	var area_ok := true
	var index_range_ok := true
	for ti in range(sub * sub):
		var ia := indices[ti * 3]
		var ib := indices[ti * 3 + 1]
		var ic := indices[ti * 3 + 2]
		if ia < 0 or ib < 0 or ic < 0 or ia >= vertices.size() or ib >= vertices.size() or ic >= vertices.size():
			index_range_ok = false
			break
		if ia == ib or ib == ic or ia == ic:
			area_ok = false
		var cross := (vertices[ib] - vertices[ia]).cross(vertices[ic] - vertices[ia])
		if cross.y >= -1e-8:
			winding_ok = false
			break
	_check(index_range_ok, "terrain indices out of range")
	_check(area_ok, "terrain has degenerate indexed triangles")
	_check(winding_ok, "terrain triangle winding does not face upward/clockwise-front")
	var used_indices: Dictionary = {}
	for idx in indices:
		used_indices[idx] = true
	_check_eq(used_indices.size(), vertices.size(), "all terrain vertices referenced")
	_check_eq(p00["water"]["sea_level"], 0.0, "water sea_level")
	for i in range(indices.size()):
		_check(indices[i] >= 0 and indices[i] < vertices.size(), "index %d in range" % i)

	# Shared chunk edges: bit-identical heights/normals at the same world node.
	var shared_h_ok := true
	var shared_n_ok := true
	var shared_world_ok := true
	var origin10 := ChunkMath.chunk_origin(Vector2i(1, 0), cs)
	for lz in range(stride):
		var a_v: Vector3 = (p00["terrain"]["vertices"] as PackedVector3Array)[lz * stride + (stride - 1)]
		var b_v: Vector3 = (p10["terrain"]["vertices"] as PackedVector3Array)[lz * stride + 0]
		if not _approx(a_v.y, b_v.y, 1e-6):
			shared_h_ok = false
		if not Vector2(origin00.x + a_v.x, origin00.y + a_v.z).is_equal_approx(Vector2(origin10.x + b_v.x, origin10.y + b_v.z)):
			shared_world_ok = false
		var an: Vector3 = (p00["terrain"]["normals"] as PackedVector3Array)[lz * stride + (stride - 1)]
		var bn: Vector3 = (p10["terrain"]["normals"] as PackedVector3Array)[lz * stride + 0]
		if (an - bn).length() > 1e-6:
			shared_n_ok = false
	var origin01 := ChunkMath.chunk_origin(Vector2i(0, 1), cs)
	for lx in range(stride):
		var a_v: Vector3 = (p00["terrain"]["vertices"] as PackedVector3Array)[(stride - 1) * stride + lx]
		var b_v: Vector3 = (p01["terrain"]["vertices"] as PackedVector3Array)[0 * stride + lx]
		if not _approx(a_v.y, b_v.y, 1e-6):
			shared_h_ok = false
		if not Vector2(origin00.x + a_v.x, origin00.y + a_v.z).is_equal_approx(Vector2(origin01.x + b_v.x, origin01.y + b_v.z)):
			shared_world_ok = false
		var an: Vector3 = (p00["terrain"]["normals"] as PackedVector3Array)[(stride - 1) * stride + lx]
		var bn: Vector3 = (p01["terrain"]["normals"] as PackedVector3Array)[0 * stride + lx]
		if (an - bn).length() > 1e-6:
			shared_n_ok = false
	_check(shared_h_ok, "adjacent chunk heights differ along shared boundary")
	_check(shared_n_ok, "adjacent chunk normals differ along shared boundary")
	_check(shared_world_ok, "adjacent chunk boundary vertices not at same world XZ")

	# Water visibility: only chunks whose vertices dip below threshold show water.
	_check(bool(p22["water"]["visible"]), "river chunk (2,2) water should be visible")
	_check(not bool(p10["water"]["visible"]), "chunk (1,0) water should not be visible")
	_check_eq(bool(p22["water"]["visible"]), _expected_water_visible(region, Vector2i(2, 2)), "water.visible matches brute threshold for (2,2)")
	_check_eq(bool(p00["water"]["visible"]), _expected_water_visible(region, Vector2i(0, 0)), "water.visible matches brute threshold for (0,0)")
	var shore22: Array = p22["shore_walls"]
	_check(shore22.size() > 0, "river chunk should generate shore walls")
	var p20 := ChunkPlanner.plan_chunk(region, Vector2i(2, 0))
	_check((p20["shore_walls"] as Array).size() > (shore22 as Array).size(), "chunk (2,0) should have river-bank walls plus region-border walls")
	_check_eq((p11_with_path["shore_walls"] as Array).size(), 0, "interior all-land chunk (1,1) has no shore walls")

	# Determinism and seed sensitivity.
	var p22_again := ChunkPlanner.plan_chunk(region, Vector2i(2, 2))
	_check((p22["terrain"]["vertices"] as PackedVector3Array) == (p22_again["terrain"]["vertices"] as PackedVector3Array), "terrain vertices deterministic")
	_check((p22["terrain"]["normals"] as PackedVector3Array) == (p22_again["terrain"]["normals"] as PackedVector3Array), "terrain normals deterministic")
	_check((p22["terrain"]["colors"] as PackedColorArray) == (p22_again["terrain"]["colors"] as PackedColorArray), "terrain colors deterministic")
	_check((p22["terrain"]["indices"] as PackedInt32Array) == (p22_again["terrain"]["indices"] as PackedInt32Array), "terrain indices deterministic")
	_check(str(p22["trees"]) == str(p22_again["trees"]) and str(p22["rocks"]) == str(p22_again["rocks"]) and str(p22["flowers"]) == str(p22_again["flowers"]), "decor deterministic")
	_check(str(p22["shore_walls"]) == str(p22_again["shore_walls"]), "shore walls deterministic")
	var region_seed2 := region.duplicate(true)
	region_seed2["seed"] = int(region["seed"]) + 7919
	var p22_seed2 := ChunkPlanner.plan_chunk(region_seed2, Vector2i(2, 2))
	_check((p22["terrain"]["vertices"] as PackedVector3Array) == (p22_seed2["terrain"]["vertices"] as PackedVector3Array), "seed must not alter height field")
	_check(str(p22["trees"]) != str(p22_seed2["trees"]) or str(p22["rocks"]) != str(p22_seed2["rocks"]), "different seed should alter decor scatter")
	# Global RNG must not leak: changing the global seed between calls changes nothing.
	seed(987654321)
	var p22_global1 := ChunkPlanner.plan_chunk(region, Vector2i(2, 2))
	seed(123456789)
	var p22_global2 := ChunkPlanner.plan_chunk(region, Vector2i(2, 2))
	_check(str(p22_global1) == str(p22_global2), "planner depends on global RNG state")

	# Path vertex colors: the same chunk with path width 0 must differ in colors.
	var color_diffs := 0
	var cols_with := p11_with_path["terrain"]["colors"] as PackedColorArray
	var cols_without := p11_no_path["terrain"]["colors"] as PackedColorArray
	for i in range(cols_with.size()):
		if not cols_with[i].is_equal_approx(cols_without[i]):
			color_diffs += 1
	_check(color_diffs > 0, "path width should influence vertex colors in chunk (1,1)")
	_check((p11_with_path["terrain"]["vertices"] as PackedVector3Array) == (p11_no_path["terrain"]["vertices"] as PackedVector3Array), "path must not alter terrain heights")

	# Every chunk's water.visible and budget formula.
	for cz in range(5):
		for cx in range(5):
			var p := ChunkPlanner.plan_chunk(region, Vector2i(cx, cz))
			_check_eq(bool(p["water"]["visible"]), _expected_water_visible(region, Vector2i(cx, cz)), "water.visible brute (%d,%d)" % [cx, cz])
			_assert_walls_match_brute(p, _expected_shore_walls(region, Vector2i(cx, cz)), "synthetic(%d,%d)" % [cx, cz])


# ---------------------------------------------------------------------------
# C2. Shore-wall land mask must use four-corner AVERAGE height, not per-vertex
# classification; exercise both directions of the threshold and region edges.
# ---------------------------------------------------------------------------

func _test_shore_wall_corner_avg() -> void:
	# Case A: checkerboard of land-height nodes (0.56) surrounded by 0.30 nodes.
	# Every cell's four-corner mean is 0.365 < 0.45, so NO cell is land and no
	# wall may be emitted — even though many individual vertices are "land".
	var sparse_high := _make_region({"river": false})
	var terrain: Dictionary = sparse_high["terrain"]
	var sx := int(terrain["samples_x"])
	var sz := int(terrain["samples_z"])
	var heights: Array = terrain["heights"]
	for iz in range(sz):
		for ix in range(sx):
			heights[iz * sx + ix] = 0.56 if (ix % 2 == 0 and iz % 2 == 0) else 0.30
	_check(ChunkMath.validate_region(sparse_high).is_empty(), "checker sparse-high region valid")
	var p00 := ChunkPlanner.plan_chunk(sparse_high, Vector2i(0, 0))
	_check(_expected_shore_walls(sparse_high, Vector2i(0, 0)).is_empty(), "sparse-high brute reference has no land cells")
	_assert_walls_match_brute(p00, [], "sparse-high (0,0)")
	var p22 := ChunkPlanner.plan_chunk(sparse_high, Vector2i(2, 2))
	_assert_walls_match_brute(p22, [], "sparse-high interior (2,2)")

	# Case B: low even/even nodes (0.32) amid 0.52 nodes. Each 2 m cell at even
	# coordinates has one low corner and three high corners: mean 0.47 >= 0.45,
	# so every cell is land. An interior chunk has zero shore walls even though
	# a per-vertex mask would mark scattered wet nodes.
	var sparse_low := _make_region({"river": false})
	var terrain_b: Dictionary = sparse_low["terrain"]
	var heights_b: Array = terrain_b["heights"]
	for iz in range(sz):
		for ix in range(sx):
			heights_b[iz * sx + ix] = 0.32 if (ix % 2 == 0 and iz % 2 == 0) else 0.52
	_check(ChunkMath.validate_region(sparse_low).is_empty(), "checker sparse-low region valid")
	var p_b11 := ChunkPlanner.plan_chunk(sparse_low, Vector2i(1, 1))
	var expected_b11 := _expected_shore_walls(sparse_low, Vector2i(1, 1))
	_check(expected_b11.is_empty(), "sparse-low brute reference: interior all cells land")
	_assert_walls_match_brute(p_b11, expected_b11, "sparse-low interior (1,1)")
	# Region corners: all 16 cells along each outer edge are land; every outer
	# edge wall faces a cell outside the region (non-land) => 16 + 16 walls.
	var p_b00 := ChunkPlanner.plan_chunk(sparse_low, Vector2i(0, 0))
	var expected_b00 := _expected_shore_walls(sparse_low, Vector2i(0, 0))
	_check_eq(expected_b00.size(), 32, "sparse-low region-corner brute walls = right edge 16 + bottom edge 16")
	_assert_walls_match_brute(p_b00, expected_b00, "sparse-low region corner (0,0)")
	var p_b44 := ChunkPlanner.plan_chunk(sparse_low, Vector2i(4, 4))
	_assert_walls_match_brute(p_b44, _expected_shore_walls(sparse_low, Vector2i(4, 4)), "sparse-low region corner (4,4)")
	# A single bank edge case in a 1x1 region (16x16 cells): setting the four
	# corner nodes at the region's (0,0) grid node to 0.50 raises the means of
	# cells (0,0), (1,0) and (0,1) to (0.50*1 + 0.44*3)/4 = 0.455 >= 0.45,
	# while every other cell stays at 0.44. Those 3 land cells contribute 8
	# walls in total (walk the 4-neighbourhood to see each one).
	var tiny := _make_region({"river": false, "grid_cols": 1, "grid_rows": 1, "max_loaded_chunks": 1})
	var t_tiny: Dictionary = tiny["terrain"]
	var sx_t := int(t_tiny["samples_x"])
	var sz_t := int(t_tiny["samples_z"])
	var h_t: Array = t_tiny["heights"]
	for iz in range(sz_t):
		for ix in range(sx_t):
			h_t[iz * sx_t + ix] = 0.44
	_check(ChunkMath.validate_region(tiny).is_empty(), "tiny 1x1 region valid (all 0.44)")
	var p_tiny_land := ChunkPlanner.plan_chunk(tiny, Vector2i(0, 0))
	_check_eq((p_tiny_land["shore_walls"] as Array).size(), 0, "1x1 all-0.44 region: all cells non-land => no walls")
	h_t[0] = 0.50
	h_t[1] = 0.50
	h_t[sx_t] = 0.50
	h_t[sx_t + 1] = 0.50
	_check(ChunkMath.validate_region(tiny).is_empty(), "tiny 1x1 region valid (single land cell 0.50 avg)")
	var p_tiny_one := ChunkPlanner.plan_chunk(tiny, Vector2i(0, 0))
	_assert_walls_match_brute(p_tiny_one, _expected_shore_walls(tiny, Vector2i(0, 0)), "1x1 single land cell")
	_check_eq((p_tiny_one["shore_walls"] as Array).size(), 8, "1x1 trio of mean-land cells around node (0,0) has 8 walls")


# ---------------------------------------------------------------------------
# D. Planner budgets, structures, pond/bridge, bridge shore-wall exemption
# ---------------------------------------------------------------------------

func _test_planner_budget_structures_bridge() -> void:
	var landmarks: Array = [
		{"id": "forest_gate", "kind": "sign", "style": "forest", "name_zh": "森林入口", "position": [20.0, 48.0], "yaw_degrees": 30.0},
		{"id": "route_sign", "kind": "sign", "style": "road", "name_zh": "101 路标", "position": [104.0, 104.0], "yaw_degrees": -12.5},
		{"id": "lab", "kind": "building", "style": "lab", "name_zh": "研究所", "position": [30.0, 45.0], "yaw_degrees": 20.0, "mesh_cost": 70, "size": [11.2, 7.8], "floors": 2},
		{"id": "rival_cottage", "kind": "building", "style": "cottage", "name_zh": "橙瓦小屋", "position": [110.0, 50.0], "yaw_degrees": -15.0, "mesh_cost": 70, "size": [8.2, 6.0], "roof": "orange"},
		{"id": "route_101", "kind": "arch", "style": "route101", "name_zh": "101 门廊", "position": [116.0, 112.0], "yaw_degrees": 15.0, "mesh_cost": 20, "size": [6.0, 2.0]},
		{"id": "town_pond", "kind": "pond", "style": "pond", "name_zh": "镇边池塘", "position": [50.0, 112.0], "radius": 6.0, "mesh_cost": 0, "water_y": -0.1},
		{"id": "test_bridge", "kind": "bridge", "style": "timber", "name_zh": "河上木桥", "position": [84.0, 80.0], "yaw_degrees": 0.0, "mesh_cost": 28, "size": [14.0, 14.0], "deck_y": 2.6, "clear_height": 2.2, "bridge_axis": [0.0, 1.0], "length": 14.0, "width": 14.0},
	]
	var region := _make_region({
		"river": true,
		"landmarks": landmarks,
		"budgets": {
			"max_trees_per_chunk": 8,
			"max_rocks_per_chunk": 4,
			"max_flower_patches_per_chunk": 1,
			"max_meshes_per_chunk": 132,
		},
	})
	var errors := ChunkMath.validate_region(region)
	_check(errors.is_empty(), "mixed structure region should validate: %s" % "; ".join(errors))
	if not errors.is_empty():
		return

	var plans: Dictionary = {}
	for cz in range(5):
		for cx in range(5):
			var c := Vector2i(cx, cz)
			var p := ChunkPlanner.plan_chunk(region, c)
			plans[c] = p
			_validate_plan(region, p, "mixed(%d,%d)" % [cx, cz])
			_check(int(p["budget"]["estimated_meshes"]) <= 132, "mixed(%d,%d): exceeds 132 mesh budget" % [cx, cz])

	# Every structure/sign appears exactly once in its owning chunk.
	var structure_ids: Dictionary = {}
	var sign_ids: Dictionary = {}
	var sign_count_total := 0
	var structure_count_total := 0
	for c_v in plans.keys():
		var p: Dictionary = plans[c_v]
		for st_v in (p["structures"] as Array):
			var st: Dictionary = st_v
			var id := str(st["id"])
			_check(not structure_ids.has(id), "duplicate structure %s across chunks" % id)
			structure_ids[id] = c_v
			structure_count_total += 1
		for sign_v in (p["signs"] as Array):
			var sd: Dictionary = sign_v
			var sid := str(sd["id"])
			_check(not sign_ids.has(sid), "duplicate sign %s across chunks" % sid)
			sign_ids[sid] = c_v
			sign_count_total += 1
	_check_eq(structure_count_total, 5, "all 5 non-sign landmarks (including pond) must appear in plan.structures")
	_check_eq(sign_count_total, 2, "both signs must appear in plan.signs")
	_check_eq(structure_ids.get("lab", null), Vector2i(0, 1), "lab chunk")
	_check_eq(structure_ids.get("rival_cottage", null), Vector2i(3, 1), "cottage chunk")
	_check_eq(structure_ids.get("route_101", null), Vector2i(3, 3), "arch chunk")
	_check_eq(structure_ids.get("town_pond", null), Vector2i(1, 3), "pond chunk")
	_check_eq(structure_ids.get("test_bridge", null), Vector2i(2, 2), "bridge chunk")
	_check_eq(sign_ids.get("forest_gate", null), Vector2i(0, 1), "forest_gate sign chunk")
	_check_eq(sign_ids.get("route_sign", null), Vector2i(3, 3), "route_sign chunk")
	_check_eq(structure_ids.get("town_pond", null), Vector2i(1, 3), "pond must be passthrough structure")

	# lab + forest_gate chunk: fields and extra passthrough.
	var p01: Dictionary = plans[Vector2i(0, 1)]
	var lab: Dictionary = {}
	for st_v in (p01["structures"] as Array):
		if str((st_v as Dictionary).get("id", "")) == "lab":
			lab = st_v
	_check(not lab.is_empty(), "lab missing from chunk (0,1) plan.structures")
	if not lab.is_empty():
		_check_eq(str(lab["kind"]), "building", "lab.kind")
		_check_eq(str(lab["style"]), "lab", "lab.style")
		_check_eq(int(lab["mesh_cost"]), 70, "lab.mesh_cost")
		_check_eq(lab["size"], Vector2(11.2, 7.8), "lab size normalized to Vector2")
		_check((lab["world_pos"] as Vector2).is_equal_approx(Vector2(30.0, 45.0)), "lab world_pos")
		_check((lab["local_pos"] as Vector2).is_equal_approx(Vector2(30.0, 13.0)), "lab local_pos")
		_check(_approx(float(lab["rotation_y"]), deg_to_rad(20.0), 1e-5), "lab rotation_y")
		_check(_approx(float(lab["yaw_degrees"]), 20.0, 1e-5), "lab yaw_degrees preserved")
		_check_eq(int(lab.get("floors", -1)), 2, "lab extra field preserved")
		_check(_approx(float(lab["ground_y"]), ChunkMath.sample_height_world(region, 30.0, 45.0), 0.002), "lab ground_y")
	var forest_sign: Dictionary = {}
	for sign_v in (p01["signs"] as Array):
		if str((sign_v as Dictionary).get("id", "")) == "forest_gate":
			forest_sign = sign_v
	_check(not forest_sign.is_empty(), "forest_gate missing from chunk (0,1) plan.signs")
	if not forest_sign.is_empty():
		_check_eq(str(forest_sign.get("name_zh", "")), "森林入口", "sign name_zh")
		_check_eq(str(forest_sign.get("style", "")), "forest", "sign style passthrough")
		_check(_approx(float(forest_sign["rotation_y"]), deg_to_rad(30.0), 1e-5), "sign rotation_y")
		_check((forest_sign["local_pos"] as Vector2).is_equal_approx(Vector2(20.0, 16.0)), "sign local_pos")
		_check((forest_sign["world_pos"] as Vector2).is_equal_approx(Vector2(20.0, 48.0)), "sign world_pos")

	# bridge structure passthrough in chunk (2,2).
	var p22: Dictionary = plans[Vector2i(2, 2)]
	var bridge: Dictionary = {}
	for st_v in (p22["structures"] as Array):
		if str((st_v as Dictionary).get("id", "")) == "test_bridge":
			bridge = st_v
	_check(not bridge.is_empty(), "bridge missing from chunk (2,2) plan.structures")
	if not bridge.is_empty():
		_check_eq(str(bridge["kind"]), "bridge", "bridge.kind")
		_check_eq(str(bridge["style"]), "timber", "bridge.style")
		_check_eq(int(bridge["mesh_cost"]), 28, "bridge.mesh_cost")
		_check_eq(bridge["size"], Vector2(14.0, 14.0), "bridge size normalized")
		_check(_approx(float(bridge.get("deck_y", -1.0)), 2.6, 1e-5), "bridge deck_y preserved")
		_check(_approx(float(bridge.get("clear_height", -1.0)), 2.2, 1e-5), "bridge clear_height preserved")
		_check_eq(bridge.get("bridge_axis", []), [0.0, 1.0], "bridge_axis preserved")
		_check(_approx(float(bridge.get("length", -1.0)), 14.0, 1e-5), "bridge length preserved")
		_check(_approx(float(bridge.get("width", -1.0)), 14.0, 1e-5), "bridge width preserved")
		_check(_approx(float(bridge["rotation_y"]), 0.0, 1e-6), "bridge rotation_y")

	# pond passthrough + zero mesh cost; trees/rocks/flowers were validated to avoid it.
	var p13: Dictionary = plans[Vector2i(1, 3)]
	var pond: Dictionary = {}
	for st_v in (p13["structures"] as Array):
		if str((st_v as Dictionary).get("id", "")) == "town_pond":
			pond = st_v
	_check(not pond.is_empty(), "pond missing from plan.structures")
	if not pond.is_empty():
		_check_eq(str(pond["kind"]), "pond", "pond.kind")
		_check_eq(int(pond["mesh_cost"]), 0, "pond mesh_cost=0 allowed")
		_check(_approx(float(pond.get("radius", -1.0)), 6.0, 1e-5), "pond radius preserved")
		_check(_approx(float(pond.get("water_y", 99.0)), -0.1, 1e-5), "pond extra water_y preserved")
		_check_eq(_budget_formula_ok(p13), true, "pond chunk budget formula")
		# Explicitly verify trees/rocks/flowers stay outside pond radius+margin.
		for tree_v in (p13["trees"] as Array):
			_check(not _decor_violates_structure(pond, tree_v["world_pos"], TREE_STRUCTURE_CLEARANCE), "tree inside pond exclusion")
		for rock_v in (p13["rocks"] as Array):
			var rock_wp: Vector2 = (p13["world_origin"] as Vector2) + (rock_v["local_pos"] as Vector2)
			_check(not _decor_violates_structure(pond, rock_wp, DECOR_STRUCTURE_CLEARANCE), "rock inside pond exclusion")
		for flower_v in (p13["flowers"] as Array):
			_check(not _decor_violates_structure(pond, flower_v["world_pos"], DECOR_STRUCTURE_CLEARANCE), "flower inside pond exclusion")

	# Bridge shore-wall exemption in chunk (2,2), compared to an identical region
	# whose bridge landmark is re-kinded to building (no exemption hook).
	var no_exempt_region := region.duplicate(true)
	for lm in (no_exempt_region["landmarks"] as Array):
		if str((lm as Dictionary).get("id", "")) == "test_bridge":
			(lm as Dictionary)["kind"] = "building"
	_check(ChunkMath.validate_region(no_exempt_region).is_empty(), "no-exemption comparison region valid")
	var p22_no_exempt := ChunkPlanner.plan_chunk(no_exempt_region, Vector2i(2, 2))
	var skip_count := int(p22.get("shore_walls_skipped_for_bridges", -1))
	var skipped_indices: PackedInt32Array = p22.get("shore_wall_skipped_indices", PackedInt32Array())
	var all_walls_before: Array = p22_no_exempt["shore_walls"]
	_check(skip_count > 0, "bridge should exempt at least one shore wall (got %d)" % skip_count)
	_check_eq(skipped_indices.size(), skip_count, "skipped index count equals skip count")
	_check_eq(int(p22_no_exempt.get("shore_walls_skipped_for_bridges", -1)), 0, "no bridge => zero skipped")
	_check((p22_no_exempt.get("shore_wall_skipped_indices", PackedInt32Array()) as PackedInt32Array).is_empty(), "no bridge => no skipped indices")
	_check_eq(all_walls_before.size() - (p22["shore_walls"] as Array).size(), skip_count, "exempted wall count = before - after")
	var bridge_center := Vector2(84.0, 80.0)
	var bridge_size := Vector2(14.0, 14.0)
	var inside_before := 0
	var keep_walls: Array = []
	var kept_inside := 0
	for wall_v in all_walls_before:
		var wall: Dictionary = wall_v
		var center_world: Vector2 = (p22_no_exempt["world_origin"] as Vector2) + (wall["local_center"] as Vector2)
		var inside := _inside_rotated_rect(center_world - bridge_center, bridge_size, 0.0, 0.0)
		if inside:
			inside_before += 1
		else:
			keep_walls.append(wall)
	for wall_v in (p22["shore_walls"] as Array):
		var wall: Dictionary = wall_v
		var center_world: Vector2 = (p22["world_origin"] as Vector2) + (wall["local_center"] as Vector2)
		if _inside_rotated_rect(center_world - bridge_center, bridge_size, 0.0, 0.0):
			kept_inside += 1
	_check_eq(skip_count, inside_before, "skip count must equal walls whose center lies in bridge rect")
	_check_eq(kept_inside, 0, "bridge plan must not keep walls inside deck rect")
	_check(str(p22["shore_walls"]) == str(keep_walls), "bridge plan walls must equal all non-inside walls in original order")
	var indices_ok := true
	var prev_index := -1
	for idx in skipped_indices:
		if idx < 0 or idx >= all_walls_before.size() or idx <= prev_index:
			indices_ok = false
		prev_index = idx
	_check(indices_ok, "skipped indices must be ascending and within original candidate range")
	# The bridge's own tree/decor exclusions: tree on deck rect with 1.4m margin, others 0.6.
	for tree_v in (p22["trees"] as Array):
		_check(not _inside_rotated_rect((tree_v["world_pos"] as Vector2) - bridge_center, bridge_size, 0.0, TREE_STRUCTURE_CLEARANCE - 0.002), "tree inside bridge footprint+margin")
	for rock_v in (p22["rocks"] as Array):
		_check(not _inside_rotated_rect((p22["world_origin"] as Vector2) + (rock_v["local_pos"] as Vector2) - bridge_center, bridge_size, 0.0, DECOR_STRUCTURE_CLEARANCE - 0.002), "rock inside bridge footprint+margin")
	for flower_v in (p22["flowers"] as Array):
		_check(not _inside_rotated_rect((flower_v["world_pos"] as Vector2) - bridge_center, bridge_size, 0.0, DECOR_STRUCTURE_CLEARANCE - 0.002), "flower inside bridge footprint+margin")

	# Cross-boundary bridge: bridge center is in chunk (1,2) but its long deck
	# reaches into chunk (2,2) and must suppress walls there too.
	var cross_region := region.duplicate(true)
	for lm in (cross_region["landmarks"] as Array):
		if str((lm as Dictionary).get("id", "")) == "test_bridge":
			(lm as Dictionary)["position"] = [62.0, 80.0]
			(lm as Dictionary)["size"] = [40.0, 14.0]
	_check(ChunkMath.validate_region(cross_region).is_empty(), "cross-boundary bridge region valid")
	var cross_p22 := ChunkPlanner.plan_chunk(cross_region, Vector2i(2, 2))
	var cross_p12 := ChunkPlanner.plan_chunk(cross_region, Vector2i(1, 2))
	var cross_has_own_bridge := false
	for st_v in (cross_p22["structures"] as Array):
		if str((st_v as Dictionary).get("id", "")) == "test_bridge":
			cross_has_own_bridge = true
	_check(not cross_has_own_bridge, "bridge centered in (1,2) must not appear in (2,2) plan.structures")
	var p12_has_bridge := false
	for st_v in (cross_p12["structures"] as Array):
		if str((st_v as Dictionary).get("id", "")) == "test_bridge":
			p12_has_bridge = true
	_check(p12_has_bridge, "bridge centered in (1,2) must appear in (1,2) plan.structures")
	var cross_rect_center := Vector2(62.0, 80.0)
	var cross_rect_size := Vector2(40.0, 14.0)
	var cross_inside := 0
	for wall_v in all_walls_before:
		var wall: Dictionary = wall_v
		var cw: Vector2 = (p22_no_exempt["world_origin"] as Vector2) + (wall["local_center"] as Vector2)
		if _inside_rotated_rect(cw - cross_rect_center, cross_rect_size, 0.0, 0.0):
			cross_inside += 1
	_check(cross_inside > 0, "test setup: cross-boundary rectangle should cover some (2,2) walls")
	_check_eq(int(cross_p22.get("shore_walls_skipped_for_bridges", -1)), cross_inside, "cross-boundary bridge must exempt walls in neighbour chunk")
	_check_eq(all_walls_before.size() - (cross_p22["shore_walls"] as Array).size(), cross_inside, "cross-boundary exemption wall delta")

	# Rotated bridge rectangle: yaw 90 with size [8,16] covers x 76..92, z 76..84.
	var rot_region := region.duplicate(true)
	for lm in (rot_region["landmarks"] as Array):
		if str((lm as Dictionary).get("id", "")) == "test_bridge":
			(lm as Dictionary)["yaw_degrees"] = 90.0
			(lm as Dictionary)["size"] = [8.0, 16.0]
	_check(ChunkMath.validate_region(rot_region).is_empty(), "rotated bridge region valid")
	var rot_p22 := ChunkPlanner.plan_chunk(rot_region, Vector2i(2, 2))
	var rot_inside := 0
	for wall_v in all_walls_before:
		var wall: Dictionary = wall_v
		var cw: Vector2 = (p22_no_exempt["world_origin"] as Vector2) + (wall["local_center"] as Vector2)
		if _inside_rotated_rect(cw - Vector2(84.0, 80.0), Vector2(8.0, 16.0), deg_to_rad(90.0), 0.0):
			rot_inside += 1
	_check(rot_inside > 0, "test setup: rotated bridge rect should cover some walls")
	_check_eq(int(rot_p22.get("shore_walls_skipped_for_bridges", -1)), rot_inside, "rotated bridge exemption count")
	_check_eq(all_walls_before.size() - (rot_p22["shore_walls"] as Array).size(), rot_inside, "rotated bridge exemption delta")

	# Budget reduction priority: trees → rocks → flowers, whole-structure cap.
	var cap40 := _make_region({
		"river": false,
		"landmarks": [],
		"budgets": {"max_trees_per_chunk": 12, "max_rocks_per_chunk": 4, "max_flower_patches_per_chunk": 1, "max_meshes_per_chunk": 40},
	})
	_check(ChunkMath.validate_region(cap40).is_empty(), "cap40 region valid")
	var p_cap40 := ChunkPlanner.plan_chunk(cap40, Vector2i(2, 2))
	_check(_budget_formula_ok(p_cap40) and int(p_cap40["budget"]["estimated_meshes"]) <= 40, "cap40 budget formula/hard cap")
	_check_eq((p_cap40["trees"] as Array).size(), 3, "cap40: 1 + 3*12 = 37 leaves room for one rock")
	_check_eq((p_cap40["rocks"] as Array).size(), 1, "cap40: 1 + 3*12 + 1*2 = 39")
	_check_eq((p_cap40["flowers"] as Array).size(), 0, "cap40: whole flower patch (22) must be skipped")
	_check_eq(int(p_cap40["budget"]["estimated_meshes"]), 39, "cap40 estimated meshes")

	var cap13 := _make_region({
		"river": false,
		"landmarks": [],
		"budgets": {"max_trees_per_chunk": 12, "max_rocks_per_chunk": 4, "max_flower_patches_per_chunk": 1, "max_meshes_per_chunk": 13},
	})
	_check(ChunkMath.validate_region(cap13).is_empty(), "cap13 region valid")
	var p_cap13 := ChunkPlanner.plan_chunk(cap13, Vector2i(2, 2))
	_check(_budget_formula_ok(p_cap13), "cap13 budget formula")
	_check_eq((p_cap13["trees"] as Array).size(), 1, "cap13: exactly one tree")
	_check_eq((p_cap13["rocks"] as Array).size(), 0, "cap13: no budget left for rocks")
	_check_eq((p_cap13["flowers"] as Array).size(), 0, "cap13: no flowers")
	_check_eq(int(p_cap13["budget"]["estimated_meshes"]), 13, "cap13 estimated meshes")

	var min_cap := _make_region({
		"river": false,
		"landmarks": [],
		"budgets": {"max_trees_per_chunk": 12, "max_rocks_per_chunk": 4, "max_flower_patches_per_chunk": 1, "max_meshes_per_chunk": 2},
	})
	_check(ChunkMath.validate_region(min_cap).is_empty(), "min-cap (max_meshes=2) region valid")
	var p_min_cap := ChunkPlanner.plan_chunk(min_cap, Vector2i(2, 2))
	_check(_budget_formula_ok(p_min_cap) and int(p_min_cap["budget"]["estimated_meshes"]) == 1, "min-cap dry chunk: terrain only (1 <= 2)")
	_check((p_min_cap["trees"] as Array).is_empty() and (p_min_cap["rocks"] as Array).is_empty() and (p_min_cap["flowers"] as Array).is_empty(), "min-cap: no decor")

	var zero_decor := _make_region({
		"river": false,
		"landmarks": [],
		"budgets": {"max_trees_per_chunk": 0, "max_rocks_per_chunk": 0, "max_flower_patches_per_chunk": 0, "max_meshes_per_chunk": 256},
	})
	_check(ChunkMath.validate_region(zero_decor).is_empty(), "zero-decor region valid")
	var p_zero := ChunkPlanner.plan_chunk(zero_decor, Vector2i(2, 2))
	_check((p_zero["trees"] as Array).is_empty() and (p_zero["rocks"] as Array).is_empty() and (p_zero["flowers"] as Array).is_empty(), "zero decor budgets => no decor")
	_check_eq(int(p_zero["budget"]["estimated_meshes"]), 1, "zero decor: terrain only")

	# Mandatory water mesh: a river chunk with max_meshes=2 still validates and plans.
	var water_only := _make_region({
		"river": true,
		"landmarks": [],
		"budgets": {"max_trees_per_chunk": 12, "max_rocks_per_chunk": 4, "max_flower_patches_per_chunk": 1, "max_meshes_per_chunk": 2},
	})
	var water_errors := ChunkMath.validate_region(water_only)
	_check(water_errors.is_empty(), "max_meshes=2 region with river/water should validate: %s" % "; ".join(water_errors))
	if water_errors.is_empty():
		var p_water := ChunkPlanner.plan_chunk(water_only, Vector2i(2, 2))
		_validate_plan(water_only, p_water, "water_only")
		_check(bool(p_water["water"]["visible"]), "water_only river chunk water visible")
		_check_eq(int(p_water["budget"]["estimated_meshes"]), 2, "water_only estimated = terrain + water")
		_check((p_water["trees"] as Array).is_empty() and (p_water["rocks"] as Array).is_empty() and (p_water["flowers"] as Array).is_empty(), "water_only: no decor budget")


# ---------------------------------------------------------------------------
# WorldStreamer helpers
# ---------------------------------------------------------------------------

func _new_pair(region: Dictionary, options: Dictionary, start_x: float, start_z: float) -> Dictionary:
	_pair_counter += 1
	var target := Node3D.new()
	target.name = "SmokeTarget_%d" % _pair_counter
	add_child(target)
	target.global_position = Vector3(start_x, 0.0, start_z)
	var streamer := WorldStreamer.new()
	streamer.name = "SmokeStreamer_%d" % _pair_counter
	add_child(streamer)
	var state := {"loaded": [], "unloaded": [], "settled": 0}
	streamer.chunk_loaded.connect(func(coord: Vector2i) -> void: state["loaded"].append(coord))
	streamer.chunk_unloaded.connect(func(coord: Vector2i) -> void: state["unloaded"].append(coord))
	streamer.streaming_settled.connect(func() -> void: state["settled"] = int(state["settled"]) + 1)
	_streamers.append(streamer)
	streamer.configure(region, target, options)
	return {"streamer": streamer, "target": target, "state": state, "region": region}


func _dispose_pair(pair: Dictionary) -> void:
	var streamer: Node = pair["streamer"]
	var target: Node = pair["target"]
	if is_instance_valid(streamer):
		streamer.stop_streaming()
		streamer.queue_free()
	if is_instance_valid(target):
		target.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


func _wait_idle(streamer: Node, state: Dictionary, expected_settled: int, timeout_ms: int = 20000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	var iterations := 0
	while Time.get_ticks_msec() < deadline:
		if int(state["settled"]) >= expected_settled and streamer.is_idle():
			return true
		await get_tree().process_frame
		iterations += 1
		if iterations % 16 == 0:
			OS.delay_msec(2)
	return int(state["settled"]) >= expected_settled and streamer.is_idle()


func _wait_for_condition(streamer: Node, state: Dictionary, expected_settled: int, timeout_ms: int = 20000) -> bool:
	return await _wait_idle(streamer, state, expected_settled, timeout_ms)


func _streamer_region() -> Dictionary:
	return _make_region({
		"river": true,
		"landmarks": [],
		"budgets": {
			"max_trees_per_chunk": 2,
			"max_rocks_per_chunk": 1,
			"max_flower_patches_per_chunk": 0,
			"max_meshes_per_chunk": 64,
		},
	})


func _coords_set(coords: Array) -> Dictionary:
	var result: Dictionary = {}
	for c in coords:
		result[c] = true
	return result


func _all_loaded_nodes_ok(pair: Dictionary, max_meshes: int) -> void:
	var streamer: Node = pair["streamer"]
	var loaded_coords: Array = streamer.get_loaded_coords()
	_check_eq(loaded_coords.size(), streamer.get_stats()["loaded_count"], "loaded coords vs stats.loaded_count")
	_check_eq(streamer.get_child_count(), loaded_coords.size(), "streamer child count equals loaded count")
	for c_v in loaded_coords:
		var c: Vector2i = c_v
		var node: Node3D = streamer.get_chunk_node(c)
		if not _check(node != null and is_instance_valid(node), "get_chunk_node null for loaded %s" % str(c)):
			continue
		_check(node.get_parent() == streamer, "node %s parent is streamer" % str(c))
		_check_eq(str(node.name), "Chunk_%d_%d" % [c.x, c.y], "node naming for %s" % str(c))
		var plan_v: Variant = node.get("plan")
		_check(plan_v is Dictionary, "fake node carries plan for %s" % str(c))
		if plan_v is Dictionary:
			_check_eq((plan_v as Dictionary)["coord"], c, "node plan coord matches %s" % str(c))
			_check((plan_v as Dictionary)["budget"]["estimated_meshes"] == int(node.get("mesh_count")), "fake mesh_count matches estimated")
		_check(_count_meshes(node) <= max_meshes, "node %s exceeds hard mesh budget" % str(c))


func _count_meshes(node: Node) -> int:
	var count := 0
	if node is MeshInstance3D:
		count += 1
	for child in node.get_children():
		count += _count_meshes(child)
	return count


func _check_loaded_matches_desired(streamer: Node, region: Dictionary, center: Vector2i) -> void:
	var desired := ChunkMath.desired_coords(center, int(region["view_radius"]), region, int(region["max_loaded_chunks"]))
	var loaded: Array = streamer.get_loaded_coords()
	_check_eq(_coords_set(loaded), _coords_set(desired), "loaded set equals desired set for center %s" % str(center))
	_check_eq(loaded.size(), desired.size(), "loaded count equals desired count for center %s" % str(center))
	_check_eq(streamer.get_stats()["desired_count"], desired.size(), "stats.desired_count center %s" % str(center))


# ---------------------------------------------------------------------------
# E1. Async initial 25 chunks, cache/LRU on teleports, stop/restart, reconfigure
# ---------------------------------------------------------------------------

func _test_streamer_initial_cache_reconfigure() -> void:
	var region := _streamer_region()
	_check(ChunkMath.validate_region(region).is_empty(), "streamer region valid")
	var options := {
		"chunk_factory": func(plan: Dictionary) -> Node3D: return FakeChunk.new(plan),
		"process_budget_ms": 1000.0,
		"max_commits_per_frame": 64,
		"max_inflight_jobs": 4,
		"cache_capacity": 15,
		"use_worker_threads": true,
	}
	var pair := _new_pair(region, options, 80.0, 80.0)
	var streamer: Node = pair["streamer"]
	var target: Node3D = pair["target"]
	var state: Dictionary = pair["state"]
	_check_eq(ChunkMath.world_to_chunk(Vector2(target.global_position.x, target.global_position.z), float(region["chunk_size"])), Vector2i(2, 2), "streamer start center chunk")
	streamer.start_streaming()

	# Synchronous center commit is available immediately, before any frame.
	_check(streamer.get_chunk_node(Vector2i(2, 2)) != null, "center chunk must be synchronously available after start_streaming")
	_check_eq(streamer.get_loaded_coords(), [Vector2i(2, 2)], "only center committed synchronously")
	_check_eq(state["loaded"], [Vector2i(2, 2)], "chunk_loaded emitted synchronously for center")
	var stats0: Dictionary = streamer.get_stats()
	_check_eq(stats0["loaded_count"], 1, "initial loaded_count")
	_check_eq(stats0["total_loads"], 1, "initial total_loads")
	_check_eq(stats0["total_commits"], 1, "initial total_commits")
	_check_eq(stats0["threaded_jobs"], 4, "initial 4 workers submitted (max_inflight_jobs)")
	_check_eq(stats0["pending_jobs"], 4, "initial 4 pending jobs")
	_check_eq(stats0["cache_misses"], 5, "cache misses = center + 4 submitted jobs")
	_check_eq(streamer.get_center_chunk(), Vector2i(2, 2), "get_center_chunk initial")
	_check(not streamer.is_idle(), "streamer not idle immediately after start")

	var idle_ok: bool = await _wait_idle(streamer, state, 1)
	_check(idle_ok, "initial 25-chunk set did not settle in time")
	if not idle_ok:
		await _dispose_pair(pair)
		return
	var stats: Dictionary = streamer.get_stats()
	_check_eq(stats["desired_count"], 25, "initial desired_count 25")
	_check_eq(stats["loaded_count"], 25, "initial loaded_count 25")
	_check_eq(stats["pending_jobs"], 0, "initial pending_jobs 0")
	_check_eq(stats["ready_count"], 0, "initial ready_count 0")
	_check_eq(stats["peak_loaded"], 25, "initial peak_loaded 25")
	_check_eq(stats["total_loads"], 25, "initial total_loads 25")
	_check_eq(stats["total_commits"], 25, "initial total_commits 25")
	_check_eq(stats["total_unloads"], 0, "initial total_unloads 0")
	_check_eq(stats["cache_hits"], 0, "initial cache_hits 0")
	_check_eq(stats["cache_misses"], 25, "initial cache_misses 25")
	_check_eq(stats["plan_cache_size"], 0, "initial plan_cache_size 0")
	_check_eq(stats["threaded_jobs"], 24, "initial threaded jobs 24 (center is sync)")
	_check_eq(stats["streaming"], true, "streaming flag true")
	_check(stats["max_meshes_in_chunk"] <= 64, "initial max_meshes_in_chunk <= 64")
	_check(stats["max_commits_in_frame"] <= 64, "initial max_commits_in_frame <= 64")
	_check_eq(int(state["settled"]), 1, "streaming_settled emitted exactly once")
	_check_eq((state["loaded"] as Array).size(), 25, "25 chunk_loaded events")
	_check_eq(_coords_set(state["loaded"]), _coords_set(streamer.get_loaded_coords()), "loaded events cover loaded coords")
	_check((state["unloaded"] as Array).is_empty(), "no unload yet")
	_check_loaded_matches_desired(streamer, region, Vector2i(2, 2))
	_all_loaded_nodes_ok(pair, 64)

	# Settled edge does not repeat while nothing changes.
	for _i in range(6):
		await get_tree().process_frame
	_check_eq(int(state["settled"]), 1, "streaming_settled must not repeat while idle")
	_check_eq(int(streamer.get_stats()["total_commits"]), 25, "no extra commits while idle")

	# --- teleport to left edge: desired 15, unload right two columns (10). ---
	var old_ref_44: Node3D = streamer.get_chunk_node(Vector2i(4, 4))
	target.global_position = Vector3(20.0, 0.0, 80.0)
	_check_eq(streamer.get_center_chunk(), Vector2i(0, 2), "get_center_chunk reflects live target immediately")
	_check_eq(streamer.get_stats()["center_chunk"], Vector2i(0, 2), "stats center reflects live target")
	var idle1: bool = await _wait_idle(streamer, state, 2)
	_check(idle1, "left-edge teleport did not settle")
	await get_tree().process_frame
	await get_tree().process_frame
	stats = streamer.get_stats()
	_check_eq(stats["center_chunk"], Vector2i(0, 2), "center after teleport1")
	_check_eq(stats["desired_count"], 15, "teleport1 desired_count 15")
	_check_eq(stats["loaded_count"], 15, "teleport1 loaded_count 15")
	_check_eq(stats["total_unloads"], 10, "teleport1 unloads 10")
	_check_eq(stats["total_loads"], 25, "teleport1 no new loads")
	_check_eq(stats["cache_hits"], 0, "teleport1 no cache hits yet")
	_check_eq(stats["cache_misses"], 25, "teleport1 no new misses")
	_check_eq(stats["threaded_jobs"], 24, "teleport1 no new workers")
	_check_eq(stats["plan_cache_size"], 10, "teleport1 caches 10 unloaded plans")
	_check_eq(stats["peak_loaded"], 25, "teleport1 peak stays 25")
	_check_eq(int(state["settled"]), 2, "settled edge re-emitted after teleport1")
	_check_eq((state["unloaded"] as Array).size(), 10, "10 chunk_unloaded events")
	_check(streamer.get_chunk_node(Vector2i(4, 4)) == null, "unloaded coord lookup null")
	_check(not is_instance_valid(old_ref_44), "unloaded node reference must be freed")
	_check_loaded_matches_desired(streamer, region, Vector2i(0, 2))
	_all_loaded_nodes_ok(pair, 64)

	# --- teleport to right edge: desired 15, needs right two columns back. ---
	# cache capacity 15: after unloading 10 new cols, 5 oldest cached right-col
	# plans are evicted, so exactly 5 hits + 5 fresh worker plans are expected.
	target.global_position = Vector3(148.0, 0.0, 80.0)
	var idle2: bool = await _wait_idle(streamer, state, 3)
	_check(idle2, "right-edge teleport did not settle")
	if not idle2:
		await _dispose_pair(pair)
		return
	stats = streamer.get_stats()
	_check_eq(stats["center_chunk"], Vector2i(4, 2), "center after teleport2")
	_check_eq(stats["desired_count"], 15, "teleport2 desired_count 15")
	_check_eq(stats["loaded_count"], 15, "teleport2 loaded_count 15")
	_check_eq(stats["total_unloads"], 20, "teleport2 total unloads 20")
	_check_eq(stats["total_loads"], 35, "teleport2 total loads 35 (25 + 10 reloads)")
	_check_eq(stats["total_commits"], 35, "teleport2 total commits 35")
	_check_eq(stats["cache_hits"], 5, "teleport2 LRU cache hits 5")
	_check_eq(stats["cache_misses"], 30, "teleport2 cache misses 30 (25 + 5 evicted recomputes)")
	_check_eq(stats["threaded_jobs"], 29, "teleport2 threaded jobs 29 (24 + 5)")
	_check_eq(stats["plan_cache_size"], 10, "teleport2 plan_cache_size 10 (newly unloaded cols)")
	_check_eq(stats["peak_loaded"], 25, "teleport2 peak stays 25")
	_check_eq(stats["pending_jobs"], 0, "teleport2 pending 0")
	_check_eq(stats["ready_count"], 0, "teleport2 ready 0")
	_check_eq(int(state["settled"]), 3, "settled edge re-emitted after teleport2")
	_check_eq((state["unloaded"] as Array).size(), 20, "20 chunk_unloaded events")
	_check_eq((state["loaded"] as Array).size(), 35, "35 chunk_loaded events")
	_check_loaded_matches_desired(streamer, region, Vector2i(4, 2))
	_all_loaded_nodes_ok(pair, 64)

	# --- stop_streaming retains loaded nodes and stops processing. ---
	var retained_ref: Node3D = streamer.get_chunk_node(Vector2i(4, 2))
	streamer.stop_streaming()
	stats = streamer.get_stats()
	_check_eq(stats["streaming"], false, "stop_streaming sets streaming false")
	_check_eq(stats["loaded_count"], 15, "stop_streaming retains loaded chunks")
	_check_eq(stats["pending_jobs"], 0, "stop_streaming leaves no pending")
	_check_eq(stats["ready_count"], 0, "stop_streaming clears ready queue")
	_check(streamer.get_chunk_node(Vector2i(4, 2)) == retained_ref and is_instance_valid(retained_ref), "retained node still accessible after stop")
	for _i in range(8):
		await get_tree().process_frame
	_check_eq(int(streamer.get_stats()["total_loads"]), 35, "no loads while stopped")
	_check_eq(int(streamer.get_stats()["total_unloads"]), 20, "no unloads while stopped")
	_check_eq(int(state["settled"]), 3, "no settled while stopped")
	streamer.request_update_now()
	_check_eq(int(streamer.get_stats()["total_loads"]), 35, "request_update_now is a no-op while stopped")

	# --- restart with all desired chunks already loaded: immediate idle edge. ---
	streamer.start_streaming()
	var idle3: bool = await _wait_idle(streamer, state, 4)
	_check(idle3, "restart did not reach idle")
	stats = streamer.get_stats()
	_check_eq(stats["loaded_count"], 15, "restart retains all loaded")
	_check_eq(stats["total_loads"], 35, "restart does not reload present chunks")
	_check_eq(stats["total_commits"], 35, "restart does not recommit present chunks")
	_check_eq(int(state["settled"]), 4, "restart emits streaming_settled again")
	_check(streamer.get_chunk_node(Vector2i(4, 2)) == retained_ref, "restart keeps node identity")

	# --- reconfigure tears down loaded nodes/stats and can start fresh. ---
	streamer.stop_streaming()
	streamer.configure(region, target, options)
	_check_eq(streamer.get_loaded_coords().size(), 0, "reconfigure clears loaded coords")
	stats = streamer.get_stats()
	_check_eq(stats["loaded_count"], 0, "reconfigure stats.loaded_count 0")
	_check_eq(stats["total_loads"], 0, "reconfigure resets total_loads")
	_check_eq(stats["total_unloads"], 0, "reconfigure resets total_unloads")
	_check_eq(stats["peak_loaded"], 0, "reconfigure resets peak_loaded")
	_check_eq(stats["streaming"], false, "reconfigure stops streaming")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not is_instance_valid(retained_ref), "reconfigure frees previous chunk nodes")
	streamer.start_streaming()
	var idle4: bool = await _wait_idle(streamer, state, 5)
	_check(idle4, "fresh start after reconfigure did not settle")
	stats = streamer.get_stats()
	_check_eq(stats["loaded_count"], 15, "fresh stream loads current desired 15")
	_check_eq(stats["peak_loaded"], 15, "fresh stream peak 15")
	_check_eq(stats["total_loads"], 15, "fresh stream total_loads 15")
	_check_eq(stats["cache_misses"], 15, "fresh stream cache_misses 15")
	_check_eq(stats["cache_hits"], 0, "fresh stream cache_hits 0")
	_check_loaded_matches_desired(streamer, region, Vector2i(4, 2))
	_all_loaded_nodes_ok(pair, 64)
	await _dispose_pair(pair)


# ---------------------------------------------------------------------------
# E2. In-flight worker safety: stop waits/discards, restart recomputes
# ---------------------------------------------------------------------------

func _test_streamer_inflight_stop_restart() -> void:
	var region := _streamer_region()
	var options := {
		"chunk_factory": func(plan: Dictionary) -> Node3D: return FakeChunk.new(plan),
		"process_budget_ms": 1000.0,
		"max_commits_per_frame": 2,
		"max_inflight_jobs": 2,
		"cache_capacity": 0,
		"use_worker_threads": true,
	}
	var pair := _new_pair(region, options, 80.0, 80.0)
	var streamer: Node = pair["streamer"]
	var state: Dictionary = pair["state"]
	streamer.start_streaming()
	_check_eq(streamer.get_stats()["loaded_count"], 1, "inflight test: center loaded")
	_check_eq(streamer.get_stats()["pending_jobs"], 2, "inflight test: 2 pending jobs")
	_check_eq(streamer.get_stats()["threaded_jobs"], 2, "inflight test: 2 threaded jobs")
	_check_eq(streamer.get_stats()["ready_count"], 0, "inflight test: ready empty before polling")
	var center_node: Node3D = streamer.get_chunk_node(Vector2i(2, 2))
	_check(center_node != null, "inflight test: center node exists")

	# Stop immediately while two WorkerThreadPool tasks are still in flight.
	streamer.stop_streaming()
	var stats: Dictionary = streamer.get_stats()
	_check_eq(stats["streaming"], false, "stop during inflight: streaming false")
	_check_eq(stats["pending_jobs"], 0, "stop during inflight: pending drained/waited")
	_check_eq(stats["ready_count"], 0, "stop during inflight: ready empty")
	_check_eq(stats["loaded_count"], 1, "stop during inflight: retained center only")
	_check_eq(stats["total_loads"], 1, "stop during inflight: no extra loads from dropped results")
	_check_eq(streamer.get_chunk_node(Vector2i(2, 2)), center_node, "stop during inflight: center node identity")
	_check((state["unloaded"] as Array).is_empty(), "stop during inflight: no unload events")
	_check_eq(int(state["settled"]), 0, "stop during inflight: never settled")
	for _i in range(8):
		await get_tree().process_frame
	_check_eq(int(streamer.get_stats()["loaded_count"]), 1, "stopped streamer does not commit after stop")
	_check_eq(int(streamer.get_stats()["total_loads"]), 1, "stopped streamer does not load after stop")
	_check_eq(int(streamer.get_stats()["total_commits"]), 1, "stopped streamer does not commit after stop")

	# Restart: center stays loaded; the 24 other desired chunks must be planned
	# and the two dropped jobs must be re-submitted (cache capacity 0).
	streamer.start_streaming()
	var idle_ok: bool = await _wait_idle(streamer, state, 1)
	_check(idle_ok, "restart after inflight stop did not settle")
	stats = streamer.get_stats()
	_check_eq(stats["loaded_count"], 25, "restart loaded_count 25")
	_check_eq(stats["peak_loaded"], 25, "restart peak_loaded 25")
	_check_eq(stats["total_loads"], 25, "restart total_loads 25")
	_check_eq(stats["total_commits"], 25, "restart total_commits 25")
	_check_eq(stats["cache_hits"], 0, "restart cache_hits 0 (capacity 0)")
	_check_eq(stats["plan_cache_size"], 0, "restart plan_cache_size 0")
	_check_eq(stats["threaded_jobs"], 26, "restart threaded jobs 26 (2 dropped + 24)")
	_check_eq(stats["cache_misses"], 27, "restart cache_misses 27 (3 submitted + 24)")
	_check_eq(streamer.get_chunk_node(Vector2i(2, 2)), center_node, "restart keeps original center node")
	_check_eq(int(state["settled"]), 1, "restart emits settled once")
	_check_eq((state["loaded"] as Array).size(), 25, "restart emits only 24 new chunk_loaded events")
	_check_loaded_matches_desired(streamer, region, Vector2i(2, 2))
	_all_loaded_nodes_ok(pair, 64)
	await _dispose_pair(pair)


# ---------------------------------------------------------------------------
# E3. Non-threaded planning mode
# ---------------------------------------------------------------------------

func _test_streamer_sync_mode() -> void:
	var region := _streamer_region()
	var options := {
		"chunk_factory": func(plan: Dictionary) -> Node3D: return FakeChunk.new(plan),
		"process_budget_ms": 5000.0,
		"max_commits_per_frame": 100,
		"max_inflight_jobs": 2,
		"cache_capacity": 64,
		"use_worker_threads": false,
	}
	var pair := _new_pair(region, options, 80.0, 80.0)
	var streamer: Node = pair["streamer"]
	var state: Dictionary = pair["state"]
	streamer.start_streaming()
	var idle_ok: bool = await _wait_idle(streamer, state, 1)
	_check(idle_ok, "non-threaded mode did not settle")
	var stats: Dictionary = streamer.get_stats()
	_check_eq(stats["threaded_jobs"], 0, "non-threaded mode never uses WorkerThreadPool")
	_check_eq(stats["pending_jobs"], 0, "non-threaded mode has no pending jobs")
	_check_eq(stats["loaded_count"], 25, "non-threaded mode loads 25")
	_check_eq(stats["total_loads"], 25, "non-threaded mode total_loads 25")
	_check_eq(stats["total_commits"], 25, "non-threaded mode total_commits 25")
	_check_eq(stats["cache_misses"], 25, "non-threaded mode cache_misses 25")
	_check_eq(stats["peak_loaded"], 25, "non-threaded mode peak 25")
	_check(stats["max_commits_in_frame"] <= 100, "non-threaded max commits <= configured")
	_check_eq(stats["max_commits_in_frame"], 25, "non-threaded start should commit all 25 in first frame (budget allows)")
	_check_eq(int(state["settled"]), 1, "non-threaded settled once")
	_check_loaded_matches_desired(streamer, region, Vector2i(2, 2))
	_all_loaded_nodes_ok(pair, 64)
	await _dispose_pair(pair)


# ---------------------------------------------------------------------------
# E4. max_commits_per_frame=1
# ---------------------------------------------------------------------------

func _test_streamer_commit_cap() -> void:
	var region := _streamer_region()
	var options := {
		"chunk_factory": func(plan: Dictionary) -> Node3D: return FakeChunk.new(plan),
		"process_budget_ms": 5000.0,
		"max_commits_per_frame": 1,
		"max_inflight_jobs": 4,
		"cache_capacity": 0,
		"use_worker_threads": true,
	}
	var pair := _new_pair(region, options, 80.0, 80.0)
	var streamer: Node = pair["streamer"]
	var state: Dictionary = pair["state"]
	streamer.start_streaming()
	_check_eq(streamer.get_stats()["loaded_count"], 1, "commit-cap: sync center is the only commit in start frame")
	_check_eq(streamer.get_stats()["total_commits"], 1, "commit-cap: one commit so far")
	var idle_ok: bool = await _wait_idle(streamer, state, 1)
	_check(idle_ok, "commit-cap stream did not settle")
	var stats: Dictionary = streamer.get_stats()
	_check_eq(stats["loaded_count"], 25, "commit-cap loaded 25")
	_check_eq(stats["total_commits"], 25, "commit-cap total commits 25")
	_check_eq(stats["max_commits_in_frame"], 1, "commit-cap max_commits_in_frame must be exactly 1")
	_check_eq(stats["threaded_jobs"], 24, "commit-cap worker count")
	_check_eq(int(state["settled"]), 1, "commit-cap settled once")
	_check_loaded_matches_desired(streamer, region, Vector2i(2, 2))
	_all_loaded_nodes_ok(pair, 64)
	await _dispose_pair(pair)


# ---------------------------------------------------------------------------
# E5. process_budget_ms enforcement with a deliberately slow factory
# ---------------------------------------------------------------------------

func _test_streamer_time_budget() -> void:
	var region := _streamer_region()
	var slow_factory: Callable = func(plan: Dictionary) -> Node3D:
		OS.delay_msec(8)
		return FakeChunk.new(plan)
	var options := {
		"chunk_factory": slow_factory,
		"process_budget_ms": 2.0,
		"max_commits_per_frame": 8,
		"max_inflight_jobs": 4,
		"cache_capacity": 0,
		"use_worker_threads": true,
	}
	var pair := _new_pair(region, options, 80.0, 80.0)
	var streamer: Node = pair["streamer"]
	var state: Dictionary = pair["state"]
	var t0 := Time.get_ticks_msec()
	streamer.start_streaming()
	var idle_ok: bool = await _wait_idle(streamer, state, 1, 30000)
	_check(idle_ok, "time-budget stream did not settle")
	var elapsed := Time.get_ticks_msec() - t0
	var stats: Dictionary = streamer.get_stats()
	_check_eq(stats["loaded_count"], 25, "time-budget loaded 25")
	_check_eq(stats["total_commits"], 25, "time-budget total commits 25")
	_check(_approx(float(stats["budget_ms"]), 2.0, 1e-6), "time-budget stats.budget_ms 2.0")
	_check_eq(stats["max_commits_per_frame"], 8, "time-budget max_commits_per_frame 8")
	_check_eq(stats["max_commits_in_frame"], 1, "time-budget must stop after one 8ms commit with 2ms budget")
	_check(float(stats["last_commit_ms"]) >= 4.0, "slow factory commit time should be measured (got %.2fms)" % float(stats["last_commit_ms"]))
	_check(elapsed >= 150, "25 slow commits should take at least ~200ms wall time (got %dms)" % elapsed)
	_check_eq(int(state["settled"]), 1, "time-budget settled once")
	_check_loaded_matches_desired(streamer, region, Vector2i(2, 2))
	_all_loaded_nodes_ok(pair, 64)
	await _dispose_pair(pair)


# ---------------------------------------------------------------------------
# E6. max_loaded_chunks cap inside a larger region
# ---------------------------------------------------------------------------

func _test_streamer_max_loaded_cap() -> void:
	var region := _streamer_region()
	region["max_loaded_chunks"] = 9
	_check(ChunkMath.validate_region(region).is_empty(), "max_loaded=9 region valid")
	var options := {
		"chunk_factory": func(plan: Dictionary) -> Node3D: return FakeChunk.new(plan),
		"process_budget_ms": 5000.0,
		"max_commits_per_frame": 100,
		"max_inflight_jobs": 4,
		"cache_capacity": 32,
		"use_worker_threads": false,
	}
	var pair := _new_pair(region, options, 80.0, 80.0)
	var streamer: Node = pair["streamer"]
	var state: Dictionary = pair["state"]
	streamer.start_streaming()
	var idle_ok: bool = await _wait_idle(streamer, state, 1)
	_check(idle_ok, "max-loaded initial did not settle")
	var stats: Dictionary = streamer.get_stats()
	_check_eq(stats["desired_count"], 9, "max-loaded desired_count 9")
	_check_eq(stats["loaded_count"], 9, "max-loaded loaded_count 9")
	_check_eq(stats["peak_loaded"], 9, "max-loaded peak 9")
	_check_eq(stats["total_loads"], 9, "max-loaded total_loads 9")
	_check_loaded_matches_desired(streamer, region, Vector2i(2, 2))
	_check_eq(_coords_set(streamer.get_loaded_coords()), _coords_set(ChunkMath.desired_coords(Vector2i(2, 2), 2, region, 9)), "max-loaded uses priority-prefix 9")

	var target: Node3D = pair["target"]
	target.global_position = Vector3(10.0, 0.0, 10.0)  # chunk (0,0)
	var idle_ok2: bool = await _wait_idle(streamer, state, 2)
	_check(idle_ok2, "max-loaded move did not settle")
	stats = streamer.get_stats()
	_check_eq(stats["center_chunk"], Vector2i(0, 0), "max-loaded new center")
	_check_eq(stats["desired_count"], 9, "max-loaded new desired_count 9")
	_check_eq(stats["loaded_count"], 9, "max-loaded new loaded_count 9")
	_check_eq(stats["peak_loaded"], 9, "max-loaded peak never exceeds 9 after move")
	_check_eq(stats["total_unloads"], 5, "max-loaded overlapping 3x3 => 5 unloads")
	_check_eq(stats["total_loads"], 14, "max-loaded 9 initial + 5 new")
	_check_loaded_matches_desired(streamer, region, Vector2i(0, 0))
	_all_loaded_nodes_ok(pair, 64)
	await _dispose_pair(pair)


# ---------------------------------------------------------------------------
# E7. Jobs completing after their target left desired: cached only, not created
# ---------------------------------------------------------------------------

func _test_streamer_stale_inflight_cache() -> void:
	var region := _streamer_region()
	var options := {
		"chunk_factory": func(plan: Dictionary) -> Node3D: return FakeChunk.new(plan),
		"process_budget_ms": 5000.0,
		"max_commits_per_frame": 100,
		"max_inflight_jobs": 4,
		"cache_capacity": 64,
		"use_worker_threads": true,
	}
	var pair := _new_pair(region, options, 80.0, 80.0)
	var streamer: Node = pair["streamer"]
	var target: Node3D = pair["target"]
	var state: Dictionary = pair["state"]
	streamer.start_streaming()
	var center_node: Node3D = streamer.get_chunk_node(Vector2i(2, 2))
	_check(center_node != null, "stale test: center synchronously loaded")
	_check_eq(streamer.get_stats()["pending_jobs"], 4, "stale test: 4 jobs in flight near center")

	# Teleport completely outside the region before any of those 4 can be polled.
	# All four complete plans must be cached only; only the center unloads.
	target.global_position = Vector3(-100.0, 0.0, -100.0)
	var outside_ok: bool = await _wait_idle(streamer, state, 1)
	_check(outside_ok, "stale test: outside-region state did not quiesce")
	if not outside_ok:
		await _dispose_pair(pair)
		return
	var stats: Dictionary = streamer.get_stats()
	_check_eq(stats["center_chunk"], Vector2i(-4, -4), "stale test: center outside grid")
	_check_eq(stats["desired_count"], 0, "stale test: desired empty outside region")
	_check_eq(stats["loaded_count"], 0, "stale test: center unloaded, no stale nodes created")
	_check_eq(stats["pending_jobs"], 0, "stale test: workers completed")
	_check_eq(stats["ready_count"], 0, "stale test: ready empty (not desired)")
	_check_eq(stats["total_loads"], 1, "stale test: only original center ever loaded")
	_check_eq(stats["total_unloads"], 1, "stale test: center unloaded once")
	_check_eq(stats["plan_cache_size"], 5, "stale test: center + 4 completed out-of-desired plans cached")
	_check_eq((state["unloaded"] as Array), [Vector2i(2, 2)], "stale test: unload event only center")
	_check_eq((state["loaded"] as Array), [Vector2i(2, 2)], "stale test: no load events for stale completions")
	_check_eq(streamer.get_child_count(), 0, "stale test: streamer has no child nodes while outside")
	_check_eq(streamer.get_stats()["cache_hits"], 0, "stale test: no hits yet")
	_check_eq(streamer.get_stats()["cache_misses"], 5, "stale test: 1 center + 4 submitted = 5 misses")

	# Return to center: the 5 cached plans (center + 4 stale completions) must be
	# reused without new WorkerThreadPool submissions for them; 20 fresh jobs.
	target.global_position = Vector3(80.0, 0.0, 80.0)
	var back_ok: bool = await _wait_idle(streamer, state, 2)
	_check(back_ok, "stale test: return to center did not settle")
	stats = streamer.get_stats()
	_check_eq(stats["center_chunk"], Vector2i(2, 2), "stale test: back at center")
	_check_eq(stats["loaded_count"], 25, "stale test: all 25 loaded on return")
	_check_eq(stats["total_loads"], 26, "stale test: 1 initial + 25 on return")
	_check_eq(stats["total_unloads"], 1, "stale test: only initial unload")
	_check_eq(stats["cache_hits"], 5, "stale test: center + 4 stale plans reused from cache")
	_check_eq(stats["cache_misses"], 25, "stale test: 5 original + 20 recomputes")
	_check_eq(stats["threaded_jobs"], 24, "stale test: 4 original workers + 20 recomputes")
	_check_eq(stats["peak_loaded"], 25, "stale test: peak 25 after return")
	_check_eq(stats["plan_cache_size"], 0, "stale test: cache fully consumed on return")
	_check_eq((state["unloaded"] as Array).size(), 1, "stale test: still only one unload")
	_check_eq((state["loaded"] as Array).size(), 26, "stale test: 26 load events total")
	_check_eq(int(state["settled"]), 2, "stale test: settled outside + settled back at center")
	_check(streamer.get_chunk_node(Vector2i(2, 2)) != center_node, "stale test: center node was rebuilt")
	_check_loaded_matches_desired(streamer, region, Vector2i(2, 2))
	_all_loaded_nodes_ok(pair, 64)
	await _dispose_pair(pair)
