extends RefCounted
## Built-in procedural placeholder maps for the USUM 2.5D world (G1-3 / G1-4).
##
## Everything here is generated from code (BoxMesh / CapsuleMesh / StaticBody3D):
## no ROM data and no extracted assets are involved. Tests, the world entry and
## the map loader read the layout from descriptor() so the numbers live in one
## place.
##
## Layers used by the world:
##   1 = terrain / walkable collision      2 = occluders (also solid for the player)
##   4 = player (CharacterBody3D)          8 = free

const HeaheaCity := preload("res://gdscript/usum/usum_heahea_city.gd")
const Route1 := preload("res://gdscript/usum/usum_route_1.gd")

const MAP_A := "placeholder_a"
const MAP_B := "placeholder_b"
const DEFAULT_MAP := MAP_A

const LAYER_TERRAIN := 1
const LAYER_OCCLUDER := 2
const LAYER_PLAYER := 4

const GROUND_SIZE := 30.0
const BOUNDS_RECT := Rect2(-14.5, -14.5, 29.0, 29.0)

# --- Map A features (all positions are feet-level world coordinates) ---------
const STEP_HEIGHT := 0.25
const STEP_SIZE := Vector3(2.0, 0.25, 2.0)
const STEP_CENTER := Vector3(3.0, 0.125, 0.0)      # body centre -> top at y = 0.25

const RAMP_X := -4.5
const RAMP_WIDTH := 3.0
const RAMP_BOTTOM_Z := -2.0
const RAMP_TOP_Z := -7.0
const RAMP_TOP_Y := 1.0
const RAMP_THICKNESS := 0.3

const PLATFORM_CENTER := Vector3(-4.5, 0.5, -9.0)   # box centre -> top at y = 1.0
const PLATFORM_SIZE := Vector3(4.0, 1.0, 4.0)

const BUILDING_A_CENTER := Vector3(7.0, 3.0, -7.0)
const BUILDING_A_SIZE := Vector3(4.0, 6.0, 4.0)
const BUILDING_B_CENTER := Vector3(-9.0, 2.0, -6.0)
const BUILDING_B_SIZE := Vector3(3.0, 4.0, 3.0)

const WATER_A_RECT := Rect2(-4.0, 4.0, 4.0, 4.0)

const SPAWN_A := Vector3(2.0, 0.0, 7.0)
const SPAWN_B := Vector3(0.0, 0.0, 0.0)
const PORTAL_A_TO_B := Vector3(12.5, 0.0, 0.0)
const PORTAL_B_TO_A := Vector3(-12.5, 0.0, 0.0)
const ARRIVAL_A := Vector3(9.0, 0.0, 0.0)
const ARRIVAL_B := Vector3(-9.0, 0.0, 0.0)
const ENTER_RADIUS := 0.8
const PRELOAD_RADIUS := 3.0

const NPC_A_POS := Vector3(4.5, 0.0, 3.5)
const NPC_A_NAME := "占位NPC·阿明"
const NPC_A_DIALOGUE := "（占位对话）欢迎来到占位地图 A！等导入管线跑通，这里会换成真正的阿罗拉。"
const TRIGGER_A_POS := Vector3(-8.0, 0.0, 8.0)
const TRIGGER_A_RADIUS := 1.2
const TRIGGER_A_TEXT := "（占位触发）草丛沙沙作响……以后这里会触发一场遭遇战。"

# --- Map B features ----------------------------------------------------------
const B1_CENTER := Vector3(-6.0, 3.0, -8.0)
const B1_SIZE := Vector3(4.0, 6.0, 4.0)
const B2_CENTER := Vector3(8.0, 2.0, -6.0)
const B2_SIZE := Vector3(3.0, 4.0, 3.0)
const WATER_B_RECT := Rect2(2.0, 2.0, 4.0, 4.0)
const NPC_B_POS := Vector3(3.0, 0.0, -2.5)
const NPC_B_NAME := "占位NPC·小夏"
const NPC_B_DIALOGUE := "（占位对话）这里是占位地图 B。穿过西边的连接点就能回到 A。"
const TRIGGER_B_POS := Vector3(-8.0, 0.0, 6.5)
const TRIGGER_B_RADIUS := 1.2
const TRIGGER_B_TEXT := "（占位触发）东岸镇的风里有海盐味……"


static func has(map_id: String) -> bool:
	return map_id == MAP_A or map_id == MAP_B or HeaheaCity.has(map_id) or Route1.has(map_id)


static func _patch_target_spawn(desc: Dictionary, target_map_id: String, target_spawn: Vector3) -> void:
	for raw_e in (desc.get("entrances", []) as Array):
		var e: Dictionary = raw_e as Dictionary
		if str(e.get("map_id", "")) == target_map_id:
			e["target_spawn"] = target_spawn
			e["has_target_spawn"] = true


static func descriptor(map_id: String) -> Dictionary:
	if HeaheaCity.has(map_id):
		var city_desc := HeaheaCity.descriptor()
		_patch_target_spawn(city_desc, Route1.MAP_ID, Route1.arrival_from_city())
		return city_desc
	if Route1.has(map_id):
		var route_desc := Route1.descriptor()
		_patch_target_spawn(route_desc, HeaheaCity.MAP_ID, HeaheaCity.arrival_from_route())
		return route_desc
	if map_id == MAP_B:
		return {
			"map_id": MAP_B,
			"requested_map_id": MAP_B,
			"display_name": "占位地图·东岸镇",
			"source": "placeholder",
			"spawn": SPAWN_B,
			"bounds": BOUNDS_RECT,
			"water": [WATER_B_RECT],
			"neighbors": [MAP_A],
			"entrances": [{
				"id": "to_placeholder_a",
				"map_id": MAP_A,
				"position": PORTAL_B_TO_A,
				"enter_radius": ENTER_RADIUS,
				"preload_radius": PRELOAD_RADIUS,
				"target_spawn": ARRIVAL_A,
				"has_target_spawn": true,
				"label": "前往占位地图 A",
			}],
			"npc": {
				"name": NPC_B_NAME,
				"position": NPC_B_POS,
				"dialogue": NPC_B_DIALOGUE,
			},
			"trigger": {
				"position": TRIGGER_B_POS,
				"radius": TRIGGER_B_RADIUS,
				"text": TRIGGER_B_TEXT,
			},
			"path": "",
		}
	return {
		"map_id": MAP_A,
		"requested_map_id": MAP_A,
		"display_name": "占位地图·起始镇",
		"source": "placeholder",
		"spawn": SPAWN_A,
		"bounds": BOUNDS_RECT,
		"water": [WATER_A_RECT],
		"neighbors": [MAP_B],
		"entrances": [{
			"id": "to_placeholder_b",
			"map_id": MAP_B,
			"position": PORTAL_A_TO_B,
			"enter_radius": ENTER_RADIUS,
			"preload_radius": PRELOAD_RADIUS,
			"target_spawn": ARRIVAL_B,
			"has_target_spawn": true,
			"label": "前往占位地图 B",
		}],
		"npc": {
			"name": NPC_A_NAME,
			"position": NPC_A_POS,
			"dialogue": NPC_A_DIALOGUE,
		},
		"trigger": {
			"position": TRIGGER_A_POS,
			"radius": TRIGGER_A_RADIUS,
			"text": TRIGGER_A_TEXT,
		},
		"path": "",
	}


static func ramp_angle() -> float:
	return atan2(RAMP_TOP_Y, RAMP_BOTTOM_Z - RAMP_TOP_Z)


static func ramp_length() -> float:
	var span := RAMP_BOTTOM_Z - RAMP_TOP_Z
	return sqrt(span * span + RAMP_TOP_Y * RAMP_TOP_Y)


## Centre of the tilted ramp box so its top face runs from (z = RAMP_BOTTOM_Z,
## y = 0) up to (z = RAMP_TOP_Z, y = RAMP_TOP_Y).
static func ramp_center() -> Vector3:
	var theta := ramp_angle()
	var normal := Vector3(0.0, cos(theta), sin(theta))
	var mid := Vector3(RAMP_X, RAMP_TOP_Y * 0.5, (RAMP_BOTTOM_Z + RAMP_TOP_Z) * 0.5)
	return mid - normal * (RAMP_THICKNESS * 0.5)


static func build(desc: Dictionary) -> Node3D:
	var map_id := str(desc.get("map_id", MAP_A))
	if HeaheaCity.has(map_id):
		return HeaheaCity.build(desc)
	if Route1.has(map_id):
		return Route1.build(desc)
	var is_b := map_id == MAP_B
	var root := Node3D.new()
	root.name = "Map_" + map_id
	root.set_meta("usum_map_id", map_id)

	var ground_color := Color("6aa6c9") if is_b else Color("5fae62")
	_add_static_box(root, "Ground", Vector3(0.0, -0.5, 0.0), Vector3(GROUND_SIZE, 1.0, GROUND_SIZE), Vector3.ZERO, ground_color, LAYER_TERRAIN, false)

	if is_b:
		_add_static_box(root, "Building_B1", B1_CENTER, B1_SIZE, Vector3.ZERO, Color("d8c6a2"), LAYER_OCCLUDER, true)
		_add_static_box(root, "Building_B2", B2_CENTER, B2_SIZE, Vector3.ZERO, Color("c9a27a"), LAYER_OCCLUDER, true)
	else:
		_add_static_box(root, "Ramp", ramp_center(), Vector3(RAMP_WIDTH, RAMP_THICKNESS, ramp_length()), Vector3(ramp_angle(), 0.0, 0.0), Color("b08a5a"), LAYER_TERRAIN, false)
		_add_static_box(root, "Platform", PLATFORM_CENTER, PLATFORM_SIZE, Vector3.ZERO, Color("9c8a6a"), LAYER_TERRAIN, false)
		_add_static_box(root, "Step", STEP_CENTER, STEP_SIZE, Vector3.ZERO, Color("a8a8a8"), LAYER_TERRAIN, false)
		_add_static_box(root, "Building_A", BUILDING_A_CENTER, BUILDING_A_SIZE, Vector3.ZERO, Color("e2d3b3"), LAYER_OCCLUDER, true)
		_add_static_box(root, "Building_B", BUILDING_B_CENTER, BUILDING_B_SIZE, Vector3.ZERO, Color("c9a27a"), LAYER_OCCLUDER, true)

	var water_rects: Array = desc.get("water", [])
	for i in range(water_rects.size()):
		_add_water(root, "Water_%d" % i, water_rects[i] as Rect2)

	var entrances: Array = desc.get("entrances", [])
	for e in entrances:
		_add_portal_marker(root, e as Dictionary)

	var npc: Dictionary = desc.get("npc", {})
	if not npc.is_empty():
		_add_npc(root, npc)

	var trigger: Dictionary = desc.get("trigger", {})
	if not trigger.is_empty():
		_add_trigger(root, trigger)

	return root


static func _make_material(color: Color, emission: Color = Color(0.0, 0.0, 0.0), alpha: float = 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(color.r, color.g, color.b, alpha)
	m.roughness = 0.9
	m.metallic = 0.0
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if emission != Color(0.0, 0.0, 0.0):
		m.emission_enabled = true
		m.emission = emission
		m.emission_energy_multiplier = 1.4
	return m


static func _add_static_box(parent: Node3D, node_name: String, center: Vector3, size: Vector3, rot: Vector3, color: Color, layer: int, occluder: bool) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = node_name
	body.position = center
	body.rotation = rot
	body.collision_layer = layer
	body.collision_mask = 0
	if occluder:
		body.set_meta("usum_occluder", true)
	var shape := BoxShape3D.new()
	shape.size = size
	var cs := CollisionShape3D.new()
	cs.name = "Shape"
	cs.shape = shape
	body.add_child(cs)
	var box := BoxMesh.new()
	box.size = size
	box.material = _make_material(color)
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = box
	body.add_child(mi)
	parent.add_child(body)
	return body


static func _add_water(parent: Node3D, node_name: String, rect: Rect2) -> void:
	# Visual only: water blocking is data-driven through the walkable/descriptor rects.
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var box := BoxMesh.new()
	box.size = Vector3(rect.size.x, 0.06, rect.size.y)
	box.material = _make_material(Color(0.15, 0.45, 0.85), Color(0.0, 0.0, 0.0), 0.55)
	mi.mesh = box
	mi.position = Vector3(rect.position.x + rect.size.x * 0.5, 0.03, rect.position.y + rect.size.y * 0.5)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


static func _add_portal_marker(parent: Node3D, entrance: Dictionary) -> void:
	var pos: Vector3 = entrance.get("position", Vector3.ZERO)
	var mi := MeshInstance3D.new()
	mi.name = "Portal_" + str(entrance.get("id", "entrance"))
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.45
	cyl.bottom_radius = 0.45
	cyl.height = 0.06
	cyl.material = _make_material(Color(0.25, 0.9, 0.95), Color(0.2, 0.8, 0.9), 0.85)
	mi.mesh = cyl
	mi.position = Vector3(pos.x, 0.04, pos.z)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


static func _add_npc(parent: Node3D, npc: Dictionary) -> void:
	var npc_name := str(npc.get("name", "NPC"))
	var pos: Vector3 = npc.get("position", Vector3.ZERO)
	var body := StaticBody3D.new()
	body.name = "NPC"
	body.position = pos
	body.collision_layer = LAYER_TERRAIN
	body.collision_mask = 0
	body.add_to_group("usum_npc")
	body.set_meta("npc_name", npc_name)
	body.set_meta("dialogue", str(npc.get("dialogue", "")))

	var shape := CapsuleShape3D.new()
	shape.radius = 0.3
	shape.height = 1.3
	var cs := CollisionShape3D.new()
	cs.name = "Shape"
	cs.shape = shape
	cs.position = Vector3(0.0, 0.65, 0.0)
	body.add_child(cs)

	var cap := CapsuleMesh.new()
	cap.radius = 0.3
	cap.height = 1.3
	cap.material = _make_material(Color("e8933a"))
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = cap
	mi.position = Vector3(0.0, 0.65, 0.0)
	body.add_child(mi)

	var label := Label3D.new()
	label.name = "NameLabel"
	label.text = npc_name
	label.position = Vector3(0.0, 1.75, 0.0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 40
	label.pixel_size = 0.008
	label.outline_size = 10
	label.no_depth_test = true
	label.font = make_ui_font()
	body.add_child(label)

	parent.add_child(body)


static func _add_trigger(parent: Node3D, trigger: Dictionary) -> void:
	var pos: Vector3 = trigger.get("position", Vector3.ZERO)
	var radius := float(trigger.get("radius", 1.2))
	var area := Area3D.new()
	area.name = "Trigger"
	area.position = pos
	area.collision_layer = 0
	area.collision_mask = LAYER_PLAYER
	area.monitoring = true
	area.monitorable = false
	area.add_to_group("usum_trigger")
	area.set_meta("dialogue", str(trigger.get("text", "")))

	var shape := SphereShape3D.new()
	shape.radius = radius
	var cs := CollisionShape3D.new()
	cs.name = "Shape"
	cs.shape = shape
	cs.position = Vector3(0.0, 0.8, 0.0)
	area.add_child(cs)

	var mi := MeshInstance3D.new()
	mi.name = "Ring"
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = 0.03
	cyl.material = _make_material(Color(1.0, 0.85, 0.2), Color(0.9, 0.7, 0.1), 0.45)
	mi.mesh = cyl
	mi.position = Vector3(0.0, 0.025, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	area.add_child(mi)

	parent.add_child(area)


## System font with CJK fallbacks for UI / Label3D text (no font assets are shipped).
static func make_ui_font() -> SystemFont:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei", "Noto Sans CJK SC", "PingFang SC", "WenQuanYi Micro Hei", "sans-serif"])
	return font
