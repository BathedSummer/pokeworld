extends Node3D
## Visuals for remote players in the 3D world (G2-3).
##
## One lightweight node per remote player: a shared-mesh capsule + a billboard
## name label styled like the G1 NPC placeholders. Snapshot application is a
## diff (add / update / remove), and interpolation runs in _process so the
## scene tree and resources are never rebuilt per frame.

const PlaceholderMaps := preload("res://gdscript/usum/usum_placeholder_maps.gd")

const CAPSULE_RADIUS := 0.32
const CAPSULE_HEIGHT := 1.35
const BODY_COLOR := Color("2fa88a")
const INTERP_SPEED := 12.0

var _capsule_mesh: CapsuleMesh
var _body_material: StandardMaterial3D
## characterId(int) -> {node, visual, label, target_pos, target_yaw}
var _players: Dictionary = {}


func _ready() -> void:
	if _capsule_mesh == null:
		_capsule_mesh = CapsuleMesh.new()
		_capsule_mesh.radius = CAPSULE_RADIUS
		_capsule_mesh.height = CAPSULE_HEIGHT
		_capsule_mesh.radial_segments = 12
		_capsule_mesh.rings = 4
	if _body_material == null:
		_body_material = StandardMaterial3D.new()
		_body_material.albedo_color = BODY_COLOR
		_body_material.roughness = 0.75


## Replace the remote set with the snapshot's player list. `players` already
## excludes self (guarded again here against self_id), so a missing player is
## removed and a new one is spawned.
func apply_snapshot(players: Array, self_id: int = -1) -> void:
	var wanted: Dictionary = {}
	for raw in players:
		if not (raw is Dictionary):
			continue
		var p: Dictionary = raw
		var cid := int(p.get("characterId", 0))
		if cid <= 0 or cid == self_id or wanted.has(cid):
			continue
		wanted[cid] = p
	for cid in _players.keys():
		if not wanted.has(cid):
			_remove_player(int(cid))
	for cid in wanted.keys():
		var p: Dictionary = wanted[cid]
		var pos: Vector3 = p.get("pos", Vector3.ZERO)
		var yaw := float(p.get("yaw", 0.0))
		var name := str(p.get("name", ""))
		_upsert_player(int(cid), name, pos, yaw, true)


## Apply one player.move for another player. Unknown ids are spawned on demand
## (a move may arrive before the next snapshot).
func apply_move(move: Dictionary) -> void:
	var cid := int(move.get("characterId", 0))
	if cid <= 0:
		return
	var pos: Vector3 = move.get("pos", Vector3.ZERO)
	var yaw := float(move.get("yaw", 0.0))
	_upsert_player(cid, str(move.get("name", "")), pos, yaw, false)


func clear() -> void:
	for cid in _players.keys():
		_remove_player(int(cid))
	_players.clear()


func get_remote_count() -> int:
	return _players.size()

func has_remote(character_id: int) -> bool:
	return _players.has(character_id)

func get_remote_node(character_id: int) -> Node3D:
	if not _players.has(character_id):
		return null
	return (_players[character_id] as Dictionary)["node"] as Node3D

func get_remote_name(character_id: int) -> String:
	if not _players.has(character_id):
		return ""
	var label := (_players[character_id] as Dictionary)["label"] as Label3D
	return label.text

func get_target_position(character_id: int) -> Vector3:
	if not _players.has(character_id):
		return Vector3.ZERO
	return (_players[character_id] as Dictionary)["target_pos"] as Vector3

func get_remote_ids() -> Array:
	return _players.keys()


func _process(delta: float) -> void:
	if _players.is_empty() or delta <= 0.0:
		return
	var alpha := 1.0 - exp(-INTERP_SPEED * delta)
	for cid in _players.keys():
		var entry: Dictionary = _players[cid]
		var node := entry["node"] as Node3D
		var visual := entry["visual"] as Node3D
		node.position = node.position.lerp(entry["target_pos"] as Vector3, alpha)
		visual.rotation.y = lerp_angle(visual.rotation.y, float(entry["target_yaw"]), alpha)


func _upsert_player(cid: int, display_name: String, pos: Vector3, yaw: float, snap: bool) -> void:
	if not _players.has(cid):
		_create_player(cid, display_name, pos, yaw, snap)
		return
	var entry: Dictionary = _players[cid]
	if display_name != "":
		var label := entry["label"] as Label3D
		if label.text != display_name:
			label.text = display_name
	entry["target_pos"] = pos
	entry["target_yaw"] = yaw
	if snap:
		(entry["node"] as Node3D).position = pos
		(entry["visual"] as Node3D).rotation.y = yaw


func _create_player(cid: int, display_name: String, pos: Vector3, yaw: float, _snap: bool) -> void:
	if _capsule_mesh == null:
		_ready()
	var node := Node3D.new()
	node.name = "Remote_%d" % cid
	node.position = pos
	# Remote players must never collide with the local character body.
	var visual := Node3D.new()
	visual.name = "Visual"
	visual.rotation.y = yaw
	node.add_child(visual)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "Body"
	mesh_instance.mesh = _capsule_mesh
	mesh_instance.material_override = _body_material
	mesh_instance.position = Vector3(0.0, CAPSULE_HEIGHT * 0.5, 0.0)
	visual.add_child(mesh_instance)

	var label := Label3D.new()
	label.name = "NameLabel"
	label.text = display_name if display_name != "" else "玩家%d" % cid
	label.position = Vector3(0.0, CAPSULE_HEIGHT + 0.45, 0.0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 40
	label.pixel_size = 0.008
	label.outline_size = 10
	label.no_depth_test = true
	label.font = PlaceholderMaps.make_ui_font()
	node.add_child(label)

	add_child(node)
	_players[cid] = {
		"node": node,
		"visual": visual,
		"label": label,
		"target_pos": pos,
		"target_yaw": yaw,
	}


func _remove_player(cid: int) -> void:
	if not _players.has(cid):
		return
	var entry: Dictionary = _players[cid]
	var node := entry["node"] as Node3D
	_players.erase(cid)
	if is_instance_valid(node):
		node.queue_free()
