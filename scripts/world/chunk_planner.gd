extends RefCounted
## ChunkPlanner — pure-data terrain/decor/structure planning for Stage 2.
##
## This script never touches the scene tree, Engine singletons, files, or global
## RNG state, so ChunkPlanner.plan_chunk() is safe inside WorkerThreadPool.
## Callers load it with preload("res://scripts/world/chunk_planner.gd") (no
## class_name dependency).

const ChunkMath = preload("res://scripts/world/chunk_math.gd")

const TREE_MESH_COST := 12
const ROCK_MESH_COST := 2
const FLOWER_MESH_COST := 22
const SIGN_MESH_COST := 6
const WATER_EPS := 0.0005
const SLOPE_LIMIT := 0.72
const PATH_CLEARANCE := 1.2
const SPAWN_CLEARANCE := 4.0
const LANDMARK_CLEARANCE := 2.5
const TREE_STRUCTURE_CLEARANCE := 1.4
const DECOR_STRUCTURE_CLEARANCE := 0.6


## Returns a deterministic, pure-data plan for one chunk.
## `region` must already be a valid region dictionary (see ChunkMath.validate_region).
static func plan_chunk(region: Dictionary, coord: Vector2i) -> Dictionary:
	var chunk_size := float(region["chunk_size"])
	var origin := ChunkMath.chunk_origin(coord, chunk_size)
	var proxy := _build_proxy(region, coord)
	var landmarks := _collect_landmarks(region, coord, chunk_size, origin)
	var signs: Array = landmarks["signs"]
	var structures: Array = landmarks["structures"]
	var exclusion: Array = landmarks["exclusion"]
	var landmark_positions: PackedVector2Array = landmarks["positions"]

	var budgets: Dictionary = region["budgets"]
	var max_meshes := int(budgets["max_meshes_per_chunk"])
	var max_trees := maxi(int(budgets["max_trees_per_chunk"]), 0)
	var max_rocks := maxi(int(budgets["max_rocks_per_chunk"]), 0)
	var max_flowers := maxi(int(budgets["max_flower_patches_per_chunk"]), 0)

	# Mandatory meshes: terrain, optional water, signs and ALL structures.
	# Structures are never dropped; the region validator rejects data whose
	# mandatory cost alone cannot fit the hard per-chunk budget.
	var mandatory := 1 + (1 if bool(proxy["water_visible"]) else 0) + signs.size() * SIGN_MESH_COST
	for structure in structures:
		mandatory += int(structure["mesh_cost"])
	var remaining := maxi(max_meshes - mandatory, 0)
	var used_decor := 0

	# --- trees (highest decor priority) ---
	var trees: Array = []
	if max_trees > 0 and remaining - used_decor >= TREE_MESH_COST:
		var tree_rng := _make_rng(region, coord, 0x54524545)  # "TREE"
		# Try harder than the cap so dense building/path coverage does not
		# starve a chunk that still has room for trees.
		var max_attempts := max_trees * 16 + 24
		var attempts := 0
		while trees.size() < max_trees and attempts < max_attempts:
			attempts += 1
			if remaining - used_decor < TREE_MESH_COST:
				break
			var local_pos := Vector2(
				tree_rng.randf_range(0.35, chunk_size - 0.35),
				tree_rng.randf_range(0.35, chunk_size - 0.35))
			var world_pos := origin + local_pos
			if not _decor_allowed(region, proxy, world_pos, local_pos, landmark_positions, exclusion, TREE_STRUCTURE_CLEARANCE):
				continue
			var probe := _probe_ground(proxy, local_pos)
			if not bool(probe["ok"]):
				continue
			var scale := tree_rng.randf_range(0.85, 1.3)
			var variant := tree_rng.randi_range(0, 2)
			var color_shift := tree_rng.randi_range(-1, 1)
			used_decor += TREE_MESH_COST
			trees.append({
				"local_pos": local_pos,
				"world_pos": world_pos,
				"ground_y": float(probe["height"]),
				"scale": scale,
				"variant": variant,
				"collision_radius": 0.42 * scale,
				"color_shift": color_shift,
			})

	# --- rocks (second priority) ---
	var rocks: Array = []
	if max_rocks > 0 and remaining - used_decor >= ROCK_MESH_COST:
		var rock_rng := _make_rng(region, coord, 0x524F434B)  # "ROCK"
		var max_rock_attempts := max_rocks * 16 + 24
		var rock_attempts := 0
		while rocks.size() < max_rocks and rock_attempts < max_rock_attempts:
			rock_attempts += 1
			if remaining - used_decor < ROCK_MESH_COST:
				break
			var local_pos := Vector2(
				rock_rng.randf_range(0.35, chunk_size - 0.35),
				rock_rng.randf_range(0.35, chunk_size - 0.35))
			var world_pos := origin + local_pos
			if not _decor_allowed(region, proxy, world_pos, local_pos, landmark_positions, exclusion, DECOR_STRUCTURE_CLEARANCE):
				continue
			var probe := _probe_ground(proxy, local_pos)
			if not bool(probe["ok"]):
				continue
			var scale := Vector3(
				rock_rng.randf_range(0.7, 1.25),
				rock_rng.randf_range(0.45, 0.8),
				rock_rng.randf_range(0.7, 1.25))
			var rotation_y := rock_rng.randf_range(0.0, TAU)
			var tone := rock_rng.randf_range(0.42, 0.58)
			used_decor += ROCK_MESH_COST
			rocks.append({
				"local_pos": local_pos,
				"ground_y": float(probe["height"]),
				"scale": scale,
				"rotation_y": rotation_y,
				"color": Color(tone + 0.03, tone + 0.01, tone - 0.03, 1.0),
			})

	# --- flower patches (lowest priority; skipped whole if less than 22 left) ---
	var flowers: Array = []
	if max_flowers > 0 and remaining - used_decor >= FLOWER_MESH_COST:
		var flower_rng := _make_rng(region, coord, 0x464C4F57)  # "FLOW"
		var max_flower_attempts := max_flowers * 20 + 24
		var flower_attempts := 0
		while flowers.size() < max_flowers and flower_attempts < max_flower_attempts:
			flower_attempts += 1
			if remaining - used_decor < FLOWER_MESH_COST:
				break
			var local_pos := Vector2(
				flower_rng.randf_range(0.45, chunk_size - 0.45),
				flower_rng.randf_range(0.45, chunk_size - 0.45))
			var world_pos := origin + local_pos
			if not _decor_allowed(region, proxy, world_pos, local_pos, landmark_positions, exclusion, DECOR_STRUCTURE_CLEARANCE):
				continue
			var probe := _probe_ground(proxy, local_pos)
			if not bool(probe["ok"]):
				continue
			var style := flower_rng.randi_range(0, 2)
			used_decor += FLOWER_MESH_COST
			flowers.append({
				"local_pos": local_pos,
				"world_pos": world_pos,
				"ground_y": float(probe["height"]),
				"style": style,
				"count": 2,
			})

	var structure_cost_total := 0
	for structure in structures:
		structure_cost_total += int(structure["mesh_cost"])
	var estimated := mandatory + used_decor

	var terrain := {
		"vertices": proxy["vertices"],
		"normals": proxy["normals"],
		"colors": proxy["colors"],
		"uvs": proxy["uvs"],
		"indices": proxy["indices"],
		"triangle_count": int(proxy["triangle_count"]),
	}
	var shore_result := _build_shore_walls(region, coord, chunk_size, origin, proxy)
	var shore_walls: Array = shore_result["walls"]
	var skipped_indices: PackedInt32Array = shore_result["skipped_indices"]
	return {
		"coord": coord,
		"chunk_size": chunk_size,
		"world_origin": origin,
		"terrain": terrain,
		"water": {
			"visible": bool(proxy["water_visible"]),
			"sea_level": float(proxy["sea_level"]),
			"chunk_size": chunk_size,
		},
		"trees": trees,
		"rocks": rocks,
		"flowers": flowers,
		"signs": signs,
		"structures": structures,
		"shore_walls": shore_walls,
		# Diagnostic only (not meshes, not part of the budget). Indices refer to
		# the pre-exemption 4-neighbour land/water wall candidates of this chunk.
		"shore_walls_skipped_for_bridges": skipped_indices.size(),
		"shore_wall_skipped_indices": skipped_indices,
		"budget": {
			"estimated_meshes": estimated,
			"tree_count": trees.size(),
			"rock_count": rocks.size(),
			"flower_patch_count": flowers.size(),
			"sign_count": signs.size(),
			"structure_count": structures.size(),
			"shore_wall_count": shore_walls.size(),  # shore walls are collision only, not meshes
			"max_meshes_per_chunk": max_meshes,
			"structure_mesh_cost": structure_cost_total,
		},
	}


## Builds terrain samples, colors, UVs, indices and path/water lookup data.
static func _build_proxy(region: Dictionary, coord: Vector2i) -> Dictionary:
	var terrain: Dictionary = region["terrain"]
	var water: Dictionary = region["water"]
	var chunk_size := float(region["chunk_size"])
	var subdivisions := int(terrain["subdivisions"])
	var spacing := float(terrain.get("sample_spacing", chunk_size / float(maxi(subdivisions, 1))))
	var half := float(subdivisions) * 0.5 * spacing
	var sea_level := float(water["sea_level"])
	var walkable_min := float(water["walkable_min_height"])
	var path_points := _path_points(region)
	var path_width := 0.0
	var path_v: Variant = region.get("path", {})
	if path_v is Dictionary:
		path_width = float((path_v as Dictionary).get("width", 0.0))
	var origin := ChunkMath.chunk_origin(coord, chunk_size)
	var count := (subdivisions + 1) * (subdivisions + 1)

	var heights := PackedFloat32Array()
	heights.resize(count)
	var normals := PackedVector3Array()
	normals.resize(count)
	var colors := PackedColorArray()
	colors.resize(count)
	var uvs := PackedVector2Array()
	uvs.resize(count)
	var vertices := PackedVector3Array()
	vertices.resize(count)
	var water_visible := false
	var color_probe := {
		"heights": PackedFloat32Array(),
		"normals": PackedVector3Array(),
		"grid": subdivisions,
		"spacing": spacing,
		"chunk_size": chunk_size,
		"sea_level": sea_level,
		"walkable_min_height": walkable_min,
		"path_points": path_points,
		"path_width": path_width,
		"chunk_cx": coord.x,
		"chunk_cz": coord.y,
	}

	for lz in range(subdivisions + 1):
		for lx in range(subdivisions + 1):
			var idx := lz * (subdivisions + 1) + lx
			var local_pos := Vector2(float(lx) * spacing, float(lz) * spacing)
			var world_pos := origin + local_pos
			var height := ChunkMath.sample_height_world(region, world_pos.x, world_pos.y)
			var normal := ChunkMath.terrain_normal_world(region, world_pos.x, world_pos.y)
			heights[idx] = height
			normals[idx] = normal
			vertices[idx] = Vector3(local_pos.x, height, local_pos.y)
			uvs[idx] = Vector2(local_pos.x / spacing, local_pos.y / spacing)
			if height < sea_level + 0.02 - WATER_EPS:
				water_visible = true

	# Second pass: vertex colors from the fully populated height/normal grids.
	for lz in range(subdivisions + 1):
		for lx in range(subdivisions + 1):
			var idx := lz * (subdivisions + 1) + lx
			var local_pos := Vector2(float(lx) * spacing, float(lz) * spacing)
			colors[idx] = _vertex_color(heights[idx], normals[idx], local_pos, origin, color_probe)

	var indices := PackedInt32Array()
	indices.resize(subdivisions * subdivisions * 6)
	var write := 0
	for lz in range(subdivisions):
		for lx in range(subdivisions):
			var i00 := lz * (subdivisions + 1) + lx
			var i10 := i00 + 1
			var i01 := i00 + (subdivisions + 1)
			var i11 := i01 + 1
			# Godot front face is clockwise: these triangles face upward (+Y).
			indices[write] = i00
			indices[write + 1] = i10
			indices[write + 2] = i01
			indices[write + 3] = i10
			indices[write + 4] = i11
			indices[write + 5] = i01
			write += 6

	return {
		"origin": origin,
		"chunk_size": chunk_size,
		"spacing": spacing,
		"grid": subdivisions,
		"heights": heights,
		"normals": normals,
		"colors": colors,
		"uvs": uvs,
		"vertices": vertices,
		"indices": indices,
		"triangle_count": subdivisions * subdivisions * 2,
		"water_visible": water_visible,
		"sea_level": sea_level,
		"walkable_min_height": walkable_min,
		"path_points": path_points,
		"path_width": path_width,
	}


static func _vertex_color(height: float, normal: Vector3, local_pos: Vector2, origin: Vector2, probe: Dictionary) -> Color:
	var sea_level := float(probe["sea_level"])
	var walkable_min := float(probe["walkable_min_height"])
	var spacing := float(probe["spacing"])
	var grid := int(probe["grid"])
	var path_width := float(probe["path_width"])
	var path_points: PackedVector2Array = probe["path_points"]
	var world_pos := origin + local_pos
	var slope := 1.0 - clampf(normal.y, 0.0, 1.0)

	# Base meadow palette; subtle deterministic variation (no RNG/global state).
	var wave := sin(world_pos.x * 0.071 + world_pos.y * 0.043) * 0.5 + 0.5
	var low_grass := Color(0.31, 0.48, 0.24, 1.0)
	var mid_grass := Color(0.42, 0.59, 0.30, 1.0)
	var high_grass := Color(0.50, 0.64, 0.35, 1.0)
	var base := low_grass.lerp(mid_grass, smoothstep(0.0, 0.5, wave))
	base = base.lerp(high_grass, smoothstep(1.2, 5.0, height) * 0.55)
	base = base.lerp(Color(0.54, 0.64, 0.38, 1.0), smoothstep(5.5, 9.0, height) * 0.7)

	# Underwater sand darkens toward the sea floor.
	if height < sea_level:
		var depth := clampf((sea_level - height) / 2.2, 0.0, 1.0)
		base = base.lerp(Color(0.20, 0.33, 0.31, 1.0), depth * 0.82)

	# Beach band near sea level.
	base = base.lerp(Color(0.86, 0.78, 0.58, 1.0), 1.0 - smoothstep(0.12, 0.95, height))

	# Steep slopes and high tops become rock / mountain tones.
	var rock_amount := smoothstep(0.055, 0.20, slope)
	base = base.lerp(Color(0.47, 0.44, 0.40, 1.0), rock_amount)
	base = base.lerp(Color(0.60, 0.57, 0.52, 1.0), smoothstep(6.0, 10.5, height) * (0.35 + rock_amount * 0.65))

	# Warm sand path; distance is computed in world space so chunk borders match.
	if path_points.size() >= 2 and path_width > 0.0:
		var p := world_pos
		var best_d2 := INF
		var best_t := 0.0
		var accum := 0.0
		var total := 0.0
		for i in range(path_points.size() - 1):
			total += path_points[i].distance_to(path_points[i + 1])
		for i in range(path_points.size() - 1):
			var a := path_points[i]
			var b := path_points[i + 1]
			var ab := b - a
			var seg_len := ab.length()
			var denom := seg_len * seg_len
			var t := 0.0
			if denom > 1e-9:
				t = clampf((p - a).dot(ab) / denom, 0.0, 1.0)
			var closest := a + ab * t
			var d2 := p.distance_squared_to(closest)
			if d2 < best_d2:
				best_d2 = d2
				best_t = accum + seg_len * t
			accum += seg_len
		var path_t := 0.0 if total <= 1e-9 else best_t / total
		var phase := sin(path_t * TAU * 1.5) * 0.5 + 0.5
		var core := Color(0.77, 0.64, 0.43, 1.0).lerp(Color(0.83, 0.69, 0.47, 1.0), phase)
		var edge := Color(0.91, 0.82, 0.64, 1.0).lerp(Color(0.86, 0.78, 0.59, 1.0), phase)
		var half_w := path_width * 0.5
		var t_edge := smoothstep(half_w * 0.55, half_w, sqrt(best_d2))
		var path_color := core.lerp(edge, t_edge)
		# Apply the path only on dry land; submerged vertices stay sandy/dark.
		var path_mask := (1.0 - smoothstep(half_w, half_w + PATH_CLEARANCE, sqrt(best_d2))) * smoothstep(sea_level, sea_level + walkable_min + 0.3, height)
		base = base.lerp(path_color, path_mask * 0.94)

	# Keep a light deterministic facet mosaic so large hills read under flat light.
	var facet := float((int(floor(world_pos.x / spacing)) * 37 + int(floor(world_pos.y / spacing)) * 91 + int(probe["chunk_cx"]) * 17 + int(probe["chunk_cz"]) * 31) & 7) / 7.0
	base = base.lerp(base.lightened(0.10), 0.12 + facet * 0.16)
	base.a = 1.0
	return base


static func _collect_landmarks(region: Dictionary, coord: Vector2i, chunk_size: float, origin: Vector2) -> Dictionary:
	var signs: Array = []
	var structures: Array = []
	var exclusion: Array = []
	var positions := PackedVector2Array()
	var landmarks_v: Variant = region.get("landmarks", [])
	if not (landmarks_v is Array):
		return {"signs": signs, "structures": structures, "exclusion": exclusion, "positions": positions}
	var index := 0
	for lm_v in (landmarks_v as Array):
		index += 1
		if not (lm_v is Dictionary):
			continue
		var lm: Dictionary = lm_v
		var xz := _landmark_xz(lm)
		if xz.x == INF or xz.y == INF:
			continue
		positions.append(xz)
		if ChunkMath.world_to_chunk(xz, chunk_size) != coord:
			continue
		var local_pos := xz - origin
		var ground_y := ChunkMath.sample_height_world(region, xz.x, xz.y)
		var rotation_y := deg_to_rad(float(lm.get("yaw_degrees", 0.0)))
		var kind := str(lm.get("kind", ""))
		var id := str(lm.get("id", "landmark_%d" % index))
		if kind == "sign":
			signs.append({
				"id": id,
				"name_zh": str(lm.get("name_zh", "")),
				"style": str(lm.get("style", "")),
				"local_pos": local_pos,
				"world_pos": xz,
				"ground_y": ground_y,
				"rotation_y": rotation_y,
			})
			continue

		# Structures are mandatory: copy every landmark field verbatim, then add
		# the planner-provided placement fields. Position-specific raw fields
		# (position / yaw_degrees / deck_y / radius / custom tags) stay intact.
		var structure: Dictionary = lm.duplicate(true)
		structure["id"] = id
		structure["kind"] = kind
		if not structure.has("style"):
			structure["style"] = ""
		if not structure.has("name_zh"):
			structure["name_zh"] = ""
		structure["local_pos"] = local_pos
		structure["world_pos"] = xz
		structure["ground_y"] = ground_y
		structure["rotation_y"] = rotation_y
		structure["mesh_cost"] = int(lm.get("mesh_cost", 0))
		structure["size"] = ChunkMath.structure_size(lm)
		structures.append(structure)

		var radius := -1.0
		var radius_v: Variant = lm.get("exclude_radius", lm.get("radius", null))
		if ChunkMath._is_finite_number(radius_v) and float(radius_v) > 0.0:
			radius = float(radius_v)
		exclusion.append({
			"world_pos": xz,
			"radius": radius,
			"size": structure["size"],
			"rotation_y": rotation_y,
			"kind": kind,
		})
	return {"signs": signs, "structures": structures, "exclusion": exclusion, "positions": positions}


static func _landmark_xz(lm: Dictionary) -> Vector2:
	var raw: Variant = lm.get("position", null)
	if raw is Vector2:
		var v: Vector2 = raw
		if is_finite(v.x) and is_finite(v.y):
			return v
		return Vector2(INF, INF)
	if (raw is Array or raw is PackedFloat32Array or raw is PackedFloat64Array) and raw.size() >= 2:
		if ChunkMath._is_finite_number(raw[0]) and ChunkMath._is_finite_number(raw[1]):
			return Vector2(float(raw[0]), float(raw[1]))
	return Vector2(INF, INF)


static func _make_rng(region: Dictionary, coord: Vector2i, salt: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	var region_seed := int(region.get("seed", 0))
	# Mix 64-bit integer state deterministically; never use the global RNG.
	var mixed := (region_seed * 6364136223846793005 + coord.x * 1442695040888963407 + coord.y * 25214903917 + salt * 2862933555777941757) & 0x7fffffffffffffff
	rng.seed = mixed
	return rng


static func _probe_ground(proxy: Dictionary, local_pos: Vector2) -> Dictionary:
	var grid := int(proxy["grid"])
	var spacing := float(proxy["spacing"])
	var chunk_size := float(proxy["chunk_size"])
	if local_pos.x < 0.0 or local_pos.y < 0.0 or local_pos.x > chunk_size + 1e-6 or local_pos.y > chunk_size + 1e-6:
		return {"ok": false, "height": 0.0, "normal": Vector3.UP}
	var heights: PackedFloat32Array = proxy["heights"]
	var normals: PackedVector3Array = proxy["normals"]
	var px := clampf(local_pos.x / spacing, 0.0, float(grid))
	var pz := clampf(local_pos.y / spacing, 0.0, float(grid))
	var ix := mini(int(floor(px)), grid - 1)
	var iz := mini(int(floor(pz)), grid - 1)
	var fx := px - float(ix)
	var fz := pz - float(iz)
	var stride := grid + 1
	var i00 := iz * stride + ix
	var i10 := i00 + 1
	var i01 := i00 + stride
	var i11 := i01 + 1
	var h := lerpf(
		lerpf(float(heights[i00]), float(heights[i10]), fx),
		lerpf(float(heights[i01]), float(heights[i11]), fx),
		fz)
	var normal := normals[i00].lerp(normals[i10], fx).lerp(normals[i01].lerp(normals[i11], fx), fz)
	if normal.length_squared() > 1e-12:
		normal = normal.normalized()
	else:
		normal = Vector3.UP
	return {"ok": true, "height": h, "normal": normal}


static func _decor_allowed(region: Dictionary, proxy: Dictionary, world_pos: Vector2, local_pos: Vector2, landmark_positions: PackedVector2Array, exclusion: Array, structure_margin: float) -> bool:
	var probe := _probe_ground(proxy, local_pos)
	if not bool(probe["ok"]):
		return false
	var h := float(probe["height"])
	if h < float(proxy["walkable_min_height"]) + WATER_EPS:
		return false
	var normal: Vector3 = probe["normal"]
	if 1.0 - clampf(normal.y, 0.0, 1.0) > SLOPE_LIMIT:
		return false

	# Keep decor off the path (+ clearance) and away from the spawn point.
	var path_points: PackedVector2Array = proxy["path_points"]
	if path_points.size() >= 2 and float(proxy["path_width"]) > 0.0:
		var clear_width := float(proxy["path_width"]) * 0.5 + PATH_CLEARANCE
		if _distance_to_polyline(world_pos, path_points) < clear_width:
			return false
	var spawn: Dictionary = region["spawn"]
	var spawn_pos: Array = spawn["position"]
	var spawn_xz := Vector2(float(spawn_pos[0]), float(spawn_pos[2]))
	if world_pos.distance_to(spawn_xz) < SPAWN_CLEARANCE:
		return false

	# All landmarks keep a 2.5 m apron.
	for lm_pos in landmark_positions:
		if world_pos.distance_to(lm_pos) < LANDMARK_CLEARANCE:
			return false

	# Buildings / bridges / ponds exclude decor by oriented footprint or radius.
	for entry in exclusion:
		var center: Vector2 = entry["world_pos"]
		var radius := float(entry["radius"])
		var size: Vector2 = entry["size"]
		if radius > 0.0:
			if world_pos.distance_to(center) < radius + structure_margin:
				return false
		elif size.x > 0.0 and size.y > 0.0:
			if _inside_oriented_rect(world_pos - center, size, float(entry["rotation_y"]), structure_margin):
				return false
	return true


static func _inside_oriented_rect(delta: Vector2, size: Vector2, rotation_y: float, margin: float) -> bool:
	var c := cos(rotation_y)
	var s := sin(rotation_y)
	# Inverse of Godot's Y-axis yaw rotation, expressed on the XZ plane.
	var lx := delta.x * c - delta.y * s
	var lz := delta.x * s + delta.y * c
	return absf(lx) <= size.x * 0.5 + margin and absf(lz) <= size.y * 0.5 + margin


static func _path_points(region: Dictionary) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var path_v: Variant = region.get("path", {})
	if not (path_v is Dictionary):
		return pts
	var raw: Variant = (path_v as Dictionary).get("points", [])
	if not (raw is Array or raw is PackedVector2Array):
		return pts
	for p in raw:
		if p is Vector2:
			pts.append(p)
		elif (p is Array or p is PackedFloat32Array or p is PackedFloat64Array) and p.size() >= 2:
			if ChunkMath._is_finite_number(p[0]) and ChunkMath._is_finite_number(p[1]):
				pts.append(Vector2(float(p[0]), float(p[1])))
	return pts


static func _distance_to_polyline(p: Vector2, points: PackedVector2Array) -> float:
	if points.is_empty():
		return INF
	if points.size() == 1:
		return p.distance_to(points[0])
	var best_d2 := INF
	for i in range(points.size() - 1):
		var a := points[i]
		var b := points[i + 1]
		var ab := b - a
		var denom := ab.length_squared()
		var t := 0.0
		if denom > 1e-9:
			t = clampf((p - a).dot(ab) / denom, 0.0, 1.0)
		var d2 := p.distance_squared_to(a + ab * t)
		if d2 < best_d2:
			best_d2 = d2
	return sqrt(best_d2)


## Invisible shore walls: one thin box per land-cell edge facing a non-land
## neighbour (8-neighbourhood not required; 4-neighbourhood only). A cell is
## land when the mean of its four global grid corner heights is >=
## walkable_min_height. Global grid indices keep neighbour checks identical
## across chunk borders; cells outside the region count as non-land.
## Walls whose world-space centre lies inside a rotated kind=="bridge" deck
## rectangle (size [width, length], yaw from yaw_degrees, zero margin) are
## suppressed; the visual builder owns that bridge's deck/rail collision.
static func _build_shore_walls(region: Dictionary, coord: Vector2i, chunk_size: float, origin: Vector2, proxy: Dictionary) -> Dictionary:
	var walls: Array = []
	var skipped_indices := PackedInt32Array()
	var bridges: Array = []
	var landmarks_v: Variant = region.get("landmarks", [])
	if landmarks_v is Array:
		for lm_v in (landmarks_v as Array):
			if not (lm_v is Dictionary):
				continue
			var lm: Dictionary = lm_v
			if str(lm.get("kind", "")) != "bridge":
				continue
			var bxz := _landmark_xz(lm)
			if bxz.x == INF or bxz.y == INF:
				continue
			var bsize := ChunkMath.structure_size(lm)
			if bsize.x <= 0.0 or bsize.y <= 0.0:
				continue
			bridges.append({
				"world_pos": bxz,
				"size": bsize,
				"rotation_y": deg_to_rad(float(lm.get("yaw_degrees", 0.0))),
			})
	var water: Dictionary = region["water"]
	var sea_level := float(water["sea_level"])
	var walkable_min := float(water["walkable_min_height"])
	var grid := int(proxy["grid"])
	var cell := chunk_size / float(maxi(grid, 1))
	var center_y := sea_level + 2.5
	var thickness := 0.30
	var wall_height := 6.0
	var box_size_xz := cell + 0.06  # tiny overlap closes corner pinholes

	var candidate_index := 0
	for gz in range(grid):
		for gx in range(grid):
			if not _is_land_cell(region, coord, gx, gz, grid, walkable_min):
				continue
			for dir in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nx: int = gx + dir.x
				var nz: int = gz + dir.y
				if _is_land_cell(region, coord, nx, nz, grid, walkable_min):
					continue
				var center_local := Vector2((float(gx) + 0.5) * cell, (float(gz) + 0.5) * cell)
				center_local += Vector2(float(dir.x), float(dir.y)) * (cell * 0.5)
				var center_world := origin + center_local
				var bridge_exempt := false
				for bridge in bridges:
					if _inside_oriented_rect(center_world - (bridge["world_pos"] as Vector2), bridge["size"], float(bridge["rotation_y"]), 0.0):
						bridge_exempt = true
						break
				if bridge_exempt:
					skipped_indices.append(candidate_index)
					candidate_index += 1
					continue
				candidate_index += 1
				var wall_size := Vector3(box_size_xz, wall_height, thickness) if dir.x != 0 else Vector3(thickness, wall_height, box_size_xz)
				walls.append({
					"local_center": center_local,
					"size": wall_size,
					"center_y": center_y,
				})
	return {"walls": walls, "skipped_indices": skipped_indices}


## Land mask for one 2 m terrain cell: mean of its four global grid corner
## heights >= walkable_min_height. Using global grid indices makes a cell and
## its neighbour across a chunk border evaluate the exact same heights; cells
## outside the cols*subdivisions by rows*subdivisions grid are non-land.
static func _is_land_cell(region: Dictionary, coord: Vector2i, nx: int, nz: int, grid: int, walkable_min: float) -> bool:
	var cols_cells := int(region["grid_cols"]) * grid
	var rows_cells := int(region["grid_rows"]) * grid
	var gnx := coord.x * grid + nx
	var gnz := coord.y * grid + nz
	if gnx < 0 or gnz < 0 or gnx >= cols_cells or gnz >= rows_cells:
		return false
	var h00 := ChunkMath.sample_height_grid(region, gnx, gnz)
	var h10 := ChunkMath.sample_height_grid(region, gnx + 1, gnz)
	var h01 := ChunkMath.sample_height_grid(region, gnx, gnz + 1)
	var h11 := ChunkMath.sample_height_grid(region, gnx + 1, gnz + 1)
	return (h00 + h10 + h01 + h11) * 0.25 >= walkable_min
