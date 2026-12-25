extends Node
## Camera occlusion handling for the USUM 2.5D world (G1-3).
##
## Casts a ray from the camera focus point (the player) to the camera's desired
## position and fades the nearest occluder on layer 2 to 25% alpha. Collision
## shapes stay enabled at all times; only the material alpha changes.
##
## Materials: BaseMaterial3D-derived materials are duplicated per surface and
## restored when the occlusion ends. Non-BaseMaterial3D materials (e.g. custom
## shader materials in a glTF cache map) fall back to GeometryInstance3D
## transparency, which fades the whole instance.

const OCCLUDER_MASK := 2
const FADE_ALPHA := 0.25
const FADE_SPEED := 8.0
const RESTORE_SPEED := 6.0
const EPSILON := 0.001

var camera: Camera3D
var exclude_rids: Array[RID] = []

## instance_id -> {"collider": CollisionObject3D, "alpha": float, "meshes": Array, "surfaces": Array}
var _entries: Dictionary = {}
var _active_ids: Array[int] = []
var _last_hit_id := 0
var _ray_hits_total := 0


func reset() -> void:
	for id in _entries.keys():
		_restore_entry(_entries[id])
	_entries.clear()
	_active_ids.clear()
	_last_hit_id = 0


func get_active_count() -> int:
	return _active_ids.size()


func get_last_hit_id() -> int:
	return _last_hit_id


func get_ray_hits_total() -> int:
	return _ray_hits_total


func is_collider_faded(collider: CollisionObject3D) -> bool:
	if collider == null:
		return false
	return _entries.has(collider.get_instance_id())


func get_collider_alpha(collider: CollisionObject3D) -> float:
	if collider == null:
		return 1.0
	var id := collider.get_instance_id()
	if not _entries.has(id):
		return 1.0
	return float(_entries[id]["alpha"])


## Alpha currently applied to a mesh (override material albedo alpha, or 1.0).
func get_mesh_alpha(mesh: MeshInstance3D) -> float:
	if mesh == null:
		return 1.0
	for id in _entries.keys():
		var entry: Dictionary = _entries[id]
		for s in (entry["surfaces"] as Array):
			var sd: Dictionary = s
			if sd["mesh"] == mesh:
				return float(entry["alpha"])
		for m in (entry["meshes"] as Array):
			if m == mesh:
				return float(entry["alpha"])
	return 1.0


## Collider currently blocking the camera ray (null when clear).
func probe_occluder() -> CollisionObject3D:
	var space := _space_state()
	if space == null or camera == null or not camera.is_tracking():
		return null
	var hit := _ray(space)
	if hit.is_empty():
		return null
	var collider: Object = hit.get("collider", null)
	if collider is CollisionObject3D:
		return collider as CollisionObject3D
	return null


func _physics_process(delta: float) -> void:
	update_occluders(delta)


func update_occluders(delta: float) -> void:
	if camera == null or not is_instance_valid(camera) or not camera.is_tracking():
		_active_ids = []
		_fade_outstanding(delta)
		return
	var space := _space_state()
	if space == null:
		return
	var hit := _ray(space)
	var active: Array[int] = []
	if not hit.is_empty():
		var collider: Object = hit.get("collider", null)
		if collider is CollisionObject3D:
			var co := collider as CollisionObject3D
			var id := co.get_instance_id()
			_last_hit_id = id
			_ray_hits_total += 1
			active.append(id)
			if not _entries.has(id):
				_entries[id] = _make_entry(co)
			_entries[id]["collider"] = co
	_active_ids = active
	for id in _entries.keys():
		var entry: Dictionary = _entries[id]
		var target := FADE_ALPHA if active.has(id) else 1.0
		var alpha := float(entry["alpha"])
		var speed := FADE_SPEED if active.has(id) else RESTORE_SPEED
		if delta <= 0.0:
			alpha = target
		else:
			alpha = move_toward(alpha, target, speed * delta)
		entry["alpha"] = alpha
		_apply_alpha(entry, alpha)
		if alpha >= 1.0 - EPSILON and not active.has(id):
			_restore_entry(entry)
			_entries.erase(id)


func _fade_outstanding(delta: float) -> void:
	for id in _entries.keys():
		var entry: Dictionary = _entries[id]
		var alpha := float(entry["alpha"])
		alpha = 1.0 if delta <= 0.0 else move_toward(alpha, 1.0, RESTORE_SPEED * delta)
		entry["alpha"] = alpha
		_apply_alpha(entry, alpha)
		if alpha >= 1.0 - EPSILON:
			_restore_entry(entry)
			_entries.erase(id)


func _ray(space: PhysicsDirectSpaceState3D) -> Dictionary:
	var from: Vector3 = camera.get_focus_point()
	var to: Vector3 = camera.get_desired_camera_position()
	var q := PhysicsRayQueryParameters3D.create(from, to, OCCLUDER_MASK)
	q.collide_with_areas = false
	q.collide_with_bodies = true
	if not exclude_rids.is_empty():
		q.exclude = exclude_rids
	return space.intersect_ray(q)


func _space_state() -> PhysicsDirectSpaceState3D:
	if camera == null or not is_instance_valid(camera) or not camera.is_inside_tree():
		return null
	var w: World3D = camera.get_world_3d()
	if w == null:
		return null
	return w.direct_space_state


func _make_entry(collider: CollisionObject3D) -> Dictionary:
	var meshes := _collect_meshes(collider)
	var surfaces: Array = []
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in range(mi.mesh.get_surface_count()):
			var mat: Material = mi.get_active_material(i)
			if mat is BaseMaterial3D:
				var dup := (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
				dup.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				mi.set_surface_override_material(i, dup)
				surfaces.append({"mesh": mi, "surface": i, "material": dup})
	return {"collider": collider, "alpha": 1.0, "meshes": meshes, "surfaces": surfaces}


func _apply_alpha(entry: Dictionary, alpha: float) -> void:
	for s in (entry["surfaces"] as Array):
		var sd: Dictionary = s
		var mat: BaseMaterial3D = sd["material"]
		var c := mat.albedo_color
		c.a = alpha
		mat.albedo_color = c
	for m in (entry["meshes"] as Array):
		var mi := m as MeshInstance3D
		if is_instance_valid(mi):
			mi.transparency = clampf(1.0 - alpha, 0.0, 1.0)


func _restore_entry(entry: Dictionary) -> void:
	for s in (entry["surfaces"] as Array):
		var sd: Dictionary = s
		var mi: MeshInstance3D = sd["mesh"]
		if is_instance_valid(mi):
			var idx: int = sd["surface"]
			var mat := sd["material"] as Material
			# Only clear the override when nobody else replaced it since.
			if mi.get_surface_override_material(idx) == mat:
				mi.set_surface_override_material(idx, null)
	for m in (entry["meshes"] as Array):
		var mi2 := m as MeshInstance3D
		if is_instance_valid(mi2):
			mi2.transparency = 0.0


func _collect_meshes(collider: CollisionObject3D) -> Array:
	var out: Array = []
	if collider.has_meta("usum_occluder_mesh"):
		var np: Variant = collider.get_meta("usum_occluder_mesh")
		var target: Node = null
		if np is NodePath and not (np as NodePath).is_empty():
			target = collider.get_node_or_null(np as NodePath)
		if target is MeshInstance3D:
			out.append(target)
			return out
	for c in collider.get_children():
		_collect_descendant_meshes(c, out)
	if out.is_empty():
		var parent := collider.get_parent()
		if parent is MeshInstance3D:
			out.append(parent)
	return out


func _collect_descendant_meshes(n: Node, out: Array) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		out.append(n)
	for c in n.get_children():
		_collect_descendant_meshes(c, out)
