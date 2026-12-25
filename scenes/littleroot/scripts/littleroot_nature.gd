extends RefCounted
## Little Root-specific nature dressing plus compatibility wrappers.
##
## Generic trees and flower patches live in res://scripts/common/world/ and
## are re-exported here so existing Little Root callers keep their old API.
## Only the town's signature scenic pond composition remains local; it uses
## the shared WorldKit primitives and NaturePalette materials.

const Kit = preload("res://scripts/common/world/world_kit.gd")
const Palette = preload("res://scripts/common/world/nature_palette.gd")
const TreeImpl = preload("res://scripts/common/world/tree_builder.gd")
const Flowers = preload("res://scripts/common/world/flower_patch_builder.gd")


static func palette() -> Dictionary:
	return Palette.palette()


static func build_tree(parent: Node3D, index: int, world_pos: Vector2, scale: float = 1.0, variant: int = 0, collision_radius: float = 1.02, has_collision: bool = true, color_shift: int = 0) -> Node3D:
	## Compatibility wrapper: see TreeBuilder.build_tree for the generic API.
	return TreeImpl.build_tree(parent, index, world_pos, scale, variant, collision_radius, has_collision, color_shift)


static func build_flower_patch(parent: Node3D, index: int, world_pos: Vector2, style: int = 0, count: int = 2) -> Node3D:
	## Compatibility wrapper: see FlowerPatchBuilder.build_flower_patch.
	return Flowers.build_flower_patch(parent, index, world_pos, style, count)


static func build_pond(parent: Node3D, center: Vector2, water_material: Material) -> Node3D:
	var p := palette()
	var pond := Node3D.new()
	pond.name = "ScenicPond"
	pond.position = Vector3(center.x, 0.05, center.y)
	pond.set_meta("landmark_id", "pond")
	pond.set_meta("display_name_zh", "东南小池塘")
	parent.add_child(pond)

	var water_rx := 2.12
	var water_rz := 1.76
	# raised sandy shore ring (outside) and darker wet bank (inside)
	var outer_ring := Kit.add_mesh(pond, Kit.make_ellipse_ring_mesh(2.68, 2.28, 2.06, 1.70, 0.085, 64), Vector3(0, 0.0, 0), p["bank"], "SandyShore")
	outer_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var wet_ring := Kit.add_mesh(pond, Kit.make_ellipse_ring_mesh(2.15, 1.79, 1.82, 1.48, 0.070, 64), Vector3(0, 0.012, 0), p["bank_wet"], "WetBank")
	wet_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# animated water surface, slightly domed above the bank base
	var water := Kit.add_mesh(pond, Kit.make_ellipse_disc_mesh(water_rx, water_rz, 64), Vector3(0, 0.078, 0), water_material, "WaterSurface")
	water.set_meta("kind", "water")
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water.visible = true

	# thin bright shoreline foam
	var foam := Kit.add_mesh(pond, Kit.make_ellipse_ring_mesh(water_rx + 0.015, water_rz + 0.015, water_rx - 0.075, water_rz - 0.065, 0.012, 64), Vector3(0, 0.086, 0), p["foam"], "ShoreFoam")
	foam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# scattered warm stones along the bank, carefully placed outside the water
	var stones := [
		[Vector2(-2.35, 0.88), 0.34, "stone", 0.82], [Vector2(-2.52, 0.55), 0.22, "stone_light", 0.76],
		[Vector2(-1.66, -1.70), 0.36, "stone_light", 0.70], [Vector2(-1.22, -1.92), 0.22, "stone", 0.74],
		[Vector2(0.74, -1.96), 0.31, "stone_dark", 0.78], [Vector2(1.08, -1.84), 0.20, "stone_light", 0.70],
		[Vector2(2.32, -0.94), 0.39, "stone", 0.80], [Vector2(2.52, -0.60), 0.24, "stone_light", 0.76],
		[Vector2(2.24, 1.08), 0.33, "stone_dark", 0.74], [Vector2(1.96, 1.36), 0.21, "stone_light", 0.70],
		[Vector2(-0.92, 1.95), 0.30, "stone", 0.74], [Vector2(-0.56, 2.04), 0.19, "stone_dark", 0.72],
		[Vector2(-2.08, 1.36), 0.21, "stone_light", 0.72],
	]
	for i in stones.size():
		var s: Array = stones[i]
		var rot := Vector3(0.15 * sin(float(i) * 1.7), float(i) * 1.31, 0.10 * cos(float(i) * 2.1))
		var stone := Kit.add_sphere(pond, float(s[1]), Vector3(float(s[0].x), 0.085, float(s[0].y)), p[String(s[2])], "ShoreStone", Vector3(1.22, float(s[3]) * 0.72, 0.94), 8, 4)
		stone.rotation = rot

	# reed clumps at the north-west and south-east rim
	var reeds := [
		[Vector2(-1.68, -1.52), 0.93, 4], [Vector2(-1.46, -1.62), 0.78, 3],
		[Vector2(1.62, 1.48), 0.92, 4], [Vector2(1.82, 1.28), 0.74, 3],
	]
	for ri in reeds.size():
		var r: Array = reeds[ri]
		var reed_node := Node3D.new()
		reed_node.name = "ReedClump%d" % ri
		reed_node.position = Vector3(float(r[0].x), 0.095, float(r[0].y))
		pond.add_child(reed_node)
		var rng := Kit.rng_for(880 + ri * 17)
		for k in int(r[2]):
			var ox := rng.randf_range(-0.16, 0.16)
			var oz := rng.randf_range(-0.14, 0.14)
			var rh := float(r[1]) * rng.randf_range(0.78, 1.10)
			var tilt := Vector3(rng.randf_range(-0.10, 0.10), 0.0, rng.randf_range(-0.12, 0.12))
			Kit.add_cylinder(reed_node, 0.018, 0.034, rh, Vector3(ox, rh * 0.5, oz), p["reed"] if k % 2 == 0 else p["reed_dark"], "Stem", 5, tilt)
			# two slender leaf blades per stem
			for b in 2:
				var blade := Kit.add_box(reed_node, Vector3(0.029, rh * 0.62, 0.08), Vector3(ox + (0.11 if b == 0 else -0.10), rh * 0.62, oz), p["reed"] if b == 0 else p["reed_dark"], "Blade", Vector3(tilt.x, 0.0, tilt.z + (0.38 if b == 0 else -0.38)))
				blade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if k % 2 == 0:
				Kit.add_cylinder(reed_node, 0.058, 0.060, rh * 0.28, Vector3(ox + tilt.z * -0.65, rh * 0.92, oz), p["cattail"], "Cattail", 7, tilt)

	# lily pads drifting on calm water
	var pads := [
		[Vector2(-0.62, -0.34), 0.36, "lily", 0.0], [Vector2(0.42, 0.48), 0.30, "lily_light", 0.0],
		[Vector2(0.94, -0.22), 0.24, "lily", 0.0], [Vector2(-0.18, 0.64), 0.22, "lily_light", 0.0],
		[Vector2(-1.10, 0.32), 0.21, "lily", 0.0], [Vector2(0.02, -0.80), 0.25, "lily", 0.0],
	]
	for i in pads.size():
		var pad: Array = pads[i]
		var disc := Kit.add_cylinder(pond, float(pad[1]), float(pad[1]), 0.026, Vector3(float(pad[0].x), 0.103, float(pad[0].y)), p[String(pad[2])], "LilyPad", 14)
		disc.rotation.y = float(i) * 0.8
		# a little wedge notch in the pad
		var notch := Kit.add_box(pond, Vector3(float(pad[1]) * 0.75, 0.03, float(pad[1]) * 0.30), Vector3(float(pad[0].x) + float(pad[1]) * 0.42, 0.122, float(pad[0].y)), p["pond_water_cutout"], "PadNotch", Vector3(0, 25.0 + float(i) * 31.0, 0), false)
		notch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# two lotus blossoms
	for i in 2:
		var lp := Vector2(-0.44 + float(i) * 1.0, -0.26 + float(i) * 0.68)
		var lotus := Node3D.new()
		lotus.name = "Lotus%d" % i
		lotus.position = Vector3(lp.x, 0.135, lp.y)
		pond.add_child(lotus)
		for k in 6:
			var a := float(k) * TAU / 6.0
			var pet := Kit.add_sphere(lotus, 0.115, Vector3(cos(a) * 0.095, 0.055, sin(a) * 0.095), p["lotus"] if k % 2 == 0 else p["petal_light"], "LotusPetal", Vector3(1.0, 0.68, 0.74), 8, 4)
			pet.rotation = Vector3(sin(a) * 0.55, -a, -cos(a) * 0.55)
		Kit.add_sphere(lotus, 0.075, Vector3(0, 0.095, 0), p["pollen"], "LotusHeart", Vector3.ONE, 8, 4)

	# physical guard: an approved ellipse approximation, a bit wider than the water
	# so the player can stand on the bank and admire it but never walk on water.
	var blocker := StaticBody3D.new()
	blocker.name = "PondWaterBlocker"
	blocker.collision_layer = 1
	blocker.collision_mask = 1
	blocker.position = Vector3(0, 1.15, 0)
	pond.add_child(blocker)
	Kit.add_static_box(blocker, Vector3(3.2, 2.0, 3.0), Vector3.ZERO, "PondCore")
	Kit.add_static_cylinder(blocker, 1.50, 2.0, Vector3(-0.65, 0, 0), "PondWestLobe")
	Kit.add_static_cylinder(blocker, 1.50, 2.0, Vector3(0.65, 0, 0), "PondEastLobe")
	return pond
