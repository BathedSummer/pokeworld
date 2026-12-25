extends RefCounted
## Stage 2 chunk visual builder.
##
## Turns one immutable plan from ChunkPlanner into a self-contained local-space
## chunk. The streamer positions and names the returned root. Budgets follow
## plan.budget: 12 trees (12 meshes each), 4 boulders (2 meshes each), one
## 22-mesh flower patch, six meshes per sign, plus landmark mesh costs.
## Landmark roots always carry landmark_id / kind / world_pos metadata so the
## runtime can be audited without reaching into builder internals.

const Kit = preload("res://scripts/common/world/world_kit.gd")
const TreeBuilder = preload("res://scripts/common/world/tree_builder.gd")
const FlowerPatchBuilder = preload("res://scripts/common/world/flower_patch_builder.gd")
const CottageBuilder = preload("res://scripts/common/world/cottage_builder.gd")
const TownBuildings = preload("res://scenes/littleroot/scripts/littleroot_buildings.gd")
const BridgeBuilder = preload("res://scripts/stage2/bridge_builder.gd")
const TERRAIN_SHADER := "res://shaders/stage2/terrain.gdshader"
const WATER_SHADER := "res://shaders/stage2/water.gdshader"


static func _font() -> SystemFont:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "Segoe UI", "Arial"])
	font.font_weight = 650
	font.allow_system_fallback = true
	return font


static func _world_meta(s: Dictionary, ground_y: float) -> Vector3:
	var w: Variant = s.get("world_pos", Vector2.ZERO)
	if w is Vector2:
		return Vector3(w.x, ground_y, w.y)
	if w is Vector3:
		return w
	var arr: Variant = s.get("position", [0.0, 0.0])
	if arr is Array and (arr as Array).size() >= 2:
		return Vector3(float(arr[0]), ground_y, float(arr[1]))
	return Vector3.ZERO


static func build_chunk(plan: Dictionary) -> Node3D:
	var coord: Vector2i = plan["coord"]
	var chunk_size := float(plan.get("chunk_size", 32.0))
	var root := Node3D.new()
	root.name = "Chunk_%d_%d" % [coord.x, coord.y]
	root.position = Vector3(float(coord.x) * chunk_size, 0.0, float(coord.y) * chunk_size)
	root.set_meta("chunk_coord", coord)
	root.set_meta("kind", "chunk")

	_build_terrain(root, plan)

	# The pond landmark adopts this chunk's water surface so the rendered water
	# is part of its visible subtree at no additional mesh cost.
	var pond_parent: Node3D = null
	for s_v in plan.get("structures", []):
		var s: Dictionary = s_v
		if String(s.get("kind", "")) == "pond":
			pond_parent = _build_pond(root, s)
	if bool((plan.get("water", {}) as Dictionary).get("visible", false)):
		_build_water(root, plan, pond_parent)

	for s_v in plan.get("structures", []):
		var s: Dictionary = s_v
		match String(s.get("kind", "")):
			"building":
				_build_building(root, s, _font())
			"bridge":
				_build_bridge(root, s)
			"arch":
				_build_arch(root, s, _font())
			"pond":
				pass
			_:
				_build_generic_landmark(root, s, _font())

	for sign_v in plan.get("signs", []):
		_build_sign(root, sign_v, _font())

	var tree_i := 0
	for t_v in plan.get("trees", []):
		var t: Dictionary = t_v
		var lp: Vector2 = t.get("local_pos", Vector2.ZERO)
		var gy := float(t.get("ground_y", 0.0))
		var radius := float(t.get("collision_radius", 0.42))
		var tree: Node3D = TreeBuilder.build_tree(
			root, tree_i, lp, float(t.get("scale", 1.0)), int(t.get("variant", 0)),
			radius, true, int(t.get("color_shift", 0)),
			{"node_name": "Tree_%02d" % tree_i, "ground_y": gy}
		)
		tree.set_meta("world_pos", _world_meta(t, gy))
		tree.set_meta("world_xz", Vector2(lp.x + float(coord.x) * chunk_size, lp.y + float(coord.y) * chunk_size))
		tree.set_meta("kind", "tree")
		tree_i += 1

	var rock_i := 0
	for r_v in plan.get("rocks", []):
		_build_rock(root, rock_i, r_v)
		rock_i += 1

	var flower_i := 0
	for f_v in plan.get("flowers", []):
		var f: Dictionary = f_v
		var fl_local: Vector2 = f.get("local_pos", Vector2.ZERO)
		var fgy := float(f.get("ground_y", 0.0))
		var patch: Node3D = FlowerPatchBuilder.build_flower_patch(
			root, flower_i, fl_local, int(f.get("style", 0)), int(f.get("count", 2)),
			{"node_name": "FlowerPatch_%02d" % flower_i, "ground_y": fgy}
		)
		patch.set_meta("world_pos", _world_meta(f, fgy))
		flower_i += 1

	_build_shore_walls(root, plan)
	return root


# ---------------------------------------------------------------------------
# Ground, water and pond
# ---------------------------------------------------------------------------

static func _build_terrain(root: Node3D, plan: Dictionary) -> void:
	var terr: Dictionary = plan.get("terrain", {})
	var verts: PackedVector3Array = terr["vertices"]
	var normals: PackedVector3Array = terr["normals"]
	var colors: PackedColorArray = terr["colors"]
	var uvs: PackedVector2Array = terr["uvs"]
	var indices: PackedInt32Array = terr["indices"]
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, Kit.shader_material(TERRAIN_SHADER, {"brightness": 1.16}))
	var mi := MeshInstance3D.new()
	mi.name = "TerrainMesh"
	mi.mesh = mesh
	mi.material_override = Kit.shader_material(TERRAIN_SHADER, {"brightness": 1.16})
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)

	var body := StaticBody3D.new()
	body.name = "TerrainBody"
	body.collision_layer = 1
	body.collision_mask = 1
	root.add_child(body)
	var cs := CollisionShape3D.new()
	cs.name = "TerrainShape"
	var shape: ConcavePolygonShape3D = mesh.create_trimesh_shape()
	# The planner's winding is render-oriented; accept both sides for the
	# character controller's ground query.
	shape.backface_collision = true
	cs.shape = shape
	body.add_child(cs)


static func _build_water(root: Node3D, plan: Dictionary, pond_parent: Node3D) -> void:
	var water_plan: Dictionary = plan.get("water", {})
	var sea_y := float(water_plan.get("sea_level", 0.0)) + 0.022
	var size := float(water_plan.get("chunk_size", 32.0))
	var plane := PlaneMesh.new()
	plane.size = Vector2(size, size)
	plane.subdivide_width = 1
	plane.subdivide_depth = 1
	var mat := Kit.shader_material(WATER_SHADER, {
		"shallow_color": Color(0.25, 0.82, 0.84, 0.76),
		"deep_color": Color(0.10, 0.55, 0.70, 0.84),
		"foam_color": Color(0.93, 1.0, 0.98, 0.94),
		"pond_center": Vector2(121.0, 226.0),
		"pond_radii": Vector2(6.2, 4.4),
	})
	var holder: Node3D = root
	var center := Vector3(size * 0.5, sea_y, size * 0.5)
	if pond_parent != null:
		holder = pond_parent
		center -= pond_parent.position
	var mi: MeshInstance3D = Kit.add_mesh(holder, plane, center, mat, "WaterSurface")
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta("kind", "water")


static func _build_pond(root: Node3D, s: Dictionary) -> Node3D:
	var lp: Vector2 = s.get("local_pos", Vector2.ZERO)
	var gy := float(s.get("ground_y", 0.0))
	var pond := Node3D.new()
	pond.name = "Landmark_%s" % String(s.get("id", "town_pond"))
	pond.position = Vector3(lp.x, 0.0, lp.y)
	pond.set_meta("landmark_id", String(s.get("id", "town_pond")))
	pond.set_meta("kind", "pond")
	pond.set_meta("display_name_zh", String(s.get("name_zh", "小镇池塘")))
	pond.set_meta("world_pos", _world_meta(s, gy))
	pond.set_meta("mesh_cost", 0)
	root.add_child(pond)
	return pond


# ---------------------------------------------------------------------------
# Landmarks
# ---------------------------------------------------------------------------

static func _tag_landmark(node: Node3D, s: Dictionary, ground_y: float, kind_override: String = "") -> void:
	node.set_meta("landmark_id", String(s.get("id", "")))
	node.set_meta("kind", kind_override if kind_override != "" else String(s.get("kind", "landmark")))
	node.set_meta("display_name_zh", String(s.get("name_zh", "")))
	node.set_meta("world_pos", _world_meta(s, ground_y))
	node.set_meta("structure_id", String(s.get("id", "")))


static func _build_building(root: Node3D, s: Dictionary, font: SystemFont) -> void:
	var id := String(s.get("id", "building"))
	var lp: Vector2 = s.get("local_pos", Vector2.ZERO)
	var gy := float(s.get("ground_y", 0.0))
	if String(s.get("style", "")) == "lab":
		var lab: Node3D = TownBuildings.build_lab(root, lp, font)
		lab.name = "Landmark_%s" % id
		lab.position = Vector3(lp.x, gy, lp.y)
		lab.rotation.y = float(s.get("rotation_y", 0.0))
		_tag_landmark(lab, s, gy, "building")
		return
	var is_rival := String(s.get("variant", "")) == "rival"
	var width := 8.2
	var depth := 6.0
	var opts := {
		"node_name": "Landmark_%s" % id,
		"id": id, "landmark_id": id,
		"name_zh": String(s.get("name_zh", "小屋")),
		"center": lp, "ground_y": gy,
		"width": width, "depth": depth, "wall_height": 2.35, "plinth_h": 0.22,
		"door_x": (-0.2 if is_rival else 0.2) * width,
		"window_x": (0.2 if is_rival else -0.2) * width,
		"knob_side": -1.0 if is_rival else 1.0,
		"plaque": String(s.get("name_zh", "小屋")),
		"plaque_width": 2.35, "plaque_height": 0.68,
		"roof_lower_params": {"base_color": Color("f6a24b") if not is_rival else Color("f6a850"), "edge_color": Color("a85b37"), "highlight_color": Color("ffe3a0")},
		"roof_upper_params": {"base_color": Color("faad54") if not is_rival else Color("fbb35b"), "edge_color": Color("b3643d"), "highlight_color": Color("ffe7a8")},
		"porch_light_energy": 0.35,
	}
	var cottage: Node3D = CottageBuilder.build_cottage(root, opts, font)
	cottage.rotation.y = float(s.get("rotation_y", 0.0))
	cottage.set_meta("kind", "building")
	cottage.set_meta("world_pos", _world_meta(s, gy))


static func _build_bridge(root: Node3D, s: Dictionary) -> void:
	var bridge: Node3D = BridgeBuilder.build_bridge(root, s, _font())
	_tag_landmark(bridge, s, float(s.get("ground_y", 0.0)), "bridge")
	bridge.set_meta("deck_y", float(s.get("deck_y", 1.72)))
	bridge.set_meta("span_length", float(s.get("span_length", 13.0)))


static func _build_arch(root: Node3D, s: Dictionary, font: SystemFont) -> void:
	var id := String(s.get("id", "route_101"))
	var lp: Vector2 = s.get("local_pos", Vector2.ZERO)
	var gy := float(s.get("ground_y", 0.0))
	var arch: Node3D = TownBuildings.build_route_arch(root, lp.x, lp.y, font)
	arch.name = "Landmark_%s" % id
	arch.position = Vector3(lp.x, gy, lp.y)
	arch.rotation.y = float(s.get("rotation_y", 0.0))
	_tag_landmark(arch, s, gy, "arch")
	arch.set_meta("landmark_id", id)
	var route_label := arch.get_node_or_null("RouteZh") as Label3D
	if route_label != null:
		route_label.text = String(s.get("banner_text", s.get("name_zh", "101 号道路")))


static func _build_sign(root: Node3D, sv: Dictionary, font: SystemFont) -> void:
	var s: Dictionary = sv
	var id := String(s.get("id", "sign"))
	var lp: Vector2 = s.get("local_pos", Vector2.ZERO)
	var gy := float(s.get("ground_y", 0.0))
	var sign_root := Node3D.new()
	sign_root.name = "Sign_%s" % id
	sign_root.position = Vector3(lp.x, gy, lp.y)
	sign_root.rotation.y = float(s.get("rotation_y", 0.0))
	sign_root.set_meta("landmark_id", id)
	sign_root.set_meta("kind", "sign")
	sign_root.set_meta("display_name_zh", String(s.get("name_zh", "")))
	sign_root.set_meta("world_pos", _world_meta(s, gy))
	sign_root.set_meta("mesh_cost", 6)
	root.add_child(sign_root)

	var style := String(s.get("style", "wood"))
	var is_forest := style == "forest"
	var wood := Kit.material(Color("6f5544") if is_forest else Color("805c43"), 0.86)
	var wood_dark := Kit.material(Color("4e3b32") if is_forest else Color("5e4138"), 0.88)
	var background := Color("e9f3d9") if is_forest else Color("fff0c8")
	var ink := Color("234d3c") if is_forest else Color("493b3f")
	var title := String(s.get("name_zh", ""))

	# Six meshes exactly: post, footing, then the four-piece plaque built by Kit.
	Kit.add_cylinder(sign_root, 0.12, 0.10, 1.58, Vector3(0.0, 0.79, 0.0), wood, "Post", 10)
	Kit.add_cylinder(sign_root, 0.25, 0.21, 0.16, Vector3(0.0, 0.08, 0.0), wood_dark, "Footing", 12)
	var board_w := 3.05 if is_forest else 2.45
	var board_h := 0.74 if is_forest else 0.68
	var plaque: Node3D = Kit.add_capsule_like_plaque(
		sign_root, Vector3(0.0, 1.64, 0.095), title, font, board_w, board_h,
		background, ink, "SignBoard", Vector3(-10.0, 0.0, 0.0)
	)
	plaque.set_meta("kind", "sign_board")
	if is_forest:
		# A small side leaf ornament is painted by scaling the existing top pin
		# is not possible without another mesh, so the green palette carries it.
		pass


static func _build_generic_landmark(root: Node3D, s: Dictionary, _font: SystemFont) -> void:
	var r := Node3D.new()
	r.name = "Landmark_%s" % String(s.get("id", "landmark"))
	var lp: Vector2 = s.get("local_pos", Vector2.ZERO)
	var gy := float(s.get("ground_y", 0.0))
	r.position = Vector3(lp.x, gy, lp.y)
	_tag_landmark(r, s, gy)
	root.add_child(r)


# ---------------------------------------------------------------------------
# Vegetation and boulders
# ---------------------------------------------------------------------------

static func _build_rock(root: Node3D, index: int, rv: Dictionary) -> void:
	var r: Dictionary = rv
	var lp: Vector2 = r.get("local_pos", Vector2.ZERO)
	var gy := float(r.get("ground_y", 0.0))
	var base_col: Color = r.get("color", Color(0.54, 0.52, 0.48, 1.0))
	var boulder := Node3D.new()
	boulder.name = "Boulder_%02d" % index
	boulder.position = Vector3(lp.x, gy, lp.y)
	boulder.rotation.y = float(r.get("rotation_y", 0.0))
	var sc: Variant = r.get("scale", Vector3.ONE)
	if sc is Vector3:
		boulder.scale = sc
	boulder.set_meta("kind", "rock")
	boulder.set_meta("world_pos", _world_meta(r, gy))
	root.add_child(boulder)
	var dark := Kit.material(base_col.darkened(0.16), 0.96)
	var light := Kit.material(base_col.lightened(0.18), 0.92)
	Kit.add_sphere(boulder, 0.62, Vector3(0.0, 0.30, 0.0), dark, "BoulderBody", Vector3(1.0, 0.82, 0.90), 7, 4)
	Kit.add_sphere(boulder, 0.40, Vector3(0.18, 0.48, 0.13), light, "BoulderCrown", Vector3(0.92, 0.68, 0.82), 6, 3)
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = 1
	body.collision_mask = 1
	boulder.add_child(body)
	var shape := SphereShape3D.new()
	shape.radius = 0.48
	var cs := CollisionShape3D.new()
	cs.name = "BoulderShape"
	cs.shape = shape
	cs.position = Vector3(0.0, 0.34, 0.0)
	body.add_child(cs)


static func _build_shore_walls(root: Node3D, plan: Dictionary) -> void:
	var walls: Array = plan.get("shore_walls", [])
	if walls.is_empty():
		return
	var body := StaticBody3D.new()
	body.name = "ShoreWalls"
	body.collision_layer = 1
	body.collision_mask = 1
	body.set_meta("kind", "shore_walls")
	root.add_child(body)
	var i := 0
	for w_v in walls:
		var w: Dictionary = w_v
		var lc: Variant = w.get("local_center", Vector2.ZERO)
		var lx := 0.0
		var lz := 0.0
		if lc is Vector2:
			lx = (lc as Vector2).x
			lz = (lc as Vector2).y
		elif lc is Vector3:
			lx = (lc as Vector3).x
			lz = (lc as Vector3).z
		var size_v: Variant = w.get("size", Vector3(2.06, 6.0, 0.3))
		var size := Vector3(2.06, 6.0, 0.3)
		if size_v is Vector3:
			size = size_v
		elif size_v is Vector2:
			size = Vector3((size_v as Vector2).x, 6.0, (size_v as Vector2).y)
		var cy := float(w.get("center_y", 2.5))
		Kit.add_static_box(body, size, Vector3(lx, cy, lz), "ShoreWall_%02d" % i)
		i += 1
