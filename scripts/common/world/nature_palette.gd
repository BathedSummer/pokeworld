class_name NaturePalette
extends RefCounted
## Shared low-poly nature palette for reusable vegetation and water dressing.
## Materials are cached once per process so thousands of foliage spheres share
## the same few material resources.

const Kit = preload("res://scripts/common/world/world_kit.gd")

static var _materials: Dictionary = {}


static func _mat(key: String, color: Color, roughness: float = 0.88, emission: Color = Color.BLACK, emission_energy: float = 0.0) -> StandardMaterial3D:
	if not _materials.has(key):
		_materials[key] = Kit.material(color, roughness, 0.0, emission, emission_energy)
	return _materials[key] as StandardMaterial3D


static func palette() -> Dictionary:
	if not _materials.is_empty():
		return _materials
	_mat("trunk", Color("8b5e44"), 0.94)
	_mat("trunk_dark", Color("6e4a3a"), 0.95)
	_mat("leaf_deep", Color("2c9061"), 0.92)
	_mat("leaf_mid", Color("3bb074"), 0.90)
	_mat("leaf_light", Color("55ca82"), 0.86)
	_mat("leaf_bright", Color("76df8e"), 0.82)
	_mat("leaf_sun", Color("a6ef9d"), 0.80)
	_mat("stem", Color("398e55"), 0.88)
	_mat("leaf_flower", Color("2d9257"), 0.86)
	_mat("petal_pink", Color("ff7793"), 0.58, Color("ff7793"), 0.10)
	_mat("petal_red", Color("f05e6c"), 0.58, Color("f05e6c"), 0.08)
	_mat("petal_light", Color("ff9bae"), 0.58)
	_mat("petal_peach", Color("ffb38d"), 0.58)
	_mat("pollen", Color("ffe37b"), 0.50, Color("ffd866"), 0.25)
	_mat("stone", Color("97a6a0"), 0.92)
	_mat("stone_light", Color("c3c8b7"), 0.92)
	_mat("stone_dark", Color("71858a"), 0.90)
	_mat("bank", Color("cbb88c"), 0.94)
	_mat("bank_wet", Color("8f9c7e"), 0.90)
	_mat("lily", Color("3aa56e"), 0.62)
	_mat("lily_light", Color("62c889"), 0.60)
	_mat("reed", Color("5b8f4b"), 0.86)
	_mat("reed_dark", Color("3f7744"), 0.88)
	_mat("cattail", Color("80533e"), 0.90)
	_mat("foam", Color("e3faf1"), 0.45, Color("d9fff4"), 0.18)
	_mat("lotus", Color("ffe6ef"), 0.55, Color("ffe6ef"), 0.10)
	_mat("pond_water_cutout", Color("2b98ae"), 0.30)
	return _materials


static func material(key: String) -> Material:
	return palette()[key] as Material
