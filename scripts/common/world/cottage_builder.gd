class_name CottageBuilder
extends RefCounted
## Reusable low-poly timber cottage with a layered truncated-hip roof.
##
## The default options reproduce the M1 Little Root terracotta cottage. Other
## maps can change footprint, wall/plinth/roof proportions, material colors or
## supply complete Material overrides, door/window placement, plaque text and
## collision settings. The output is a self-contained Node3D; callers decide
## where to add it and what metadata it carries.

const Kit = preload("res://scripts/common/world/world_kit.gd")
const DEFAULT_ROOF_SHADER := "res://scripts/common/world/shaders/roof_tiles.gdshader"


static func _as_color(value: Variant, fallback: Color) -> Color:
	if value is Color:
		return value as Color
	if value is String or value is StringName:
		return Color(String(value))
	return fallback


static func _mat(materials: Dictionary, colors: Dictionary, key: String, fallback_color: Color, roughness: float = 0.86, metallic: float = 0.0, emission_color: Color = Color(0, 0, 0), emission_energy: float = 0.0) -> Material:
	if materials.has(key) and materials[key] is Material:
		return materials[key] as Material
	var color: Color = fallback_color
	if colors.has(key):
		color = _as_color(colors[key], fallback_color)
	return Kit.material(color, roughness, metallic, emission_color, emission_energy)


static func _default_roof_params(lighter: bool) -> Dictionary:
	return {
		"base_color": Color("f5a04a") if lighter else Color("ec9545"),
		"edge_color": Color("a55b39"),
		"highlight_color": Color("ffe09a"),
		"tile_density": Vector2(2.65, 2.05),
		"seam_x": 0.058,
		"seam_y": 0.155,
		"row_offset": 0.5,
		"curvature": 0.24,
		"roughness": 0.84,
	}


static func _make_roof_material(options: Dictionary, material_key: String, params_key: String, lighter: bool) -> Material:
	var explicit: Variant = options.get(material_key, null)
	if explicit is Material:
		return explicit as Material
	var params := _default_roof_params(lighter)
	var overrides: Dictionary = options.get(params_key, {})
	for key in overrides.keys():
		params[key] = overrides[key]
	return Kit.shader_material(String(options.get("roof_shader", DEFAULT_ROOF_SHADER)), params)


static func _build_window(
	parent: Node3D,
	center: Vector3,
	width: float,
	height: float,
	frame_mat: Material,
	glass_mat: Material,
	mullion_mat: Material,
	materials: Dictionary,
	colors: Dictionary,
	node_name: String,
	rows: int = 2,
	cols: int = 2
) -> Node3D:
	var window := Node3D.new()
	window.name = node_name
	window.position = center
	parent.add_child(window)
	Kit.add_box(window, Vector3(width + 0.24, height + 0.24, 0.14), Vector3.ZERO, frame_mat, "Frame")
	Kit.add_box(window, Vector3(width, height, 0.12), Vector3(0, 0, 0.045), glass_mat, "Glass")
	for c in range(1, cols):
		var x := -width * 0.5 + width * float(c) / float(cols)
		Kit.add_box(window, Vector3(0.085, height, 0.12), Vector3(x, 0, 0.10), mullion_mat, "VBar%d" % c)
	for r in range(1, rows):
		var y := -height * 0.5 + height * float(r) / float(rows)
		Kit.add_box(window, Vector3(width, 0.075, 0.12), Vector3(0, y, 0.10), mullion_mat, "HBar%d" % r)
	# soft sky reflections in the top-left panes
	var pane_w := width / float(maxi(cols, 1))
	var pane_h := height / float(maxi(rows, 1))
	var shine_mat := _mat(materials, colors, "window_shine", Color("dcf7f3"), 0.25, 0.0, Color("bceef1"), 0.38)
	Kit.add_box(window, Vector3(pane_w * 0.38, 0.045, 0.02), Vector3(-width * 0.5 + pane_w * 0.42, height * 0.5 - pane_h * 0.32, 0.115), shine_mat, "ShineA", Vector3(0, 0, 24), false)
	Kit.add_box(window, Vector3(pane_w * 0.22, 0.04, 0.02), Vector3(width * 0.5 - pane_w * 0.38, -height * 0.5 + pane_h * 0.30, 0.115), shine_mat, "ShineB", Vector3(0, 0, 24), false)
	return window


static func build_cottage(parent: Node3D, opts: Dictionary = {}, font: Font = null) -> Node3D:
	## Build and attach a cottage under `parent` (normally a landmarks Node3D).
	##
	## Common options (all optional except where noted):
	##   node_name, id/landmark_id, name_zh/display_name_zh, center (Vector2 XZ), ground_y
	##   width (8.0), depth (5.8), wall_height (2.35), plinth_h (0.22)
	##   door_x, window_x, knob_side, window_rows/cols
	##   roof_lower_height (.72), roof_upper_height (1.17), roof_ridge_depth (.24)
	##   roof_lower_params / roof_upper_params (shader uniform overrides)
	##   roof_lower_material / roof_upper_material (complete Material override)
	##   roof_shader (defaults to the shared roof_tiles shader)
	##   colors (semantic key -> Color/hex) and materials (semantic key -> Material)
	##   plaque (String, omitted/empty disables the nameplate), plaque_width,
	##   plaque_height, plaque_y, plaque_z, plaque_tilt_degrees,
	##   plaque_background, plaque_ink
	##   with_flower_box (true), with_lantern (true)
	##   collision (true), collision_height, collision_shape_name, collision_layer/mask
	var node_name := String(opts.get("node_name", "Cottage"))
	var center: Vector2 = opts.get("center", Vector2.ZERO)
	var ground_y := float(opts.get("ground_y", 0.05))
	var width := maxf(float(opts.get("width", 8.0)), 2.6)
	var depth := maxf(float(opts.get("depth", 5.8)), 2.4)
	var wall_height := maxf(float(opts.get("wall_height", 2.35)), 1.8)
	var plinth_h := maxf(float(opts.get("plinth_h", 0.22)), 0.02)
	var front_z := depth * 0.5
	var door_x := float(opts.get("door_x", width * 0.2))
	var window_x := float(opts.get("window_x", -width * 0.2))
	var knob_side := float(opts.get("knob_side", 1.0))
	var plaque_text := String(opts.get("plaque", ""))
	var materials: Dictionary = opts.get("materials", {})
	var colors: Dictionary = opts.get("colors", {})

	var root := Node3D.new()
	root.name = node_name
	root.position = Vector3(center.x, ground_y, center.y)
	root.set_meta("landmark_id", String(opts.get("id", opts.get("landmark_id", node_name))))
	root.set_meta("display_name_zh", String(opts.get("name_zh", opts.get("display_name_zh", plaque_text if plaque_text != "" else node_name))))
	root.set_meta("kind", "cottage")
	parent.add_child(root)

	# Derived heights keep the facade, plinth, eaves and layered roof coherent
	# when footprint/wall/plinth options change.
	var base_y := 0.06 + plinth_h + 0.06
	var wall_top := base_y + wall_height
	var eave_y := wall_top - 0.11
	var lower_base_y := wall_top - 0.08

	var wood_dark := _mat(materials, colors, "wood_dark", Color("8b6848"), 0.84)
	var wood_mid := _mat(materials, colors, "wood_mid", Color("b38b58"), 0.80)
	var wood_door := _mat(materials, colors, "wood_door", Color("b97a43"), 0.72)
	var wood_door_dark := _mat(materials, colors, "wood_door_dark", Color("8f5b34"), 0.76)
	var cream := _mat(materials, colors, "cream", Color("f3ead0"), 0.90)
	var cream_light := _mat(materials, colors, "cream_light", Color("fff5dd"), 0.86)
	var stone := _mat(materials, colors, "stone", Color("7a7478"), 0.92)
	var stone_light := _mat(materials, colors, "stone_light", Color("a8a29b"), 0.92)
	var frame_dark := _mat(materials, colors, "frame_dark", Color("4f424a"), 0.72)
	var mullion := _mat(materials, colors, "mullion", Color("66545a"), 0.72)
	var window_glass := _mat(materials, colors, "window_glass", Color("67bfd0"), 0.22, 0.0, Color("53bfd6"), 0.24)
	var window_frame := _mat(materials, colors, "window_frame", Color("f5e8bd"), 0.78)
	var accent_leaf := _mat(materials, colors, "accent_leaf", Color("3b9a5a"), 0.85)
	var accent_leaf_light := _mat(materials, colors, "accent_leaf_light", Color("63c56d"), 0.82)
	var gold := _mat(materials, colors, "gold", Color("f2c65e"), 0.32, 0.55, Color("ffc85a"), 0.12)

	# --- foundation / masonry plinth ---
	Kit.add_box(root, Vector3(width + 0.36, 0.10, depth + 0.36), Vector3(0, 0.05, 0), stone, "Footing")
	Kit.add_box(root, Vector3(width + 0.24, plinth_h, depth + 0.24), Vector3(0, plinth_h * 0.5 + 0.06, 0), stone_light, "Plinth")
	Kit.add_box(root, Vector3(width + 0.10, 0.10, depth + 0.10), Vector3(0, 0.06 + plinth_h + 0.02, 0), stone, "PlinthCap")

	# --- walls ---
	Kit.add_box(root, Vector3(width, wall_height, depth), Vector3(0, base_y + wall_height * 0.5, 0), cream, "Walls")
	var dado := _mat(materials, colors, "dado", Color("c5ad81"), 0.88)
	Kit.add_box(root, Vector3(width + 0.04, 0.32, 0.08), Vector3(0, base_y + 0.16, front_z + 0.025), dado, "Dado")
	# corner timber posts (visible front pair + back pair)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			Kit.add_box(root, Vector3(0.24, wall_height + 0.10, 0.24), Vector3(sx * (width * 0.5 - 0.06), base_y + wall_height * 0.5, sz * (depth * 0.5 - 0.06)), wood_dark, "CornerPost")
	# front vertical timber framing
	for x in [door_x - 0.72, door_x + 0.72, window_x - 1.05, window_x + 1.05]:
		Kit.add_box(root, Vector3(0.18, wall_height, 0.12), Vector3(x, base_y + wall_height * 0.5, front_z + 0.035), wood_mid, "Pilaster")
	# header beam dressing
	Kit.add_box(root, Vector3(width + 0.12, 0.17, 0.16), Vector3(0, wall_top - 0.20, front_z + 0.04), wood_dark, "HeaderBeam")

	# --- eave trim slab, layered hip roofs ---
	Kit.add_box(root, Vector3(width + 1.00, 0.13, depth + 0.88), Vector3(0, eave_y, 0), cream_light, "EaveTrim")
	var lower_bottom := Vector2(width + 1.16, depth + 1.02)
	var lower_top := Vector2(width * 0.80, depth * 0.66)
	var lower_h := maxf(float(opts.get("roof_lower_height", 0.72)), 0.10)
	var roof_lower_mat := _make_roof_material(opts, "roof_lower_material", "roof_lower_params", false)
	Kit.add_truncated_hip_roof(root, "RoofLower", Vector3(0, lower_base_y, 0), lower_bottom, lower_top, lower_h, roof_lower_mat)
	var upper_bottom := lower_top + Vector2(0.26, 0.26)
	var upper_top := Vector2(width * 0.54, maxf(float(opts.get("roof_ridge_depth", 0.24)), 0.16))
	var upper_base_y := lower_base_y + lower_h - 0.045
	var upper_h := maxf(float(opts.get("roof_upper_height", 1.17)), 0.10)
	var roof_upper_mat := _make_roof_material(opts, "roof_upper_material", "roof_upper_params", true)
	Kit.add_truncated_hip_roof(root, "RoofUpper", Vector3(0, upper_base_y, 0), upper_bottom, upper_top, upper_h, roof_upper_mat)
	# terracotta ridge cap + end ornaments
	var top_y := upper_base_y + upper_h
	var ridge_cap := _mat(materials, colors, "ridge_cap", Color("ad5a34"), 0.78)
	var ridge_finial := _mat(materials, colors, "ridge_finial", Color("e09a45"), 0.68)
	Kit.add_box(root, Vector3(upper_top.x + 0.28, 0.14, 0.32), Vector3(0, top_y + 0.025, 0), ridge_cap, "RidgeCap")
	for sx in [-1.0, 1.0]:
		Kit.add_sphere(root, 0.17, Vector3(sx * (upper_top.x * 0.5 + 0.13), top_y + 0.08, 0), ridge_finial, "RidgeFinial", Vector3(1.0, 0.9, 1.0), 10, 5)
	# small decorative trim on the front slope
	Kit.add_box(root, Vector3(width * 0.52, 0.10, 0.24), Vector3(0, eave_y + 0.42, upper_bottom.y * 0.5 + 0.10), wood_dark, "DormerBeam")

	# --- front door ---
	Kit.add_box(root, Vector3(1.38, 2.12, 0.16), Vector3(door_x, base_y + 1.05, front_z + 0.055), frame_dark, "DoorFrame")
	Kit.add_box(root, Vector3(1.12, 1.94, 0.11), Vector3(door_x, base_y + 1.02, front_z + 0.105), wood_door, "DoorSlab")
	var panel_inset := _mat(materials, colors, "door_panel_inset", Color("c48950"), 0.70)
	for dx in [-0.29, 0.29]:
		Kit.add_box(root, Vector3(0.40, 0.63, 0.055), Vector3(door_x + dx, base_y + 1.44, front_z + 0.178), wood_door_dark, "DoorPanelTop")
		Kit.add_box(root, Vector3(0.40, 0.70, 0.055), Vector3(door_x + dx, base_y + 0.64, front_z + 0.178), wood_door_dark, "DoorPanelBottom")
		Kit.add_box(root, Vector3(0.30, 0.52, 0.035), Vector3(door_x + dx, base_y + 1.44, front_z + 0.213), panel_inset, "DoorPanelInset")
		Kit.add_box(root, Vector3(0.30, 0.59, 0.035), Vector3(door_x + dx, base_y + 0.64, front_z + 0.213), panel_inset, "DoorPanelInset")
	# brass knob + small kick plate
	Kit.add_sphere(root, 0.085, Vector3(door_x + knob_side * 0.37, base_y + 0.94, front_z + 0.225), gold, "DoorKnob", Vector3(1.0, 1.0, 0.7), 12, 6)
	var kick_plate := _mat(materials, colors, "kick_plate", Color("d8aa66"), 0.45, 0.35)
	Kit.add_box(root, Vector3(1.12, 0.10, 0.025), Vector3(door_x, base_y + 0.13, front_z + 0.172), kick_plate, "KickPlate")
	# doorstep mat (purely visual and very thin)
	var door_mat := _mat(materials, colors, "door_mat", Color("c67b55"), 0.92)
	Kit.add_box(root, Vector3(1.55, 0.028, 0.58), Vector3(door_x, 0.018, front_z + 0.53), door_mat, "DoorMat", Vector3.ZERO, false)

	# --- front window ---
	var win_y := base_y + 1.30
	_build_window(root, Vector3(window_x, win_y, front_z + 0.08), 1.86, 1.08, window_frame, window_glass, mullion, materials, colors, "FrontWindow", int(opts.get("window_rows", 2)), int(opts.get("window_cols", 2)))
	Kit.add_box(root, Vector3(2.28, 0.13, 0.25), Vector3(window_x, win_y - 0.68, front_z + 0.135), wood_mid, "WindowSill")
	# flower box below the window
	if bool(opts.get("with_flower_box", true)):
		var box_y := win_y - 0.92
		Kit.add_box(root, Vector3(1.68, 0.25, 0.34), Vector3(window_x, box_y, front_z + 0.22), wood_mid, "FlowerBox")
		Kit.add_box(root, Vector3(1.80, 0.08, 0.40), Vector3(window_x, box_y + 0.145, front_z + 0.23), wood_dark, "FlowerBoxRim")
		for i in 7:
			var fx := window_x - 0.67 + float(i) * 0.223
			Kit.add_sphere(root, 0.14, Vector3(fx, box_y + 0.24, front_z + 0.25 + 0.03 * sin(float(i) * 2.1)), accent_leaf if i % 2 == 0 else accent_leaf_light, "BoxLeaf", Vector3(1.15, 0.74, 0.82), 8, 4)
			if i % 2 == 0:
				Kit.add_sphere(root, 0.072, Vector3(fx + 0.03, box_y + 0.365, front_z + 0.29), Kit.material(Color("ff87a1") if i % 4 == 0 else Color("ffc857"), 0.6), "BoxBlossom", Vector3.ONE, 8, 4)

	# --- wall lantern ---
	if bool(opts.get("with_lantern", true)):
		var lamp_x := door_x - knob_side * 0.94
		var lantern_glow := _mat(materials, colors, "lantern_glow", Color("ffe2a0"), 0.35, 0.0, Color("ffc96e"), 1.45)
		Kit.add_box(root, Vector3(0.11, 0.11, 0.16), Vector3(lamp_x, base_y + 1.74, front_z + 0.11), frame_dark, "LampBracket")
		Kit.add_box(root, Vector3(0.19, 0.29, 0.19), Vector3(lamp_x, base_y + 1.64, front_z + 0.20), lantern_glow, "LanternGlow")
		Kit.add_box(root, Vector3(0.26, 0.07, 0.26), Vector3(lamp_x, base_y + 1.81, front_z + 0.20), frame_dark, "LanternCap")
		Kit.add_box(root, Vector3(0.23, 0.06, 0.23), Vector3(lamp_x, base_y + 1.485, front_z + 0.20), frame_dark, "LanternBase")
		var lamp := OmniLight3D.new()
		lamp.name = "PorchLight"
		lamp.position = Vector3(lamp_x, base_y + 1.63, front_z + 0.62)
		lamp.light_color = _as_color(opts.get("porch_light_color"), Color("ffd18a"))
		lamp.light_energy = float(opts.get("porch_light_energy", 0.60))
		lamp.omni_range = float(opts.get("porch_light_range", 3.4))
		lamp.omni_attenuation = float(opts.get("porch_light_attenuation", 1.45))
		lamp.shadow_enabled = false
		root.add_child(lamp)

	# --- roof-mounted nameplate ---
	# It lies on the visible lower roof slope, tilted toward the fixed camera,
	# so the house name stays readable without relying on the HUD.
	if plaque_text != "":
		var slope_frac := 0.5208333333
		var bottom_half_depth := lower_bottom.y * 0.5
		var upper_bottom_half_depth := upper_bottom.y * 0.5
		var plaque_y := float(opts.get("plaque_y", lower_base_y + lower_h * slope_frac))
		var plaque_z := float(opts.get("plaque_z", bottom_half_depth - (bottom_half_depth - upper_bottom_half_depth) * slope_frac + 0.0314583))
		var plaque_w := float(opts.get("plaque_width", width * 0.3525))
		var plaque_h := float(opts.get("plaque_height", 0.72))
		Kit.add_capsule_like_plaque(
			root,
			Vector3(0.0, plaque_y, plaque_z),
			plaque_text,
			font,
			plaque_w,
			plaque_h,
			_as_color(opts.get("plaque_background"), Color("fff2ce")),
			_as_color(opts.get("plaque_ink"), Color("4f424a")),
			"NamePlaque",
			Vector3(float(opts.get("plaque_tilt_degrees", -25.7)), 0.0, 0.0)
		)

	# --- collision ---
	if bool(opts.get("collision", true)):
		var collision_height := maxf(float(opts.get("collision_height", maxf(3.25, wall_top))), 0.1)
		var body := StaticBody3D.new()
		body.name = "Collision"
		body.collision_layer = int(opts.get("collision_layer", 1))
		body.collision_mask = int(opts.get("collision_mask", 1))
		root.add_child(body)
		Kit.add_static_box(
			body,
			Vector3(width + 0.24, collision_height, depth + 0.24),
			Vector3(0.0, collision_height * 0.5, 0.0),
			String(opts.get("collision_shape_name", "HouseBodyShape"))
		)

	return root
