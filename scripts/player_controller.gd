class_name PlayerController
extends CharacterBody3D
## 可复用的固定斜俯视（等距视角）玩家控制器。
##
## 设计约定：
## - 输入只通过 InputMap 动作读取（默认 move_left/move_right/move_up/move_down/sprint）。
## - 移动轴固定为世界 XZ 平面：右 = +X，上（屏幕远方）= -Z，与固定斜俯视相机一致。
## - 八方向输入使用 Input.get_vector 并再次归一化，斜向速度不会超过直行速度。
## - 玩家本体（CharacterBody3D）永远不旋转，只有 Visual 子节点跟随移动方向转向，
##   因此相机跟随只依赖玩家位置，不会继承玩家朝向。

signal sprint_state_changed(is_sprinting: bool)

@export_group("Movement")
## 步行最高速度（米/秒）。
@export_range(0.1, 30.0, 0.1) var walk_speed: float = 6.0
## 按住冲刺键时的速度倍率（可配置）。
@export_range(1.0, 4.0, 0.05) var sprint_multiplier: float = 1.6
## 地面上向目标速度靠拢的加速度（米/秒²）。
@export_range(1.0, 200.0, 1.0) var ground_acceleration: float = 40.0
## 松开方向键后的地面减速度（米/秒²）。
@export_range(1.0, 200.0, 1.0) var ground_deceleration: float = 50.0
## 空中水平加速度（米/秒²）。
@export_range(0.0, 100.0, 0.5) var air_acceleration: float = 12.0
## 重力加速度（米/秒²），与引擎全局重力解耦，便于手感调参。
@export_range(0.1, 100.0, 0.1) var gravity: float = 30.0
## 最大下落速度（米/秒）。
@export_range(1.0, 100.0, 0.5) var max_fall_speed: float = 40.0

@export_group("Facing")
## 是否让 Visual 模型转向移动方向（仅视觉效果，不影响碰撞体与相机）。
@export var rotate_model_to_movement: bool = true
## 模型转向平滑系数，越大越快；0 表示立即转向。
@export_range(0.0, 40.0, 0.1) var model_turn_speed: float = 14.0
## 承载可见模型的枢轴节点路径（相对玩家根节点）。
@export var model_pivot_path: NodePath = NodePath("Visual")

@export_group("Input")
## 关闭后忽略全部移动/冲刺输入并保留当前速度自然减速，供过场/UI 使用。
@export var input_enabled: bool = true
@export var move_left_action: StringName = &"move_left"
@export var move_right_action: StringName = &"move_right"
@export var move_up_action: StringName = &"move_up"
@export var move_down_action: StringName = &"move_down"
@export var sprint_action: StringName = &"sprint"

## 只读状态：当前是否处于冲刺（仅在实际移动时按住冲刺键才为 true）。
var is_sprinting: bool = false

var _model_pivot: Node3D
var _spawn_transform: Transform3D = Transform3D.IDENTITY
var _has_spawn: bool = false
var _model_target_yaw: float = 0.0

func _ready() -> void:
	_model_pivot = get_node_or_null(model_pivot_path) as Node3D
	if not _has_spawn:
		_spawn_transform = Transform3D(Basis.IDENTITY, global_position)
		_has_spawn = true
	_model_target_yaw = 0.0

## 设置出生点（只取位置，保持玩家本体直立，不继承出生点的旋转/缩放）。
func set_spawn_transform(spawn: Transform3D) -> void:
	_spawn_transform = Transform3D(Basis.IDENTITY, spawn.origin)
	_has_spawn = true

## 返回当前出生点位置。
func get_spawn_position() -> Vector3:
	return _spawn_transform.origin

## 传送回出生点并清空速度、模型朝向与物理插值缓存。
func respawn() -> void:
	if not _has_spawn:
		_spawn_transform = Transform3D(Basis.IDENTITY, global_position)
		_has_spawn = true
	global_position = _spawn_transform.origin
	velocity = Vector3.ZERO
	_model_target_yaw = 0.0
	if _model_pivot:
		_model_pivot.rotation.y = 0.0
	if is_sprinting:
		is_sprinting = false
		sprint_state_changed.emit(false)
	reset_physics_interpolation()

## 运行时开关输入（不改变节点 process 状态）。
func set_input_enabled(enabled: bool) -> void:
	if input_enabled == enabled:
		return
	input_enabled = enabled
	if not enabled and is_sprinting:
		is_sprinting = false
		sprint_state_changed.emit(false)

## 当前帧的方向输入（x=右，y=下；已归一化，长度不超过 1）。
func get_move_input() -> Vector2:
	if not input_enabled:
		return Vector2.ZERO
	return Input.get_vector(move_left_action, move_right_action, move_up_action, move_down_action)

## 按当前配置返回步行/冲刺最高速度。
func get_current_max_speed(sprinting: bool) -> float:
	return walk_speed * (sprint_multiplier if sprinting else 1.0)

func _physics_process(delta: float) -> void:
	var move_input := get_move_input()
	var wants_sprint := input_enabled and is_sprinting_action_pressed() and move_input.length_squared() > 0.0001
	if wants_sprint != is_sprinting:
		is_sprinting = wants_sprint
		sprint_state_changed.emit(is_sprinting)

	# 屏幕右 = +X，屏幕上 = -Z。
	var move_direction := Vector3(move_input.x, 0.0, move_input.y)
	if move_direction.length() > 1.0:
		move_direction = move_direction.normalized()

	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if move_direction.length_squared() > 0.0001:
		var target_velocity := move_direction * get_current_max_speed(is_sprinting)
		var acceleration := ground_acceleration if is_on_floor() else air_acceleration
		horizontal = horizontal.move_toward(target_velocity, acceleration * delta)
	else:
		var deceleration := ground_deceleration if is_on_floor() else air_acceleration
		horizontal = horizontal.move_toward(Vector3.ZERO, deceleration * delta)

	velocity.x = horizontal.x
	velocity.z = horizontal.z
	if is_on_floor():
		if velocity.y < 0.0:
			velocity.y = 0.0
	else:
		velocity.y = maxf(velocity.y - gravity * delta, -max_fall_speed)

	move_and_slide()
	_update_visual_facing(move_direction, delta)

func is_sprinting_action_pressed() -> bool:
	if not InputMap.has_action(sprint_action):
		return false
	return Input.is_action_pressed(sprint_action)

func _update_visual_facing(move_direction: Vector3, delta: float) -> void:
	if _model_pivot == null or not rotate_model_to_movement:
		return
	if move_direction.length_squared() > 0.0001:
		# 模型正面约定为本地 +Z：yaw 使本地 +Z 对齐移动方向。
		_model_target_yaw = atan2(move_direction.x, move_direction.z)
	var weight := 1.0 if model_turn_speed <= 0.0 else 1.0 - exp(-model_turn_speed * delta)
	_model_pivot.rotation.y = lerp_angle(_model_pivot.rotation.y, _model_target_yaw, weight)
