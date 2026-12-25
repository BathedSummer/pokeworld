class_name GroundBuilder
extends RefCounted
## Reusable horizontal ground/floor construction.
##
## Build a walkable StaticBody3D plus one or more textured surfaces. The
## collision top and the visual plane are separate calls on purpose: outdoor
## scenes can layer a tiled apron under an atlas ground, while simple rooms can
## call only `build_collision()` + `add_flat_surface()`.

const Kit = preload("res://scripts/common/world/world_kit.gd")


static func _to_vec2(value: Variant) -> Vector2:
	if value is Vector2:
		return value
	if value is Vector3:
		return Vector2(value.x, value.z)
	if value is float or value is int:
		return Vector2(float(value), float(value))
	return Vector2.ZERO


static func _resolve_texture(value: Variant) -> Texture2D:
	if value is Texture2D:
		return value as Texture2D
	if value is String or value is StringName:
		return load(String(value)) as Texture2D
	return null


static func _apply_common_material_fields(mat: StandardMaterial3D, options: Dictionary, default_filter: int, default_roughness: float, default_specular: float) -> void:
	mat.albedo_color = options.get("albedo_color", Color.WHITE)
	mat.roughness = float(options.get("roughness", default_roughness))
	mat.metallic_specular = float(options.get("metallic_specular", default_specular))
	mat.texture_filter = int(options.get("texture_filter", default_filter))


static func build_collision(parent: Node, options: Dictionary = {}) -> StaticBody3D:
	## Create a box-shaped walkable ground/floor body.
	##
	## options:
	##   name (String)            body name, default "Ground"
	##   shape_name (String)      collision shape name, default "GroundCollision"
	##   size (Vector2 | float)   XZ footprint in metres, default 32×32
	##   top_y (float)            local walkable top height, default 0.0
	##   thickness (float)        downward thickness, default 1.0
	##   center (Vector2)         XZ offset relative to parent, default zero
	##   collision_layer/mask     default 1/1
	var body_name := String(options.get("name", "Ground"))
	var shape_name := String(options.get("shape_name", "GroundCollision"))
	var size := _to_vec2(options.get("size", Vector2(32.0, 32.0)))
	var top_y := float(options.get("top_y", 0.0))
	var thickness := maxf(float(options.get("thickness", 1.0)), 0.01)
	var center := _to_vec2(options.get("center", Vector2.ZERO))

	var body := StaticBody3D.new()
	body.name = body_name
	body.collision_layer = int(options.get("collision_layer", 1))
	body.collision_mask = int(options.get("collision_mask", 1))
	body.position = Vector3(center.x, 0.0, center.y)
	parent.add_child(body)
	Kit.add_static_box(
		body,
		Vector3(size.x, thickness, size.y),
		Vector3(0.0, top_y - thickness * 0.5, 0.0),
		shape_name
	)
	return body


static func add_tiled_surface(parent: Node3D, texture: Variant, options: Dictionary = {}) -> MeshInstance3D:
	## Add a flat horizontal plane whose texture repeats seamlessly.
	##
	## options:
	##   name (String)        default "TiledGround"
	##   size (Vector2|float) default 32×32 metres
	##   y (float)            local plane height, default 0.0
	##   center (Vector2)     XZ offset relative to parent, default zero
	##   tile_size (float)    metres per texture repeat, default 1.6
	##   uv_repeat (Vector2)  explicit repeats; overrides tile_size
	##   texture_filter (int) BaseMaterial3D.TEXTURE_FILTER_* (default nearest + mipmaps + anisotropic)
	##   roughness / metallic_specular / albedo_color / cast_shadow / rotation_degrees
	var size := _to_vec2(options.get("size", Vector2(32.0, 32.0)))
	var tile_size := maxf(float(options.get("tile_size", 1.6)), 0.0001)
	var uv_repeat := _to_vec2(options.get("uv_repeat", Vector2(size.x, size.y) / tile_size))
	if uv_repeat == Vector2.ZERO:
		uv_repeat = Vector2.ONE
	return _add_surface(
		parent,
		texture,
		options,
		"TiledGround",
		true,
		uv_repeat,
		BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC,
		0.96,
		0.06,
		size
	)


static func add_atlas_surface(parent: Node3D, texture: Variant, options: Dictionary = {}) -> MeshInstance3D:
	## Add a single non-repeating painted ground/floor atlas plane.
	##
	## options:
	##   name (String)        default "AtlasGround"
	##   size (Vector2|float) default 32×32 metres
	##   y (float)            local plane height, default 0.0
	##   center (Vector2)     XZ offset relative to parent, default zero
	##   texture_filter (int) default linear + mipmaps + anisotropic
	##   roughness / metallic_specular / albedo_color / cast_shadow / rotation_degrees
	var size := _to_vec2(options.get("size", Vector2(32.0, 32.0)))
	return _add_surface(
		parent,
		texture,
		options,
		"AtlasGround",
		false,
		Vector2.ONE,
		BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC,
		0.94,
		0.08,
		size
	)


static func _add_surface(
	parent: Node3D,
	texture: Variant,
	options: Dictionary,
	default_name: String,
	repeat: bool,
	uv_scale: Vector2,
	default_filter: int,
	default_roughness: float,
	default_specular: float,
	size: Vector2
) -> MeshInstance3D:
	var center := _to_vec2(options.get("center", Vector2.ZERO))
	var y := float(options.get("y", 0.0))
	var tex := _resolve_texture(texture)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	_apply_common_material_fields(mat, options, default_filter, default_roughness, default_specular)
	mat.texture_repeat = repeat
	mat.uv1_scale = Vector3(uv_scale.x, uv_scale.y, 1.0)

	var plane := PlaneMesh.new()
	plane.size = size
	var node_name := String(options.get("name", default_name))
	var rotation_degrees := options.get("rotation_degrees", Vector3.ZERO) as Vector3
	var mi := Kit.add_mesh(parent, plane, Vector3(center.x, y, center.y), mat, node_name, rotation_degrees)
	if not bool(options.get("cast_shadow", false)):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta("ground_surface", "tiled" if repeat else "atlas")
	mi.set_meta("size", size)
	return mi
