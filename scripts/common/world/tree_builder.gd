class_name TreeBuilder
extends RefCounted
## Reusable stylised low-poly broadleaf tree.
##
## Four foliage silhouettes (variant 0..3), five tonal shifts and optional
## trunk collision. Deterministic for a given index/variant. Defaults match the
## M1 Little Root art so the town consumes this directly, while other maps can
## override the palette, ground height, node name and collision settings.

const Kit = preload("res://scripts/common/world/world_kit.gd")
const Palette = preload("res://scripts/common/world/nature_palette.gd")


static func build_tree(
	parent: Node3D,
	index: int,
	world_pos: Vector2,
	scale: float = 1.0,
	variant: int = 0,
	collision_radius: float = 1.02,
	has_collision: bool = true,
	color_shift: int = 0,
	options: Dictionary = {}
) -> Node3D:
	## world_pos is XZ. options:
	##   node_name (String)          default "Tree_%02d" % index
	##   ground_y (float)             local root height, default 0.05
	##   rotation_y_degrees (float)   override deterministic rotation
	##   palette_overrides (Dictionary) semantic key -> Material (e.g. "leaf_mid")
	##   leaf_segments / leaf_rings   foliage sphere tessellation, defaults 10/5
	##   collision_height (float)     default 2.5
	##   collision_layer / collision_mask  default 1/1
	var p: Dictionary = Palette.palette().duplicate()
	var overrides: Dictionary = options.get("palette_overrides", {})
	for key in overrides.keys():
		p[key] = overrides[key]

	var tree := Node3D.new()
	tree.name = String(options.get("node_name", "Tree_%02d" % index))
	tree.position = Vector3(world_pos.x, float(options.get("ground_y", 0.05)), world_pos.y)
	if options.has("rotation_y_degrees"):
		tree.rotation.y = deg_to_rad(float(options["rotation_y_degrees"]))
	else:
		tree.rotation.y = float((index * 37 + variant * 19) % 360) * PI / 180.0
	tree.scale = Vector3.ONE * scale
	tree.set_meta("kind", String(options.get("kind", "tree")))
	parent.add_child(tree)

	# trunk: tapered low-poly cylinder with a little root flare
	Kit.add_cylinder(tree, 0.25, 0.40, 1.72, Vector3(0, 0.86, 0), p["trunk"], "Trunk", 8)
	Kit.add_cylinder(tree, 0.34, 0.51, 0.26, Vector3(0, 0.13, 0), p["trunk_dark"], "RootFlare", 8)
	Kit.add_cylinder(tree, 0.11, 0.16, 0.92, Vector3(0.36, 1.55, 0.12), p["trunk"], "BranchEast", 6, Vector3(0, 0, -32))
	Kit.add_cylinder(tree, 0.10, 0.15, 0.82, Vector3(-0.32, 1.60, -0.04), p["trunk"], "BranchWest", 6, Vector3(0, 0, 34))

	var deep: Material = p["leaf_deep"]
	var mid: Material = p["leaf_mid"]
	var light: Material = p["leaf_light"]
	var bright: Material = p["leaf_bright"]
	var sun: Material = p["leaf_sun"]
	# choose a tonal family per variant so the border reads as varied trees
	if color_shift == 1:
		deep = p["leaf_mid"]
		mid = p["leaf_light"]
		light = p["leaf_bright"]
		bright = p["leaf_sun"]
		sun = p["leaf_sun"]
	elif color_shift == 2:
		deep = p["leaf_deep"]
		mid = p["leaf_mid"]
		light = p["leaf_light"]
		bright = p["leaf_bright"]

	# [position, radius, material, scale]
	var blobs: Array = []
	match variant % 4:
		0:
			blobs = [
				[Vector3(0.0, 2.50, 0.0), 1.38, mid, Vector3(1.08, 0.95, 1.04)],
				[Vector3(-0.82, 2.16, 0.15), 1.03, deep, Vector3(1.0, 0.93, 1.0)],
				[Vector3(0.84, 2.18, -0.05), 1.00, mid, Vector3(1.0, 0.94, 1.0)],
				[Vector3(0.10, 2.18, 0.68), 0.95, light, Vector3(1.05, 0.88, 1.0)],
				[Vector3(-0.05, 2.38, -0.66), 1.00, deep, Vector3(1.0, 0.9, 1.0)],
				[Vector3(0.05, 3.18, 0.04), 1.06, bright, Vector3(1.04, 0.82, 1.0)],
				[Vector3(-0.46, 2.88, 0.40), 0.70, sun, Vector3(1.0, 0.82, 1.0)],
				[Vector3(0.52, 2.72, 0.38), 0.63, light, Vector3(1.0, 0.78, 1.0)],
			]
		1:
			blobs = [
				[Vector3(0.0, 2.46, 0.0), 1.42, mid, Vector3(1.06, 0.94, 1.04)],
				[Vector3(-0.86, 2.14, -0.08), 1.00, deep, Vector3.ONE],
				[Vector3(0.86, 2.12, 0.12), 1.02, deep, Vector3.ONE],
				[Vector3(0.02, 2.16, 0.70), 0.96, mid, Vector3(1.06, 0.9, 1.0)],
				[Vector3(0.0, 3.12, -0.02), 1.10, bright, Vector3(1.03, 0.84, 1.0)],
				[Vector3(-0.38, 2.90, 0.46), 0.66, light, Vector3.ONE],
				[Vector3(0.55, 2.76, 0.36), 0.68, sun, Vector3(1.0, 0.80, 1.0)],
				[Vector3(0.24, 3.56, 0.12), 0.53, sun, Vector3(1.0, 0.85, 1.0)],
			]
		2:
			blobs = [
				[Vector3(0.0, 2.50, 0.0), 1.36, mid, Vector3(1.06, 0.96, 1.04)],
				[Vector3(-0.80, 2.15, 0.22), 1.00, mid, Vector3.ONE],
				[Vector3(0.80, 2.20, -0.20), 1.00, deep, Vector3.ONE],
				[Vector3(-0.08, 2.14, 0.72), 0.98, light, Vector3(1.05, 0.9, 1.0)],
				[Vector3(0.30, 2.44, -0.62), 0.98, deep, Vector3.ONE],
				[Vector3(-0.04, 3.18, 0.04), 1.04, bright, Vector3(1.0, 0.85, 1.0)],
				[Vector3(0.46, 2.86, 0.44), 0.67, sun, Vector3(1.0, 0.8, 1.0)],
				[Vector3(-0.56, 2.72, 0.38), 0.60, light, Vector3.ONE],
			]
		_:
			blobs = [
				[Vector3(0.0, 2.48, 0.0), 1.40, light, Vector3(1.05, 0.95, 1.04)],
				[Vector3(-0.84, 2.10, 0.05), 1.00, mid, Vector3.ONE],
				[Vector3(0.84, 2.16, -0.10), 1.02, mid, Vector3.ONE],
				[Vector3(0.05, 2.12, 0.70), 0.96, light, Vector3(1.05, 0.9, 1.0)],
				[Vector3(-0.15, 2.35, -0.68), 0.98, deep, Vector3.ONE],
				[Vector3(0.02, 3.14, 0.0), 1.08, bright, Vector3(1.02, 0.82, 1.0)],
				[Vector3(0.36, 2.86, 0.48), 0.64, sun, Vector3(1.0, 0.8, 1.0)],
				[Vector3(-0.50, 2.76, 0.34), 0.62, sun if color_shift == 0 else light, Vector3.ONE],
			]

	var leaf_segments := int(options.get("leaf_segments", 10))
	var leaf_rings := int(options.get("leaf_rings", 5))
	for b in blobs:
		var sphere := Kit.add_sphere(tree, b[1], b[0], b[2], "Foliage", b[3], leaf_segments, leaf_rings)
		sphere.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	if has_collision:
		var collision_height := maxf(float(options.get("collision_height", 2.5)), 0.1)
		var body := StaticBody3D.new()
		body.name = "Collision"
		body.collision_layer = int(options.get("collision_layer", 1))
		body.collision_mask = int(options.get("collision_mask", 1))
		tree.add_child(body)
		Kit.add_static_cylinder(body, collision_radius, collision_height, Vector3(0.0, collision_height * 0.5, 0.0), "TrunkCanopyBlocker")
	return tree
