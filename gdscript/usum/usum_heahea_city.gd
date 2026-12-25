extends RefCounted
## Procedural Heahea City scene prototype (G3.6 scene development).
##
## This is a local, low-detail 3D town built entirely from code: a rolling
## terrain mesh (with matching trimesh collision), a central street/plaza,
## low-poly houses with gabled roofs, shops, a Pokemon Center-inspired building,
## trees, street lamps, a fountain and a south/east coast with a pier.
##
## Layout is *inspired by* Heahea City: a main north-south street meets a
## cross street at a small plaza, houses line both sides, the Pokemon Center
## stands to the north-east and the harbor/sea is to the south-east. It is not
## a 1:1 recreation and uses no ROM assets.
##
## Layers mirror the rest of the world:
##   1 = terrain / walkable collision
##   2 = occluders (solid for the player, camera pulls in behind them)
##   4 = player

const MAP_ID := "heahea_city"
const DISPLAY_NAME := "好奥乐市 · 海风街区（原型）"

const LAYER_TERRAIN := 1
const LAYER_OCCLUDER := 2

const TERRAIN_SIZE := 68.0
const TERRAIN_CELLS := 52
const TERRAIN_STEP := TERRAIN_SIZE / float(TERRAIN_CELLS)
const WATER_LEVEL := -0.45
const WATER_BLOCK := 18.0
const WATER_BLOCK_SPAN := 46.0
const BOUNDS := Rect2(-23.0, -23.0, 46.0, 46.0)

const SPAWN_X := 0.0
const SPAWN_Z := 3.2
const PLAZA_Y := 0.25
const PLAZA_RADIUS := 5.0


static func has(map_id: String) -> bool:
	return map_id == MAP_ID


static func arrival_from_route() -> Vector3:
	return Vector3(0.0, height_at(0.0, -18.2) + 0.02, -18.2)


static func portal_to_route() -> Vector3:
	return Vector3(0.0, height_at(0.0, -21.2) + 0.02, -21.2)


static func _entrances() -> Array:
	return [{
		"id": "to_route_1",
		"map_id": "route_1",
		"position": portal_to_route(),
		"enter_radius": 1.1,
		"preload_radius": 3.2,
		"target_spawn": Vector3(0.0, 0.25, 18.2),
		"has_target_spawn": true,
		"label": "前往 1 号道路",
	}]


static func _interactables() -> Array:
	return [
		{
			"name": "海风导游", "kind": "npc",
			"position": Vector3(4.2, height_at(4.2, 4.2) + 0.02, 4.2),
			"dialogue": "欢迎来到好奥乐市！沿着中央大街往南是港口，北边 1 号道路的草丛里有野生的宝可梦。",
		},
		{
			"name": "宝可梦中心 · 乔伊", "kind": "heal",
			"position": Vector3(13.0, height_at(13.0, -12.8) + 0.02, -12.8),
			"dialogue": "欢迎来到宝可梦中心。让我为你的宝可梦恢复精神吧。",
		},
		{
			"name": "好奥乐市场 · 店员", "kind": "shop",
			"position": Vector3(-14.6, height_at(-14.6, -2.2) + 0.02, -2.2),
			"dialogue": "好奥乐市场今天也营业中！精灵球和伤药都已经摆上货架了。",
		},
		{
			"name": "海风民居", "kind": "house",
			"position": Vector3(-6.7, height_at(-6.7, 8.5) + 0.02, 8.5),
			"dialogue": "屋主正在午睡，门口的小牌子写着：请勿打扰。",
		},
		{
			"name": "棕榈之家", "kind": "house",
			"position": Vector3(-6.7, height_at(-6.7, -7.5) + 0.02, -7.5),
			"dialogue": "窗帘后传来电视的声音，看来这家人正在看宝可梦对战节目。",
		},
		{
			"name": "北出口路牌", "kind": "sign",
			"position": Vector3(-2.4, height_at(-2.4, -19.0) + 0.02, -19.0),
			"dialogue": "北边：1 号道路。南边：海风广场与港口。",
		},
		{
			"name": "港口导览牌", "kind": "sign",
			"position": Vector3(2.8, height_at(2.8, 17.2) + 0.02, 17.2),
			"dialogue": "好奥乐港：海风、栈桥与来往的渡船。栈桥目前只作观赏。",
		},
	]


static func descriptor() -> Dictionary:
	var spawn_y := height_at(SPAWN_X, SPAWN_Z) + 0.02
	var items := _interactables()
	var npc: Dictionary = {
		"name": str((items[0] as Dictionary)["name"]),
		"position": (items[0] as Dictionary)["position"],
		"dialogue": str((items[0] as Dictionary)["dialogue"]),
	}
	return {
		"map_id": MAP_ID,
		"requested_map_id": MAP_ID,
		"display_name": DISPLAY_NAME,
		"source": "builtin_procedural",
		"spawn": Vector3(SPAWN_X, spawn_y, SPAWN_Z),
		"bounds": BOUNDS,
		"bounds_enabled": true,
		"water": _water_rects(),
		"blocked": [],
		"neighbors": ["route_1"],
		"entrances": _entrances(),
		"npc": npc,
		"trigger": {},
		"interactables": items,
		"path": "",
	}


static func _water_rects() -> Array:
	return [
		Rect2(WATER_BLOCK, -23.0, 5.0, WATER_BLOCK_SPAN),
		Rect2(-23.0, WATER_BLOCK, WATER_BLOCK_SPAN, 5.0),
	]


# --- Terrain -----------------------------------------------------------------

## Final walkable height at (x, z): raw rolling terrain blended into flattened
## plazas/building pads so every house sits on level ground.
static func height_at(x: float, z: float) -> float:
	var h := _raw_height(x, z)
	for pad in _pads():
		var center: Vector2 = pad["center"]
		var half: Vector2 = pad["half"]
		var target_y: float = float(pad["y"])
		var dx := maxf(absf(x - center.x) - half.x, 0.0)
		var dz := maxf(absf(z - center.y) - half.y, 0.0)
		var dist := sqrt(dx * dx + dz * dz)
		var weight := 1.0 - smoothstep(0.0, 2.6, dist)
		h = lerpf(h, target_y, weight)
	return h


static func _raw_height(x: float, z: float) -> float:
	var h := 0.14 + 0.12 * sin(x * 0.33 + 0.5) * cos(z * 0.29 - 0.2) + 0.06 * sin((x + z) * 0.5)
	# Rolling hills north, north-east and west of the town.
	h += 2.4 * _bump(x, z, -16.0, -20.0, 8.0)
	h += 1.5 * _bump(x, z, 14.0, -22.0, 8.0)
	h += 2.0 * _bump(x, z, -23.0, 5.0, 8.0)
	h += 0.8 * _bump(x, z, 3.0, -18.0, 5.0)
	# Coastline: the south-east edges sink below the water plane.
	var coast := maxf(x, z)
	if coast > 16.0:
		h -= smoothstep(16.0, 22.0, coast) * 2.2
	return h


static func _bump(x: float, z: float, cx: float, cz: float, radius: float) -> float:
	var d := Vector2(x - cx, z - cz).length()
	var t := clampf(1.0 - d / radius, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _terrain_color(x: float, z: float, h: float) -> Color:
	var grass := Color("4d8a43").lerp(Color("76a35b"), clampf((h - 0.1) / 2.2, 0.0, 1.0))
	grass = grass.lerp(Color("7c7a68"), clampf((h - 1.8) / 1.2, 0.0, 1.0))
	var coast := maxf(x, z)
	if coast > 15.0:
		grass = grass.lerp(Color("d8c58f"), clampf((coast - 15.0) / 3.5, 0.0, 1.0))
	if h < -0.1:
		grass = grass.lerp(Color("b8a673"), clampf((-h - 0.1) / 0.8, 0.0, 1.0))
	return grass


# --- Pads / layout -----------------------------------------------------------

static func _pads() -> Array:
	var pads: Array = [{
		"center": Vector2.ZERO,
		"half": Vector2(5.3, 5.3),
		"y": PLAZA_Y,
	}]
	for house in _houses():
		var yaw := int(house.get("yaw_deg", 0))
		var hx := float(house["w"]) * 0.5 + 0.65
		var hz := float(house["d"]) * 0.5 + 0.65
		if absi(yaw) % 180 == 90:
			var tmp := hx
			hx = hz
			hz = tmp
		pads.append({
			"center": Vector2(float(house["x"]), float(house["z"])),
			"half": Vector2(hx, hz),
			"y": float(house["y"]),
		})
	return pads


static func _houses() -> Array:
	return [
		{
			"name": "House_West_South", "label": "海风民居",
			"x": -9.5, "z": 8.5, "y": 0.10, "yaw_deg": 90,
			"w": 5.2, "d": 4.0, "body_h": 2.6, "roof_h": 1.5,
			"body_color": Color("f2e6cf"), "roof_color": Color("b95435"),
		},
		{
			"name": "House_East_South", "label": "珊瑚小屋",
			"x": 9.8, "z": 8.0, "y": 0.10, "yaw_deg": -90,
			"w": 5.0, "d": 3.8, "body_h": 2.4, "roof_h": 1.4,
			"body_color": Color("f3d9a4"), "roof_color": Color("c96a4d"),
		},
		{
			"name": "House_West_North", "label": "棕榈之家",
			"x": -9.5, "z": -7.5, "y": 0.15, "yaw_deg": 90,
			"w": 5.0, "d": 4.0, "body_h": 2.5, "roof_h": 1.4,
			"body_color": Color("efe9da"), "roof_color": Color("347b86"),
		},
		{
			"name": "House_East_North", "label": "二层民宿",
			"x": 9.8, "z": -8.0, "y": 0.15, "yaw_deg": -90,
			"w": 4.8, "d": 3.8, "body_h": 3.0, "roof_h": 1.5,
			"body_color": Color("f5e6b8"), "roof_color": Color("3c5c83"),
		},
		{
			"name": "House_South_West", "label": "小港民居",
			"x": -10.0, "z": 15.2, "y": 0.05, "yaw_deg": 90,
			"w": 4.6, "d": 3.6, "body_h": 2.4, "roof_h": 1.3,
			"body_color": Color("ecdfc8"), "roof_color": Color("d28145"),
		},
		{
			"name": "House_South_East", "label": "沙洲小屋",
			"x": 9.8, "z": 14.8, "y": 0.05, "yaw_deg": -90,
			"w": 4.6, "d": 3.6, "body_h": 2.4, "roof_h": 1.3,
			"body_color": Color("f0d7b8"), "roof_color": Color("a94f56"),
		},
		{
			"name": "House_Hill", "label": "山坡民居",
			"x": -15.2, "z": -15.2, "y": 0.35, "yaw_deg": 90,
			"w": 4.8, "d": 3.8, "body_h": 2.5, "roof_h": 1.4,
			"body_color": Color("efe4c6"), "roof_color": Color("7b6540"),
		},
		{
			"name": "Shop_Market", "label": "好奥乐市场", "sign_only": true,
			"x": -14.6, "z": -4.8, "y": 0.10, "yaw_deg": 0,
			"w": 5.2, "d": 3.8, "body_h": 2.6, "roof_h": 1.4,
			"body_color": Color("f0dca8"), "roof_color": Color("b95c3a"),
		},
		{
			"name": "Pokemon_Center", "label": "宝可梦中心", "sign_only": true,
			"x": 13.0, "z": -16.0, "y": 0.25, "yaw_deg": 0,
			"w": 7.0, "d": 5.0, "body_h": 3.2, "roof_h": 1.7,
			"body_color": Color("f4f0e8"), "roof_color": Color("c8343a"),
		},
	]


static func _trees() -> Array:
	return [
		{"x": -3.7, "z": -17.5, "type": "broad"},
		{"x": 3.8, "z": -13.0, "type": "broad"},
		{"x": -3.7, "z": -10.5, "type": "broad"},
		{"x": 3.8, "z": -4.6, "type": "broad"},
		{"x": -3.7, "z": -4.3, "type": "broad"},
		{"x": 3.8, "z": 4.3, "type": "broad"},
		{"x": -3.7, "z": 4.5, "type": "broad"},
		{"x": 3.8, "z": 12.2, "type": "broad"},
		{"x": -3.7, "z": 12.5, "type": "broad"},
		{"x": -4.9, "z": -4.9, "type": "palm"},
		{"x": 4.9, "z": -4.9, "type": "palm"},
		{"x": -4.9, "z": 4.9, "type": "palm"},
		{"x": 4.9, "z": 4.9, "type": "palm"},
		{"x": -15.0, "z": 17.0, "type": "palm"},
		{"x": -5.0, "z": 17.3, "type": "palm"},
		{"x": 5.0, "z": 17.2, "type": "palm"},
		{"x": 15.0, "z": 17.0, "type": "palm"},
		{"x": -18.0, "z": -9.0, "type": "broad"},
		{"x": -20.0, "z": -2.0, "type": "broad"},
		{"x": -21.0, "z": 9.0, "type": "broad"},
		{"x": -14.0, "z": -21.0, "type": "broad"},
		{"x": 16.0, "z": -21.0, "type": "broad"},
		{"x": 19.0, "z": -6.0, "type": "palm"},
		{"x": -17.5, "z": 9.5, "type": "broad"},
		{"x": 17.0, "z": 4.5, "type": "palm"},
		{"x": -18.0, "z": -17.0, "type": "broad"},
		{"x": 6.0, "z": -19.0, "type": "broad"},
		{"x": -6.0, "z": -20.0, "type": "broad"},
	]


# --- Build -------------------------------------------------------------------

static func build(_desc: Dictionary) -> Node3D:
	var root := Node3D.new()
	root.name = "Map_" + MAP_ID
	root.set_meta("usum_map_id", MAP_ID)
	_build_terrain(root)
	_build_water(root)
	_build_roads(root)
	_build_plaza_and_fountain(root)
	for house in _houses():
		_add_house(root, house)
	for tree in _trees():
		_add_tree(root, tree)
	_build_lamps(root)
	_build_pier(root)
	_build_entrance_markers(root)
	_build_interactables(root)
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
	plane.size = Vector2(TERRAIN_SIZE + 24.0, TERRAIN_SIZE + 24.0)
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
	mi.name = "Sea"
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


static func _build_roads(root: Node3D) -> void:
	var main_points := _line_points(Vector2(0.0, -22.5), Vector2(0.0, 17.0), 1.5)
	var cross_points := _line_points(Vector2(-22.0, 0.0), Vector2(21.0, 0.0), 1.5)
	_road_ribbon(root, "SidewalkMain", main_points, 4.6, 0.03, Color("bdb19b"))
	_road_ribbon(root, "RoadMain", main_points, 3.4, 0.052, Color("666b70"))
	_road_ribbon(root, "SidewalkCross", cross_points, 4.2, 0.036, Color("bdb19b"))
	_road_ribbon(root, "RoadCross", cross_points, 3.1, 0.056, Color("666b70"))
	# Short harbor lane leading to the pier.
	var harbor_points := _line_points(Vector2(0.0, 16.0), Vector2(0.0, 20.0), 1.0)
	_road_ribbon(root, "SidewalkHarbor", harbor_points, 4.2, 0.03, Color("bdb19b"))
	_road_ribbon(root, "RoadHarbor", harbor_points, 3.1, 0.052, Color("666b70"))


static func _road_ribbon(root: Node3D, ribbon_name: String, points: Array, width: float, offset: float, color: Color) -> void:
	if points.size() < 2:
		return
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
		var l := p + perp * (width * 0.5)
		var r := p - perp * (width * 0.5)
		lefts.append(Vector3(l.x, height_at(l.x, l.y) + offset, l.y))
		rights.append(Vector3(r.x, height_at(r.x, r.y) + offset, r.y))
	for i in range(points.size() - 1):
		var a := lefts[i]
		var b := rights[i]
		var c := lefts[i + 1]
		var d := rights[i + 1]
		for v in [a, c, b, b, c, d]:
			st.set_color(color)
			st.add_vertex(v)
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color.WHITE
	mat.roughness = 0.95
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = ribbon_name
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


static func _build_plaza_and_fountain(root: Node3D) -> void:
	var rim := CylinderMesh.new()
	rim.top_radius = PLAZA_RADIUS + 0.3
	rim.bottom_radius = PLAZA_RADIUS + 0.35
	rim.height = 0.08
	rim.radial_segments = 36
	rim.material = _stone_material(Color("9c9079"))
	var rim_mi := MeshInstance3D.new()
	rim_mi.name = "PlazaRim"
	rim_mi.mesh = rim
	rim_mi.position = Vector3(0.0, PLAZA_Y + 0.04, 0.0)
	root.add_child(rim_mi)

	var disc := CylinderMesh.new()
	disc.top_radius = PLAZA_RADIUS
	disc.bottom_radius = PLAZA_RADIUS
	disc.height = 0.08
	disc.radial_segments = 36
	disc.material = _stone_material(Color("cfc3a8"))
	var disc_mi := MeshInstance3D.new()
	disc_mi.name = "PlazaPaving"
	disc_mi.mesh = disc
	disc_mi.position = Vector3(0.0, PLAZA_Y + 0.10, 0.0)
	root.add_child(disc_mi)

	var top_y := PLAZA_Y + 0.14
	var base := CylinderMesh.new()
	base.top_radius = 1.55
	base.bottom_radius = 1.7
	base.height = 0.42
	base.radial_segments = 24
	base.material = _stone_material(Color("a69a84"))
	var base_mi := MeshInstance3D.new()
	base_mi.name = "FountainBase"
	base_mi.mesh = base
	base_mi.position = Vector3(0.0, top_y + 0.21, 0.0)
	root.add_child(base_mi)

	var pool := CylinderMesh.new()
	pool.top_radius = 1.3
	pool.bottom_radius = 1.3
	pool.height = 0.06
	pool.radial_segments = 24
	var pool_mat := StandardMaterial3D.new()
	pool_mat.albedo_color = Color(0.22, 0.58, 0.78, 0.9)
	pool_mat.roughness = 0.1
	pool_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	pool_mat.emission_enabled = true
	pool_mat.emission = Color(0.05, 0.16, 0.22)
	pool.material = pool_mat
	var pool_mi := MeshInstance3D.new()
	pool_mi.name = "FountainWater"
	pool_mi.mesh = pool
	pool_mi.position = Vector3(0.0, top_y + 0.44, 0.0)
	root.add_child(pool_mi)

	var pillar := CylinderMesh.new()
	pillar.top_radius = 0.2
	pillar.bottom_radius = 0.32
	pillar.height = 1.25
	pillar.radial_segments = 16
	pillar.material = _stone_material(Color("b2a58d"))
	var pillar_mi := MeshInstance3D.new()
	pillar_mi.name = "FountainPillar"
	pillar_mi.mesh = pillar
	pillar_mi.position = Vector3(0.0, top_y + 0.98, 0.0)
	root.add_child(pillar_mi)

	var bowl := CylinderMesh.new()
	bowl.top_radius = 0.62
	bowl.bottom_radius = 0.3
	bowl.height = 0.2
	bowl.radial_segments = 20
	bowl.material = _stone_material(Color("b2a58d"))
	var bowl_mi := MeshInstance3D.new()
	bowl_mi.name = "FountainBowl"
	bowl_mi.mesh = bowl
	bowl_mi.position = Vector3(0.0, top_y + 1.62, 0.0)
	root.add_child(bowl_mi)

	var collision := StaticBody3D.new()
	collision.name = "FountainCollision"
	collision.position = Vector3(0.0, top_y + 0.45, 0.0)
	collision.collision_layer = LAYER_TERRAIN
	collision.collision_mask = 0
	var shape := CylinderShape3D.new()
	shape.radius = 1.55
	shape.height = 0.9
	var cs := CollisionShape3D.new()
	cs.shape = shape
	collision.add_child(cs)
	root.add_child(collision)

	var sign := Label3D.new()
	sign.name = "PlazaLabel"
	sign.text = "海风广场"
	sign.position = Vector3(0.0, top_y + 3.2, 0.0)
	_style_label(sign, 44, 0.006)
	root.add_child(sign)


static func _add_house(root: Node3D, spec: Dictionary) -> void:
	var w := float(spec["w"])
	var d := float(spec["d"])
	var body_h := float(spec["body_h"])
	var roof_h := float(spec["roof_h"])
	var yaw := float(spec.get("yaw_deg", 0))
	var house := Node3D.new()
	house.name = str(spec["name"])
	house.position = Vector3(float(spec["x"]), float(spec["y"]), float(spec["z"]))
	house.rotation_degrees = Vector3(0.0, yaw, 0.0)
	house.set_meta("heahea_building", true)
	root.add_child(house)

	var body_mat := _simple_material(spec["body_color"] as Color, 0.92)
	var roof_mat := _simple_material(spec["roof_color"] as Color, 0.86)
	var trim_color := Color("f7f0df")
	var trim_mat := _simple_material(trim_color, 0.8)
	var door_mat := _simple_material(Color("6f4d34"), 0.85)
	var glass_mat := _simple_material(Color("79b8c9"), 0.25)
	glass_mat.metallic = 0.15
	glass_mat.emission_enabled = true
	glass_mat.emission = Color(0.05, 0.12, 0.15)

	# Walls.
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(w, body_h, d)
	body_mesh.material = body_mat
	var body := MeshInstance3D.new()
	body.name = "Walls"
	body.mesh = body_mesh
	body.position = Vector3(0.0, body_h * 0.5, 0.0)
	house.add_child(body)

	# Stone foundation strip around the base.
	var foundation := BoxMesh.new()
	foundation.size = Vector3(w + 0.25, 0.28, d + 0.25)
	foundation.material = _simple_material(Color("8a806f"), 0.95)
	var foundation_mi := MeshInstance3D.new()
	foundation_mi.name = "Foundation"
	foundation_mi.mesh = foundation
	foundation_mi.position = Vector3(0.0, 0.14, 0.0)
	house.add_child(foundation_mi)

	# Two roof slabs with a ridge along local Z.
	var overhang := 0.36
	var run := w * 0.5 + overhang
	var slope_len := sqrt(run * run + roof_h * roof_h)
	var theta := atan2(roof_h, run)
	for side in [-1.0, 1.0]:
		var slab := BoxMesh.new()
		slab.size = Vector3(slope_len, 0.16, d + overhang * 2.0)
		slab.material = roof_mat
		var slab_mi := MeshInstance3D.new()
		slab_mi.name = "RoofLeft" if side < 0.0 else "RoofRight"
		slab_mi.mesh = slab
		slab_mi.position = Vector3(side * run * 0.5, body_h + roof_h * 0.5, 0.0)
		slab_mi.rotation = Vector3(0.0, 0.0, -side * theta)
		house.add_child(slab_mi)
	var ridge := BoxMesh.new()
	ridge.size = Vector3(0.16, 0.12, d + overhang * 2.0 + 0.08)
	ridge.material = _simple_material((spec["roof_color"] as Color).darkened(0.18), 0.85)
	var ridge_mi := MeshInstance3D.new()
	ridge_mi.name = "RoofRidge"
	ridge_mi.mesh = ridge
	ridge_mi.position = Vector3(0.0, body_h + roof_h + 0.02, 0.0)
	house.add_child(ridge_mi)

	# Gable end walls.
	for z_sign in [-1.0, 1.0]:
		_add_gable(house, w, d, body_h, roof_h, z_sign, body_mat)

	# Door and little awning on the front (+Z) face.
	var front_z := d * 0.5
	var door := BoxMesh.new()
	door.size = Vector3(0.95, 1.9, 0.12)
	door.material = door_mat
	var door_mi := MeshInstance3D.new()
	door_mi.name = "Door"
	door_mi.mesh = door
	door_mi.position = Vector3(0.0, 0.95, front_z + 0.08)
	house.add_child(door_mi)
	var door_frame := BoxMesh.new()
	door_frame.size = Vector3(1.16, 2.08, 0.08)
	door_frame.material = trim_mat
	var door_frame_mi := MeshInstance3D.new()
	door_frame_mi.name = "DoorFrame"
	door_frame_mi.mesh = door_frame
	door_frame_mi.position = Vector3(0.0, 1.02, front_z + 0.035)
	house.add_child(door_frame_mi)
	var knob := BoxMesh.new()
	knob.size = Vector3(0.09, 0.09, 0.08)
	knob.material = _simple_material(Color("d8ae4e"), 0.35)
	var knob_mi := MeshInstance3D.new()
	knob_mi.name = "DoorKnob"
	knob_mi.mesh = knob
	knob_mi.position = Vector3(0.32, 0.98, front_z + 0.15)
	house.add_child(knob_mi)
	var awning := BoxMesh.new()
	awning.size = Vector3(1.55, 0.1, 0.62)
	awning.material = roof_mat
	var awning_mi := MeshInstance3D.new()
	awning_mi.name = "Awning"
	awning_mi.mesh = awning
	awning_mi.position = Vector3(0.0, 2.12, front_z + 0.3)
	awning_mi.rotation = Vector3(deg_to_rad(-12.0), 0.0, 0.0)
	house.add_child(awning_mi)

	# Front windows.
	for x_sign in [-1.0, 1.0]:
		var wx: float = float(x_sign) * w * 0.28
		var wy := body_h * 0.62
		var frame := BoxMesh.new()
		frame.size = Vector3(1.12, 1.02, 0.08)
		frame.material = trim_mat
		var frame_mi := MeshInstance3D.new()
		frame_mi.name = "WindowFrame"
		frame_mi.mesh = frame
		frame_mi.position = Vector3(wx, wy, front_z + 0.04)
		house.add_child(frame_mi)
		var glass := BoxMesh.new()
		glass.size = Vector3(0.9, 0.8, 0.07)
		glass.material = glass_mat
		var glass_mi := MeshInstance3D.new()
		glass_mi.name = "Window"
		glass_mi.mesh = glass
		glass_mi.position = Vector3(wx, wy, front_z + 0.075)
		house.add_child(glass_mi)

	# One window on each side wall so the house reads well from the 45-degree camera.
	for x_sign in [-1.0, 1.0]:
		var side := BoxMesh.new()
		side.size = Vector3(0.07, 0.9, 1.0)
		side.material = glass_mat
		var side_mi := MeshInstance3D.new()
		side_mi.name = "SideWindow"
		side_mi.mesh = side
		side_mi.position = Vector3(x_sign * (w * 0.5 + 0.035), body_h * 0.62, 0.0)
		house.add_child(side_mi)

	# Chimney on some buildings.
	if int(round(yaw)) != 0 or w < 5.0:
		var chimney := BoxMesh.new()
		chimney.size = Vector3(0.42, 1.05, 0.42)
		chimney.material = _simple_material(Color("9c6a52"), 0.9)
		var chimney_mi := MeshInstance3D.new()
		chimney_mi.name = "Chimney"
		chimney_mi.mesh = chimney
		chimney_mi.position = Vector3(-w * 0.27, body_h + roof_h * 0.75, -d * 0.18)
		house.add_child(chimney_mi)

	# Building collision: blocks the player and acts as a camera occluder.
	var collider := StaticBody3D.new()
	collider.name = "BuildingCollision"
	collider.position = Vector3(0.0, (body_h + roof_h * 0.5) * 0.5, 0.0)
	collider.collision_layer = LAYER_OCCLUDER
	collider.collision_mask = 0
	collider.set_meta("usum_occluder", true)
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(w, body_h + roof_h * 0.5, d)
	var collider_shape := CollisionShape3D.new()
	collider_shape.name = "Shape"
	collider_shape.shape = box_shape
	collider.add_child(collider_shape)
	house.add_child(collider)

	# Roof-top label.
	var label_text := str(spec.get("label", ""))
	if label_text != "":
		var label := Label3D.new()
		label.name = "NameLabel"
		label.text = label_text
		label.position = Vector3(0.0, body_h + roof_h + 0.58, 0.0)
		_style_label(label, 34, 0.0058)
		house.add_child(label)


static func _add_gable(house: Node3D, w: float, d: float, body_h: float, roof_h: float, z_sign: float, mat: Material) -> void:
	var z := z_sign * (d * 0.5 + 0.01)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var a := Vector3(-w * 0.5, body_h, z)
	var b := Vector3(w * 0.5, body_h, z)
	var c := Vector3(0.0, body_h + roof_h, z)
	if z_sign > 0.0:
		for v in [a, b, c]:
			st.add_vertex(v)
	else:
		for v in [a, c, b]:
			st.add_vertex(v)
	st.generate_normals()
	var mesh: ArrayMesh = st.commit()
	var gable_mat := mat.duplicate() as StandardMaterial3D
	if gable_mat != null:
		gable_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, gable_mat)
	var mi := MeshInstance3D.new()
	mi.name = "GableFront" if z_sign > 0.0 else "GableBack"
	mi.mesh = mesh
	house.add_child(mi)


static func _add_tree(root: Node3D, spec: Dictionary) -> void:
	var x := float(spec["x"])
	var z := float(spec["z"])
	var y := height_at(x, z)
	var kind := str(spec.get("type", "broad"))
	var tree := Node3D.new()
	tree.name = "Tree_%s" % kind.capitalize()
	tree.position = Vector3(x, y, z)
	tree.rotation_degrees = Vector3(0.0, float((int(x * 37.0 + z * 17.0) % 360 + 360) % 360), 0.0)
	root.add_child(tree)

	if kind == "palm":
		var trunk_h := 3.1
		var trunk := CylinderMesh.new()
		trunk.top_radius = 0.12
		trunk.bottom_radius = 0.2
		trunk.height = trunk_h
		trunk.radial_segments = 10
		trunk.material = _simple_material(Color("8b6b48"), 0.95)
		var trunk_mi := MeshInstance3D.new()
		trunk_mi.mesh = trunk
		trunk_mi.position = Vector3(0.0, trunk_h * 0.5, 0.0)
		tree.add_child(trunk_mi)
		var leaf_mat := _simple_material(Color("3f8a4f"), 0.9)
		for i in range(7):
			var leaf := BoxMesh.new()
			leaf.size = Vector3(0.32, 0.07, 1.7)
			leaf.material = leaf_mat
			var leaf_mi := MeshInstance3D.new()
			leaf_mi.mesh = leaf
			var angle := TAU * float(i) / 7.0
			leaf_mi.position = Vector3(sin(angle) * 0.72, trunk_h + 0.02, cos(angle) * 0.72)
			leaf_mi.rotation = Vector3(deg_to_rad(-18.0), angle, 0.0)
			tree.add_child(leaf_mi)
		_add_tree_collision(tree, 0.26, 2.4)
	else:
		var trunk_h := 2.1
		var trunk := CylinderMesh.new()
		trunk.top_radius = 0.17
		trunk.bottom_radius = 0.27
		trunk.height = trunk_h
		trunk.radial_segments = 10
		trunk.material = _simple_material(Color("71543a"), 0.95)
		var trunk_mi := MeshInstance3D.new()
		trunk_mi.mesh = trunk
		trunk_mi.position = Vector3(0.0, trunk_h * 0.5, 0.0)
		tree.add_child(trunk_mi)
		var leaf_colors := [Color("4c8a42"), Color("5b9a4d"), Color("3e7d3f")]
		var offsets := [Vector3(0.0, 0.25, 0.0), Vector3(0.38, -0.05, 0.18), Vector3(-0.34, -0.02, -0.2)]
		for i in range(offsets.size()):
			var crown := SphereMesh.new()
			crown.radius = 0.95 if i == 0 else 0.72
			crown.height = 1.45 if i == 0 else 1.15
			crown.radial_segments = 10
			crown.rings = 5
			crown.material = _simple_material(leaf_colors[i], 0.9)
			var crown_mi := MeshInstance3D.new()
			crown_mi.mesh = crown
			crown_mi.position = Vector3(offsets[i].x, trunk_h + 0.9 + offsets[i].y, offsets[i].z)
			tree.add_child(crown_mi)
		_add_tree_collision(tree, 0.3, 1.5)


static func _add_tree_collision(tree: Node3D, radius: float, height: float) -> void:
	var body := StaticBody3D.new()
	body.name = "TreeCollision"
	body.position = Vector3(0.0, height * 0.5, 0.0)
	body.collision_layer = LAYER_TERRAIN
	body.collision_mask = 0
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = height
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	tree.add_child(body)


static func _build_lamps(root: Node3D) -> void:
	var positions := [
		Vector2(-2.9, -15.0), Vector2(2.9, -6.0), Vector2(-2.9, 3.4),
		Vector2(2.9, 10.5), Vector2(-2.9, 16.2), Vector2(2.9, 16.2),
	]
	for p in positions:
		var lamp := Node3D.new()
		lamp.name = "StreetLamp"
		lamp.position = Vector3(p.x, height_at(p.x, p.y), p.y)
		root.add_child(lamp)
		var post := CylinderMesh.new()
		post.top_radius = 0.055
		post.bottom_radius = 0.1
		post.height = 3.1
		post.radial_segments = 8
		post.material = _simple_material(Color("3d4448"), 0.6)
		var post_mi := MeshInstance3D.new()
		post_mi.mesh = post
		post_mi.position = Vector3(0.0, 1.55, 0.0)
		lamp.add_child(post_mi)
		var bulb := SphereMesh.new()
		bulb.radius = 0.17
		bulb.height = 0.34
		bulb.radial_segments = 10
		bulb.rings = 4
		var bulb_mat := StandardMaterial3D.new()
		bulb_mat.albedo_color = Color("ffe6a8")
		bulb_mat.emission_enabled = true
		bulb_mat.emission = Color("ffd27a")
		bulb_mat.emission_energy_multiplier = 2.2
		bulb.material = bulb_mat
		var bulb_mi := MeshInstance3D.new()
		bulb_mi.mesh = bulb
		bulb_mi.position = Vector3(0.0, 3.18, 0.0)
		lamp.add_child(bulb_mi)


static func _build_pier(root: Node3D) -> void:
	# Decorative harbor pier extending into the south-east sea (visual only:
	# the water-block rectangles stop the player at the shoreline).
	var pier := Node3D.new()
	pier.name = "HarborPier"
	pier.position = Vector3(0.0, 0.0, 18.2)
	root.add_child(pier)
	var deck := BoxMesh.new()
	deck.size = Vector3(2.6, 0.18, 11.0)
	deck.material = _simple_material(Color("9b7448"), 0.92)
	var deck_mi := MeshInstance3D.new()
	deck_mi.mesh = deck
	deck_mi.position = Vector3(0.0, 0.02, 4.5)
	pier.add_child(deck_mi)
	for i in range(5):
		for x_sign in [-1.0, 1.0]:
			var pile := CylinderMesh.new()
			pile.top_radius = 0.12
			pile.bottom_radius = 0.14
			pile.height = 1.1
			pile.radial_segments = 8
			pile.material = _simple_material(Color("6f5337"), 0.95)
			var pile_mi := MeshInstance3D.new()
			pile_mi.mesh = pile
			pile_mi.position = Vector3(x_sign * 1.25, -0.38, float(i) * 2.2)
			pier.add_child(pile_mi)
	# Small moored boat silhouette.
	var boat := BoxMesh.new()
	boat.size = Vector3(1.15, 0.35, 3.6)
	boat.material = _simple_material(Color("e9e2d2"), 0.8)
	var boat_mi := MeshInstance3D.new()
	boat_mi.mesh = boat
	boat_mi.position = Vector3(2.9, 0.1, 7.0)
	pier.add_child(boat_mi)
	var mast := CylinderMesh.new()
	mast.top_radius = 0.04
	mast.bottom_radius = 0.06
	mast.height = 2.6
	mast.radial_segments = 8
	mast.material = _simple_material(Color("6f5337"), 0.8)
	var mast_mi := MeshInstance3D.new()
	mast_mi.mesh = mast
	mast_mi.position = Vector3(2.9, 1.4, 6.6)
	pier.add_child(mast_mi)


static func _build_entrance_markers(root: Node3D) -> void:
	for raw_e in _entrances():
		var e: Dictionary = raw_e as Dictionary
		var pos: Vector3 = e.get("position", Vector3.ZERO) as Vector3
		var mi := MeshInstance3D.new()
		mi.name = "Portal_" + str(e.get("id", "entrance"))
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.8
		cyl.bottom_radius = 0.8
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


static func _build_interactables(root: Node3D) -> void:
	for raw_item in _interactables():
		_add_interactable(root, raw_item as Dictionary)


static func _interactable_color(kind: String) -> Color:
	match kind:
		"heal":
			return Color("ef8fa8")
		"shop":
			return Color("e0a13a")
		"house":
			return Color("7ab6c8")
		"sign":
			return Color("d6bb86")
		_:
			return Color("e8933a")


static func _add_interactable(root: Node3D, spec: Dictionary) -> void:
	var pos: Vector3 = spec.get("position", Vector3.ZERO) as Vector3
	var kind := str(spec.get("kind", "npc"))
	var body := StaticBody3D.new()
	body.name = "Interactable_" + kind
	body.position = pos
	body.collision_layer = LAYER_TERRAIN
	body.collision_mask = 0
	body.add_to_group("usum_npc")
	body.set_meta("npc_name", str(spec.get("name", "NPC")))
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
		cap.material = _simple_material(_interactable_color(kind), 0.8)
		var cap_mi := MeshInstance3D.new()
		cap_mi.mesh = cap
		cap_mi.position = Vector3(0.0, 0.65, 0.0)
		body.add_child(cap_mi)
		if kind == "heal" or kind == "shop":
			var ring := CylinderMesh.new()
			ring.top_radius = 0.62
			ring.bottom_radius = 0.62
			ring.height = 0.03
			var ring_mat := StandardMaterial3D.new()
			ring_mat.albedo_color = _interactable_color(kind)
			ring_mat.emission_enabled = true
			ring_mat.emission = _interactable_color(kind)
			ring_mat.emission_energy_multiplier = 0.8
			ring.material = ring_mat
			var ring_mi := MeshInstance3D.new()
			ring_mi.mesh = ring
			ring_mi.position = Vector3(0.0, 0.025, 0.0)
			ring_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			body.add_child(ring_mi)

	var label := Label3D.new()
	label.name = "NameLabel"
	label.text = str(spec.get("name", "NPC"))
	label.position = Vector3(0.0, 2.05 if kind == "sign" else 1.75, 0.0)
	_style_label(label, 30 if kind == "sign" else 34, 0.0055 if kind == "sign" else 0.006)
	body.add_child(label)


# --- Materials / labels ------------------------------------------------------

static func _simple_material(color: Color, roughness: float = 0.9) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = 0.0
	return m


static func _stone_material(color: Color) -> StandardMaterial3D:
	var m := _simple_material(color, 0.95)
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
