class_name WorldKit
extends RefCounted
## Reusable low-poly 3D construction primitives for PokemonWorld.
##
## Pure, deterministic, runtime-only helpers: materials, primitive meshes,
## labels/plaques, generated roof/ellipse meshes and static collision shapes.
## Nothing here depends on the Little Root scene or its layout; scenes should
## build on top of this kit instead of re-implementing basic shapes.


static func material(
	color: Color,
	roughness: float = 0.86,
	metallic: float = 0.0,
	emission_color: Color = Color(0, 0, 0),
	emission_energy: float = 0.0,
	double_sided: bool = true,
	unshaded: bool = false
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	if double_sided:
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	if unshaded:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if emission_energy > 0.0:
		mat.emission_enabled = true
		mat.emission = emission_color
		mat.emission_energy_multiplier = emission_energy
	return mat


static func shader_material(shader_path: String, params: Dictionary = {}) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(shader_path) as Shader
	for key in params.keys():
		mat.set_shader_parameter(key, params[key])
	return mat


static func add_mesh(parent: Node, mesh: Mesh, pos: Vector3, mat: Material, node_name: String, rotation_degrees: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.position = pos
	mi.rotation_degrees = rotation_degrees
	if mat != null:
		mi.material_override = mat
	parent.add_child(mi)
	return mi


static func add_box(
	parent: Node,
	size: Vector3,
	pos: Vector3,
	mat: Material,
	node_name: String = "Box",
	rotation_degrees: Vector3 = Vector3.ZERO,
	shadow: bool = true
) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := add_mesh(parent, mesh, pos, mat, node_name, rotation_degrees)
	if not shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


static func add_cylinder(
	parent: Node,
	radius_bottom: float,
	radius_top: float,
	height: float,
	pos: Vector3,
	mat: Material,
	node_name: String = "Cylinder",
	radial_segments: int = 14,
	rotation_degrees: Vector3 = Vector3.ZERO
) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = radius_bottom
	mesh.top_radius = radius_top
	mesh.height = height
	mesh.radial_segments = radial_segments
	mesh.rings = 1
	return add_mesh(parent, mesh, pos, mat, node_name, rotation_degrees)


static func add_sphere(
	parent: Node,
	radius: float,
	pos: Vector3,
	mat: Material,
	node_name: String = "Sphere",
	scale: Vector3 = Vector3.ONE,
	radial_segments: int = 10,
	rings: int = 5
) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = radial_segments
	mesh.rings = rings
	var mi := add_mesh(parent, mesh, pos, mat, node_name)
	mi.scale = scale
	return mi


static func add_torus(
	parent: Node,
	inner_radius: float,
	outer_radius: float,
	pos: Vector3,
	mat: Material,
	node_name: String = "Torus",
	rotation_degrees: Vector3 = Vector3.ZERO,
	rings: int = 20,
	ring_segments: int = 8
) -> MeshInstance3D:
	var mesh := TorusMesh.new()
	mesh.inner_radius = inner_radius
	mesh.outer_radius = outer_radius
	mesh.rings = rings
	mesh.ring_segments = ring_segments
	return add_mesh(parent, mesh, pos, mat, node_name, rotation_degrees)


static func add_label_3d(
	parent: Node,
	text: String,
	pos: Vector3,
	pixel_size: float,
	color: Color,
	font: Font,
	font_size: int = 48,
	node_name: String = "Label3D",
	outline_size: int = 0,
	outline_color: Color = Color(0, 0, 0, 0)
) -> Label3D:
	var label := Label3D.new()
	label.name = node_name
	label.text = text
	label.position = pos
	label.pixel_size = pixel_size
	label.modulate = color
	if font != null:
		label.font = font
	label.font_size = font_size
	label.outline_size = outline_size
	label.outline_modulate = outline_color
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.no_depth_test = false
	label.shaded = false
	label.double_sided = false
	label.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(label)
	return label


static func add_capsule_like_plaque(parent: Node, pos: Vector3, text: String, font: Font, width_m: float, height_m: float, background: Color, ink: Color, node_name: String = "Plaque", rotation_deg: Vector3 = Vector3.ZERO) -> Node3D:
	## Nameplate: rim + inset face + Label3D. The optional rotation lets a
	## plaque follow a roof slope or tilt toward the fixed isometric camera;
	## glyphs are sized from the board itself so short names stay legible.
	var root := Node3D.new()
	root.name = node_name
	root.position = pos
	root.rotation_degrees = rotation_deg
	parent.add_child(root)
	var rim := material(Color("4b3a40"), 0.8)
	var face := material(background, 0.72)
	add_box(root, Vector3(width_m + 0.10, height_m + 0.10, 0.07), Vector3.ZERO, rim, "Rim")
	add_box(root, Vector3(width_m, height_m, 0.085), Vector3(0, 0, 0.012), face, "Face")
	add_box(root, Vector3(width_m - 0.12, 0.025, 0.095), Vector3(0, height_m * 0.5 - 0.11, 0.02), material(ink.lightened(0.25), 0.7), "TopPin")
	add_box(root, Vector3(width_m - 0.12, 0.025, 0.095), Vector3(0, -height_m * 0.5 + 0.11, 0.02), material(ink.lightened(0.25), 0.7), "BottomPin")
	var font_px := 64
	var units := 0.0
	for i in text.length():
		units += 1.0 if text.unicode_at(i) > 0x2E7F else 0.60
	units = maxf(units, 1.0)
	var px_height := (height_m * 0.72) / float(font_px)
	var px_width := (width_m * 0.90) / (units * float(font_px))
	var px := clampf(minf(px_height, px_width), 0.0012, 0.012)
	add_label_3d(root, text, Vector3(0, 0.0, 0.068), px, ink, font, font_px, "Text")
	return root


static func _quad(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, normal: Vector3, uv0: Vector2, uv1: Vector2, uv2: Vector2, uv3: Vector2) -> void:
	# Two front-facing triangles; roof materials are cull-disabled so winding
	# never hides a face, while the explicit normals keep lighting correct.
	for v in [p0, p1, p2, p0, p2, p3]:
		st.set_normal(normal)
		if v == p0:
			st.set_uv(uv0)
		elif v == p1:
			st.set_uv(uv1)
		elif v == p2:
			st.set_uv(uv2)
		else:
			st.set_uv(uv3)
		st.add_vertex(v)


static func make_truncated_hip_mesh(bottom: Vector2, top: Vector2, height: float) -> ArrayMesh:
	## Rectangular bottom -> rectangular top hip/mansard shell. X = width,
	## Z = depth, Y rises from 0 to height. UVs are in metres.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bw := bottom.x * 0.5
	var bd := bottom.y * 0.5
	var tw := top.x * 0.5
	var td := top.y * 0.5
	var b_nw := Vector3(-bw, 0, -bd)
	var b_ne := Vector3(bw, 0, -bd)
	var b_se := Vector3(bw, 0, bd)
	var b_sw := Vector3(-bw, 0, bd)
	var t_nw := Vector3(-tw, height, -td)
	var t_ne := Vector3(tw, height, -td)
	var t_se := Vector3(tw, height, td)
	var t_sw := Vector3(-tw, height, td)
	var dx := bw - tw
	var dz := bd - td
	var slope_front := sqrt(height * height + dz * dz)
	var slope_side := sqrt(height * height + dx * dx)
	var n_front := Vector3(0, dz, height).normalized()
	var n_back := Vector3(0, dz, -height).normalized()
	var n_side_west := Vector3(-height, dx, 0).normalized()
	var n_side_east := Vector3(height, dx, 0).normalized()
	# +Z (front / south facade)
	_quad(st, b_sw, b_se, t_se, t_sw, n_front,
		Vector2(0, 0), Vector2(bottom.x, 0), Vector2(tw + bw, slope_front), Vector2(bw - tw, slope_front))
	# -Z (back / north)
	_quad(st, b_ne, b_nw, t_nw, t_ne, n_back,
		Vector2(0, 0), Vector2(bottom.x, 0), Vector2(tw + bw, slope_front), Vector2(bw - tw, slope_front))
	# -X (west)
	_quad(st, b_nw, b_sw, t_sw, t_nw, n_side_west,
		Vector2(0, 0), Vector2(bottom.y, 0), Vector2(td + bd, slope_side), Vector2(bd - td, slope_side))
	# +X (east)
	_quad(st, b_se, b_ne, t_ne, t_se, n_side_east,
		Vector2(0, 0), Vector2(bottom.y, 0), Vector2(td + bd, slope_side), Vector2(bd - td, slope_side))
	# top cap
	_quad(st, t_nw, t_ne, t_se, t_sw, Vector3.UP,
		Vector2(0, 0), Vector2(top.x, 0), Vector2(top.x, top.y), Vector2(0, top.y))
	return st.commit()


static func add_truncated_hip_roof(
	parent: Node,
	node_name: String,
	base_center: Vector3,
	bottom: Vector2,
	top: Vector2,
	height: float,
	mat: Material
) -> MeshInstance3D:
	var mesh := make_truncated_hip_mesh(bottom, top, height)
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.position = base_center
	mi.material_override = mat
	parent.add_child(mi)
	return mi


static func add_static_box(body: StaticBody3D, shape_size: Vector3, pos: Vector3, node_name: String, rotation_degrees: Vector3 = Vector3.ZERO) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	cs.name = node_name
	var box := BoxShape3D.new()
	box.size = shape_size
	cs.shape = box
	cs.position = pos
	cs.rotation_degrees = rotation_degrees
	body.add_child(cs)
	return cs


static func add_static_cylinder(body: StaticBody3D, radius: float, height: float, pos: Vector3, node_name: String) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	cs.name = node_name
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = height
	cs.shape = shape
	cs.position = pos
	body.add_child(cs)
	return cs


static func add_static_capsule(body: StaticBody3D, radius: float, height: float, pos: Vector3, node_name: String, rotation_degrees: Vector3 = Vector3.ZERO) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	cs.name = node_name
	var shape := CapsuleShape3D.new()
	shape.radius = radius
	shape.height = height
	cs.shape = shape
	cs.position = pos
	cs.rotation_degrees = rotation_degrees
	body.add_child(cs)
	return cs


static func make_ellipse_disc_mesh(rx: float, rz: float, segments: int = 56, uv_from_world: bool = true) -> ArrayMesh:
	## Flat fan disc in the XZ plane, facing +Y. UV: 0..1 across the ellipse.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center := Vector3.ZERO
	for i in segments:
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		var p0 := Vector3(cos(a0) * rx, 0.0, sin(a0) * rz)
		var p1 := Vector3(cos(a1) * rx, 0.0, sin(a1) * rz)
		var tri := [center, p1, p0]
		for p in tri:
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(p.x / (rx * 2.0) + 0.5, p.z / (rz * 2.0) + 0.5))
			st.add_vertex(p)
	return st.commit()


static func make_ellipse_ring_mesh(rx_outer: float, rz_outer: float, rx_inner: float, rz_inner: float, height: float, segments: int = 56) -> ArrayMesh:
	## Bank rim: a low outer wall and a flat top annulus between the outer
	## ellipse and the inner water ellipse. Bottom is open (hidden).
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segments:
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		var o0t := Vector3(cos(a0) * rx_outer, height, sin(a0) * rz_outer)
		var o1t := Vector3(cos(a1) * rx_outer, height, sin(a1) * rz_outer)
		var o0b := Vector3(o0t.x, 0.0, o0t.z)
		var o1b := Vector3(o1t.x, 0.0, o1t.z)
		var i0t := Vector3(cos(a0) * rx_inner, height, sin(a0) * rz_inner)
		var i1t := Vector3(cos(a1) * rx_inner, height, sin(a1) * rz_inner)
		# outer skirt
		var n0 := Vector3(cos(a0) / maxf(rx_outer, 0.001), 0.0, sin(a0) / maxf(rz_outer, 0.001)).normalized()
		var n1 := Vector3(cos(a1) / maxf(rx_outer, 0.001), 0.0, sin(a1) / maxf(rz_outer, 0.001)).normalized()
		for item in [
			[o0b, n0, Vector2(0, 0)], [o1b, n1, Vector2(1, 0)], [o1t, n1, Vector2(1, 1)],
			[o0b, n0, Vector2(0, 0)], [o1t, n1, Vector2(1, 1)], [o0t, n0, Vector2(0, 1)],
		]:
			st.set_normal(item[1])
			st.set_uv(item[2])
			st.add_vertex(item[0])
		# top annulus
		for item in [
			[o0t, Vector2(0, 0)], [o1t, Vector2(1, 0)], [i1t, Vector2(1, 1)],
			[o0t, Vector2(0, 0)], [i1t, Vector2(1, 1)], [i0t, Vector2(0, 1)],
		]:
			st.set_normal(Vector3.UP)
			st.set_uv(item[1])
			st.add_vertex(item[0])
	return st.commit()


static func rng_for(seed_value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return rng
