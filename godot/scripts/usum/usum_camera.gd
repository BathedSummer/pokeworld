extends Camera3D
## USUM 2.5D world camera (G1-3).
##
## Fixed perspective top-down view: yaw 45°, pitch 40°, FOV 30°. The player can
## zoom (FOV 24–40°) but never rotate the camera freely. The camera follows the
## player smoothly and is pulled in when a building would block the view of the
## player (collision layer 2 = occluders).
##
## This script never calls direct_space_state inside _ready(); the first frame
## simply snaps to the target focus.

const CAMERA_YAW_DEG := 45.0
const CAMERA_PITCH_DEG := 40.0
const CAMERA_FOV_DEG := 30.0
const CAMERA_FOV_MIN_DEG := 24.0
const CAMERA_FOV_MAX_DEG := 40.0
const CAMERA_FOV_ZOOM_STEP_DEG := 2.0
const CAMERA_DISTANCE := 9.0
const CAMERA_TARGET_HEIGHT := 0.35
const CAMERA_FOLLOW_SPEED := 8.0
const CAMERA_MIN_DISTANCE := 1.5
const CAMERA_COLLISION_MARGIN := 0.35
const CAMERA_NEAR := 0.1
const CAMERA_FAR := 120.0
const OCCLUDER_LAYER_MASK := 2

var target: Node3D
var zoom_fov_deg := CAMERA_FOV_DEG
var follow_speed := CAMERA_FOLLOW_SPEED
## Extra FOV narrowing during a transition (degrees). Setting it re-applies the
## effective FOV immediately so the push is visible on the frame it changes.
var transition_push := 0.0:
	set(value):
		transition_push = value
		_apply_fov()
var current_distance := CAMERA_DISTANCE

var _focus: Vector3 = Vector3.ZERO
var _has_focus := false
var _has_target := false


func _ready() -> void:
	projection = Camera3D.PROJECTION_PERSPECTIVE
	rotation = Vector3(deg_to_rad(-CAMERA_PITCH_DEG), deg_to_rad(CAMERA_YAW_DEG), 0.0)
	current = true
	near = CAMERA_NEAR
	far = CAMERA_FAR
	zoom_fov_deg = CAMERA_FOV_DEG
	_apply_fov()


## Called by the world once the camera and the player exist.
func setup(player_target: Node3D) -> void:
	target = player_target
	_has_target = target != null
	if _has_target:
		_focus = _target_focus()
		_has_focus = true
	_update_pose(0.0, true)


func get_focus_point() -> Vector3:
	return _focus


func is_tracking() -> bool:
	return _has_target and _has_focus


## World-space camera position the rig wants before occlusion pull-in.
func get_desired_camera_position() -> Vector3:
	var offset := get_desired_camera_offset()
	return _focus + offset


func get_desired_camera_offset() -> Vector3:
	var pitch := deg_to_rad(CAMERA_PITCH_DEG)
	var yaw := deg_to_rad(CAMERA_YAW_DEG)
	return Vector3(
		CAMERA_DISTANCE * cos(pitch) * sin(yaw),
		CAMERA_DISTANCE * sin(pitch),
		CAMERA_DISTANCE * cos(pitch) * cos(yaw)
	)


func get_move_basis() -> Basis:
	return Basis.from_euler(Vector3(0.0, deg_to_rad(CAMERA_YAW_DEG), 0.0))


func is_valid_fov(fov: float) -> bool:
	return fov >= CAMERA_FOV_MIN_DEG - 0.001 and fov <= CAMERA_FOV_MAX_DEG + 0.001


func set_zoom_fov(fov_deg: float) -> void:
	zoom_fov_deg = clampf(fov_deg, CAMERA_FOV_MIN_DEG, CAMERA_FOV_MAX_DEG)
	_apply_fov()


func zoom_in() -> void:
	set_zoom_fov(zoom_fov_deg - CAMERA_FOV_ZOOM_STEP_DEG)


func zoom_out() -> void:
	set_zoom_fov(zoom_fov_deg + CAMERA_FOV_ZOOM_STEP_DEG)


func reset_zoom() -> void:
	set_zoom_fov(CAMERA_FOV_DEG)


func _apply_fov() -> void:
	var effective := clampf(zoom_fov_deg - transition_push, CAMERA_FOV_MIN_DEG, CAMERA_FOV_MAX_DEG)
	fov = effective


func snap_to_target() -> void:
	_has_focus = _has_target
	if _has_target:
		_focus = _target_focus()
	_update_pose(0.0, true)


func _target_focus() -> Vector3:
	if not _has_target or target == null or not is_instance_valid(target):
		return _focus
	if target is CollisionObject3D:
		var body := target as CollisionObject3D
		return body.global_position + Vector3(0.0, CAMERA_TARGET_HEIGHT, 0.0)
	return target.global_position + Vector3(0.0, CAMERA_TARGET_HEIGHT, 0.0)


func _physics_process(delta: float) -> void:
	_update_pose(delta, false)


func _update_pose(delta: float, snap: bool) -> void:
	if not _has_target or target == null or not is_instance_valid(target):
		return
	if not _has_focus:
		_focus = _target_focus()
		_has_focus = true
	var want_focus := _target_focus()
	if snap or delta <= 0.0:
		_focus = want_focus
	else:
		var t := 1.0 - exp(-follow_speed * delta)
		_focus = _focus.lerp(want_focus, t)

	var desired_offset := get_desired_camera_offset()
	var distance := CAMERA_DISTANCE
	var space := _space_state()
	if space != null:
		distance = _cast_distance(space, _focus, desired_offset, CAMERA_DISTANCE)
	current_distance = distance
	var cam_pos := _focus + desired_offset.normalized() * distance
	global_position = cam_pos
	look_at(_focus, Vector3.UP)


func _space_state() -> PhysicsDirectSpaceState3D:
	if not is_inside_tree():
		return null
	var w := get_world_3d()
	if w == null:
		return null
	return w.direct_space_state


func _cast_distance(space: PhysicsDirectSpaceState3D, from: Vector3, direction: Vector3, max_distance: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(from, from + direction, OCCLUDER_LAYER_MASK)
	q.collide_with_areas = false
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return max_distance
	var hit_pos: Vector3 = hit.get("position", from)
	var dist := from.distance_to(hit_pos) - CAMERA_COLLISION_MARGIN
	return clampf(dist, CAMERA_MIN_DISTANCE, max_distance)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_in()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_out()
