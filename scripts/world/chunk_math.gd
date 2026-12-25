extends RefCounted
## Stage 2 chunk coordinate / height-field math.
##
## Pure static helpers only: no scene-tree, Engine singleton, file or mutable
## global state. Safe to call from WorkerThreadPool planning threads and from
## the main thread. Callers preload this script; no global class_name needed.
##
## Conventions (docs/stage2-contract.md §3):
## - World XZ is a continuous plane; chunk (cx, cz) owns
##   [cx*size, (cx+1)*size) x [cz*size, (cz+1)*size).
## - `Vector2.y` carries world Z for 2D positions.
## - Region heights are row-major: index = z_index * samples_x + x_index,
##   sample (x_index, z_index) at world (x_index * spacing, z_index * spacing).

const DEFAULT_CHUNK_SIZE := 32.0
const EPSILON := 0.0001


# ---------------------------------------------------------------------------
# Chunk coordinates
# ---------------------------------------------------------------------------

## Map a world XZ point to its owning chunk. Negative coordinates use floor,
## so -0.01 belongs to chunk -1 while -32.0 belongs to chunk -1 as well.
static func world_to_chunk(world_pos: Vector2, size: float = DEFAULT_CHUNK_SIZE) -> Vector2i:
	return Vector2i(floori(world_pos.x / size), floori(world_pos.y / size))


## World-space (X, Z) origin of a chunk.
static func chunk_origin(coord: Vector2i, size: float = DEFAULT_CHUNK_SIZE) -> Vector2:
	return Vector2(float(coord.x) * size, float(coord.y) * size)


## World-space (X, Z) center of a chunk.
static func chunk_center_world(coord: Vector2i, size: float = DEFAULT_CHUNK_SIZE) -> Vector2:
	return Vector2((float(coord.x) + 0.5) * size, (float(coord.y) + 0.5) * size)


## World rectangle covered by a chunk (half-open on max edges).
static func chunk_rect(coord: Vector2i, size: float = DEFAULT_CHUNK_SIZE) -> Rect2:
	return Rect2(chunk_origin(coord, size), Vector2(size, size))


## Convert world XZ into chunk-local [0, size) coordinates.
static func world_to_local(world_pos: Vector2, coord: Vector2i, size: float = DEFAULT_CHUNK_SIZE) -> Vector2:
	return world_pos - chunk_origin(coord, size)


## Convert chunk-local coordinates into world XZ.
static func local_to_world(local_pos: Vector2, coord: Vector2i, size: float = DEFAULT_CHUNK_SIZE) -> Vector2:
	return chunk_origin(coord, size) + local_pos


## True when coord lies inside the region's grid_cols x grid_rows grid.
static func is_chunk_in_region(coord: Vector2i, region: Dictionary) -> bool:
	var cols := int(region.get("grid_cols", 0))
	var rows := int(region.get("grid_rows", 0))
	return coord.x >= 0 and coord.y >= 0 and coord.x < cols and coord.y < rows


## Chebyshev distance between two chunk coordinates.
static func chunk_chebyshev(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))


## Region chunks within `radius` (Chebyshev) of `center`, ordered by priority:
## Chebyshev distance to center, squared Euclidean distance, then (z, x) for a
## stable deterministic tie break. At most `max_chunks` entries are returned
## (if max_chunks < 0 no cap is applied). Center itself sorts first.
static func desired_coords(center: Vector2i, radius: int, region: Dictionary, max_chunks: int = -1) -> Array:
	var cols := int(region.get("grid_cols", 0))
	var rows := int(region.get("grid_rows", 0))
	var r := maxi(0, radius)
	var result: Array = []
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var c := Vector2i(center.x + dx, center.y + dz)
			if c.x >= 0 and c.y >= 0 and c.x < cols and c.y < rows:
				result.append(c)
	# Insertion sort keeps this helper allocation-light and deterministic.
	for i in range(1, result.size()):
		var key: Vector2i = result[i]
		var j := i - 1
		while j >= 0 and _coord_less(key, result[j], center):
			result[j + 1] = result[j]
			j -= 1
		result[j + 1] = key
	if max_chunks >= 0 and result.size() > max_chunks:
		result.resize(max_chunks)
	return result


static func _coord_less(a: Vector2i, b: Vector2i, center: Vector2i) -> bool:
	var ca := maxi(absi(a.x - center.x), absi(a.y - center.y))
	var cb := maxi(absi(b.x - center.x), absi(b.y - center.y))
	if ca != cb:
		return ca < cb
	var da := Vector2(float(a.x - center.x), float(a.y - center.y)).length_squared()
	var db := Vector2(float(b.x - center.x), float(b.y - center.y)).length_squared()
	if not is_equal_approx(da, db):
		return da < db
	if a.y != b.y:
		return a.y < b.y
	return a.x < b.x


# ---------------------------------------------------------------------------
# Terrain height grid sampling
# ---------------------------------------------------------------------------

static func terrain_subdivisions(region: Dictionary) -> int:
	return int((region.get("terrain", {}) as Dictionary).get("subdivisions", 16))


static func terrain_spacing(region: Dictionary) -> float:
	return float((region.get("terrain", {}) as Dictionary).get("sample_spacing", 2.0))


## Exact grid sample height with clamped neighbor indices. Global grid index
## (ix, iz) is shared by every chunk touching that sample, which is the basis
## for identical boundary heights/normals between adjacent chunks.
static func sample_height_grid(region: Dictionary, ix: int, iz: int) -> float:
	var terrain: Dictionary = region["terrain"]
	var sx := int(terrain["samples_x"])
	var sz := int(terrain["samples_z"])
	var heights = terrain["heights"]
	var cx := clampi(ix, 0, sx - 1)
	var cz := clampi(iz, 0, sz - 1)
	return float(heights[cz * sx + cx])


## Bilinear world-space height lookup (clamped to the region's sample bounds).
## Pure function; used for decoration placement and exclusion checks.
static func sample_height_world(region: Dictionary, world_x: float, world_z: float) -> float:
	var terrain: Dictionary = region["terrain"]
	var sx := int(terrain["samples_x"])
	var sz := int(terrain["samples_z"])
	var spacing := float(terrain["sample_spacing"])
	var heights = terrain["heights"]
	var max_x := float(sx - 1) * spacing
	var max_z := float(sz - 1) * spacing
	var clamped_x := clampf(world_x, 0.0, max_x)
	var clamped_z := clampf(world_z, 0.0, max_z)
	var fx := clamped_x / spacing
	var fz := clamped_z / spacing
	var ix := clampi(floori(fx), 0, sx - 2)
	var iz := clampi(floori(fz), 0, sz - 2)
	var tx := clampf(fx - float(ix), 0.0, 1.0)
	var tz := clampf(fz - float(iz), 0.0, 1.0)
	var i00 := iz * sx + ix
	var i10 := i00 + 1
	var i01 := i00 + sx
	var i11 := i01 + 1
	var h0 := lerpf(float(heights[i00]), float(heights[i10]), tx)
	var h1 := lerpf(float(heights[i01]), float(heights[i11]), tx)
	return lerpf(h0, h1, tz)


## Global height-field central-difference normal at a sample grid node.
## Neighbor indices are clamped only at the region outer border. Shared chunk
## borders therefore evaluate the exact same stencil and produce bit-identical
## normals on both sides.
static func sample_normal_grid(region: Dictionary, ix: int, iz: int) -> Vector3:
	var spacing := terrain_spacing(region)
	var h_left := sample_height_grid(region, ix - 1, iz)
	var h_right := sample_height_grid(region, ix + 1, iz)
	var h_up := sample_height_grid(region, ix, iz - 1)
	var h_down := sample_height_grid(region, ix, iz + 1)
	var inv_2s := 1.0 / (2.0 * spacing)
	var dhdx := (h_right - h_left) * inv_2s
	var dhdz := (h_down - h_up) * inv_2s
	return Vector3(-dhdx, 1.0, -dhdz).normalized()


## Central-difference normal at the grid node nearest world (x, z). Terrain
## vertices sit exactly on grid nodes, so chunk borders evaluate identical
## stencils and bit-identical normals on both sides.
static func terrain_normal_world(region: Dictionary, world_x: float, world_z: float) -> Vector3:
	var spacing := terrain_spacing(region)
	var terrain: Dictionary = region["terrain"]
	var sx := int(terrain["samples_x"])
	var sz := int(terrain["samples_z"])
	var ix := clampi(roundi(world_x / spacing), 0, sx - 1)
	var iz := clampi(roundi(world_z / spacing), 0, sz - 1)
	return sample_normal_grid(region, ix, iz)


## Gradient magnitude (rise over run) at an arbitrary world XZ point.
static func slope_at_world(region: Dictionary, world_x: float, world_z: float) -> float:
	var spacing := terrain_spacing(region)
	var h_left := sample_height_world(region, world_x - spacing, world_z)
	var h_right := sample_height_world(region, world_x + spacing, world_z)
	var h_up := sample_height_world(region, world_x, world_z - spacing)
	var h_down := sample_height_world(region, world_x, world_z + spacing)
	var inv_2s := 1.0 / (2.0 * spacing)
	var gx := (h_right - h_left) * inv_2s
	var gz := (h_down - h_up) * inv_2s
	return sqrt(gx * gx + gz * gz)


# ---------------------------------------------------------------------------
# Path helpers
# ---------------------------------------------------------------------------

## Normalize region.path.points into Vector2(x, z) entries. Accepts JSON
## [x, z] pairs as well as Vector2 instances.
static func path_points(region: Dictionary) -> PackedVector2Array:
	var result := PackedVector2Array()
	var path_data = region.get("path", {})
	if not (path_data is Dictionary):
		return result
	var raw_points = (path_data as Dictionary).get("points", [])
	if not (raw_points is Array or raw_points is PackedVector2Array):
		return result
	for raw_item in raw_points:
		if raw_item is Vector2:
			result.append(raw_item)
		elif raw_item is Array and (raw_item as Array).size() >= 2:
			result.append(Vector2(float(raw_item[0]), float(raw_item[1])))
	return result


## Shortest distance from p to segment ab.
static func distance_point_to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var ab_len_sq := ab.length_squared()
	if ab_len_sq <= EPSILON:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / ab_len_sq, 0.0, 1.0)
	return p.distance_to(a + ab * t)


## Shortest distance from p to a polyline (single point => point distance,
## empty polyline => INF).
static func distance_to_polyline(p: Vector2, points: PackedVector2Array) -> float:
	var count := points.size()
	if count == 0:
		return INF
	if count == 1:
		return p.distance_to(points[0])
	var best := INF
	for i in range(count - 1):
		var d := distance_point_to_segment(p, points[i], points[i + 1])
		if d < best:
			best = d
	return best


# ---------------------------------------------------------------------------
# Region schema validation (pure; used by WorldStreamer.configure and tests)
# ---------------------------------------------------------------------------

static func _is_finite_number(value: Variant) -> bool:
	if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
		return is_finite(float(value))
	return false


static func validate_region(region: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	if region.is_empty():
		errors.append("region is empty")
		return errors
	# --- region identity / grid ---
	var chunk_size_v: Variant = region.get("chunk_size", null)
	if not _is_finite_number(chunk_size_v) or float(chunk_size_v) <= 0.0:
		errors.append("region.chunk_size must be a finite number > 0")
	var cols_v: Variant = region.get("grid_cols", null)
	var rows_v: Variant = region.get("grid_rows", null)
	if not _is_finite_number(cols_v) or float(cols_v) < 1.0 or not is_equal_approx(float(cols_v), floorf(float(cols_v))):
		errors.append("region.grid_cols must be a positive integer")
	if not _is_finite_number(rows_v) or float(rows_v) < 1.0 or not is_equal_approx(float(rows_v), floorf(float(rows_v))):
		errors.append("region.grid_rows must be a positive integer")
	if region.has("view_radius") and (not _is_finite_number(region["view_radius"]) or float(region["view_radius"]) < 0.0):
		errors.append("region.view_radius must be >= 0")
	if region.has("max_loaded_chunks") and (not _is_finite_number(region["max_loaded_chunks"]) or int(region["max_loaded_chunks"]) < 1):
		errors.append("region.max_loaded_chunks must be >= 1")
	if region.has("seed") and not _is_finite_number(region["seed"]):
		errors.append("region.seed must be numeric")
	# --- terrain ---
	var terrain_v: Variant = region.get("terrain", null)
	if not (terrain_v is Dictionary):
		errors.append("region.terrain must be a Dictionary")
		return errors
	var terrain: Dictionary = terrain_v
	var spacing_v: Variant = terrain.get("sample_spacing", null)
	var sx_v: Variant = terrain.get("samples_x", null)
	var sz_v: Variant = terrain.get("samples_z", null)
	var subdiv_v: Variant = terrain.get("subdivisions", null)
	if not _is_finite_number(spacing_v) or float(spacing_v) <= 0.0:
		errors.append("terrain.sample_spacing must be > 0")
	for pair in [["samples_x", sx_v], ["samples_z", sz_v]]:
		if not _is_finite_number(pair[1]) or int(pair[1]) < 2:
			errors.append("terrain.%s must be an integer >= 2" % pair[0])
	if not _is_finite_number(subdiv_v) or int(subdiv_v) < 1 or not is_equal_approx(float(subdiv_v), floorf(float(subdiv_v))):
		errors.append("terrain.subdivisions must be a positive integer")
	if errors.is_empty():
		var chunk_size := float(chunk_size_v)
		var spacing := float(spacing_v)
		var subdivisions := int(subdiv_v)
		var cols := int(cols_v)
		var rows := int(rows_v)
		if not is_equal_approx(chunk_size / float(subdivisions), spacing):
			errors.append("chunk_size / subdivisions must equal sample_spacing")
		if int(sx_v) < cols * subdivisions + 1:
			errors.append("terrain.samples_x must be >= grid_cols * subdivisions + 1")
		if int(sz_v) < rows * subdivisions + 1:
			errors.append("terrain.samples_z must be >= grid_rows * subdivisions + 1")
	var heights_v: Variant = terrain.get("heights", null)
	if not (heights_v is Array or heights_v is PackedFloat32Array or heights_v is PackedFloat64Array):
		errors.append("terrain.heights must be an Array/PackedFloat array")
	elif _is_finite_number(sx_v) and _is_finite_number(sz_v):
		var expected_size := int(sx_v) * int(sz_v)
		var actual_size: int = (heights_v as Variant).size() if false else 0
		actual_size = _heights_size(heights_v)
		if actual_size != expected_size:
			errors.append("terrain.heights length %d != samples_x * samples_z (%d)" % [actual_size, expected_size])
		else:
			for i in range(actual_size):
				if not _is_finite_number(heights_v[i]):
					errors.append("terrain.heights[%d] is not finite" % i)
					break
	# --- water ---
	var water_v: Variant = region.get("water", null)
	if not (water_v is Dictionary):
		errors.append("region.water must be a Dictionary")
	else:
		var water: Dictionary = water_v
		for key in ["sea_level", "walkable_min_height"]:
			if not _is_finite_number(water.get(key, null)):
				errors.append("water.%s must be a finite number" % key)
	# --- path ---
	var path_v: Variant = region.get("path", null)
	if not (path_v is Dictionary):
		errors.append("region.path must be a Dictionary")
	else:
		var path_data: Dictionary = path_v
		if not _is_finite_number(path_data.get("width", null)) or float(path_data.get("width", -1.0)) < 0.0:
			errors.append("path.width must be >= 0")
		var pts_v: Variant = path_data.get("points", null)
		if not (pts_v is Array or pts_v is PackedVector2Array):
			errors.append("path.points must be an Array")
		else:
			for i in range(pts_v.size()):
				var pt: Variant = pts_v[i]
				if pt is Vector2:
					if not (is_finite((pt as Vector2).x) and is_finite((pt as Vector2).y)):
						errors.append("path.points[%d] is not finite" % i)
						break
				elif pt is Array and (pt as Array).size() >= 2 and _is_finite_number(pt[0]) and _is_finite_number(pt[1]):
					pass
				else:
					errors.append("path.points[%d] must be [x, z]" % i)
					break
	# --- spawn ---
	var spawn_v: Variant = region.get("spawn", null)
	if not (spawn_v is Dictionary):
		errors.append("region.spawn must be a Dictionary")
	else:
		var spawn_pos_v: Variant = (spawn_v as Dictionary).get("position", null)
		if not (spawn_pos_v is Array) or (spawn_pos_v as Array).size() < 3:
			errors.append("spawn.position must be [x, y, z]")
		else:
			for i in range(3):
				if not _is_finite_number(spawn_pos_v[i]):
					errors.append("spawn.position[%d] is not finite" % i)
					break
	# --- landmarks ---
	var landmarks_v: Variant = region.get("landmarks", null)
	if not (landmarks_v is Array):
		errors.append("region.landmarks must be an Array")
	else:
		for i in range((landmarks_v as Array).size()):
			var lm: Variant = landmarks_v[i]
			if not (lm is Dictionary):
				errors.append("landmarks[%d] must be a Dictionary" % i)
				break
			var pos_v: Variant = (lm as Dictionary).get("position", null)
			var ok_pos: bool = (pos_v is Array or pos_v is PackedFloat32Array or pos_v is PackedFloat64Array) and pos_v.size() >= 2
			if ok_pos:
				for j in range(2):
					if not _is_finite_number(pos_v[j]):
						ok_pos = false
						break
			if not ok_pos:
				errors.append("landmarks[%d].position must be [x, z]" % i)
				break
			var lm_dict: Dictionary = lm
			var kind_v: Variant = lm_dict.get("kind", null)
			if not (kind_v is String) or (kind_v as String).is_empty():
				errors.append("landmarks[%d].kind must be a non-empty String" % i)
				continue
			if (kind_v as String) != "sign":
				var cost_v: Variant = lm_dict.get("mesh_cost", null)
				if not _is_finite_number(cost_v) or float(cost_v) < 0.0 or float(cost_v) != floor(float(cost_v)):
					errors.append("landmarks[%d] (%s) needs a non-negative integer mesh_cost" % [i, str(kind_v)])
			var size_v: Variant = lm_dict.get("size", null)
			if size_v != null:
				var size_ok := false
				if size_v is Vector2:
					size_ok = is_finite((size_v as Vector2).x) and is_finite((size_v as Vector2).y) and (size_v as Vector2).x > 0.0 and (size_v as Vector2).y > 0.0
				elif (size_v is Array or size_v is PackedFloat32Array or size_v is PackedFloat64Array) and size_v.size() >= 2:
					size_ok = _is_finite_number(size_v[0]) and _is_finite_number(size_v[1]) and float(size_v[0]) > 0.0 and float(size_v[1]) > 0.0
				if not size_ok:
					errors.append("landmarks[%d].size must be a positive [width, depth]" % i)
			var radius_v: Variant = lm_dict.get("radius", null)
			if radius_v != null and (not _is_finite_number(radius_v) or float(radius_v) < 0.0):
				errors.append("landmarks[%d].radius must be >= 0" % i)
	# --- budgets ---
	var budgets_v: Variant = region.get("budgets", null)
	if not (budgets_v is Dictionary):
		errors.append("region.budgets must be a Dictionary")
	else:
		var budgets: Dictionary = budgets_v
		for key in ["max_trees_per_chunk", "max_rocks_per_chunk", "max_flower_patches_per_chunk"]:
			if not _is_finite_number(budgets.get(key, null)) or float(budgets[key]) < 0.0:
				errors.append("budgets.%s must be >= 0" % key)
		if not _is_finite_number(budgets.get("max_meshes_per_chunk", null)) or int(budgets.get("max_meshes_per_chunk", 0)) < 2:
			errors.append("budgets.max_meshes_per_chunk must be >= 2 (terrain + water mesh)")
		elif landmarks_v is Array and errors.is_empty():
			# Mandatory landmarks (signs + structures) can never be dropped by the budget
			# planner. Reject region data that makes the hard per-chunk budget infeasible.
			var max_meshes := int(budgets["max_meshes_per_chunk"])
			var mandatory_by_chunk: Dictionary = {}
			for lm_item in (landmarks_v as Array):
				var lm_dict: Dictionary = lm_item
				var lm_kind := str(lm_dict.get("kind", ""))
				var lm_pos: Variant = lm_dict.get("position", [0.0, 0.0])
				var lm_coord := world_to_chunk(Vector2(float(lm_pos[0]), float(lm_pos[1])), float(region["chunk_size"]))
				var lm_cost := 6 if lm_kind == "sign" else int(lm_dict.get("mesh_cost", 0))
				mandatory_by_chunk[lm_coord] = int(mandatory_by_chunk.get(lm_coord, 0)) + lm_cost
			for coord_key in mandatory_by_chunk.keys():
				var coord: Vector2i = coord_key
				var water_mesh := 1 if chunk_has_water(region, coord) else 0
				var mandatory_total: int = 1 + water_mesh + int(mandatory_by_chunk[coord_key])
				if mandatory_total > max_meshes:
					errors.append("chunk %s mandatory terrain/water/signs/structures need %d meshes > budgets.max_meshes_per_chunk %d" % [str(coord), mandatory_total, max_meshes])
	return errors


## Water visibility test shared by validation and planner (pure data).
static func chunk_has_water(region: Dictionary, coord: Vector2i) -> bool:
	var terrain: Dictionary = region["terrain"]
	var water: Dictionary = region["water"]
	var heights: Variant = terrain["heights"]
	var sx := int(terrain["samples_x"])
	var subdivisions := int(terrain["subdivisions"])
	var cs := float(region["chunk_size"])
	var spacing := float(terrain.get("sample_spacing", cs / float(maxi(subdivisions, 1))))
	var i0 := coord.x * subdivisions
	var j0 := coord.y * subdivisions
	var ox := float(i0) * spacing
	var oz := float(j0) * spacing
	var threshold := float(water["sea_level"]) + 0.02
	var eps := 0.0005
	for lz in range(subdivisions + 1):
		for lx in range(subdivisions + 1):
			var wx := ox + float(lx) * spacing
			var wz := oz + float(lz) * spacing
			var h := sample_height_world(region, wx, wz)
			# Mirror the planner: a vertex counts as wet when it is below
			# sea_level + 0.02 with a small tolerance for 3-decimal JSON data.
			if h < threshold - eps:
				return true
	return false


## Footprint width/depth used for tree exclusion and structure passthrough.
## Missing building sizes get conservative defaults by style (lab≈[11.2,7.8],
## cottage≈[8.2,6.0]); non-building structures without an explicit size are 0.
static func structure_size(landmark: Dictionary) -> Vector2:
	var raw: Variant = landmark.get("size", null)
	if raw is Vector2:
		var v: Vector2 = raw
		if is_finite(v.x) and is_finite(v.y) and v.x > 0.0 and v.y > 0.0:
			return Vector2(absf(v.x), absf(v.y))
	elif (raw is Array or raw is PackedFloat32Array or raw is PackedFloat64Array) and raw.size() >= 2:
		if _is_finite_number(raw[0]) and _is_finite_number(raw[1]):
			var w := absf(float(raw[0]))
			var d := absf(float(raw[1]))
			if w > 0.0 and d > 0.0:
				return Vector2(w, d)
	var kind := str(landmark.get("kind", ""))
	var style := str(landmark.get("style", "")).to_lower()
	if kind == "building":
		if style.contains("lab"):
			return Vector2(11.2, 7.8)
		return Vector2(8.2, 6.0)
	return Vector2.ZERO


static func _heights_size(heights: Variant) -> int:
	if heights is Array:
		return (heights as Array).size()
	if heights is PackedFloat32Array:
		return (heights as PackedFloat32Array).size()
	if heights is PackedFloat64Array:
		return (heights as PackedFloat64Array).size()
	return -1
