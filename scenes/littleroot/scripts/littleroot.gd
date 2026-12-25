class_name LittlerootTown
extends Node3D
## Little Root Town — M1 explorable diorama.
##
## Reusable entry: instance `res://scenes/littleroot/littleroot.tscn` under
## `PokemonWorldMain.WorldRoot`.  All geometry is assembled deterministically
## in `_ready()` from blueprints that follow t2's 20x20 metatile map.
## World convention: one reference cell = 1.6 m, ground top = GROUND_Y.
## World x+ = east, z+ = south.  The reference PNG's top-left maps to
## world (-16, -16).

const Kit = preload("res://scripts/common/world/world_kit.gd")
const GroundBuilder = preload("res://scripts/common/world/ground_builder.gd")
const TreeBuilder = preload("res://scripts/common/world/tree_builder.gd")
const FlowerPatchBuilder = preload("res://scripts/common/world/flower_patch_builder.gd")
const CottageBuilder = preload("res://scripts/common/world/cottage_builder.gd")
const Buildings = preload("res://scenes/littleroot/scripts/littleroot_buildings.gd")
const Nature = preload("res://scenes/littleroot/scripts/littleroot_nature.gd")
const Occluders = preload("res://scenes/littleroot/scripts/littleroot_occluders.gd")

const CELL := 1.6
const MAP_LEFT := -16.0
const MAP_TOP := -16.0
const GROUND_Y := 0.04
const SPAWN_POINT := Vector3(0.75, 0.10, 1.15)
const TOWN_NAME_ZH := "未白镇"
const POND_CENTER := Vector2(7.45, 7.45)

const ART_GROUND := "res://scenes/littleroot/art/littleroot_ground.png"
const ART_GRASS_TILE := "res://scenes/littleroot/art/littleroot_grass_tile.png"
const WATER_SHADER := "res://scenes/littleroot/shaders/pond_water.gdshader"

var _font: Font
var _landmarks: Node3D
var _vegetation: Node3D
var _trees: Node3D
var _flowers: Node3D
var _signs: Node3D
var _bounds: StaticBody3D
var _ground: StaticBody3D
var _pond: Node3D
var _route_gate: Node3D
var _player_home: Node3D
var _rival_home: Node3D
var _birch_lab: Node3D
var _water_surface: MeshInstance3D
var _hud_layer: CanvasLayer
var _badge_panel: PanelContainer
var _prompt_panel: PanelContainer
var _prompt_label: Label
var _spots: Array[Dictionary] = []
var _prompt_text: String = ""
var _prompt_alpha: float = 0.0
var _welcome_left: float = 5.2
var _tree_counter: int = 0
var _flower_counter: int = 0
var _built: bool = false


func _ready() -> void:
	_ensure_built()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	_font = _make_font()
	_landmarks = Node3D.new()
	_landmarks.name = "Landmarks"
	add_child(_landmarks)
	_vegetation = Node3D.new()
	_vegetation.name = "Vegetation"
	add_child(_vegetation)
	_trees = Node3D.new()
	_trees.name = "Trees"
	_vegetation.add_child(_trees)
	_flowers = Node3D.new()
	_flowers.name = "Flowers"
	_vegetation.add_child(_flowers)
	_signs = Node3D.new()
	_signs.name = "Signs"
	add_child(_signs)

	_build_terrain()
	_build_landmarks()
	_build_pond()
	_build_vegetation()
	_build_bounds()
	_register_spots()
	_build_hud()
	# Foreground cutaway: hides only the building/arch/tree visuals that would
	# otherwise cover the player silhouette from the fixed isometric camera.
	var occluders := Occluders.new()
	occluders.name = "ForegroundOccluders"
	add_child(occluders)


func _make_font() -> Font:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei UI", "Microsoft YaHei", "SimHei", "Noto Sans CJK SC", "Segoe UI", "Arial"])
	font.font_weight = 650
	font.allow_system_fallback = true
	font.multichannel_signed_distance_field = true
	return font


# ---------------------------------------------------------------------------
# Static game-play API
# ---------------------------------------------------------------------------

func get_spawn_point() -> Vector3:
	return SPAWN_POINT


func get_landmark_nodes() -> Dictionary:
	_ensure_built()
	return {
		"player_home": _player_home,
		"rival_home": _rival_home,
		"birch_lab": _birch_lab,
		"pond": _pond,
		"route_101_gate": _route_gate,
	}


func get_tree_count() -> int:
	return _tree_counter


func get_flower_patch_count() -> int:
	return _flower_counter


func get_pond_center() -> Vector2:
	return POND_CENTER


func get_interaction_spots() -> Array[Dictionary]:
	return _spots.duplicate(true)


func world_to_cell(world_pos: Vector3) -> Vector2i:
	return Vector2i(int(floor((world_pos.x - MAP_LEFT) / CELL)), int(floor((world_pos.z - MAP_TOP) / CELL)))


func cell_to_world_center(col: int, row: int) -> Vector3:
	return Vector3(MAP_LEFT + (float(col) + 0.5) * CELL, GROUND_Y, MAP_TOP + (float(row) + 0.5) * CELL)


# ---------------------------------------------------------------------------
# Terrain: atlas-textured town square over a seamlessly tiled grass apron
# ---------------------------------------------------------------------------

func _build_terrain() -> void:
	var ground := GroundBuilder.build_collision(self, {
		"name": "TownGround",
		"shape_name": "GroundCollision",
		"size": Vector2(120.0, 120.0),
		"top_y": GROUND_Y,
		"thickness": 1.0,
	})
	_ground = ground

	var terrain_visuals := Node3D.new()
	terrain_visuals.name = "TerrainVisuals"
	add_child(terrain_visuals)

	# Outer apron: the very same plain grass tile repeated, so the reference
	# square blends into a wider meadow under the surrounding forest wall.
	GroundBuilder.add_tiled_surface(terrain_visuals, ART_GRASS_TILE, {
		"name": "GrassApron",
		"size": Vector2(120.0, 120.0),
		"y": GROUND_Y - 0.008,
		"tile_size": 1.6,
		"uv_repeat": Vector2(75.0, 75.0),
		"roughness": 0.96,
		"metallic_specular": 0.06,
		"texture_filter": BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC,
	})

	# Town atlas ground: grass + hand-painted paths/plaza, all original M1 art
	# generated from the plain GBA grass tile and palette.
	if not ResourceLoader.exists(ART_GROUND):
		push_error("LittlerootTown: missing ground texture " + ART_GROUND)
	GroundBuilder.add_atlas_surface(terrain_visuals, ART_GROUND, {
		"name": "GroundAtlas",
		"size": Vector2(32.0, 32.0),
		"y": GROUND_Y,
		"roughness": 0.94,
		"metallic_specular": 0.08,
		"texture_filter": BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC,
	})

	_build_route_extension(terrain_visuals)


func _build_route_extension(parent: Node3D) -> void:
	# Visual continuation of the north path beyond the map edge. It leads
	# under the Route 101 arch and into the forest; the playable boundary still
	# ends at z = -16 (this milestone implements town only).
	var ext := Node3D.new()
	ext.name = "Route101PathExtension"
	parent.add_child(ext)
	var sand := Kit.material(Color("e4cda0"), 0.94)
	var border := Kit.material(Color("b5996d"), 0.95)
	var edge_light := Kit.material(Color("eddcb6"), 0.94)
	var y_fill := GROUND_Y - 0.0015
	var y_edge := GROUND_Y - 0.0010
	var fill_mesh := PlaneMesh.new()
	fill_mesh.size = Vector2(1.52, 12.6)
	var fill := Kit.add_mesh(ext, fill_mesh, Vector3(1.6, y_fill, -22.45), sand, "PathFill")
	fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for sx in [-1.0, 1.0]:
		var bm := PlaneMesh.new()
		bm.size = Vector2(0.15, 12.6)
		var b := Kit.add_mesh(ext, bm, Vector3(1.6 + sx * 0.83, y_edge, -22.45), border, "PathBorder")
		b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var em := PlaneMesh.new()
		em.size = Vector2(0.045, 12.6)
		var e := Kit.add_mesh(ext, em, Vector3(1.6 + sx * 0.665, y_edge + 0.0008, -22.45), edge_light, "PathInlay")
		e.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# soft-edged crossing cap so the extension meets the painted town path
	var cap_mesh := PlaneMesh.new()
	cap_mesh.size = Vector2(1.86, 0.55)
	var cap := Kit.add_mesh(ext, cap_mesh, Vector3(1.6, y_edge + 0.0004, -16.12), edge_light, "PathJoin")
	cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# ---------------------------------------------------------------------------
# Landmark buildings and signage
# ---------------------------------------------------------------------------

func _build_landmarks() -> void:
	_player_home = CottageBuilder.build_cottage(_landmarks, {
		"node_name": "PlayerHome",
		"id": "player_home",
		"name_zh": "自己的家",
		"center": Vector2(-8.8, -4.9),
		"door_x": 1.65,
		"window_x": -1.42,
		"knob_side": -1.0,
		"accent": Color("e26767"),
		"plaque": "自己的家",
	}, _font)

	_rival_home = CottageBuilder.build_cottage(_landmarks, {
		"node_name": "RivalHome",
		"id": "rival_home",
		"name_zh": "邻居家",
		"center": Vector2(8.8, -4.9),
		"door_x": -1.65,
		"window_x": 1.42,
		"knob_side": 1.0,
		"accent": Color("5f9ddb"),
		"plaque": "邻居家",
	}, _font)

	# Root is centred on the original collision rectangle (cols 3..9, rows 12..16).
	_birch_lab = Buildings.build_lab(_landmarks, Vector2(-5.6, 7.2), _font)
	_birch_lab.set_meta("display_name_zh", "小田卷研究所")

	# Mailbox-like map signs from the reference (cols 7/12 row 8, col 6 row 17).
	Buildings.build_mailbox(_signs, "HomeMailbox", Vector2(-4.0, -2.4), Color("e26767"), "自己家的信箱")
	Buildings.build_mailbox(_signs, "RivalMailbox", Vector2(4.0, -2.4), Color("5f9ddb"), "邻居家的信箱")
	Buildings.build_mailbox(_signs, "LabMailbox", Vector2(-5.6, 12.0), Color("e26767"), "小田卷研究所的信箱")
	# Standalone reference sign at col 15, row 13 — repurposed as the pond notice.
	Buildings.build_notice_sign(_signs, "PondNotice", Vector2(8.8, 5.6), "小池塘", "SCENIC POND · M1", _font, Color("3f9cbb"))
	# North exit arch into Route 101.  It stands just in front of the north tree
	# row (z=-14.4): if placed beyond that row, the tall flanking crowns overlap
	# both ends of the sign from the fixed south-facing camera.
	_route_gate = Buildings.build_route_arch(_signs, 1.6, -13.05, _font)


func _build_pond() -> void:
	var water_mat := Kit.shader_material(WATER_SHADER, {
		"deep_color": Color("1b7894"),
		"shallow_color": Color("4bbcc9"),
		"highlight_color": Color("d3f4e7"),
		"foam_color": Color("edfbf3"),
		"wave_speed": 0.9,
		"ripple_contrast": 0.36,
	})
	_pond = Nature.build_pond(self, POND_CENTER, water_mat)
	_water_surface = _pond.get_node_or_null("WaterSurface") as MeshInstance3D


# ---------------------------------------------------------------------------
# Trees, blossoms and the surrounding forest wall (from border.bin's tree motif)
# ---------------------------------------------------------------------------

func _add_tree(x: float, z: float, scale: float, variant: int, collision_radius: float = 1.02, has_collision: bool = true, color_shift: int = -1) -> void:
	var idx := _tree_counter
	_tree_counter += 1
	if color_shift < 0:
		color_shift = 0
		if idx % 7 == 3:
			color_shift = 1
		elif idx % 11 == 5:
			color_shift = 2
	TreeBuilder.build_tree(_trees, idx, Vector2(x, z), scale, variant, collision_radius, has_collision, color_shift)


func _build_vegetation() -> void:
	# --- 1. Trees explicitly present in the 20x20 reference layout ---
	# North edge: five west trees, the two-cell Route 101 opening, four east trees.
	var top_x := [-14.4, -11.2, -8.0, -4.8, -1.6, 4.8, 8.0, 11.2, 14.4]
	for i in top_x.size():
		_add_tree(float(top_x[i]), -14.4, 1.045 + 0.025 * float(i % 2), i % 4, 1.04, true)
	# Upper side trees on the west and east edges (cols 0-1 / 18-19, rows 2-3).
	_add_tree(-14.4, -11.2, 1.015, 1, 1.02, true)
	_add_tree(14.4, -11.2, 1.02, 2, 1.02, true)
	# Lower east-edge tree (cols 18-19, rows 15-16).
	_add_tree(14.4, 9.6, 1.01, 3, 1.02, true)
	# Bottom corner trees (rows 17-18: cols 0-1 and cols 16-19).
	_add_tree(-14.4, 12.8, 1.04, 0, 1.04, true)
	# Keep this reference corner tree a little more compact so the tall
	# foreground crown does not occlude the pond further up the meadow.
	_add_tree(11.2, 12.8, 0.83, 2, 0.88, true)
	_add_tree(14.4, 12.8, 1.045, 1, 1.04, true)

	# --- 2. Reference border.bin repeats the same 2x2 tree metatiles around
	# the map.  Recreated here as a thick outer forest ring, visual only; the
	# invisible town bounds do the blocking so trees beyond the map are safe.
	var ring_z := [-13.4, -10.4, -7.4, -4.4, -1.4, 1.6, 4.6, 7.6, 10.6, 13.4, 15.9]
	for i in ring_z.size():
		_add_tree(-17.55, float(ring_z[i]), 1.08 + 0.035 * float(i % 3) - 0.03, (i + 1) % 4, 1.0, false)
		_add_tree(17.55, float(ring_z[i]), 1.08 + 0.03 * float((i + 2) % 3) - 0.03, (i + 2) % 4, 1.0, false)
	# North backdrop behind the playable north row; the gap stays open for Route 101.
	var north_x := [-17.6, -14.4, -11.2, -8.0, -4.8, -1.6, 4.8, 8.0, 11.2, 14.4, 17.6]
	for i in north_x.size():
		_add_tree(float(north_x[i]), -17.8, 1.09 + 0.03 * float(i % 2), (i + 3) % 4, 1.0, false)
	# Route 101 corridor trees flanking the extended path.
	for i in 3:
		var cz := -20.25 - float(i) * 2.9
		_add_tree(-0.72 - 0.10 * float(i), cz, 1.05 + 0.03 * float(i), (i + 1) % 4, 1.0, false)
		_add_tree(3.92 + 0.10 * float(i), cz, 1.05 + 0.03 * float((i + 2) % 3), (i + 2) % 4, 1.0, false)
	# South foreground forest (matches the row-19 tree crowns peeking into frame).
	for i in 13:
		var sx := -17.6 + float(i) * 2.933
		_add_tree(sx, 17.75 + 0.22 * sin(float(i) * 1.7), 1.085 + 0.03 * float(i % 3), (i + 1) % 4, 1.0, false)
	# Second, deeper outer flank for wide 16:9 framing.
	var far_z := [-14.8, -11.6, -8.4, -5.2, -2.0, 1.2, 4.4, 7.6, 10.8, 14.0, 17.0]
	for i in far_z.size():
		_add_tree(-20.95, float(far_z[i]) + 0.25 * sin(float(i) * 2.2), 1.13 + 0.04 * float(i % 3), (i + 2) % 4, 1.0, false, 0 if i % 4 != 1 else 1)
		_add_tree(20.95, float(far_z[i]) + 0.25 * cos(float(i) * 1.8), 1.13 + 0.035 * float(i % 3), (i + 1) % 4, 1.0, false, 0 if i % 5 != 2 else 1)

	# --- 2b. Deep backdrop forest ---
	# The camera is free to follow the player to every corner of the 32 m
	# clearing (ortho width ~48 m), so two detail rings alone exposed the
	# repeating grass apron at the south/north and far-west/east screen edges.
	# These visual-only tiers sit outside the collision bounds and continue the
	# same rounded canopy language as the reference trees.  Deterministic
	# jitter avoids a mechanical grid without introducing runtime randomness.
	var deep_south_z := [20.65, 23.72, 26.79, 29.86, 32.93]
	for row in deep_south_z.size():
		for col in 17:
			var fx := -27.4 + float(col) * 3.425 + 0.34 * sin(float(col) * 2.3 + float(row) * 1.7)
			var fz := float(deep_south_z[row]) + 0.30 * sin(float(col) * 1.9 + float(row) * 1.3)
			var fs := 1.115 + 0.05 * sin(float(col) * 2.1 + float(row) * 1.1)
			_add_tree(fx, fz, fs, (col * 3 + row) % 4, 1.0, false)

	var deep_north_z := [-21.25, -24.35, -27.45, -30.55, -33.65]
	for row in deep_north_z.size():
		for col in 17:
			var fx := -27.4 + float(col) * 3.425 + 0.32 * sin(float(col) * 1.8 + float(row) * 2.0)
			# keep the Route 101 sightline open between the corridor trees
			if fx > -2.6 and fx < 5.9:
				continue
			var fz := float(deep_north_z[row]) + 0.28 * cos(float(col) * 2.2 + float(row) * 1.4)
			var fs := 1.11 + 0.05 * sin(float(col) * 1.7 + float(row) * 1.5)
			_add_tree(fx, fz, fs, (col * 2 + row) % 4, 1.0, false)

	# Far west/east columns fill the sideways panning exposed at both homes,
	# the lab forecourt and the pond.  The two outermost columns stretch a
	# little further north/south so the clearing reads as a full forest bowl.
	var deep_flank := [
		{"x": -24.40, "sgn": -1.0}, {"x": 24.40, "sgn": 1.0},
		{"x": -27.65, "sgn": 1.0}, {"x": 27.65, "sgn": -1.0},
		{"x": -30.90, "sgn": -1.0}, {"x": 30.90, "sgn": 1.0},
	]
	var flank_z := [-19.8, -16.5, -13.2, -9.9, -6.6, -3.3, 0.0, 3.3, 6.6, 9.9, 13.2, 16.5, 19.8, 23.1, 26.4]
	for fi in deep_flank.size():
		var info: Dictionary = deep_flank[fi]
		for zi in flank_z.size():
			# inner columns hand over to the south rows at z≈20; the two
			# outermost columns keep going to hide far corners at 16:9.
			if fi < 4 and zi >= 12:
				continue
			var fx: float = float(info["x"]) + 0.26 * sin(float(zi) * 1.75 + float(fi) * 0.9)
			var fz: float = float(flank_z[zi]) + 0.38 * sin(float(fi) * 1.7 + float(zi) * 2.15) + 0.22 * float(info["sgn"])
			var fs := 1.12 + 0.05 * sin(float(zi) * 1.6 + float(fi) * 1.37)
			_add_tree(fx, fz, fs, (fi + zi * 3) % 4, 1.0, false)

	# --- 3. Flower clusters, exactly on the reference flower tiles (IDs 3,4,513).
	var flower_cells := [
		Vector2i(19, 7), Vector2i(0, 8), Vector2i(18, 8),
		Vector2i(1, 9), Vector2i(5, 9), Vector2i(14, 9), Vector2i(19, 9),
		Vector2i(0, 10), Vector2i(3, 10), Vector2i(16, 10), Vector2i(18, 10),
		Vector2i(3, 17), Vector2i(4, 17), Vector2i(5, 17), Vector2i(7, 17),
		Vector2i(3, 18), Vector2i(4, 18), Vector2i(5, 18),
	]
	for i in flower_cells.size():
		var c: Vector2i = flower_cells[i]
		var w := cell_to_world_center(c.x, c.y)
		var garden := c.y >= 17
		var style := 2 if garden else (i % 3)
		var count := 3 if garden else 2
		var patch := FlowerPatchBuilder.build_flower_patch(_flowers, _flower_counter, Vector2(w.x, w.z), style, count)
		# a few cells get one extra blossom for a lusher reference look
		if not garden and i % 4 == 0:
			var extra := FlowerPatchBuilder.build_flower_patch(patch, _flower_counter + 100, Vector2(0.19, -0.10), (style + 1) % 3, 1)
			extra.scale = Vector3.ONE * 0.86
		_flower_counter += 1


# ---------------------------------------------------------------------------
# Collision boundaries: invisible town perimeter inside the forest wall
# ---------------------------------------------------------------------------

func _build_bounds() -> void:
	_bounds = StaticBody3D.new()
	_bounds.name = "TownBounds"
	_bounds.collision_layer = 1
	_bounds.collision_mask = 1
	add_child(_bounds)
	# Inner faces sit exactly at x/z = ±16.0.  The player capsule (r=0.4) stops
	# with its centre at ±15.6, still on the grass and inside the forest ring.
	Kit.add_static_box(_bounds, Vector3(64.0, 6.0, 2.0), Vector3(0.0, 3.04, -17.0), "NorthBoundary")
	Kit.add_static_box(_bounds, Vector3(64.0, 6.0, 2.0), Vector3(0.0, 3.04, 17.0), "SouthBoundary")
	Kit.add_static_box(_bounds, Vector3(2.0, 6.0, 64.0), Vector3(-17.0, 3.04, 0.0), "WestBoundary")
	Kit.add_static_box(_bounds, Vector3(2.0, 6.0, 64.0), Vector3(17.0, 3.04, 0.0), "EastBoundary")


# ---------------------------------------------------------------------------
# Contextual exploration hints
# ---------------------------------------------------------------------------

func _register_spots() -> void:
	_spots.clear()
	# [world xz, trigger radius, zh hint]
	_spots.append({"pos": Vector2(-7.15, -1.15), "radius": 1.55, "text": "自己的家 · 橙瓦屋檐下是温暖的门廊（室内将于后续阶段开放）"})
	_spots.append({"pos": Vector2(7.15, -1.15), "radius": 1.55, "text": "邻居家 · 门口的鲜花刚刚浇过水（后续阶段开放室内）"})
	_spots.append({"pos": Vector2(-3.9, 11.72), "radius": 1.7, "text": "小田卷研究所 · 灰绿大屋顶下是宝可梦研究的大门（后续开放室内）"})
	_spots.append({"pos": POND_CENTER, "radius": 3.05, "text": "小镇池塘 · 荷叶与芦苇在微风中摇曳（M1 景观扩展）"})
	_spots.append({"pos": Vector2(8.8, 6.15), "radius": 1.35, "text": "告示牌 · 「小池塘：请在岸边观赏，不要踏入水面哦。」"})
	_spots.append({"pos": Vector2(1.6, -14.15), "radius": 2.15, "text": "101 号道路 · 北侧出口（通往宝可梦世界的旅程后续开放）"})
	_spots.append({"pos": Vector2(-4.0, -2.4), "radius": 1.15, "text": "自己家的信箱 · 里面有一封来自宝可梦学校的信"})
	_spots.append({"pos": Vector2(4.0, -2.4), "radius": 1.15, "text": "邻居家的信箱 · 蓝色的小旗被风吹得轻轻摆动"})
	_spots.append({"pos": Vector2(-5.6, 12.0), "radius": 1.15, "text": "研究所的信箱 · 塞着鼓鼓囊囊的宝可梦图鉴宣传单"})


func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.name = "TownHUD"
	_hud_layer.layer = 4
	add_child(_hud_layer)

	# ---- top-right town badge ----
	var badge := PanelContainer.new()
	badge.name = "TownBadge"
	badge.anchor_left = 1.0
	badge.anchor_right = 1.0
	badge.offset_left = -350.0
	badge.offset_right = -22.0
	badge.offset_top = 16.0
	badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var badge_style := StyleBoxFlat.new()
	badge_style.bg_color = Color(0.075, 0.235, 0.205, 0.88)
	badge_style.border_color = Color(0.96, 0.86, 0.64, 0.94)
	badge_style.set_border_width_all(1)
	badge_style.border_width_bottom = 3
	badge_style.corner_radius_top_left = 16
	badge_style.corner_radius_top_right = 16
	badge_style.corner_radius_bottom_left = 16
	badge_style.corner_radius_bottom_right = 16
	badge_style.content_margin_left = 20.0
	badge_style.content_margin_right = 20.0
	badge_style.content_margin_top = 10.0
	badge_style.content_margin_bottom = 10.0
	badge_style.shadow_color = Color(0, 0, 0, 0.24)
	badge_style.shadow_size = 6
	badge_style.shadow_offset = Vector2(0, 3)
	badge.add_theme_stylebox_override("panel", badge_style)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_layer.add_child(badge)
	_badge_panel = badge

	var badge_box := VBoxContainer.new()
	badge_box.name = "BadgeBox"
	badge_box.add_theme_constant_override("separation", 0)
	badge_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_child(badge_box)

	var title_row := HBoxContainer.new()
	title_row.name = "TitleRow"
	title_row.add_theme_constant_override("separation", 10)
	title_row.alignment = BoxContainer.ALIGNMENT_END
	title_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge_box.add_child(title_row)
	var leaf := Label.new()
	leaf.name = "TownMark"
	leaf.text = "✦"
	leaf.add_theme_font_override("font", _font)
	leaf.add_theme_font_size_override("font_size", 22)
	leaf.add_theme_color_override("font_color", Color("ffd27a"))
	leaf.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_child(leaf)
	var title := Label.new()
	title.name = "TownTitleZh"
	title.text = "未白镇"
	title.add_theme_font_override("font", _font)
	title.add_theme_font_size_override("font_size", 31)
	title.add_theme_color_override("font_color", Color("fff6dd"))
	title.add_theme_color_override("font_outline_color", Color(0.03, 0.13, 0.11, 0.8))
	title.add_theme_constant_override("outline_size", 3)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_child(title)
	var sub := Label.new()
	sub.name = "TownSubtitle"
	sub.text = "LITTLEROOT TOWN  ·  丰缘地区  ·  M1"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	sub.add_theme_font_override("font", _font)
	sub.add_theme_font_size_override("font_size", 13)
	sub.add_theme_color_override("font_color", Color(0.87, 0.93, 0.81, 0.96))
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge_box.add_child(sub)

	# ---- bottom contextual prompt ----
	var prompt := PanelContainer.new()
	prompt.name = "PromptPanel"
	prompt.anchor_left = 0.5
	prompt.anchor_right = 0.5
	prompt.anchor_top = 1.0
	prompt.anchor_bottom = 1.0
	prompt.offset_left = -390.0
	prompt.offset_right = 390.0
	prompt.offset_top = -76.0
	prompt.offset_bottom = -22.0
	prompt.grow_horizontal = Control.GROW_DIRECTION_BOTH
	prompt.grow_vertical = Control.GROW_DIRECTION_BEGIN
	prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var prompt_style := StyleBoxFlat.new()
	prompt_style.bg_color = Color(0.065, 0.185, 0.165, 0.90)
	prompt_style.border_color = Color(0.95, 0.84, 0.60, 0.62)
	prompt_style.border_width_left = 1
	prompt_style.border_width_right = 1
	prompt_style.border_width_top = 1
	prompt_style.border_width_bottom = 3
	prompt_style.corner_radius_top_left = 14
	prompt_style.corner_radius_top_right = 14
	prompt_style.corner_radius_bottom_left = 14
	prompt_style.corner_radius_bottom_right = 14
	prompt_style.content_margin_left = 26.0
	prompt_style.content_margin_right = 26.0
	prompt_style.content_margin_top = 10.0
	prompt_style.content_margin_bottom = 10.0
	prompt_style.shadow_color = Color(0, 0, 0, 0.25)
	prompt_style.shadow_size = 8
	prompt_style.shadow_offset = Vector2(0, 3)
	prompt.add_theme_stylebox_override("panel", prompt_style)
	prompt.modulate.a = 0.0
	_hud_layer.add_child(prompt)
	_prompt_panel = prompt

	_prompt_label = Label.new()
	_prompt_label.name = "PromptLabel"
	_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_prompt_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_prompt_label.add_theme_font_override("font", _font)
	_prompt_label.add_theme_font_size_override("font_size", 19)
	_prompt_label.add_theme_color_override("font_color", Color("fff4d6"))
	_prompt_label.add_theme_color_override("font_outline_color", Color(0.02, 0.10, 0.09, 0.75))
	_prompt_label.add_theme_constant_override("outline_size", 2)
	_prompt_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prompt.add_child(_prompt_label)
	# Keep the fixed top-left control hint readable against the busy diorama.
	var main_hud := get_node_or_null("../../HUD/HelpLabel") as Label
	if main_hud != null:
		main_hud.add_theme_font_override("font", _font)
		main_hud.add_theme_color_override("font_color", Color("fff8e6"))
		main_hud.add_theme_color_override("font_outline_color", Color(0.04, 0.16, 0.14, 0.92))
		main_hud.add_theme_constant_override("outline_size", 6)
		main_hud.text = "WASD / 方向键：移动     Shift：奔跑"


func _process(delta: float) -> void:
	if not _built or _prompt_panel == null or _prompt_label == null:
		return
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player == null:
		player = get_node_or_null("../../Player") as Node3D
	var desired := ""
	if player != null:
		var p2 := Vector2(player.global_position.x, player.global_position.z)
		var best := INF
		for spot in _spots:
			var d := p2.distance_to(spot["pos"])
			if d <= float(spot["radius"]) and d < best:
				best = d
				desired = String(spot["text"])
		if desired == "" and _welcome_left > 0.0:
			desired = "欢迎来到未白镇 · 沿着暖色石板小径，去拜访两栋小屋和小田卷研究所吧"
			_welcome_left -= delta
	if desired != _prompt_text:
		_prompt_text = desired
		if desired != "":
			_prompt_label.text = desired
	var target_alpha := 1.0 if _prompt_text != "" else 0.0
	_prompt_alpha = move_toward(_prompt_alpha, target_alpha, delta * 3.6)
	_prompt_panel.modulate.a = _prompt_alpha
	if _water_surface != null and _water_surface.material_override is ShaderMaterial:
		# The ripple motion itself runs on GPU TIME; nothing to update on CPU.
		pass
