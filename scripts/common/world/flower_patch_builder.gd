class_name FlowerPatchBuilder
extends RefCounted
## Reusable compact clusters of stylised blossoms (stem, leaf fan, petals).
## Deterministic per index/style, with a shared palette and optional overrides.

const Kit = preload("res://scripts/common/world/world_kit.gd")
const Palette = preload("res://scripts/common/world/nature_palette.gd")


static func build_flower_patch(
	parent: Node3D,
	index: int,
	world_pos: Vector2,
	style: int = 0,
	count: int = 2,
	options: Dictionary = {}
) -> Node3D:
	## world_pos is XZ. options:
	##   node_name (String)        default "FlowerPatch_%02d" % index
	##   ground_y (float)          default 0.05
	##   palette_overrides (Dictionary) semantic key -> Material
	##   seed (int)                custom RNG seed; default derives from index/style
	var p: Dictionary = Palette.palette().duplicate()
	var overrides: Dictionary = options.get("palette_overrides", {})
	for key in overrides.keys():
		p[key] = overrides[key]

	var patch := Node3D.new()
	patch.name = String(options.get("node_name", "FlowerPatch_%02d" % index))
	patch.position = Vector3(world_pos.x, float(options.get("ground_y", 0.05)), world_pos.y)
	patch.set_meta("kind", String(options.get("kind", "flowers")))
	parent.add_child(patch)
	# A compact cluster of chunky, readable blossoms with leaf fans.
	var rng := Kit.rng_for(int(options.get("seed", 5000 + index * 71 + style * 13)))
	var offsets := [Vector2(0.0, 0.02), Vector2(-0.32, 0.20), Vector2(0.28, 0.16), Vector2(-0.10, -0.26), Vector2(0.26, -0.22)]
	for j in count:
		var base_xz: Vector2 = offsets[j % offsets.size()] + Vector2(rng.randf_range(-0.06, 0.06), rng.randf_range(-0.05, 0.05))
		var h := rng.randf_range(0.22, 0.36)
		var plant := Node3D.new()
		plant.name = "Blossom%d" % j
		plant.position = Vector3(base_xz.x, 0.0, base_xz.y)
		plant.rotation.y = rng.randf_range(0.0, TAU)
		patch.add_child(plant)
		Kit.add_cylinder(plant, 0.025, 0.038, h + 0.10, Vector3(0, h * 0.5 + 0.04, 0), p["stem"], "Stem", 6)
		# radial leaf fan near the soil
		for k in 4:
			var ang := float(k) * TAU / 4.0 + 0.35
			var leaf := Kit.add_sphere(plant, 0.13, Vector3(cos(ang) * 0.15, 0.085 + 0.02 * (k % 2), sin(ang) * 0.15), p["leaf_flower"] if k % 2 == 0 else p["leaf_light"], "Leaf", Vector3(1.55, 0.34, 0.68), 8, 4)
			leaf.rotation.y = -ang + PI * 0.5
		# flower head: five petal lobes around a golden pollen centre
		var head := Node3D.new()
		head.name = "Head"
		head.position = Vector3(0, h + 0.12, 0)
		head.rotation = Vector3(0.12, rng.randf_range(0, TAU), 0.08)
		plant.add_child(head)
		var petal_mats: Array = [p["petal_red"], p["petal_pink"], p["petal_light"], p["petal_peach"]]
		var petal_mat: Material = petal_mats[(index + j + style) % petal_mats.size()]
		if style == 2:
			petal_mat = p["petal_pink"] if (index + j) % 2 == 0 else p["petal_light"]
		for k in 5:
			var a := float(k) * TAU / 5.0
			var petal := Kit.add_sphere(head, 0.105, Vector3(cos(a) * 0.105, 0.005, sin(a) * 0.105), petal_mat, "Petal", Vector3(1.1, 0.52, 0.92), 8, 4)
			petal.rotation.y = -a
		Kit.add_sphere(head, 0.066, Vector3(0, 0.048, 0), p["pollen"], "Pollen", Vector3(1.0, 0.72, 1.0), 8, 4)
	return patch
