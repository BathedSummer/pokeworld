extends RefCounted
## Procedural Route 1 scene prototype (G3.7 playable town + route loop).
##
## A low-detail meadow south of Heahea City: rolling grass terrain with a winding
## dirt path, four tall-grass patches that start server-authoritative wild
## battles, scattered trees, boulders and a small east-side stream. Everything
## is generated from code; no ROM assets are involved. Layout is inspired by an
## Alola route, not a 1:1 recreation.
##
## Layers mirror the rest of the world:
##   1 = terrain / walkable collision
##   2 = occluders (buildings / large props)
##   4 = player

const MAP_ID := "route_1"
const DISPLAY_NAME := "1 号道路 · 海风草原（原型）"

const LAYER_TERRAIN := 1
const LAYER_OCCLUDER := 2

const TERRAIN_SIZE := 60.0
const TERRAIN_CELLS := 44
const TERRAIN_STEP := TERRAIN_SIZE / float(TERRAIN_CELLS)
const WATER_LEVEL := -0.45
const BOUNDS := Rect2(-20.0, -22.0, 40.0, 44.0)
const SPAWN_Z := 18.2
const RETURN_Z := 21.3
const EAST_WATER := Rect2(18.0, -22.0, 4.0, 44.0)


static func has(map_id: String) -> bool:
	return map_id == MAP_ID


static func arrival_from_city() -> Vector3:
	return Vector3(0.0, height_at(0.0, SPAWN_Z) + 0.02, SPAWN_Z)


static func portal_to_city() -> Vector3:
	return Vector3(0.0, height_at(0.0, RETURN_Z) + 0.02, RETURN_Z)


static func _entrances() -> Array:
	return [{
		"id": "to_heahea_city",
		"map_id": "heahea_city",
		"position": portal_to_city(),
		"enter_radius": 1.1,
		"preload_radius": 3.2,
		"target_spawn": Vector3(0.0, 0.4, -18.2),
		"has_target_spawn": true,
		"label": "返回好奥乐市",
	}]


static func _interactables() -> Array:
	return [{
		"name": "1 号道路 · 路牌",
		"kind": "sign",
		"position": Vector3(-2.7, height_at(-2.7, 16.4) + 0.02, 16.4),
		"dialogue": "南边是好奥乐市。北边的草丛里栖息着野生的宝可梦，进入草丛就会开始战斗（需要连接服务器）。",
	}]


static func descriptor() -> Dictionary:
	var spawn := arrival_from_city()
	return {
		"map_id": MAP_ID,
		"requested_map_id": MAP_ID,
		"display_name": DISPLAY_NAME,
		"source": "builtin_procedural",
		"spawn": spawn,
		"bounds": BOUNDS,
		"bounds_enabled": true,
		"water": [EAST_WATER],
		"blocked": [],
		"neighbors": ["heahea_city"],
		"entrances": _entrances(),
		"npc": {},
		"trigger": {},
		"interactables": _interactables(),
		"path": "",
	}


# --- Terrain -----------------------------------------------------------------

## Walkable height at (x, z). The south entrance is flattened into a gentle
## staging area; the rest rolls up into low hills toward the north and sinks
## into the east-side stream.
static func height_at(x: float, z: float) -> float:
	var h := _raw_height(x, z)
	var d := Vector2(x, z - SPAWN_Z).length()
	h = lerpf(h, 0.25, 1.0 - smoothstep(3.0, 5.5, d))
	return h


static func _raw_height(x: float, z: float) -> float:
	var h := 0.18 + 0.16 * sin(x * 0.27 + 0.4) * cos(z * 0.24 - 0.3) + 0.07 * sin(x * 0.55 + z * 0.4)
	h += 2.6 * _bump(x, z, 15.0, -17.0, 9.0)
	h += 2.1 * _bump(x, z, -16.0, -15.0, 9.0)
	h += 1.1 * _bump(x, z, -13.0, 13.0, 8.0)
	h += 0.7 * _bump(x, z, 8.0, 10.0, 6.0)
	if x > 15.0:
		h -= smoothstep(15.0, 20.0, x) * 2.0
	return h


static func _bump(x: float, z: float, cx: float, cz: float, radius: float) -> float:
	var d := Vector2(x - cx, z - cz).length()
	var t := clampf(1.0 - d / radius, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _terrain_color(x: float, z: float, h: float) -> Color:
	var grass := Color("4f9045").lerp(Color("7fae5d"), clampf((h - 0.1) / 2.2, 0.0, 1.0))
	if h > 1.9:
		grass = grass.lerp(Color("7c7a68"), clampf((h - 1.9) / 1.2, 0.0, 1.0))
	if x > 16.2:
		grass = grass.lerp(Color("d8c58f"), clampf((x - 16.2) / 3.2, 0.0, 1.0))
	if h < -0.05:
		grass = grass.lerp(Color("b8a673"), clampf((-h - 0.05) / 0.8, 0.0, 1.0))
	return grass


# --- Content -----------------------------------------------------------------

static func _grass_patches() -> Array:
	return [
		{"x": -8.0, "z": 8.0, "radius": 4.0},
		{"x": 9.0, "z": 3.5, "radius": 3.6},
		{"x": -7.5, "z": -8.0, "radius": 4.0},
		{"x": 9.0, "z": -13.0, "radius": 4.2},
	]


static func _trees() -> Array:
	return [
		Vector2(-17.0, 18.0), Vector2(-17.0, 10.0), Vector2(-18.0, 2.0), Vector2(-17.0, -8.0),
		Vector2(-18.0, -18.0), Vector2(-12.0, -20.0), Vector2(-6.0, -20.0), Vector2(6.0, -20.0),
		Vector2(12.0, -20.0), Vector2(18.0, -18.0), Vector2(18.0, -9.0), Vector2(17.0, 0.0),
		Vector2(18.0, 10.0), Vector2(17.0, 18.0), Vector2(12.0, 20.0), Vector2(-12.0, 20.0),
		Vector2(-12.0, 4.0), Vector2(12.0, -3.0), Vector2(-14.0, -3.0), Vector2(4.0, -16.0),
		Vector2(-3.0, 15.0), Vector2(10.0, 13.0), Vector2(-10.0, -14.0), Vector2(14.0, 11.0),
	]


static func _rocks() -> Array:
	return [
		Vector3(-13.5, 7.5, 0.7), Vector3(12.5, 6.5, 0.55), Vector3(-2.5, -2.0, 0.6),
		Vector3(1.5, -16.0, 0.8), Vector3(15.5, -5.0, 0.5), Vector3(-15.5, -19.0, 0.9),
	]


# --- Build -------------------------------------------------------------------

static func build(_desc: Dictionary) -> Node3D:
	var root := Node3D.new()
	root.name = "Map_" + MAP_ID
	root.set_meta("usum_map_id", MAP_ID)
	_build_terrain(root)
	_build_water(root)
	_build_path(root)
	for i in range(_grass_patches().size()):
		_build_grass_patch(root, i, _grass_patches()[i] as Dictionary)
	for tree in _trees():
		_add_tree(root, tree as Vector2)
	for rock in _rocks():
		_add_rock(root, rock as Vector3)
	_build_entrance_marker(root)
	for item in _interactables():
		_add_interactable(root, item as Dictionary)
	return root


static func _build_terrain(root: Node3D) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	var cols := TERRAIN_CELLS + 1
	var half := TERRAIN_SIZE * 0.5
	for iz in range(cols):
		var z := -half + float(iz) * TERRAIN_STEP
		for ix in range(cols):
			var x := -half + float(ix) * TERRAIN_STEP
			var y := height_at(x, z)
			st.set_color(_terrain_color(x, z, y))
			st.set_uv(Vector2(float(ix) / float(TERRAIN_CELLS) * 8.0, float(iz) / float(TERRAIN_CELLS) * 8.0))
			st.add_vertex(Vector3(x, y, z))
	for iz in range(TERRAIN_CELLS):
		for ix in range(TERRAIN_CELLS):
			var i00 := iz * cols + ix
			var i10 := i00 + 1
			var i01 := i00 + cols
			var i11 := i01 + 1
			st.add_index(i00)
			st.add_index(i10)
			st.add_index(i01)
			st.add_index(i10)
			st.add_index(i11)
			st.add_index(i01)
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color.WHITE
	mat.roughness = 1.0
	mat.metallic = 0.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = "TerrainMesh"
	mi.mesh = mesh
	root.add_child(mi)

	var body := StaticBody3D.new()
	body.name = "TerrainBody"
	body.collision_layer = LAYER_TERRAIN
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	cs.name = "TerrainShape"
	cs.shape = mesh.create_trimesh_shape()
	body.add_child(cs)
	root.add_child(body)


static func _build_water(root: Node3D) -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(TERRAIN_SIZE + 12.0, TERRAIN_SIZE + 12.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.11, 0.42, 0.64, 0.86)
	mat.roughness = 0.18
	mat.metallic = 0.05
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.emission_enabled = true
	mat.emission = Color(0.03, 0.12, 0.18)
	mat.emission_energy_multiplier = 0.35
	plane.material = mat
	var mi := MeshInstance3D.new()
	mi.name = "StreamWater"
	mi.mesh = plane
	mi.position = Vector3(0.0, WATER_LEVEL, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


static func _line_points(a: Vector2, b: Vector2, step: float) -> Array:
	var points: Array = []
	var length := a.distance_to(b)
	var count := maxi(1, int(ceil(length / step)))
	for i in range(count + 1):
		points.append(a.lerp(b, float(i) / float(count)))
	return points


static func _path_points() -> Array:
	var anchors: Array = [
		Vector2(0.0, 20.5), Vector2(0.0, 13.0), Vector2(2.5, 5.0),
		Vector2(4.0, -4.0), Vector2(1.0, -12.0), Vector2(0.0, -20.5),
	]
	var points: Array = []
	for i in range(anchors.size() - 1):
		var seg := _line_points(anchors[i] as Vector2, anchors[i + 1] as Vector2, 1.4)
		if i > 0:
			seg.pop_front()
		points.append_array(seg)
	return points


static func _build_path(root: Node3D) -> void:
	var points := _path_points()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lefts: Array[Vector3] = []
	var rights: Array[Vector3] = []
	for i in range(points.size()):
		var p: Vector2 = points[i]
		var dir: Vector2
		if i == 0:
			dir = (points[1] as Vector2) - p
		elif i == points.size() - 1:
			dir = p - (points[i - 1] as Vector2)
		else:
			dir = (points[i + 1] as Vector2) - (points[i - 1] as Vector2)
		dir = dir.normalized()
		var perp := Vector2(-dir.y, dir.x)
		var l := p + perp * 1.4
		var r := p - perp * 1.4
		lefts.append(Vector3(l.x, height_at(l.x, l.y) + 0.045, l.y))
		rights.append(Vector3(r.x, height_at(r.x, r.y) + 0.045, r.y))
	for i in range(points.size() - 1):
		var a := lefts[i]
		var b := rights[i]
		var c := lefts[i + 1]
		var d := rights[i + 1]
		for v in [a, c, b, b, c, d]:
			st.set_color(Color("b99a68"))
			st.add_vertex(v)
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color.WHITE
	mat.roughness = 0.97
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = "DirtPath"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


## Deterministic pseudo-random value in [0, 1) derived from a number.
static func _hash01(v: float) -> float:
	var s := sin(v * 12.9898 + 4.1414) * 43758.5453
	return s - floor(s)


static func _blade_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ang in [0.0, PI * 0.5]:
		var dx := cos(ang) * 0.045
		var dz := sin(ang) * 0.045
		var a := Vector3(-dx, 0.0, -dz)
		var b := Vector3(dx, 0.0, dz)
		var c := Vector3(-dx, 0.55, -dz)
		var d := Vector3(dx, 0.55, dz)
		for v in [a, b, c, c, b, d]:
			st.add_vertex(v)
	st.generate_normals()
	return st.commit()


static func _build_grass_patch(root: Node3D, index: int, spec: Dictionary) -> void:
	var cx := float(spec["x"])
	var cz := float(spec["z"])
	var radius := float(spec["radius"])
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("3f7d3a")
	mat.roughness = 0.95
	mat.metallic = 0.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mesh := _blade_mesh()
	mesh.surface_set_material(0, mat)

	var count := int(radius * radius * 2.6) + 16
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count
	for i in range(count):
		var seed := float(index * 1000 + i)
		var angle := _hash01(seed + 1.0) * TAU
		var dist := sqrt(_hash01(seed + 2.0)) * radius
		var px := cx + cos(angle) * dist
		var pz := cz + sin(angle) * dist
		var scale := 0.75 + _hash01(seed + 3.0) * 0.55
		var basis := Basis(Vector3.UP, _hash01(seed + 4.0) * TAU).scaled(Vector3(scale, scale, scale))
		mm.set_instance_transform(i, Transform3D(basis, Vector3(px, height_at(px, pz), pz)))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "TallGrass_%d" % index
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mmi)

	var area := Area3D.new()
	area.name = "WildTrigger_%d" % index
	area.position = Vector3(cx, height_at(cx, cz) + 0.8, cz)
	area.collision_layer = 0
	area.collision_mask = 4
	area.monitoring = true
	area.monitorable = false
	area.add_to_group("usum_trigger")
	area.set_meta("battle", true)
	area.set_meta("dialogue", "草丛里传来沙沙声……")
	var shape := SphereShape3D.new()
	shape.radius = maxf(1.4, radius * 0.55)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	area.add_child(cs)
	root.add_child(area)


static func _add_tree(root: Node3D, p: Vector2) -> void:
	var x := p.x
	var z := p.y
	var y := height_at(x, z)
	var kind := "broad" if int(abs(x * 7.0 + z * 3.0)) % 3 != 0 else "pine"
	var tree := Node3D.new()
	tree.name = "Tree_%s" % kind.capitalize()
	tree.position = Vector3(x, y, z)
	tree.rotation_degrees = Vector3(0.0, float((int(x * 37.0 + z * 17.0) % 360 + 360) % 360), 0.0)
	root.add_child(tree)

	var trunk_h := 2.3 if kind == "broad" else 1.7
	var trunk := CylinderMesh.new()
	trunk.top_radius = 0.17
	trunk.bottom_radius = 0.27
	trunk.height = trunk_h
	trunk.radial_segments = 8
	trunk.material = _simple_material(Color("71543a"), 0.95)
	var trunk_mi := MeshInstance3D.new()
	trunk_mi.mesh = trunk
	trunk_mi.position = Vector3(0.0, trunk_h * 0.5, 0.0)
	tree.add_child(trunk_mi)

	if kind == "pine":
		var mat := _simple_material(Color("3d7342"), 0.92)
		for i in range(3):
			var cone := CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = 1.25 - float(i) * 0.28
			cone.height = 1.55
			cone.radial_segments = 8
			cone.material = mat
			var cone_mi := MeshInstance3D.new()
			cone_mi.mesh = cone
			cone_mi.position = Vector3(0.0, 2.15 + float(i) * 0.92, 0.0)
			tree.add_child(cone_mi)
	else:
		var colors := [Color("4c8a42"), Color("5b9a4d"), Color("3e7d3f")]
		var offsets := [Vector3(0.0, 0.25, 0.0), Vector3(0.38, -0.05, 0.18), Vector3(-0.34, -0.02, -0.2)]
		for i in range(3):
			var crown := SphereMesh.new()
			crown.radius = 0.98 if i == 0 else 0.74
			crown.height = 1.5 if i == 0 else 1.15
			crown.radial_segments = 9
			crown.rings = 5
			crown.material = _simple_material(colors[i], 0.9)
			var crown_mi := MeshInstance3D.new()
			crown_mi.mesh = crown
			crown_mi.position = Vector3(offsets[i].x, trunk_h + 0.92 + offsets[i].y, offsets[i].z)
			tree.add_child(crown_mi)

	var body := StaticBody3D.new()
	body.name = "TreeCollision"
	body.position = Vector3(0.0, 1.1, 0.0)
	body.collision_layer = LAYER_TERRAIN
	body.collision_mask = 0
	var shape := CylinderShape3D.new()
	shape.radius = 0.3
	shape.height = 2.2
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	tree.add_child(body)


static func _add_rock(root: Node3D, spec: Vector3) -> void:
	var x := spec.x
	var z := spec.y
	var radius := spec.z
	var rock := MeshInstance3D.new()
	rock.name = "Boulder"
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 1.15
	mesh.radial_segments = 9
	mesh.rings = 4
	mesh.material = _simple_material(Color("8c8a80"), 0.96)
	rock.mesh = mesh
	rock.position = Vector3(x, height_at(x, z) + radius * 0.32, z)
	root.add_child(rock)


static func _build_entrance_marker(root: Node3D) -> void:
	for raw_e in _entrances():
		var e: Dictionary = raw_e as Dictionary
		var pos: Vector3 = e.get("position", Vector3.ZERO) as Vector3
		var mi := MeshInstance3D.new()
		mi.name = "Portal_" + str(e.get("id", "entrance"))
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.75
		cyl.bottom_radius = 0.75
		cyl.height = 0.05
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.25, 0.9, 0.95, 0.55)
		mat.emission_enabled = true
		mat.emission = Color(0.18, 0.72, 0.82)
		mat.emission_energy_multiplier = 1.2
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		cyl.material = mat
		mi.mesh = cyl
		mi.position = Vector3(pos.x, pos.y + 0.03, pos.z)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		var label := Label3D.new()
		label.name = "PortalLabel"
		label.text = str(e.get("label", "前往"))
		label.position = Vector3(pos.x, pos.y + 1.7, pos.z)
		_style_label(label, 30, 0.006)
		root.add_child(label)


static func _add_interactable(root: Node3D, spec: Dictionary) -> void:
	var pos: Vector3 = spec.get("position", Vector3.ZERO) as Vector3
	var kind := str(spec.get("kind", "npc"))
	var body := StaticBody3D.new()
	body.name = "Interactable_" + kind
	body.position = pos
	body.collision_layer = LAYER_TERRAIN
	body.collision_mask = 0
	body.add_to_group("usum_npc")
	body.set_meta("npc_name", str(spec.get("name", "路牌")))
	body.set_meta("dialogue", str(spec.get("dialogue", "……")))
	body.set_meta("interact_kind", kind)
	root.add_child(body)

	if kind == "sign":
		var post := CylinderMesh.new()
		post.top_radius = 0.06
		post.bottom_radius = 0.08
		post.height = 1.5
		post.radial_segments = 8
		post.material = _simple_material(Color("6f5337"), 0.9)
		var post_mi := MeshInstance3D.new()
		post_mi.mesh = post
		post_mi.position = Vector3(0.0, 0.75, 0.0)
		body.add_child(post_mi)
		var board := BoxMesh.new()
		board.size = Vector3(1.25, 0.62, 0.08)
		board.material = _simple_material(Color("d6bb86"), 0.9)
		var board_mi := MeshInstance3D.new()
		board_mi.mesh = board
		board_mi.position = Vector3(0.0, 1.45, 0.0)
		body.add_child(board_mi)
		var label := Label3D.new()
		label.name = "NameLabel"
		label.text = str(spec.get("name", "路牌"))
		label.position = Vector3(0.0, 2.05, 0.0)
		_style_label(label, 30, 0.0055)
		body.add_child(label)
		var shape := BoxShape3D.new()
		shape.size = Vector3(1.25, 1.7, 0.25)
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = Vector3(0.0, 0.85, 0.0)
		body.add_child(cs)
	else:
		var shape := CapsuleShape3D.new()
		shape.radius = 0.3
		shape.height = 1.3
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = Vector3(0.0, 0.65, 0.0)
		body.add_child(cs)
		var cap := CapsuleMesh.new()
		cap.radius = 0.3
		cap.height = 1.3
		cap.material = _simple_material(Color("d7a14a"), 0.8)
		var cap_mi := MeshInstance3D.new()
		cap_mi.mesh = cap
		cap_mi.position = Vector3(0.0, 0.65, 0.0)
		body.add_child(cap_mi)
		var label := Label3D.new()
		label.name = "NameLabel"
		label.text = str(spec.get("name", "NPC"))
		label.position = Vector3(0.0, 1.75, 0.0)
		_style_label(label, 34, 0.006)
		body.add_child(label)


static func _simple_material(color: Color, roughness: float = 0.9) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = 0.0
	return m


static func _ui_font() -> SystemFont:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei", "Noto Sans CJK SC", "PingFang SC", "WenQuanYi Micro Hei", "sans-serif"])
	return font


static func _style_label(label: Label3D, size: int, pixel_size: float) -> void:
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font = _ui_font()
	label.font_size = size
	label.pixel_size = pixel_size
	label.outline_size = 10
	label.outline_modulate = Color(0.08, 0.1, 0.12, 0.95)
	label.modulate = Color(1.0, 0.96, 0.84)
	label.no_depth_test = true
