extends RefCounted
## Hand-built timber bridge for the H01 river crossing.
## Local +Z is the walking direction (south bank -> north bank); the caller's
## rotation_y aligns it with the planner's route tangent. Exactly 28 visual
## meshes: 6 deck planks, 2 stringers, 8 posts, 4 rails, 2 stone abutments,
## 2 end caps and a 4-mesh name plaque. The Label3D is not a mesh.

const Kit = preload("res://scripts/common/world/world_kit.gd")


static func build_bridge(parent: Node, s: Dictionary, font: Font) -> Node3D:
	var id := String(s.get("id", "river_bridge"))
	var lp: Vector2 = s.get("local_pos", Vector2.ZERO)
	var gy := float(s.get("ground_y", -1.112))
	var deck_y := float(s.get("deck_y", 1.72))
	var span := float(s.get("span_length", 13.0))
	var deck_width := float(s.get("deck_width", 5.0))
	var rot := float(s.get("rotation_y", 0.0))
	var root := Node3D.new()
	root.name = "Landmark_%s" % id
	root.position = Vector3(lp.x, gy, lp.y)
	root.rotation.y = rot
	root.set_meta("landmark_id", id)
	root.set_meta("kind", "bridge")
	root.set_meta("display_name_zh", String(s.get("name_zh", "溪畔木桥")))
	root.set_meta("world_pos", Vector3(lp.x, gy, lp.y))
	root.set_meta("mesh_cost", 28)
	parent.add_child(root)

	var h := deck_y - gy
	var plank_mat_a := Kit.material(Color("c9915b"), 0.78)
	var plank_mat_b := Kit.material(Color("bd8250"), 0.82)
	var dark_wood := Kit.material(Color("72503f"), 0.86)
	var rail_wood := Kit.material(Color("a36b46"), 0.76)
	var rail_wood_mid := Kit.material(Color("94613f"), 0.82)
	var post_wood := Kit.material(Color("69453a"), 0.84)
	var stone := Kit.material(Color("a49b8b"), 0.95)
	var stone_light := Kit.material(Color("c4b8a2"), 0.9)

	# Six thick deck planks; tiny gaps expose dark stringers underneath.
	var plank_len := span / 6.0 - 0.035
	for i in 6:
		var z := -span * 0.5 + (float(i) + 0.5) * (span / 6.0)
		Kit.add_box(root, Vector3(deck_width, 0.24, plank_len), Vector3(0.0, h - 0.12, z),
			plank_mat_a if i % 2 == 0 else plank_mat_b, "DeckPlank_%02d" % i)

	# Two longitudinal stringers, slightly wider stance than the walking surface.
	for side in [-1.0, 1.0]:
		Kit.add_box(root, Vector3(0.24, 0.30, span + 0.15), Vector3(side * 2.38, h - 0.27, 0.0),
			dark_wood, "Stringer_%s" % ("W" if side < 0.0 else "E"))

	# Two stone abutments sunk into the banks at each end.
	for end in [-1.0, 1.0]:
		Kit.add_box(root, Vector3(5.9, 1.16, 1.12), Vector3(0.0, h - 0.62, end * (span * 0.5 + 0.42)),
			stone, "Abutment_%s" % ("S" if end > 0.0 else "N"))
		Kit.add_box(root, Vector3(6.16, 0.17, 1.28), Vector3(0.0, h - 0.13, end * (span * 0.5 + 0.42)),
			stone_light, "AbutmentCap_%s" % ("S" if end > 0.0 else "N"))

	# Eight posts: four per side, the outer pairs braced at the deck ends.
	for side in [-1.0, 1.0]:
		for z in [-5.82, -1.94, 1.94, 5.82]:
			Kit.add_cylinder(root, 0.145, 0.12, 1.56, Vector3(side * 2.66, h + 0.53, z),
				post_wood, "Post_%s_%s" % ["W" if side < 0.0 else "E", ("M" if absf(z) < 3.0 else "E") + ("S" if z > 0.0 else "N")], 8)

	# Two horizontal rails per side (top handrail + mid rail).
	for side in [-1.0, 1.0]:
		var tag := "W" if side < 0.0 else "E"
		Kit.add_box(root, Vector3(0.17, 0.16, span + 0.52), Vector3(side * 2.66, h + 1.04, 0.0),
			rail_wood, "Handrail_%s" % tag)
		Kit.add_box(root, Vector3(0.12, 0.12, span + 0.36), Vector3(side * 2.66, h + 0.56, 0.0),
			rail_wood_mid, "MidRail_%s" % tag)

	# Name plaque hung on the south entrance side, tilted toward the camera.
	var plaque: Node3D = Kit.add_capsule_like_plaque(
		root, Vector3(0.0, h + 0.72, span * 0.5 + 0.12), String(s.get("name_zh", "溪畔木桥")), font,
		2.25, 0.58, Color("ffe9bb"), Color("52372d"), "BridgePlaque", Vector3(-8.0, 0.0, 0.0)
	)
	plaque.set_meta("kind", "bridge_nameplate")

	# Physical walking surface + side barriers. The top of the collider is at
	# exactly deck_y in world space so the controller reports on_floor there.
	var body := StaticBody3D.new()
	body.name = "BridgeCollision"
	body.collision_layer = 1
	body.collision_mask = 1
	root.add_child(body)
	Kit.add_static_box(body, Vector3(deck_width + 0.16, 0.26, span), Vector3(0.0, h - 0.13, 0.0), "DeckShape")
	for side in [-1.0, 1.0]:
		Kit.add_static_box(body, Vector3(0.18, 0.88, span + 0.2), Vector3(side * 2.66, h + 0.48, 0.0),
			"RailShape_%s" % ("W" if side < 0.0 else "E"))
	# Low stone sills at the ends also give the physics solver a ramp-free flat
	# landing and visually ground the bridge into its banks.
	root.set_meta("deck_width", deck_width)
	root.set_meta("deck_y", deck_y)
	return root
