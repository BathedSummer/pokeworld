extends CharacterBody3D
## USUM 2.5D placeholder player (G1-3).
##
## Capsule body on CharacterBody3D. Movement is camera-relative (WASD / arrows
## via the project input actions, plus left joystick via Input.get_joy_axis),
## eight-direction normalized, with sprint. No jump, climb or swim.
##
## The world installs a blocking_filter Callable (water rects + map bounds);
## the character keeps a built-in 30 m hard safety box as well.

const CameraScript := preload("res://gdscript/usum/usum_camera.gd")
const LocalAssets := preload("res://gdscript/assets/local_assets.gd")

const PLAYER_RADIUS := 0.35
const PLAYER_HEIGHT := 1.4
const WALK_SPEED := 4.0
const SPRINT_SPEED := 6.0
const GRAVITY := 20.0
const FLOOR_MAX_ANGLE_DEG := 46.0
const FLOOR_SNAP_LENGTH := 0.35
const STEP_MAX_HEIGHT := 0.3
const STEP_PROBE := 0.02
const STEP_CLEARANCE := 0.02
const INPUT_DEADZONE := 0.15
const JOYSTICK_DEADZONE := 0.25
const JOYSTICK_DEVICE := 0
const TURN_SPEED := 12.0
const SAFETY_LIMIT := 30.0
const LAYER_PLAYER := 4
const MASK_SOLID := 3

## When true the player ignores the keyboard/joystick and uses test input.
var test_input_enabled := false
var test_input_world := Vector3.ZERO
var test_input_screen := Vector2.ZERO
var test_sprint := false
var input_locked := false

## Callable(Vector3) -> bool. Installed by the world to block water / out-of-bounds.
var blocking_filter: Callable = Callable()

var last_move_direction := Vector3.ZERO
var last_input_direction := Vector3.ZERO
var _visual: Node3D
var _shape: CapsuleShape3D
var _facing := Vector3(0.0, 0.0, -1.0)


func _ready() -> void:
	collision_layer = LAYER_PLAYER
	collision_mask = MASK_SOLID
	floor_max_angle = deg_to_rad(FLOOR_MAX_ANGLE_DEG)
	floor_snap_length = FLOOR_SNAP_LENGTH
	floor_stop_on_slope = true
	floor_constant_speed = true
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	up_direction = Vector3.UP

	var cs := CollisionShape3D.new()
	cs.name = "BodyShape"
	_shape = CapsuleShape3D.new()
	_shape.radius = PLAYER_RADIUS
	_shape.height = PLAYER_HEIGHT
	cs.shape = _shape
	add_child(cs)

	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)

	var cap := CapsuleMesh.new()
	cap.radius = PLAYER_RADIUS
	cap.height = PLAYER_HEIGHT
	cap.radial_segments = 16
	cap.rings = 6
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color("3f7bd9")
	body_mat.roughness = 0.8
	cap.material = body_mat
	var mi := MeshInstance3D.new()
	mi.name = "BodyMesh"
	mi.mesh = cap
	_visual.add_child(mi)

	var nose := BoxMesh.new()
	nose.size = Vector3(0.16, 0.16, 0.22)
	var nose_mat := StandardMaterial3D.new()
	nose_mat.albedo_color = Color("ffffff")
	nose_mat.roughness = 0.6
	nose.material = nose_mat
	var ni := MeshInstance3D.new()
	ni.name = "FacingMarker"
	ni.mesh = nose
	ni.position = Vector3(0.0, 0.25, -PLAYER_RADIUS)
	_visual.add_child(ni)

	_try_attach_local_model()


## G3.5：本地素材存在时用训练家 GLB 替换胶囊显示；碰撞体与移动逻辑完全不变。
## 没有本地素材时保留胶囊，保证无 ROM 的环境仍可运行和测试。
func _try_attach_local_model() -> void:
	var model := LocalAssets.load_model("trainer")
	if model == null:
		return
	var pivot := Node3D.new()
	pivot.name = "LocalModelPivot"
	pivot.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	_visual.add_child(pivot)
	pivot.add_child(model)
	var bounds := _bounds_of_model(pivot)
	if bounds.size.y <= 0.001:
		_visual.remove_child(pivot)
		pivot.queue_free()
		return
	var target_height := 1.62
	var scale_factor := target_height / bounds.size.y
	pivot.scale = Vector3.ONE * scale_factor
	pivot.position = Vector3(
		-(bounds.position.x + bounds.size.x * 0.5) * scale_factor,
		-PLAYER_HEIGHT * 0.5 - bounds.position.y * scale_factor,
		-(bounds.position.z + bounds.size.z * 0.5) * scale_factor
	)
	var body_mesh := _visual.get_node_or_null("BodyMesh")
	if body_mesh is Node3D:
		(body_mesh as Node3D).visible = false
	var marker := _visual.get_node_or_null("FacingMarker")
	if marker is Node3D:
		(marker as Node3D).visible = false


func _bounds_of_model(root: Node3D) -> AABB:
	var accumulator: Array = []
	_walk_model_aabb(root, Transform3D.IDENTITY, accumulator)
	if accumulator.is_empty():
		return AABB()
	return accumulator[0] as AABB


func _walk_model_aabb(node: Node, transform: Transform3D, accumulator: Array) -> void:
	var current := transform
	if node is Node3D:
		current = transform * (node as Node3D).transform
	if node is MeshInstance3D:
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh != null:
			var box: AABB = current * mesh_instance.mesh.get_aabb()
			if accumulator.is_empty():
				accumulator.append(box)
			else:
				accumulator[0] = (accumulator[0] as AABB).merge(box)
	for child in node.get_children():
		_walk_model_aabb(child, current, accumulator)


# --- Test / debug hooks -------------------------------------------------------

func set_test_world_input(dir: Vector3, sprint: bool = false) -> void:
	test_input_enabled = true
	test_input_world = Vector3(dir.x, 0.0, dir.z)
	test_input_screen = Vector2.ZERO
	test_sprint = sprint


func set_test_screen_input(screen: Vector2, sprint: bool = false) -> void:
	test_input_enabled = true
	test_input_screen = screen
	test_input_world = Vector3.ZERO
	test_sprint = sprint


func clear_test_input() -> void:
	test_input_enabled = false
	test_input_world = Vector3.ZERO
	test_input_screen = Vector2.ZERO
	test_sprint = false


## Feet position: CharacterBody3D origin is the capsule centre, so the feet are
## half a capsule height below it.
func set_feet_position(feet: Vector3) -> void:
	global_position = feet + Vector3(0.0, PLAYER_HEIGHT * 0.5, 0.0)


func get_feet_position() -> Vector3:
	return global_position - Vector3(0.0, PLAYER_HEIGHT * 0.5, 0.0)


func get_facing_direction() -> Vector3:
	return _facing


# --- Input --------------------------------------------------------------------

## Convert a screen-space move vector (x = right, y = down, like InputEvent
## stick axes) into a world-space horizontal direction relative to the camera.
func compute_direction(screen: Vector2) -> Vector3:
	var v := Vector2(clampf(screen.x, -1.0, 1.0), clampf(screen.y, -1.0, 1.0))
	if v.length() < INPUT_DEADZONE:
		return Vector3.ZERO
	var yaw := deg_to_rad(CameraScript.CAMERA_YAW_DEG)
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var dir := right * v.x + forward * (-v.y)
	return dir.limit_length(1.0)


func read_move_direction() -> Vector3:
	if input_locked:
		return Vector3.ZERO
	if test_input_enabled:
		if test_input_world.length_squared() > 0.000001:
			return Vector3(test_input_world.x, 0.0, test_input_world.z).limit_length(1.0)
		return compute_direction(test_input_screen)

	var x := Input.get_action_strength("move_right") - Input.get_action_strength("move_left")
	var y := Input.get_action_strength("move_down") - Input.get_action_strength("move_up")
	var joy := Vector2(
		Input.get_joy_axis(JOYSTICK_DEVICE, JOY_AXIS_LEFT_X),
		Input.get_joy_axis(JOYSTICK_DEVICE, JOY_AXIS_LEFT_Y)
	)
	if joy.length() > JOYSTICK_DEADZONE:
		x += joy.x
		y += joy.y
	return compute_direction(Vector2(clampf(x, -1.0, 1.0), clampf(y, -1.0, 1.0)))


func is_sprinting() -> bool:
	if test_input_enabled:
		return test_sprint
	return Input.is_action_pressed("sprint")


# --- Physics ------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	var dir := read_move_direction()
	last_input_direction = dir
	var speed := SPRINT_SPEED if is_sprinting() else WALK_SPEED
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta

	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if horizontal.length_squared() > 0.0001:
		_attempt_step_up(horizontal)

	if not dir.is_zero_approx():
		last_move_direction = dir
		# Turn toward the (unit) move direction. Vector3.slerp() passes its
		# cross-product axis to Basis.set_axis_angle() without normalizing it,
		# which spams "axis must be normalized" errors for almost-90-degree
		# turns, so rotate explicitly around a normalized axis instead.
		var face_dir := dir.normalized()
		if _facing.length_squared() > 0.0:
			var cross := _facing.cross(face_dir)
			var weight := clampf(TURN_SPEED * delta, 0.0, 1.0)
			if cross.length_squared() > 1e-8:
				_facing = _facing.rotated(cross.normalized(), _facing.angle_to(face_dir) * weight).normalized()
			else:
				_facing = face_dir
		else:
			_facing = face_dir
		_visual.rotation.y = atan2(-_facing.x, -_facing.z)

	# Move, but never leave the body inside a blocked zone (water / out of
	# bounds). When the full step is blocked, retry along X then along Z so the
	# player slides along the zone edge.
	var before := global_position
	move_and_slide()
	if _blocked_at(get_feet_position()):
		global_position = before
		velocity.x = 0.0
		move_and_slide()
		if _blocked_at(get_feet_position()):
			global_position = before
			velocity.z = 0.0
			move_and_slide()
			if _blocked_at(get_feet_position()):
				global_position = before
				velocity.x = 0.0
				velocity.z = 0.0


## Small ledges (<= STEP_MAX_HEIGHT) are climbed automatically: probe ahead at
## the current height, then at step height; only lift the body when the raised
## path is clear AND there is ground under the landing spot.
func _attempt_step_up(horizontal: Vector3) -> void:
	if not is_on_floor():
		return
	var probe := horizontal.normalized() * (PLAYER_RADIUS + 0.1)
	var col := KinematicCollision3D.new()
	if not test_move(global_transform, probe, col):
		return
	# Only rectangular ledges are stepped; a walkable slope (normal pointing up)
	# is left to move_and_slide.
	if col.get_normal().y > 0.5:
		return
	var raised := global_transform
	raised.origin.y += STEP_MAX_HEIGHT + STEP_PROBE
	if test_move(raised, probe):
		return
	var landing := raised
	landing.origin += probe
	if not test_move(landing, Vector3(0.0, -(STEP_MAX_HEIGHT + STEP_PROBE * 2.0), 0.0)):
		return
	global_position = landing.origin
	velocity.y = 0.0


func _blocked_at(feet: Vector3) -> bool:
	if absf(feet.x) > SAFETY_LIMIT or absf(feet.z) > SAFETY_LIMIT or feet.y < -15.0:
		return true
	if blocking_filter.is_valid():
		return bool(blocking_filter.call(feet))
	return false
