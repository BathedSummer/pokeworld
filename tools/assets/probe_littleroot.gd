extends SceneTree
## Read-only smoke probe: confirms Godot imported the generated PNGs as
## Texture2D resources with the expected pixel dimensions.
##
## Run from the project root:
##   Godot --headless --path <project> --script res://tools/assets/probe_littleroot.gd

const EXPECTED := {
	"res://assets/littleroot/littleroot_bottom.png": Vector2i(320, 320),
	"res://assets/littleroot/littleroot_top.png": Vector2i(320, 320),
	"res://assets/littleroot/littleroot_full.png": Vector2i(320, 320),
	"res://assets/littleroot/littleroot_opaque.png": Vector2i(320, 320),
	"res://assets/littleroot/littleroot_preview.png": Vector2i(1280, 1280),
	"res://assets/littleroot/littleroot_tileset.png": Vector2i(128, 1312),
}


func _initialize() -> void:
	var failures: Array[String] = []
	for path: String in EXPECTED:
		var resource: Resource = ResourceLoader.load(path, "Texture2D")
		var texture: Texture2D = resource as Texture2D
		if texture == null:
			failures.append("%s did not load as Texture2D" % path)
			continue
		var actual: Vector2i = Vector2i(texture.get_width(), texture.get_height())
		if actual != EXPECTED[path]:
			failures.append("%s is %s, expected %s" % [path, actual, EXPECTED[path]])
			continue
		print("OK %s %dx%d class=%s" % [path, actual.x, actual.y, texture.get_class()])
	if not failures.is_empty():
		for failure: String in failures:
			push_error(failure)
		quit(1)
		return
	print("LITTLEROOT_GODOT_LOAD_OK: %d imported textures" % EXPECTED.size())
	quit(0)
