extends Node
## Independent structural tests for the reusable world construction tools.
## These do NOT load the Little Root scene: each builder is exercised under a
## temporary Node3D with custom options, then the compatibility shims are
## checked separately.

const GroundTools = preload("res://scripts/common/world/ground_builder.gd")
const TreeTools = preload("res://scripts/common/world/tree_builder.gd")
const FlowerTools = preload("res://scripts/common/world/flower_patch_builder.gd")
const CottageTools = preload("res://scripts/common/world/cottage_builder.gd")
const KitTools = preload("res://scripts/common/world/world_kit.gd")

var _passed := 0
var _failed := 0
var _failures: Array[String] = []
var _root: Node3D


func _ready() -> void:
	call_deferred("_run")


func _check(title: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passed += 1
		print("[PASS] " + title + (" | " + detail if detail != "" else ""))
	else:
		_failed += 1
		_failures.append(title)
		print("[FAIL] " + title + (" | " + detail if detail != "" else ""))


func _count_meshes(node: Node) -> int:
	var n := 0
	for child in node.get_children():
		if child is MeshInstance3D:
			n += 1
		n += _count_meshes(child)
	return n


func _box_size(mesh_node: Node) -> Vector3:
	var mi := mesh_node as MeshInstance3D
	if mi == null or mi.mesh == null:
		return Vector3.ZERO
	if mi.mesh is BoxMesh:
		return (mi.mesh as BoxMesh).size
	return Vector3.ZERO


func _run() -> void:
	_root = Node3D.new()
	_root.name = "WorldToolsTestRoot"
	add_child(_root)

	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color("4aa66b"))
	var texture := ImageTexture.create_from_image(image)

	# ------------------------------------------------------------------
	# GroundBuilder: collision + repeat + atlas surfaces
	# ------------------------------------------------------------------
	var floor_body := GroundTools.build_collision(_root, {
		"name": "TestFloor",
		"shape_name": "FloorShape",
		"size": Vector2(10.0, 6.0),
		"top_y": 1.25,
		"thickness": 0.5,
		"center": Vector2(3.0, -2.0),
		"collision_layer": 2,
		"collision_mask": 4,
	})
	var floor_cs := floor_body.get_node_or_null("FloorShape") as CollisionShape3D
	var floor_box := floor_cs.shape as BoxShape3D if floor_cs != null else null
	_check("GroundBuilder.build_collision 生成可配尺寸/高度/层的静态地板",
		floor_body is StaticBody3D and floor_body.name == "TestFloor"
		and floor_body.position.is_equal_approx(Vector3(3.0, 0.0, -2.0))
		and floor_body.collision_layer == 2 and floor_body.collision_mask == 4
		and floor_box != null and floor_box.size.is_equal_approx(Vector3(10.0, 0.5, 6.0))
		and floor_cs.position.is_equal_approx(Vector3(0.0, 1.0, 0.0)),
		"body_pos=%s cs_pos=%s size=%s" % [str(floor_body.position), str(floor_cs.position if floor_cs != null else Vector3.ZERO), str(floor_box.size if floor_box != null else Vector3.ZERO)])

	var apron := GroundTools.add_tiled_surface(_root, texture, {
		"name": "TestApron",
		"size": Vector2(12.0, 8.0),
		"y": 1.25,
		"center": Vector2(3.0, -2.0),
		"tile_size": 1.6,
	})
	var apron_mi := apron as MeshInstance3D
	var apron_mat := apron_mi.material_override as StandardMaterial3D
	var apron_plane := apron_mi.mesh as PlaneMesh
	_check("GroundBuilder.add_tiled_surface 生成可重复贴图的水平地面",
		apron != null and apron_plane != null and apron_plane.size.is_equal_approx(Vector2(12.0, 8.0))
		and apron.position.is_equal_approx(Vector3(3.0, 1.25, -2.0))
		and apron.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and apron_mat != null and apron_mat.albedo_texture == texture
		and apron_mat.texture_repeat and apron_mat.uv1_scale.is_equal_approx(Vector3(7.5, 5.0, 1.0))
		and is_equal_approx(apron_mat.roughness, 0.96) and is_equal_approx(apron_mat.metallic_specular, 0.06)
		and apron_mat.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC,
		"plane=%s pos=%s uv=%s" % [str(apron_plane.size if apron_plane != null else Vector2.ZERO), str(apron.position), str(apron_mat.uv1_scale if apron_mat != null else Vector3.ZERO)])

	var explicit_repeat := GroundTools.add_tiled_surface(_root, texture, {
		"name": "ExplicitRepeat",
		"size": Vector2(6.0, 4.0),
		"uv_repeat": Vector2(2.0, 3.0),
	})
	var repeat_mat := explicit_repeat.material_override as StandardMaterial3D
	_check("GroundBuilder.add_tiled_surface 支持显式 uv_repeat 覆盖默认 tile_size",
		explicit_repeat.position.is_equal_approx(Vector3.ZERO)
		and repeat_mat != null and repeat_mat.uv1_scale.is_equal_approx(Vector3(2.0, 3.0, 1.0)),
		"pos=%s uv=%s" % [str(explicit_repeat.position), str(repeat_mat.uv1_scale if repeat_mat != null else Vector3.ZERO)])

	var atlas := GroundTools.add_atlas_surface(_root, texture, {
		"name": "TestAtlas",
		"size": 64.0,
		"y": 2.5,
		"center": Vector2(-4.0, 1.0),
		"texture_filter": BaseMaterial3D.TEXTURE_FILTER_NEAREST,
	})
	var atlas_mi := atlas as MeshInstance3D
	var atlas_mat := atlas_mi.material_override as StandardMaterial3D
	var atlas_plane := atlas_mi.mesh as PlaneMesh
	_check("GroundBuilder.add_atlas_surface 生成不重复的喷绘地面并可配过滤",
		atlas_plane != null and atlas_plane.size.is_equal_approx(Vector2(64.0, 64.0))
		and atlas.position.is_equal_approx(Vector3(-4.0, 2.5, 1.0))
		and atlas_mat != null and atlas_mat.albedo_texture == texture and not atlas_mat.texture_repeat
		and atlas_mat.uv1_scale.is_equal_approx(Vector3.ONE)
		and is_equal_approx(atlas_mat.roughness, 0.94) and is_equal_approx(atlas_mat.metallic_specular, 0.08)
		and atlas_mat.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST
		and atlas_mat.get_meta("ground_surface", "atlas") == "atlas"
		and atlas.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"plane=%s pos=%s filter=%d" % [str(atlas_plane.size if atlas_plane != null else Vector2.ZERO), str(atlas.position), int(atlas_mat.texture_filter if atlas_mat != null else -1)])

	# ------------------------------------------------------------------
	# TreeBuilder: custom placement / collision, deterministic defaults, overrides
	# ------------------------------------------------------------------
	var tree_node := TreeTools.build_tree(_root, 7, Vector2(2.5, -3.5), 1.2, 1, 0.9, true, 2, {
		"node_name": "Oak",
		"ground_y": 0.4,
		"rotation_y_degrees": 30.0,
	})
	var oak_collision := tree_node.get_node_or_null("Collision") as StaticBody3D
	var oak_cs := oak_collision.get_node_or_null("TrunkCanopyBlocker") as CollisionShape3D if oak_collision != null else null
	var oak_cyl := oak_cs.shape as CylinderShape3D if oak_cs != null else null
	var oak_foliage := 0
	for child in tree_node.get_children():
		# Godot auto-renames duplicate sibling names; identify leaf blobs by shape.
		if child is MeshInstance3D and (child as MeshInstance3D).mesh is SphereMesh:
			oak_foliage += 1
	_check("TreeBuilder.build_tree 可自定义位置/缩放/朝向/间距并保留 8 叶团树干",
		tree_node is Node3D and tree_node.name == "Oak"
		and tree_node.position.is_equal_approx(Vector3(2.5, 0.4, -3.5))
		and is_equal_approx(tree_node.rotation.y, deg_to_rad(30.0))
		and tree_node.scale.is_equal_approx(Vector3(1.2, 1.2, 1.2))
		and String(tree_node.get_meta("kind", "")) == "tree" and oak_foliage == 8
		and _count_meshes(tree_node) == 12,
		"pos=%s rot=%.4f foliage=%d meshes=%d" % [str(tree_node.position), tree_node.rotation.y, oak_foliage, _count_meshes(tree_node)])
	_check("TreeBuilder.build_tree 碰撞可配置层/半径且默认不参与渲染",
		oak_collision != null and oak_collision.collision_layer == 1 and oak_collision.collision_mask == 1
		and oak_cyl != null and is_equal_approx(oak_cyl.radius, 0.9) and is_equal_approx(oak_cyl.height, 2.5)
		and oak_cs.position.is_equal_approx(Vector3(0.0, 1.25, 0.0)),
		"collision=%s shape=%s" % [str(oak_collision != null), str(oak_cs.position if oak_cs != null else Vector3.ZERO)])

	var deterministic := TreeTools.build_tree(_root, 3, Vector2(-2.0, 6.0), 1.0, 2, 1.02, false)
	_check("TreeBuilder.build_tree 保留旧索引旋转公式与可选无碰撞模式",
		deterministic.name == "Tree_03" and not deterministic.has_node("Collision")
		and is_equal_approx(deterministic.rotation.y, deg_to_rad(float((3 * 37 + 2 * 19) % 360)))
		and deterministic.position.is_equal_approx(Vector3(-2.0, 0.05, 6.0)),
		"name=%s rot=%.3f coll=%s" % [String(deterministic.name), deterministic.rotation.y, str(deterministic.has_node("Collision"))])

	var autumn := KitTools.material(Color("b56a2f"), 0.8)
	var custom_tree := TreeTools.build_tree(_root, 0, Vector2.ZERO, 1.0, 0, 1.0, false, 0, {
		"node_name": "AutumnTree",
		"palette_overrides": {"leaf_mid": autumn},
		"leaf_segments": 6,
		"leaf_rings": 3,
		"collision_layer": 8,
		"collision_mask": 16,
	})
	# With variant 0 and no shift the central crown is the first Foliage mesh and
	# uses the semantic "leaf_mid" material.
	var central_crown: MeshInstance3D = null
	for child in custom_tree.get_children():
		if child is MeshInstance3D and (child as MeshInstance3D).mesh is SphereMesh:
			central_crown = child as MeshInstance3D
			break
	var central_sphere := central_crown.mesh as SphereMesh if central_crown != null else null
	_check("TreeBuilder.build_tree 支持调色板材质覆盖与叶团细分参数",
		central_crown != null and central_crown.material_override == autumn
		and central_sphere != null and central_sphere.radial_segments == 6 and central_sphere.rings == 3,
		"override=%s segments=%d rings=%d" % [str(central_crown.material_override == autumn if central_crown != null else false), int(central_sphere.radial_segments if central_sphere != null else -1), int(central_sphere.rings if central_sphere != null else -1)])

	# ------------------------------------------------------------------
	# FlowerPatchBuilder
	# ------------------------------------------------------------------
	var patch := FlowerTools.build_flower_patch(_root, 5, Vector2(1.0, 2.0), 1, 3, {
		"node_name": "Petals",
		"ground_y": 0.2,
		"seed": 123,
	})
	var patch_blossoms := 0
	for child in patch.get_children():
		if String(child.name).begins_with("Blossom"):
			patch_blossoms += 1
	var head := patch.get_node_or_null("Blossom0/Head")
	var petal_count := 0
	if head != null:
		for child in head.get_children():
			if child is MeshInstance3D and String(child.name) != "Pollen":
				petal_count += 1
	_check("FlowerPatchBuilder.build_flower_patch 可配位置/数量并生成独立花簇",
		patch is Node3D and patch.name == "Petals"
		and patch.position.is_equal_approx(Vector3(1.0, 0.2, 2.0))
		and patch_blossoms == 3 and petal_count == 5
		and patch.get_node_or_null("Blossom0/Head/Pollen") != null
		and _count_meshes(patch) == 33,
		"pos=%s blossoms=%d petals=%d meshes=%d" % [str(patch.position), patch_blossoms, petal_count, _count_meshes(patch)])

	# ------------------------------------------------------------------
	# CottageBuilder: defaults mirror M1 proportions; options are effective
	# ------------------------------------------------------------------
	var cottage := CottageTools.build_cottage(_root)
	var walls := cottage.get_node_or_null("Walls") as MeshInstance3D
	var roof_lower := cottage.get_node_or_null("RoofLower") as MeshInstance3D
	var roof_upper := cottage.get_node_or_null("RoofUpper") as MeshInstance3D
	var eave := cottage.get_node_or_null("EaveTrim") as MeshInstance3D
	var house_col := cottage.get_node_or_null("Collision") as StaticBody3D
	var house_cs := house_col.get_node_or_null("HouseBodyShape") as CollisionShape3D if house_col != null else null
	var house_box := house_cs.shape as BoxShape3D if house_cs != null else null
	var lower_mat := roof_lower.material_override as ShaderMaterial if roof_lower != null else null
	_check("CottageBuilder.build_cottage 默认参数复现 M1 小屋体量/屋檐/屋顶/碰撞",
		cottage is Node3D and cottage.name == "Cottage" and cottage.position.is_equal_approx(Vector3(0.0, 0.05, 0.0))
		and _box_size(walls).is_equal_approx(Vector3(8.0, 2.35, 5.8)) and walls.position.is_equal_approx(Vector3(0.0, 1.515, 0.0))
		and _box_size(eave).is_equal_approx(Vector3(9.0, 0.13, 6.68)) and eave.position.y > 2.57 and eave.position.y < 2.59
		and roof_lower.position.is_equal_approx(Vector3(0.0, 2.61, 0.0))
		and roof_upper.position.is_equal_approx(Vector3(0.0, 3.285, 0.0))
		and house_box != null and house_box.size.is_equal_approx(Vector3(8.24, 3.25, 6.04))
		and house_cs.position.is_equal_approx(Vector3(0.0, 1.625, 0.0))
		and cottage.get_node_or_null("Footing") != null and cottage.get_node_or_null("FrontWindow") != null
		and cottage.get_node_or_null("FlowerBox") != null and cottage.get_node_or_null("LanternGlow") != null
		and cottage.get_node_or_null("NamePlaque") == null,
		"walls=%s roof_y=%.3f/%.3f collision=%s" % [str(_box_size(walls)), roof_lower.position.y if roof_lower != null else -1.0, roof_upper.position.y if roof_upper != null else -1.0, str(house_box.size if house_box != null else Vector3.ZERO)])
	_check("CottageBuilder.build_cottage 默认双坡屋顶使用共享 roof_tiles 着色器材质",
		lower_mat != null and lower_mat.shader != null and lower_mat.shader.resource_path == "res://scripts/common/world/shaders/roof_tiles.gdshader"
		and roof_upper.material_override is ShaderMaterial
		and (roof_upper.material_override as ShaderMaterial).shader.resource_path == "res://scripts/common/world/shaders/roof_tiles.gdshader"
		and lower_mat.get_shader_parameter("base_color") != (roof_upper.material_override as ShaderMaterial).get_shader_parameter("base_color"),
		"shader=%s" % (lower_mat.shader.resource_path if lower_mat != null and lower_mat.shader != null else "null"))

	var custom_house := CottageTools.build_cottage(_root, {
		"node_name": "BlueLodge",
		"id": "blue_lodge",
		"name_zh": "蓝色旅店",
		"plaque": "蓝色旅店",
		"center": Vector2(20.0, 30.0),
		"width": 10.0,
		"depth": 7.0,
		"wall_height": 3.0,
		"plinth_h": 0.32,
		"door_x": 2.0,
		"window_x": -2.2,
		"knob_side": -1.0,
	}, null)
	var custom_walls := custom_house.get_node_or_null("Walls") as MeshInstance3D
	var custom_col := custom_house.get_node_or_null("Collision") as StaticBody3D
	var custom_cs := custom_col.get_node_or_null("HouseBodyShape") as CollisionShape3D if custom_col != null else null
	var custom_box := custom_cs.shape as BoxShape3D if custom_cs != null else null
	var custom_plaque := custom_house.get_node_or_null("NamePlaque") as Node3D
	var plaque_label := custom_plaque.get_node_or_null("Text") as Label3D if custom_plaque != null else null
	_check("CottageBuilder.build_cottage 可改尺寸/台基/高度并自动重排碰撞与招牌",
		custom_house.name == "BlueLodge" and custom_house.position.is_equal_approx(Vector3(20.0, 0.05, 30.0))
		and String(custom_house.get_meta("landmark_id", "")) == "blue_lodge" and String(custom_house.get_meta("display_name_zh", "")) == "蓝色旅店"
		and custom_house.get_node_or_null("DoorFrame") != null
		and custom_house.get_node_or_null("RoofLower") != null
		and custom_house.get_node_or_null("RoofLower").position.y > 3.20
		and custom_walls != null and _box_size(custom_walls).is_equal_approx(Vector3(10.0, 3.0, 7.0))
		and custom_walls.position.is_equal_approx(Vector3(0.0, 1.94, 0.0))
		and custom_box != null and custom_box.size.is_equal_approx(Vector3(10.24, 3.44, 7.24))
		and custom_plaque != null and plaque_label != null and plaque_label.text == "蓝色旅店"
		and plaque_label.font_size == 64,
		"walls=%s walls_y=%.3f collision=%s plaque=%s" % [str(_box_size(custom_walls)), custom_walls.position.y if custom_walls != null else -1.0, str(custom_box.size if custom_box != null else Vector3.ZERO), String(plaque_label.text if plaque_label != null else "null")])

	var blue_wood := KitTools.material(Color("28506a"), 0.8)
	var crimson_roof := KitTools.material(Color("6d2d2d"), 0.72)
	var stylised := CottageTools.build_cottage(_root, {
		"node_name": "StylisedHouse",
		"center": Vector2(-20.0, 5.0),
		"colors": {"cream": "7fa7c9", "frame_dark": Color("202020")},
		"materials": {"wood_dark": blue_wood},
		"roof_lower_material": crimson_roof,
		"with_flower_box": false,
		"with_lantern": false,
		"collision": false,
		"plaque": "",
	})
	var styl_walls := stylised.get_node_or_null("Walls").material_override as StandardMaterial3D
	var styl_frame := stylised.get_node_or_null("DoorFrame").material_override as StandardMaterial3D
	var styl_post: Variant = stylised.get_node_or_null("CornerPost").material_override
	_check("CottageBuilder.build_cottage 支持颜色/材质覆盖并可关闭花箱、灯、碰撞、招牌",
		stylised.name == "StylisedHouse" and stylised.get_node_or_null("RoofLower") != null
		and styl_walls != null and styl_walls.albedo_color.is_equal_approx(Color("7fa7c9"))
		and styl_frame != null and styl_frame.albedo_color.is_equal_approx(Color("202020"))
		and styl_post == blue_wood and stylised.get_node_or_null("RoofLower").material_override == crimson_roof
		and stylised.get_node_or_null("FlowerBox") == null and stylised.get_node_or_null("LanternGlow") == null
		and stylised.get_node_or_null("Collision") == null and stylised.get_node_or_null("NamePlaque") == null,
		"wall=%s frame=%s" % [str(styl_walls.albedo_color if styl_walls != null else Color.BLACK), str(styl_frame.albedo_color if styl_frame != null else Color.BLACK)])

	# ------------------------------------------------------------------
	# Compatibility shims: old Little Root script paths delegate to shared code
	# ------------------------------------------------------------------
	var LegacyKit = load("res://scenes/littleroot/scripts/littleroot_kit.gd")
	var LegacyBuildings = load("res://scenes/littleroot/scripts/littleroot_buildings.gd")
	var LegacyNature = load("res://scenes/littleroot/scripts/littleroot_nature.gd")
	var legacy_wall := LegacyKit.material(Color("346a8a"), 0.8) as StandardMaterial3D
	var legacy_cottage := LegacyBuildings.build_cottage(_root, {"node_name": "LegacyCottage", "center": Vector2(40.0, 0.0)}, null) as Node3D
	var legacy_tree := LegacyNature.build_tree(_root, 2, Vector2(42.0, 0.0), 1.0, 1, 1.0, false) as Node3D
	_check("旧 littleroot_kit/buildings/nature 脚本路径仍可作为兼容包装使用",
		legacy_wall != null and legacy_wall.albedo_color.is_equal_approx(Color("346a8a"))
		and legacy_cottage != null and legacy_cottage.get_node_or_null("RoofLower") != null
		and legacy_tree != null and legacy_tree.name == "Tree_02" and _count_meshes(legacy_tree) == 12
		and LegacyNature.build_pond != null and LegacyNature.palette().size() >= 24,
		"kit_color=%s cottage=%s tree_meshes=%d" % [str(legacy_wall.albedo_color if legacy_wall != null else Color.BLACK), str(legacy_cottage != null), _count_meshes(legacy_tree) if legacy_tree != null else -1])

	_root.queue_free()
	_finish()


func _finish() -> void:
	print("----- World tools smoke summary: %d passed, %d failed -----" % [_passed, _failed])
	if _failed > 0:
		print("FAILED CHECKS: " + ", ".join(_failures))
	print("WORLD_TOOLS_SMOKE_RESULT: %s (%d/%d checks passed)" % ["PASS" if _failed == 0 else "FAIL", _passed, _passed + _failed])
	get_tree().quit(0 if _failed == 0 else 1)
