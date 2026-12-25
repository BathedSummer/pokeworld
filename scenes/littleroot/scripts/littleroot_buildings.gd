extends RefCounted
## Little Root landmark wrappers and town-specific set pieces.
##
## Generic timber cottages live in res://scripts/common/world/cottage_builder.gd.
## `build_cottage()` below is kept as a compatibility wrapper for existing
## callers. The laboratory, mailboxes, pond notice and Route 101 arch are
## deliberately local compositions built on the shared WorldKit primitives.

const Kit = preload("res://scripts/common/world/world_kit.gd")
const Cottage = preload("res://scripts/common/world/cottage_builder.gd")
const ROOF_SHADER := "res://scripts/common/world/shaders/roof_tiles.gdshader"


static func _lab_roof_material() -> ShaderMaterial:
	return Kit.shader_material(ROOF_SHADER, {
		"base_color": Color("bcc79b"),
		"edge_color": Color("77826a"),
		"highlight_color": Color("ebefcc"),
		"tile_density": Vector2(2.12, 2.22),
		"seam_x": 0.032,
		"seam_y": 0.040,
		"row_offset": 0.0,
		"curvature": 0.08,
		"roughness": 0.80,
	})


static func build_cottage(parent: Node3D, opts: Dictionary, font: Font = null) -> Node3D:
	## Compatibility wrapper; new maps should use CottageBuilder.build_cottage.
	return Cottage.build_cottage(parent, opts, font)


static func build_lab(parent: Node3D, center: Vector2, font: Font) -> Node3D:
	var root := Node3D.new()
	root.name = "BirchLab"
	root.position = Vector3(center.x, 0.05, center.y)
	root.set_meta("landmark_id", "birch_lab")
	root.set_meta("display_name_zh", "小田卷研究所")
	parent.add_child(root)

	# Root sits on the centre of the original collision block (cols 3..9,
	# rows 12..16): 11.2 m x 8.0 m. The roof reaches the block edge while the
	# plastered walls are deliberately inset below the broad eaves.
	var width := 10.2
	var depth := 6.2
	var wall_z := 0.55
	var wall_height := 2.72
	var front_z := depth * 0.5 + wall_z
	var door_x := 1.70
	var window_x := -2.15

	var slate := Kit.material(Color("545c67"), 0.72)
	var slate_light := Kit.material(Color("7b8891"), 0.65)
	var cream := Kit.material(Color("efe8d1"), 0.88)
	var cream_light := Kit.material(Color("fff7df"), 0.84)
	var ochre := Kit.material(Color("e4d596"), 0.88)
	var ochre_dark := Kit.material(Color("c5ae6f"), 0.88)
	var stone := Kit.material(Color("777983"), 0.92)
	var stone_light := Kit.material(Color("a3a5a8"), 0.90)
	var glass := Kit.material(Color("68c3d1"), 0.22, 0.0, Color("55bed3"), 0.24)
	var glass_deep := Kit.material(Color("347f9f"), 0.26, 0.0, Color("2d7898"), 0.10)
	var door_green := Kit.material(Color("55ad75"), 0.68)
	var door_green_dark := Kit.material(Color("2f7a58"), 0.72)
	var metal := Kit.material(Color("9ca6b6"), 0.42, 0.42)
	var metal_light := Kit.material(Color("cbd3df"), 0.34, 0.52)
	var metal_dark := Kit.material(Color("424c5e"), 0.50, 0.28)

	# foundation and walls
	Kit.add_box(root, Vector3(width + 0.40, 0.12, depth + 0.40), Vector3(0, 0.06, wall_z), stone, "Footing")
	Kit.add_box(root, Vector3(width + 0.24, 0.20, depth + 0.24), Vector3(0, 0.17, wall_z), stone_light, "Plinth")
	Kit.add_box(root, Vector3(width, wall_height, depth), Vector3(0, 0.27 + wall_height * 0.5, wall_z), cream, "LabWalls")
	Kit.add_box(root, Vector3(width + 0.06, 0.26, 0.08), Vector3(0, 0.44, front_z + 0.025), Kit.material(Color("d4c8a5"), 0.9), "Dado")
	# warm ochre accents near both ends of the facade
	for sx in [-1.0, 1.0]:
		Kit.add_box(root, Vector3(0.54, 2.36, 0.085), Vector3(sx * (width * 0.5 - 0.38), 1.62, front_z + 0.038), ochre, "OchreAccent")
		for k in 4:
			Kit.add_box(root, Vector3(0.22, 0.055, 0.03), Vector3(sx * (width * 0.5 - 0.38), 0.72 + float(k) * 0.56, front_z + 0.09), ochre_dark, "OchreSpeck", Vector3.ZERO, false)
	# corner pilasters and second-floor belt
	for sx in [-1.0, 1.0]:
		Kit.add_box(root, Vector3(0.26, wall_height + 0.10, 0.27), Vector3(sx * (width * 0.5 - 0.06), 0.27 + wall_height * 0.5, front_z - 0.04), slate_light, "CornerPilaster")
	Kit.add_box(root, Vector3(width + 0.12, 0.16, 0.16), Vector3(0, 2.93, front_z + 0.04), slate, "HeaderBeam")
	# narrow vertical pilasters beside the door and window
	for x in [door_x + 0.95, window_x - 1.98, window_x + 1.98]:
		Kit.add_box(root, Vector3(0.15, wall_height - 0.10, 0.11), Vector3(x, 0.30 + (wall_height - 0.10) * 0.5, front_z + 0.04), slate_light, "FacadeStrip")

	# --- broad grey-green roof, eave slab, ridge ---
	Kit.add_box(root, Vector3(width + 0.96, 0.14, depth + 1.58), Vector3(0, 2.99, 0.16), Kit.material(Color("dadbc6"), 0.86), "EaveTrim")
	var eave_base_y := 3.03
	var bottom := Vector2(width + 1.02, depth + 1.72)
	var top := Vector2(width - 1.30, depth - 2.40)
	var roof_h := 0.78
	Kit.add_truncated_hip_roof(root, "LabRoof", Vector3(0, eave_base_y, 0), bottom, top, roof_h, _lab_roof_material())
	var roof_top_y := eave_base_y + roof_h
	Kit.add_box(root, Vector3(top.x * 0.90, 0.13, 0.34), Vector3(0, roof_top_y + 0.035, -0.10), Kit.material(Color("d7dac1"), 0.82), "RoofCrown")
	Kit.add_box(root, Vector3(top.x * 0.90, 0.055, 0.40), Vector3(0, roof_top_y + 0.115, -0.10), Kit.material(Color("8d9878"), 0.80), "RoofCrownInlay")

	# --- cylindrical roof ventilator ---
	var vent := Node3D.new()
	vent.name = "RoofVentilator"
	vent.position = Vector3(-2.25, roof_top_y - 0.015, -1.22)
	root.add_child(vent)
	Kit.add_cylinder(vent, 1.03, 1.00, 0.13, Vector3(0, 0.06, 0), metal_dark, "VentCollar", 28)
	Kit.add_cylinder(vent, 0.94, 0.86, 0.50, Vector3(0, 0.36, 0), metal, "VentStack", 28)
	Kit.add_torus(vent, 0.57, 0.94, Vector3(0, 0.615, 0), metal_light, "VentRim", Vector3.ZERO, 28, 8)
	Kit.add_cylinder(vent, 0.68, 0.68, 0.10, Vector3(0, 0.565, 0), metal_dark, "VentWell", 28)
	for i in 6:
		var angle := TAU * float(i) / 6.0
		var blade := Kit.add_box(vent, Vector3(0.48, 0.055, 0.15), Vector3(cos(angle) * 0.39, 0.655, sin(angle) * 0.39), metal_light, "FanBlade%d" % i, Vector3(0, -rad_to_deg(angle), 12))
		blade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	Kit.add_cylinder(vent, 0.20, 0.17, 0.10, Vector3(0, 0.70, 0), slate_light, "FanHub", 18)

	# --- wide observation window (west/left half) ---
	var win_y := 1.86
	var win_w := 3.55
	var win_h := 1.18
	Kit.add_box(root, Vector3(win_w + 0.32, win_h + 0.30, 0.17), Vector3(window_x, win_y, front_z + 0.06), slate, "WindowSurround")
	Kit.add_box(root, Vector3(win_w + 0.14, win_h + 0.14, 0.13), Vector3(window_x, win_y, front_z + 0.12), cream_light, "WindowFrame")
	# three distinct panes with blue glass and deep teal interior reflections
	var pane_w := (win_w - 0.12) / 3.0
	for i in 3:
		var px := window_x - win_w * 0.5 + pane_w * 0.5 + float(i) * (pane_w + 0.04)
		Kit.add_box(root, Vector3(pane_w, win_h, 0.11), Vector3(px, win_y, front_z + 0.17), glass, "WindowPane%d" % i)
		Kit.add_box(root, Vector3(pane_w * 0.78, 0.09, 0.03), Vector3(px, win_y + 0.38, front_z + 0.235), Kit.material(Color("c4f5f0"), 0.22, 0.0, Color("b4f1ed"), 0.35), "PaneHighlight", Vector3(0, 0, 20), false)
		Kit.add_box(root, Vector3(pane_w * 0.70, win_h * 0.28, 0.03), Vector3(px, win_y - 0.35, front_z + 0.23), glass_deep, "PaneDepth", Vector3.ZERO, false)
	Kit.add_box(root, Vector3(win_w + 0.46, 0.15, 0.28), Vector3(window_x, win_y - win_h * 0.5 - 0.20, front_z + 0.16), slate_light, "WindowSill")
	Kit.add_box(root, Vector3(win_w + 0.34, 0.12, 0.22), Vector3(window_x, win_y + win_h * 0.5 + 0.17, front_z + 0.14), slate_light, "WindowLintel")

	# --- green entrance doors (east/right half) ---
	var door_h := 2.18
	var door_w := 1.52
	var door_center_y := 0.27 + door_h * 0.5
	Kit.add_box(root, Vector3(door_w + 0.40, door_h + 0.30, 0.19), Vector3(door_x, door_center_y + 0.03, front_z + 0.065), slate, "DoorSurround")
	Kit.add_box(root, Vector3(door_w + 0.16, door_h + 0.12, 0.13), Vector3(door_x, door_center_y, front_z + 0.125), door_green_dark, "DoorLeafFrame")
	Kit.add_box(root, Vector3(door_w, door_h, 0.115), Vector3(door_x, door_center_y, front_z + 0.16), door_green, "DoorLeaves")
	Kit.add_box(root, Vector3(0.055, door_h - 0.08, 0.10), Vector3(door_x, door_center_y, front_z + 0.228), door_green_dark, "DoorCentreMullion")
	# tall cyan vision slit + lower panels
	Kit.add_box(root, Vector3(0.30, 1.18, 0.09), Vector3(door_x + 0.17, door_center_y + 0.18, front_z + 0.228), glass, "DoorGlass")
	Kit.add_box(root, Vector3(0.34, 0.075, 0.115), Vector3(door_x + 0.17, door_center_y + 0.79, front_z + 0.24), Kit.material(Color("d2f4e7"), 0.3, 0.0, Color("c2f0df"), 0.20), "GlassHighlight", Vector3.ZERO, false)
	for side in [-1.0, 1.0]:
		Kit.add_box(root, Vector3(0.52, 0.46, 0.05), Vector3(door_x + side * 0.34, door_center_y - 0.62, front_z + 0.222), door_green_dark, "DoorLowerPanel")
		Kit.add_box(root, Vector3(0.38, 0.31, 0.035), Vector3(door_x + side * 0.34, door_center_y - 0.62, front_z + 0.252), Kit.material(Color("6bc28d"), 0.65), "DoorInset")
		Kit.add_box(root, Vector3(0.07, 0.45, 0.11), Vector3(door_x + side * 0.15, door_center_y - 0.03, front_z + 0.255), Kit.material(Color("d5d8cd"), 0.33, 0.6), "DoorHandle")
	# small access mat
	Kit.add_box(root, Vector3(1.90, 0.028, 0.60), Vector3(door_x, 0.018, front_z + 0.56), Kit.material(Color("8f9b8a"), 0.94), "DoorMat", Vector3.ZERO, false)

	# --- entrance lantern ---
	Kit.add_box(root, Vector3(0.20, 0.12, 0.24), Vector3(door_x, 2.86, front_z + 0.18), slate, "LampHousing")
	Kit.add_box(root, Vector3(0.28, 0.12, 0.28), Vector3(door_x, 2.75, front_z + 0.22), Kit.material(Color("e5f8ff"), 0.35, 0.0, Color("a8e8f2"), 1.15), "LampGlow")
	var lab_lamp := OmniLight3D.new()
	lab_lamp.name = "EntranceLight"
	lab_lamp.position = Vector3(door_x, 2.50, front_z + 0.72)
	lab_lamp.light_color = Color("b8eff5")
	lab_lamp.light_energy = 0.48
	lab_lamp.omni_range = 3.3
	lab_lamp.omni_attenuation = 1.45
	lab_lamp.shadow_enabled = false
	root.add_child(lab_lamp)

	# --- institutional plaque, tilted like an eave-mounted nameboard ---
	# It sits just in front of the gutter line; -20° turns the face toward the
	# isometric camera while keeping it visually attached to the roof edge.
	Kit.add_capsule_like_plaque(root, Vector3(door_x, 2.56, front_z + 0.45), "小田卷研究所", font, 3.85, 0.72, Color("e7eedc"), Color("344b4e"), "LabPlaque", Vector3(-20.0, 0.0, 0.0))

	# --- collision ---
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = 1
	body.collision_mask = 1
	root.add_child(body)
	Kit.add_static_box(body, Vector3(11.20, 3.45, 7.98), Vector3(0, 1.725, 0.0), "LabBodyShape")
	return root


static func build_mailbox(parent: Node3D, node_name: String, world_pos: Vector2, accent: Color, display_text: String) -> Node3D:
	var root := Node3D.new()
	root.name = node_name
	root.position = Vector3(world_pos.x, 0.05, world_pos.y)
	root.set_meta("landmark_id", "mailbox")
	root.set_meta("display_name_zh", display_text)
	parent.add_child(root)
	var post_mat := Kit.material(Color("7b5a45"), 0.86)
	var body_mat := Kit.material(Color("eef1ef"), 0.48)
	var roof_mat := Kit.material(Color("aab4c2"), 0.50, 0.1)
	var base_mat := Kit.material(Color("646871"), 0.9)
	var accent_mat := Kit.material(accent, 0.55)
	var white := Kit.material(Color("fbfbf3"), 0.5)
	Kit.add_cylinder(root, 0.25, 0.21, 0.15, Vector3(0, 0.075, 0), base_mat, "Footing", 12)
	Kit.add_box(root, Vector3(0.18, 0.96, 0.18), Vector3(0, 0.55, 0), post_mat, "Post")
	Kit.add_box(root, Vector3(0.72, 0.47, 0.42), Vector3(0, 1.10, 0), body_mat, "Box")
	Kit.add_cylinder(root, 0.235, 0.235, 0.73, Vector3(0, 1.335, 0), roof_mat, "DomedTop", 18, Vector3(0, 0, 90))
	# emblem on the front face: colored plate + white roundel + stripe
	Kit.add_box(root, Vector3(0.50, 0.27, 0.045), Vector3(0, 1.12, 0.228), accent_mat, "EmblemPlate")
	var roundel := Kit.add_cylinder(root, 0.095, 0.095, 0.035, Vector3(0, 1.13, 0.262), white, "EmblemPop", 16, Vector3(90, 0, 0))
	roundel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	Kit.add_box(root, Vector3(0.34, 0.045, 0.03), Vector3(0, 0.99, 0.258), white, "EmblemStripe", Vector3.ZERO, false)
	# little flag
	Kit.add_box(root, Vector3(0.05, 0.36, 0.05), Vector3(0.40, 1.25, 0), post_mat, "FlagPole")
	Kit.add_box(root, Vector3(0.22, 0.15, 0.045), Vector3(0.51, 1.38, 0), accent_mat, "Flag")
	var body := StaticBody3D.new()
	body.name = "Collision"
	root.add_child(body)
	Kit.add_static_box(body, Vector3(0.82, 1.62, 0.62), Vector3(0, 0.81, 0), "MailboxShape")
	return root


static func build_notice_sign(parent: Node3D, node_name: String, world_pos: Vector2, title: String, subtitle: String, font: Font, accent: Color = Color("4e9fbe")) -> Node3D:
	var root := Node3D.new()
	root.name = node_name
	root.position = Vector3(world_pos.x, 0.05, world_pos.y)
	root.set_meta("landmark_id", "notice_sign")
	root.set_meta("display_name_zh", title)
	parent.add_child(root)
	var wood := Kit.material(Color("7e5d48"), 0.86)
	var wood_light := Kit.material(Color("b28d5c"), 0.82)
	var board := Kit.material(Color("fff0c9"), 0.82)
	var frame := Kit.material(Color("4e4148"), 0.78)
	var ink := Kit.material(Color("4e4148"), 0.70)
	var accent_mat := Kit.material(accent, 0.58)
	Kit.add_cylinder(root, 0.25, 0.22, 0.13, Vector3(0, 0.065, 0), Kit.material(Color("8d8e87"), 0.92), "Footing", 10)
	Kit.add_box(root, Vector3(0.18, 1.58, 0.18), Vector3(0, 0.84, 0), wood, "Post")
	Kit.add_box(root, Vector3(0.22, 0.10, 0.22), Vector3(0, 1.66, 0), wood_light, "PostCap")
	# A generous face so the three title glyphs remain readable at runtime.
	Kit.add_box(root, Vector3(2.34, 1.04, 0.13), Vector3(0, 1.25, 0.08), frame, "BoardFrame")
	Kit.add_box(root, Vector3(2.20, 0.90, 0.10), Vector3(0, 1.25, 0.135), board, "BoardFace")
	# little roof cap over the sign
	Kit.add_truncated_hip_roof(root, "SignRoof", Vector3(0, 1.84, 0.09), Vector2(2.54, 0.56), Vector2(1.26, 0.14), 0.19, Kit.material(Color("8fb5b0"), 0.8))
	Kit.add_label_3d(root, title, Vector3(0, 1.24, 0.195), 0.0099, Color("463b43"), font, 64, "Title", 0)
	Kit.add_box(root, Vector3(0.38, 0.055, 0.03), Vector3(-0.38, 1.57, 0.195), accent_mat, "WaveA", Vector3(0, 0, 6), false)
	Kit.add_box(root, Vector3(0.24, 0.055, 0.03), Vector3(0.30, 1.57, 0.195), accent_mat, "WaveB", Vector3(0, 0, -6), false)
	# tiny painted pond ripple motif
	Kit.add_box(root, Vector3(0.24, 0.035, 0.025), Vector3(-0.25, 1.585, 0.198), accent_mat, "Ripple1", Vector3.ZERO, false)
	Kit.add_box(root, Vector3(0.16, 0.035, 0.025), Vector3(0.18, 1.585, 0.198), accent_mat, "Ripple2", Vector3.ZERO, false)
	var body := StaticBody3D.new()
	body.name = "Collision"
	root.add_child(body)
	Kit.add_static_box(body, Vector3(0.95, 1.9, 0.55), Vector3(0, 0.95, 0.05), "NoticeShape")
	return root


static func build_route_arch(parent: Node3D, center_x: float, z: float, font: Font) -> Node3D:
	var root := Node3D.new()
	root.name = "Route101Gate"
	root.position = Vector3(center_x, 0.05, z)
	root.set_meta("landmark_id", "route_101_gate")
	root.set_meta("display_name_zh", "101号道路")
	parent.add_child(root)
	var wood := Kit.material(Color("805c43"), 0.85)
	var wood_light := Kit.material(Color("d3aa69"), 0.80)
	var wood_dark := Kit.material(Color("5e4138"), 0.82)
	var board := Kit.material(Color("fff0c8"), 0.80)
	var ink := Color("493b3f")
	# Posts, base stones, cross beams
	for sx in [-1.0, 1.0]:
		Kit.add_box(root, Vector3(0.27, 3.02, 0.27), Vector3(sx * 1.78, 1.51, 0), wood, "ArchPost")
		Kit.add_box(root, Vector3(0.42, 0.26, 0.42), Vector3(sx * 1.78, 0.13, 0), Kit.material(Color("8c8b85"), 0.92), "PostFoot")
		Kit.add_box(root, Vector3(0.39, 0.13, 0.39), Vector3(sx * 1.78, 3.04, 0), wood_light, "PostCap")
		# diagonal braces under beam
		Kit.add_box(root, Vector3(0.68, 0.13, 0.18), Vector3(sx * 1.48, 2.62, 0), wood_dark, "EaveBrace", Vector3(0, 0, sx * 42.0))
	Kit.add_box(root, Vector3(4.32, 0.24, 0.30), Vector3(0, 2.92, 0), wood_dark, "TopBeam")
	Kit.add_box(root, Vector3(4.56, 0.10, 0.42), Vector3(0, 3.07, 0), wood_light, "TopCap")
	# Hanging sign board. Only the large Chinese destination is lettered:
	# at the fixed camera distance a second micro-font line was unreadable.
	Kit.add_box(root, Vector3(3.92, 1.08, 0.14), Vector3(0, 2.24, 0.12), wood_dark, "SignFrame")
	Kit.add_box(root, Vector3(3.76, 0.94, 0.11), Vector3(0, 2.24, 0.185), board, "SignFace")
	Kit.add_label_3d(root, "101号道路", Vector3(0, 2.24, 0.248), 0.0103, ink, font, 64, "RouteZh")
	# tiny lanterns on each post
	for sx in [-1.0, 1.0]:
		Kit.add_box(root, Vector3(0.20, 0.25, 0.20), Vector3(sx * 1.78, 2.50, 0.18), Kit.material(Color("ffe1a0"), 0.35, 0.0, Color("ffc56d"), 1.15), "ArchLantern")
		Kit.add_box(root, Vector3(0.27, 0.07, 0.27), Vector3(sx * 1.78, 2.65, 0.18), wood_dark, "ArchLanternCap")
	var body := StaticBody3D.new()
	body.name = "Collision"
	root.add_child(body)
	Kit.add_static_box(body, Vector3(0.36, 3.0, 0.36), Vector3(-1.78, 1.5, 0), "PostWest")
	Kit.add_static_box(body, Vector3(0.36, 3.0, 0.36), Vector3(1.78, 1.5, 0), "PostEast")
	return root
