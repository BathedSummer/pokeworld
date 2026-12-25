extends SceneTree
func _initialize() -> void:
	var CB = preload("res://scripts/common/world/cottage_builder.gd")
	var host := Node3D.new()
	var opts := {"node_name": "Cottage", "center": Vector2.ZERO, "ground_y": 0.0, "plaque": "自己的家"}
	var root: Node3D = CB.build_cottage(host, opts)
	var n := 0
	for c in root.get_children():
		if c is MeshInstance3D:
			n += 1
	print("COTTAGE_MESH_COUNT=", n, " nodes=", _count(root))
	quit()
func _count(n: Node) -> int:
	var t := 1
	for c in n.get_children():
		t += _count(c)
	return t
