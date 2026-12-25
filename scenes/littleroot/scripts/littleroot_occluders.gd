extends Node
## Foreground cutaway for the fixed south-facing isometric camera.
##
## The camera looks from +Z towards -Z at 45 degrees.  Anything tall that sits
## south of the player can therefore cover the capsule: the north archway sign
## while passing underneath, the foreground crowns at the south boundary, or a
## house when walking behind it.  This helper watches the player's projected
## silhouette and temporarily hides only the occluders that actually overlap
## it.  Collision bodies stay active while their visuals are hidden.
##
## Visibility (rather than GeometryInstance3D.transparency, which is a no-op
## under the project's Mobile + D3D12 runtime) is toggled with hysteresis so
## the scene never flickers at the overlap boundary.

const Z_MARGIN := 0.04
const BOX_RESTORE_PADDING_PX := 14.0
const TREE_RESTORE_GROW := 1.12
const TREE_RESTORE_PADDING_PX := 5.0
const PLAYER_CENTER_HEIGHT := 0.92
const PLAYER_HEAD_HEIGHT := 1.86
const PLAYER_HALF_WIDTH := 0.46

const BOX_PATHS: Array[String] = [
	"Landmarks/PlayerHome",
	"Landmarks/RivalHome",
	"Landmarks/BirchLab",
	"Signs/Route101Gate",
]

var _player: Node3D
var _boxes: Array[Dictionary] = []
var _trees: Array[Dictionary] = []
var _setup_done := false


func _ready() -> void:
	set_process(true)


func _process(_delta: float) -> void:
	if not _ensure_setup():
		return
	if not is_instance_valid(_player):
		_player = null
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var view_size := get_viewport().get_visible_rect().size
	if view_size.y <= 1.0:
		return
	var player_pos := _player.global_position
	var left_probe := cam.unproject_position(player_pos + Vector3(-PLAYER_HALF_WIDTH, PLAYER_CENTER_HEIGHT, 0.0))
	var right_probe := cam.unproject_position(player_pos + Vector3(PLAYER_HALF_WIDTH, PLAYER_CENTER_HEIGHT, 0.0))
	var feet_probe := cam.unproject_position(player_pos)
	var head_probe := cam.unproject_position(player_pos + Vector3(0.0, PLAYER_HEAD_HEIGHT, 0.0))
	var player_rect := Rect2(
		Vector2(minf(left_probe.x, right_probe.x), minf(feet_probe.y, head_probe.y)),
		Vector2(absf(right_probe.x - left_probe.x), absf(feet_probe.y - head_probe.y))
	)
	var px_per_unit := absf(right_probe.x - left_probe.x) / (PLAYER_HALF_WIDTH * 2.0)
	if px_per_unit <= 0.0001:
		return

	for box in _boxes:
		var was_hidden: bool = box["hidden"]
		var hide := false
		if float(box["center_z"]) > player_pos.z + Z_MARGIN:
			var pad := BOX_RESTORE_PADDING_PX if was_hidden else 0.0
			var box_rect := _project_aabb(cam, box["aabb"] as AABB).grow(pad)
			hide = box_rect.intersects(player_rect, true)
		if hide != was_hidden:
			for target in box["targets"]:
				(target as Node3D).visible = not hide
			box["hidden"] = hide

	for tree in _trees:
		var tree_x: float = tree["x"]
		var tree_z: float = tree["z"]
		var tree_scale: float = tree["scale"]
		var was_hidden: bool = tree["hidden"]
		var hide := false
		if tree_z > player_pos.z + Z_MARGIN:
			var dx := absf(tree_x - player_pos.x)
			var dz := tree_z - player_pos.z
			if dx < 2.35 * tree_scale and dz < 6.2 * tree_scale:
				var grow := TREE_RESTORE_GROW if was_hidden else 1.0
				var pad := TREE_RESTORE_PADDING_PX if was_hidden else 0.0
				for blob in tree["blobs"]:
					var mi := blob as MeshInstance3D
					var blob_pos := mi.global_position
					if blob_pos.z <= player_pos.z + Z_MARGIN:
						continue
					var bscale := mi.global_transform.basis.get_scale()
					var radius_world := maxf(bscale.x, maxf(bscale.y, bscale.z)) * (mi.mesh as SphereMesh).radius
					var center_px := cam.unproject_position(blob_pos)
					if _circle_rect_overlap(center_px, radius_world * px_per_unit * grow, player_rect, pad):
						hide = true
						break
		if hide != was_hidden:
			(tree["node"] as Node3D).visible = not hide
			tree["hidden"] = hide


func _ensure_setup() -> bool:
	if _setup_done:
		return true
	var town := get_parent()
	if town == null or not is_instance_valid(town):
		return false
	var world := town.get_parent()
	if world == null:
		return false
	var main := world.get_parent()
	if main == null:
		return false
	_player = main.get_node_or_null("Player") as Node3D
	if _player == null:
		return false
	for path in BOX_PATHS:
		var node := town.get_node_or_null(path) as Node3D
		if node == null:
			continue
		var bounds := _world_aabb(node)
		if bounds.size.x <= 0.001 and bounds.size.y <= 0.001 and bounds.size.z <= 0.001:
			continue
		var targets: Array[Node3D] = [node]
		if path == "Signs/Route101Gate":
			# Keep the two posts (with their lanterns) framing the road; only
			# fold away the overhead board, top beams and braces that can cover
			# the player while passing underneath.
			targets.clear()
			for part in node.get_children():
				if part is Node3D and absf((part as Node3D).position.x) < 1.7 and (part as Node3D).position.y >= 2.2:
					targets.append(part as Node3D)
		_boxes.append({
			"node": node,
			"targets": targets,
			"aabb": bounds,
			"center_z": bounds.get_center().z,
			"hidden": false,
		})
	var trees_root := town.get_node_or_null("Vegetation/Trees")
	if trees_root != null:
		for child in trees_root.get_children():
			if not (child is Node3D):
				continue
			var tree := child as Node3D
			var blobs: Array[MeshInstance3D] = []
			for leaf in tree.get_children():
				if leaf is MeshInstance3D and (leaf as MeshInstance3D).mesh is SphereMesh:
					blobs.append(leaf as MeshInstance3D)
			if blobs.is_empty():
				continue
			var gp := tree.global_position
			_trees.append({
				"node": tree,
				"blobs": blobs,
				"x": gp.x,
				"z": gp.z,
				"scale": tree.global_transform.basis.get_scale().x,
				"hidden": false,
			})
	_setup_done = true
	return true


func _world_aabb(root: Node3D) -> AABB:
	var acc := AABB()
	var has_points := false
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			var mi := n as MeshInstance3D
			var local_bounds := mi.get_aabb()
			var xf := mi.global_transform
			for i in 8:
				var p := xf * local_bounds.get_endpoint(i)
				if has_points:
					acc = acc.expand(p)
				else:
					acc = AABB(p, Vector3.ZERO)
					has_points = true
		for c in n.get_children():
			stack.append(c)
	return acc


func _project_aabb(cam: Camera3D, bounds: AABB) -> Rect2:
	var mn := Vector2(INF, INF)
	var mx := Vector2(-INF, -INF)
	for i in 8:
		var sp := cam.unproject_position(bounds.get_endpoint(i))
		mn.x = minf(mn.x, sp.x)
		mn.y = minf(mn.y, sp.y)
		mx.x = maxf(mx.x, sp.x)
		mx.y = maxf(mx.y, sp.y)
	return Rect2(mn, mx - mn)


func _circle_rect_overlap(center: Vector2, radius_px: float, rect: Rect2, pad_px: float) -> bool:
	var grown := rect.grow(pad_px)
	var nearest := Vector2(
		clampf(center.x, grown.position.x, grown.end.x),
		clampf(center.y, grown.position.y, grown.end.y)
	)
	return center.distance_squared_to(nearest) <= radius_px * radius_px


func get_occluder_debug_state() -> Dictionary:
	## Small introspection surface for tests and live verification.
	var hidden_boxes: Array[String] = []
	for box in _boxes:
		if bool(box["hidden"]):
			hidden_boxes.append((box["node"] as Node3D).name)
	var hidden_trees := 0
	for tree in _trees:
		if bool(tree["hidden"]):
			hidden_trees += 1
	return {
		"boxes": _boxes.size(),
		"trees": _trees.size(),
		"hidden_boxes": hidden_boxes,
		"hidden_trees": hidden_trees,
	}
