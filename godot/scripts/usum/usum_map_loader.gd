extends RefCounted
## USUM map loader (G1-3 cache read + G1-4 preload source).
##
## Reads `user://usum/maps/<mapId>/`:
##   scene.glb | scene.gltf      -> GLTFDocument.append_from_file + generate_scene
##   meta.json                   -> displayName / spawn / neighbors / entrances
##   collision.json              -> static box colliders (fallback: trimesh of meshes)
##   walkable.json               -> bounds / water / blocked rects (zone blocking)
##
## Missing cache falls back to a built-in placeholder map (see
## usum_placeholder_maps.gd) and records a warning. Nothing is hardcoded per
## map id: every name, spawn and neighbour comes from meta.json.
##
## The loader runs in small steps so the world can spread a preload over several
## physics frames: begin() -> advance() until it returns true (or complete_sync()).

const PlaceholderMaps := preload("res://scripts/usum/usum_placeholder_maps.gd")

const CACHE_ROOT := "user://usum"
const MAPS_DIR := "user://usum/maps"
const META_FILE := "meta.json"
const COLLISION_FILE := "collision.json"
const WALKABLE_FILE := "walkable.json"
const SCENE_FILES := ["scene.glb", "scene.gltf"]
const MANIFEST_FILE := "manifest.json"

const STATE_RUNNING := 0
const STATE_DONE := 1
const STATE_FAILED := 2

const DEFAULT_ENTER_RADIUS := 0.8
const DEFAULT_PRELOAD_RADIUS := 3.0
const DEFAULT_BOUNDS := Rect2(-1000.0, -1000.0, 2000.0, 2000.0)
const TRIMESH_TRIANGLE_LIMIT := 60000

const LAYER_TERRAIN := 1
const LAYER_OCCLUDER := 2
const LAYER_SOLID_OCCLUDER := 3

var map_id := ""
var state := STATE_RUNNING
var descriptor: Dictionary = {}
var node: Node3D
var warning := ""
var source := ""
var cache_used := false
var scene_path := ""
var collision_shape_count := 0

var _step := 0


func begin(requested_map_id: String) -> void:
	map_id = requested_map_id
	state = STATE_RUNNING
	descriptor = {}
	node = null
	warning = ""
	source = ""
	cache_used = false
	scene_path = ""
	collision_shape_count = 0
	_step = 0


## Advance one step. Returns true when the load is finished (done or failed).
func advance() -> bool:
	if state != STATE_RUNNING:
		return true
	match _step:
		0:
			_step_describe()
		1:
			if state == STATE_RUNNING:
				_step_build()
		_:
			if state == STATE_RUNNING:
				_step_finalize()
	_step += 1
	if _step > 2 and state == STATE_RUNNING:
		state = STATE_DONE
	return state != STATE_RUNNING


func complete_sync() -> void:
	while not advance():
		pass


func is_finished() -> bool:
	return state != STATE_RUNNING


func is_failed() -> bool:
	return state == STATE_FAILED


func has_node() -> bool:
	return node != null and is_instance_valid(node)


func _warn(msg: String) -> void:
	if warning == "":
		warning = msg
	else:
		warning += " | " + msg


# --- Static helpers -----------------------------------------------------------

static func map_cache_dir(id: String) -> String:
	return MAPS_DIR.path_join(id)


static func find_scene_path(id: String) -> String:
	var dir := map_cache_dir(id)
	for f in SCENE_FILES:
		var p: String = dir.path_join(f)
		if FileAccess.file_exists(p):
			return p
	return ""


static func cache_exists(id: String) -> bool:
	return FileAccess.file_exists(map_cache_dir(id).path_join(META_FILE)) or find_scene_path(id) != ""


## True when this map can be loaded at all (cache on disk or built-in placeholder).
static func has_map_source(id: String) -> bool:
	if id == "":
		return false
	return cache_exists(id) or PlaceholderMaps.has(id)


## First map id listed in user://usum/manifest.json ("" when absent/unreadable).
static func discover_primary_map() -> String:
	var path := CACHE_ROOT.path_join(MANIFEST_FILE)
	if not FileAccess.file_exists(path):
		return ""
	var parsed: Variant = _read_json(path)
	if not (parsed is Dictionary):
		return ""
	var maps: Variant = (parsed as Dictionary).get("maps", [])
	if not (maps is Array):
		return ""
	for item in (maps as Array):
		var id := ""
		if item is Dictionary:
			var d: Dictionary = item
			id = str(d.get("mapId", d.get("map_id", d.get("id", ""))))
		elif item is String:
			id = str(item)
		if id != "":
			return id
	return ""


static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var text := f.get_as_text()
	f.close()
	var json := JSON.new()
	var err := json.parse(text)
	if err != OK:
		return null
	return json.data


static func _as_vec3(v: Variant, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	if v is Vector3:
		return v as Vector3
	if v is Array:
		var a: Array = v
		if a.size() >= 3:
			return Vector3(float(a[0]), float(a[1]), float(a[2]))
		if a.size() == 2:
			return Vector3(float(a[0]), fallback.y, float(a[1]))
		return fallback
	if v is Dictionary:
		var d: Dictionary = v
		if d.has("position"):
			return _as_vec3(d["position"], fallback)
		return Vector3(
			float(d.get("x", fallback.x)),
			float(d.get("y", fallback.y)),
			float(d.get("z", fallback.z))
		)
	return fallback


static func _as_rect2(v: Variant) -> Rect2:
	if v is Rect2:
		return v as Rect2
	if v is Array:
		var a: Array = v
		if a.size() >= 4:
			return Rect2(float(a[0]), float(a[1]), float(a[2]), float(a[3]))
		if a.size() == 2:
			return Rect2(float(a[0]), float(a[1]), 0.0, 0.0)
		return Rect2()
	if v is Dictionary:
		var d: Dictionary = v
		if d.has("min") and d.has("max"):
			var mn := _as_vec3(d["min"], Vector3.ZERO)
			var mx := _as_vec3(d["max"], Vector3.ZERO)
			# min/max on a ground plane: take x/z from the vectors.
			return Rect2(mn.x, mn.z, mx.x - mn.x, mx.z - mn.z)
		var x := float(_pick(d, ["x", "left", "minX", "min_x"], 0.0))
		var z := float(_pick(d, ["z", "y", "top", "minZ", "min_z"], 0.0))
		var w := float(_pick(d, ["w", "width", "sizeX", "size_x"], 0.0))
		var h := float(_pick(d, ["h", "d", "depth", "height", "sizeZ", "size_z"], 0.0))
		return Rect2(x, z, w, h)
	return Rect2()


static func _pick(d: Dictionary, keys: Array, fallback: Variant) -> Variant:
	for k in keys:
		if d.has(k):
			return d[k]
	return fallback


static func _as_float(v: Variant, fallback: float) -> float:
	if v is float or v is int:
		return float(v)
	return fallback


## Build a world descriptor from a meta.json dictionary. Tolerant of the
## common field-name variants (camelCase as in ADR-003 and snake_case).
static func descriptor_from_meta(meta: Dictionary, requested_map_id: String, warn: Callable = Callable()) -> Dictionary:
	var meta_map_id := str(meta.get("mapId", meta.get("map_id", requested_map_id)))
	if meta_map_id == "":
		meta_map_id = requested_map_id
	var display := str(meta.get("displayName", meta.get("display_name", meta.get("name", ""))))
	if display == "":
		display = meta_map_id
		if warn.is_valid():
			warn.call("meta.json for '%s' has no displayName; using map id as display name" % meta_map_id)

	var spawn := _as_vec3(meta.get("spawn", meta.get("playerSpawn", meta.get("player_spawn", null))), Vector3.ZERO)

	var neighbors: Array = []
	var raw_neighbors: Variant = meta.get("neighbors", [])
	if raw_neighbors is Array:
		for n in (raw_neighbors as Array):
			if n is String:
				neighbors.append(str(n))
			elif n is Dictionary:
				var nd: Dictionary = n
				var nid := str(nd.get("mapId", nd.get("map_id", nd.get("id", ""))))
				if nid != "":
					neighbors.append(nid)

	var entrances: Array = []
	var raw_entrances: Variant = meta.get("entrances", [])
	if raw_entrances is Array:
		var idx := 0
		for raw_e in (raw_entrances as Array):
			idx += 1
			if not (raw_e is Dictionary):
				continue
			var e: Dictionary = raw_e
			var target_map := str(e.get("targetMapId", e.get("target_map_id", e.get("mapId", e.get("map_id", e.get("to", ""))))))
			var pos := _as_vec3(e.get("position", e.get("pos", e.get("point", e.get("from", null)))), Vector3.ZERO)
			var has_target_spawn := e.has("targetSpawn") or e.has("target_spawn") or e.has("targetPosition")
			var target_spawn := _as_vec3(e.get("targetSpawn", e.get("target_spawn", e.get("targetPosition", null))), pos)
			entrances.append({
				"id": str(e.get("id", e.get("name", "entrance_%d" % idx))),
				"map_id": target_map,
				"position": pos,
				"enter_radius": _as_float(e.get("enterRadius", e.get("enter_radius", e.get("radius", null))), DEFAULT_ENTER_RADIUS),
				"preload_radius": _as_float(e.get("preloadRadius", e.get("preload_radius", null)), DEFAULT_PRELOAD_RADIUS),
				"target_spawn": target_spawn,
				"has_target_spawn": has_target_spawn,
				"label": str(e.get("label", e.get("displayName", e.get("display_name", "")))),
			})

	var npc: Dictionary = {}
	var raw_npc: Variant = meta.get("npc", null)
	if raw_npc is Dictionary:
		var nd2: Dictionary = raw_npc
		npc = {
			"name": str(nd2.get("name", nd2.get("displayName", ""))),
			"position": _as_vec3(nd2.get("position", nd2.get("pos", null)), Vector3.ZERO),
			"dialogue": str(nd2.get("dialogue", nd2.get("text", ""))),
		}

	var trigger: Dictionary = {}
	var raw_trigger: Variant = meta.get("trigger", meta.get("triggerPoint", null))
	if raw_trigger is Dictionary:
		var td: Dictionary = raw_trigger
		trigger = {
			"position": _as_vec3(td.get("position", td.get("pos", null)), Vector3.ZERO),
			"radius": _as_float(td.get("radius", null), 1.2),
			"text": str(td.get("text", td.get("dialogue", td.get("message", "")))),
		}

	return {
		"map_id": meta_map_id,
		"requested_map_id": requested_map_id,
		"display_name": display,
		"source": "cache",
		"spawn": spawn,
		"bounds": DEFAULT_BOUNDS,
		"bounds_enabled": false,
		"water": [],
		"blocked": [],
		"neighbors": neighbors,
		"entrances": entrances,
		"npc": npc,
		"trigger": trigger,
		"path": map_cache_dir(requested_map_id),
	}


static func basic_cache_descriptor(requested_map_id: String) -> Dictionary:
	# Scene present but meta.json missing/unreadable: no hardcoded display name.
	return {
		"map_id": requested_map_id,
		"requested_map_id": requested_map_id,
		"display_name": requested_map_id,
		"source": "cache_no_meta",
		"spawn": Vector3.ZERO,
		"bounds": DEFAULT_BOUNDS,
		"bounds_enabled": false,
		"water": [],
		"blocked": [],
		"neighbors": [],
		"entrances": [],
		"npc": {},
		"trigger": {},
		"path": map_cache_dir(requested_map_id),
	}


## Apply walkable.json to a descriptor: bounds / water / blocked rects.
## Returns the number of zone rects applied.
static func apply_walkable(desc: Dictionary, data: Variant) -> int:
	if not (data is Dictionary):
		return 0
	var d: Dictionary = data
	var applied := 0
	var bounds_v: Variant = d.get("bounds", null)
	if bounds_v != null:
		var r := _as_rect2(bounds_v)
		if r.size.x > 0.0 and r.size.y > 0.0:
			desc["bounds"] = r
			desc["bounds_enabled"] = true
			applied += 1
	var water: Array = []
	for key in ["water", "waterRects", "water_rects"]:
		if d.has(key) and d[key] is Array:
			for w in (d[key] as Array):
				var r := _as_rect2(w)
				if r.size.x > 0.0 and r.size.y > 0.0:
					water.append(r)
					applied += 1
			break
	if not water.is_empty():
		desc["water"] = water
	var blocked: Array = []
	for key in ["blocked", "blockedRects", "obstacles"]:
		if d.has(key) and d[key] is Array:
			for b in (d[key] as Array):
				var r := _as_rect2(b)
				if r.size.x > 0.0 and r.size.y > 0.0:
					blocked.append(r)
					applied += 1
			break
	if not blocked.is_empty():
		desc["blocked"] = blocked
	return applied


## Extract box specs from a collision.json payload. Accepts
## {boxes:[...]} / {colliders:[{type:"box",...}]} / a bare array.
## Each box: {center, size} or {position, extents|halfExtents}, optional rotation.
static func extract_collision_boxes(data: Variant) -> Array:
	var out: Array = []
	var list: Array = []
	if data is Array:
		list = data
	elif data is Dictionary:
		var d: Dictionary = data
		if d.has("boxes") and d["boxes"] is Array:
			list = d["boxes"]
		elif d.has("colliders") and d["colliders"] is Array:
			list = d["colliders"]
		elif d.has("shapes") and d["shapes"] is Array:
			list = d["shapes"]
	for item in list:
		if not (item is Dictionary):
			continue
		var it: Dictionary = item
		var kind := str(it.get("type", "box"))
		if kind != "box" and kind != "aabb" and kind != "":
			continue
		var size := _as_vec3(it.get("size", it.get("extents", null)), Vector3.ZERO)
		if size == Vector3.ZERO and it.has("halfExtents"):
			size = _as_vec3(it["halfExtents"], Vector3.ZERO) * 2.0
		if size == Vector3.ZERO and it.has("half_extents"):
			size = _as_vec3(it["half_extents"], Vector3.ZERO) * 2.0
		if size.x <= 0.0 or size.y <= 0.0 or size.z <= 0.0:
			continue
		var center := _as_vec3(it.get("center", it.get("position", it.get("min", null))), Vector3.ZERO)
		out.append({
			"center": center,
			"size": size,
			"rotation": it.get("rotation", it.get("rotationDeg", it.get("rotation_deg", null))),
			"rotation_rad": it.get("rotationRad", it.get("rotation_rad", null)),
			"quaternion": it.get("quaternion", null),
		})
	return out


static func _rotation_from_spec(spec: Dictionary) -> Vector3:
	var q: Variant = spec.get("quaternion", null)
	if q is Array and (q as Array).size() == 4:
		var qa: Array = q
		return Quaternion(float(qa[0]), float(qa[1]), float(qa[2]), float(qa[3])).get_euler()
	var rad: Variant = spec.get("rotation_rad", null)
	if rad != null:
		return _as_vec3(rad, Vector3.ZERO)
	var deg: Variant = spec.get("rotation", null)
	if deg != null:
		var e := _as_vec3(deg, Vector3.ZERO)
		return Vector3(deg_to_rad(e.x), deg_to_rad(e.y), deg_to_rad(e.z))
	return Vector3.ZERO


## Add a StaticBody3D with one BoxShape3D per box under `parent`.
## Boxes sit on layers terrain+occluder so the camera also avoids clipping.
static func add_collision_boxes(parent: Node3D, boxes: Array) -> int:
	if boxes.is_empty():
		return 0
	var body := StaticBody3D.new()
	body.name = "UsumCollision"
	body.collision_layer = LAYER_SOLID_OCCLUDER
	body.collision_mask = 0
	body.set_meta("usum_collision_source", "collision.json")
	var count := 0
	for b in boxes:
		var bd: Dictionary = b
		var shape := BoxShape3D.new()
		shape.size = bd["size"] as Vector3
		var cs := CollisionShape3D.new()
		cs.name = "Box_%d" % count
		cs.shape = shape
		cs.position = bd["center"] as Vector3
		cs.rotation = _rotation_from_spec(bd)
		body.add_child(cs)
		count += 1
	parent.add_child(body)
	return count


## Fallback when collision.json is absent: create trimesh colliders for every
## MeshInstance3D of the loaded glTF scene (bounded by a triangle budget).
static func add_trimesh_collision(root: Node3D) -> int:
	var meshes: Array = []
	var total_tris := 0
	_collect_meshes(root, meshes, [0])
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		total_tris += _triangle_count(mi.mesh)
	if total_tris > TRIMESH_TRIANGLE_LIMIT:
		return -1
	var made := 0
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		if not _has_triangle_surface(mi.mesh):
			continue
		mi.create_trimesh_collision()
		for child in mi.get_children():
			if child is StaticBody3D:
				var sb := child as StaticBody3D
				sb.collision_layer = LAYER_SOLID_OCCLUDER
				sb.collision_mask = 0
				sb.set_meta("usum_occluder", true)
				sb.set_meta("usum_occluder_mesh", mi.get_path())
				made += 1
	return made


static func _has_triangle_surface(mesh: Mesh) -> bool:
	for i in range(mesh.get_surface_count()):
		if mesh.surface_get_primitive_type(i) == Mesh.PRIMITIVE_TRIANGLES:
			return true
	return false


static func _collect_meshes(n: Node, out: Array, counter: Array) -> void:
	if counter[0] > 4096:
		return
	counter[0] += 1
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		out.append(n)
	for c in n.get_children():
		_collect_meshes(c, out, counter)


static func _triangle_count(mesh: Mesh) -> int:
	var total := 0
	for i in range(mesh.get_surface_count()):
		var arrays := mesh.surface_get_arrays(i)
		if arrays.size() > Mesh.ARRAY_INDEX and arrays[Mesh.ARRAY_INDEX] != null:
			total += (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		elif arrays.size() > Mesh.ARRAY_VERTEX and arrays[Mesh.ARRAY_VERTEX] != null:
			total += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return total


## Load a .glb / .gltf from any path (user:// included) into a Node3D.
static func load_scene_file(path: String) -> Node3D:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var doc := GLTFDocument.new()
	var gstate := GLTFState.new()
	var err := doc.append_from_file(path, gstate)
	if err == OK:
		var generated: Node = doc.generate_scene(gstate)
		if generated is Node3D:
			return generated as Node3D
		if generated != null:
			generated.free()
	# Fallback: ResourceLoader (works for imported resources).
	if ResourceLoader.exists(path):
		var res: Resource = ResourceLoader.load(path)
		if res is PackedScene:
			var inst: Node = (res as PackedScene).instantiate()
			if inst is Node3D:
				return inst as Node3D
			if inst != null:
				inst.free()
	return null


# --- Instance steps -----------------------------------------------------------

func _step_describe() -> void:
	var scene := find_scene_path(map_id)
	var meta_path := map_cache_dir(map_id).path_join(META_FILE)
	var meta: Dictionary = {}
	var meta_error := ""
	if FileAccess.file_exists(meta_path):
		var parsed: Variant = _read_json(meta_path)
		if parsed is Dictionary:
			meta = parsed as Dictionary
		else:
			meta_error = "meta.json unreadable or invalid for '%s'" % map_id

	if not meta.is_empty() and scene != "":
		descriptor = descriptor_from_meta(meta, map_id, Callable(self, "_warn"))
		scene_path = scene
		cache_used = true
		source = "cache_" + scene.get_extension()
		return

	if scene != "":
		# Scene present but meta.json missing/invalid.
		if PlaceholderMaps.has(map_id):
			_fallback_to_placeholder(meta_error if meta_error != "" else "meta.json missing for '%s'; falling back to placeholder" % map_id)
			return
		_warn(meta_error if meta_error != "" else "meta.json missing for '%s'; loading scene without meta" % map_id)
		descriptor = basic_cache_descriptor(map_id)
		scene_path = scene
		cache_used = true
		source = "cache_no_meta"
		return

	if meta.is_empty() and meta_error == "" and not FileAccess.file_exists(meta_path):
		# Completely missing cache: normal for built-in placeholder maps.
		if PlaceholderMaps.has(map_id):
			descriptor = PlaceholderMaps.descriptor(map_id)
			source = "placeholder"
			return
		_warn("map cache missing for '%s'; falling back to placeholder '%s'" % [map_id, PlaceholderMaps.DEFAULT_MAP])
		descriptor = PlaceholderMaps.descriptor(PlaceholderMaps.DEFAULT_MAP)
		source = "placeholder_fallback"
		return

	# meta.json present but no scene file.
	_fallback_to_placeholder(meta_error if meta_error != "" else "scene file missing for '%s'; falling back to placeholder" % map_id)


func _fallback_to_placeholder(reason: String) -> void:
	_warn(reason)
	scene_path = ""
	cache_used = false
	if PlaceholderMaps.has(map_id):
		descriptor = PlaceholderMaps.descriptor(map_id)
		source = "placeholder"
	else:
		descriptor = PlaceholderMaps.descriptor(PlaceholderMaps.DEFAULT_MAP)
		source = "placeholder_fallback"


func _step_build() -> void:
	if scene_path != "" and cache_used:
		var loaded := load_scene_file(scene_path)
		if loaded != null:
			node = loaded
		else:
			if PlaceholderMaps.has(map_id):
				_fallback_to_placeholder("failed to load glTF scene '%s'; falling back to placeholder" % scene_path)
				node = PlaceholderMaps.build(descriptor)
			elif PlaceholderMaps.has(PlaceholderMaps.DEFAULT_MAP):
				_fallback_to_placeholder("failed to load glTF scene '%s'; falling back to placeholder '%s'" % [scene_path, PlaceholderMaps.DEFAULT_MAP])
				node = PlaceholderMaps.build(descriptor)
			else:
				_warn("failed to load glTF scene '%s'" % scene_path)
				state = STATE_FAILED
		return
	if node == null:
		node = PlaceholderMaps.build(descriptor)


func _step_finalize() -> void:
	if node == null:
		state = STATE_FAILED
		return
	node.name = "Map_" + str(descriptor.get("map_id", map_id))
	node.set_meta("usum_map_id", str(descriptor.get("map_id", map_id)))

	var dir := map_cache_dir(map_id)
	if cache_used:
		var coll_path := dir.path_join(COLLISION_FILE)
		var boxes_applied := 0
		if FileAccess.file_exists(coll_path):
			var cdata: Variant = _read_json(coll_path)
			if cdata != null:
				var boxes := extract_collision_boxes(cdata)
				boxes_applied = add_collision_boxes(node, boxes)
		if boxes_applied == 0:
			var trimesh_made := add_trimesh_collision(node)
			if trimesh_made < 0:
				_warn("scene has too many triangles for automatic trimesh collision and no collision.json boxes; map has no collision")
		collision_shape_count = boxes_applied

	var walk_path := dir.path_join(WALKABLE_FILE)
	if FileAccess.file_exists(walk_path):
		var wdata: Variant = _read_json(walk_path)
		if wdata != null:
			apply_walkable(descriptor, wdata)
		else:
			_warn("walkable.json unreadable for '%s'" % map_id)
