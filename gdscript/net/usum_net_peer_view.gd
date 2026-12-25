extends Node3D
## Placeholder renderer for remote characters (G2).
##
## Spawns one small placeholder (colored CapsuleMesh + Label3D name) per remote
## character id and positions it from a UsumNetInterpolator every frame.
## It has no dependency on usum_world/usum_player: the caller feeds it via
## on_snapshot() / upsert_peer() (typically connected to UsumNetClient's
## world_snapshot / player_moved / map_changed signals), or simply adds a
## child per peer and calls upsert_peer() itself.
##
## Interpolation timing is owned by UsumNetInterpolator: on_snapshot() syncs
## the interpolator clock to the snapshot's serverTime, and _process() advances
## it by real delta; sampled render time = clock - interpolation_delay_ms.
## update_mode:
##   "interpolate" (default): play back samples between the last two states
##   "latest":                snap to the newest received state (no delay)

enum InterpMode { INTERPOLATE, LATEST }

## Character id that is never materialized as a remote peer (local player).
@export var local_character_id: int = -1
@export var interpolation_delay_ms: float = 100.0
@export var interp_mode: int = InterpMode.INTERPOLATE
@export var body_radius: float = 0.32
@export var body_height: float = 1.3
@export var label_height: float = 1.75
@export var label_pixel_size: float = 0.004
@export var label_font_size: int = 48
@export var use_text_outline: bool = true
@export var enabled: bool = true
## Per-peer base colors, cycled by insertion order.
@export var peer_colors: Array[Color] = [
	Color(0.95, 0.42, 0.36),
	Color(0.36, 0.68, 0.95),
	Color(0.55, 0.85, 0.42),
	Color(0.95, 0.80, 0.36),
	Color(0.78, 0.50, 0.95),
	Color(0.95, 0.55, 0.78),
]

const InterpolatorScript = preload("res://gdscript/net/usum_net_interpolator.gd")

## characterId -> {node: Node3D, name: String, color_index: int}
var _peers: Dictionary = {}
var _interp = null
var _holder: Node3D = null


func _init() -> void:
	_interp = InterpolatorScript.new()
	_interp.interpolation_delay_ms = interpolation_delay_ms


func _ready() -> void:
	_holder = Node3D.new()
	_holder.name = "Peers"
	add_child(_holder)


func set_interpolation_delay_ms(ms: float) -> void:
	interpolation_delay_ms = ms
	if _interp != null:
		_interp.interpolation_delay_ms = ms


## Feed a world.snapshot payload: sync clock, upsert all players, drop peers
## that are no longer present. The local character is ignored when
## local_character_id >= 0; self may still be rendered if it appears in
## "players" and is not the local id.
func on_snapshot(snapshot: Dictionary) -> void:
	if not enabled or _interp == null:
		return
	var server_time: float = float(snapshot.get("serverTime", 0.0))
	if server_time > 0.0:
		_interp.clock_ms = server_time
	var players_v = snapshot.get("players", [])
	if not (players_v is Array):
		players_v = []
	var seen: Array = []
	for pv in players_v:
		if not (pv is Dictionary):
			continue
		var p: Dictionary = pv
		var cid: int = int(p.get("characterId", -1))
		if cid < 0 or cid == local_character_id:
			continue
		seen.append(cid)
		upsert_peer(cid, str(p.get("name", "")), _to_vec3(p.get("pos", null)), float(p.get("yaw", 0.0)), server_time)
	if _interp != null:
		_interp.prune(seen)
	# Remove view nodes whose interpolator state was pruned.
	for cid in _peers.keys():
		if not seen.has(cid):
			_remove_peer_node(cid)


## Move the whole representation to a new map: clear all peers. Callers
## should follow with on_snapshot() for the new map's world.snapshot.
func on_map_changed(_payload: Dictionary) -> void:
	clear_peers()


## A player.move-style update (s2c player.move payload, or fields with
## characterId/name/pos/yaw and an optional serverTime; when missing, the
## interpolator's current clock is used as the state timestamp).
func on_player_moved(state: Dictionary) -> void:
	if not enabled:
		return
	var cid: int = int(state.get("characterId", -1))
	if cid < 0 or cid == local_character_id:
		return
	var ts: float = float(state.get("serverTime", 0.0))
	if ts <= 0.0:
		ts = _interp.clock_ms if _interp != null else 0.0
	upsert_peer(cid, str(state.get("name", "")), _to_vec3(state.get("pos", null)), float(state.get("yaw", 0.0)), ts)


## Create (if needed) or update a remote peer's state.
func upsert_peer(character_id: int, display_name: String, pos: Vector3, yaw: float, server_time_ms: float) -> void:
	if not enabled or _interp == null:
		return
	if character_id == local_character_id:
		return
	_ensure_peer_node(character_id, display_name)
	if _peers.has(character_id):
		_peers[character_id]["name"] = display_name
	_interp.upsert(character_id, pos, yaw, server_time_ms)
	if interp_mode == InterpMode.LATEST:
		_apply_latest(character_id)


## Remove one remote peer.
func remove_peer(character_id: int) -> void:
	_remove_peer_node(character_id)
	if _interp != null:
		_interp.remove(character_id)


func clear_peers() -> void:
	for cid in _peers.keys():
		_remove_peer_node(cid)
	if _interp != null:
		_interp.clear()


func get_peer_ids() -> Array:
	return _peers.keys()


func get_peer_count() -> int:
	return _peers.size()


func get_peer_node(character_id: int) -> Node3D:
	if _peers.has(character_id):
		return _peers[character_id]["node"]
	return null


func get_interpolator():
	return _interp


func _process(delta: float) -> void:
	if not enabled or _interp == null:
		return
	_interp.clock_ms += delta * 1000.0
	if interp_mode == InterpMode.LATEST:
		for cid in _peers.keys():
			_apply_latest(cid)
		return
	for cid in _peers.keys():
		var s: Dictionary = _interp.sample(cid)
		if bool(s.get("found", false)):
			_apply_sample(cid, s)


func _apply_sample(character_id: int, sample: Dictionary) -> void:
	if not _peers.has(character_id):
		return
	var node: Node3D = _peers[character_id]["node"]
	if not is_instance_valid(node):
		return
	node.position = sample["pos"]
	node.rotation.y = float(sample["yaw"])


func _apply_latest(character_id: int) -> void:
	var s: Dictionary = _interp.sample_latest(character_id)
	if bool(s.get("found", false)):
		_apply_sample(character_id, s)


func _ensure_peer_node(character_id: int, display_name: String) -> void:
	if _peers.has(character_id):
		var p: Dictionary = _peers[character_id]
		var n: Node3D = p["node"]
		if is_instance_valid(n):
			_set_label_text(n, display_name)
		return
	if _holder == null:
		_holder = Node3D.new()
		_holder.name = "Peers"
		add_child(_holder)
	var peer: Node3D = Node3D.new()
	peer.name = "Peer_%d" % character_id
	_holder.add_child(peer)
	var color_index: int = _peers.size()
	var color: Color = peer_colors[color_index % peer_colors.size()] if not peer_colors.is_empty() else Color(0.9, 0.4, 0.4)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "Body"
	var capsule := CapsuleMesh.new()
	capsule.radius = body_radius
	capsule.height = body_height
	capsule.radial_segments = 12
	capsule.rings = 4
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.8
	capsule.material = mat
	mesh_instance.mesh = capsule
	mesh_instance.position = Vector3(0.0, body_height * 0.5, 0.0)
	peer.add_child(mesh_instance)

	var label := Label3D.new()
	label.name = "NameLabel"
	label.text = display_name if display_name != "" else "#%d" % character_id
	label.pixel_size = label_pixel_size
	label.font_size = label_font_size
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.position = Vector3(0.0, label_height, 0.0)
	label.outline_size = 12 if use_text_outline else 0
	label.modulate = color.lightened(0.35)
	peer.add_child(label)

	_peers[character_id] = {"node": peer, "name": display_name, "color_index": color_index}


func _set_label_text(peer: Node3D, display_name: String) -> void:
	var label = peer.get_node_or_null("NameLabel")
	if label != null:
		label.text = display_name


func _remove_peer_node(character_id: int) -> void:
	if not _peers.has(character_id):
		return
	var node: Node3D = _peers[character_id]["node"]
	_peers.erase(character_id)
	if node != null and is_instance_valid(node):
		# Detach first so a respawn can reuse the name immediately, then free
		# right away: an orphan Node must not linger in the deletion queue
		# (a node removed from the tree with remove_child() is not freed by
		# free()-less cleanup paths and leaks at exit).
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()


func _to_vec3(v) -> Vector3:
	if v is Dictionary:
		return Vector3(float(v.get("x", 0.0)), float(v.get("y", 0.0)), float(v.get("z", 0.0)))
	return Vector3.ZERO
