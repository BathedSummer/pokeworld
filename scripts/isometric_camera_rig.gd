class_name IsometricCameraRig
extends Node3D
## 固定斜俯视正交相机机位。
##
## 结构：CameraRig（本脚本，负责位置与朝向） → Camera3D（正交投影，本地零偏移）。
## - 只跟随目标的位置（加上 focus_height），绝不继承目标旋转。
## - 朝向只由 follow_offset 决定（看向 -follow_offset 方向），恒定不变，即严格固定斜俯视；
##   平滑跟随只作用于机位位置，因此移动中目标会因滞后在画面里轻微偏移，但镜头角度不会摆动。
## - 机位 = 焦点 + follow_offset。
## - 位置采用帧率无关的指数平滑：weight = 1 - exp(-follow_smoothing * delta)；
##   follow_smoothing 越大越紧，<= 0 则无平滑直接贴合。传送/重生时调用 snap_to_target() 立即贴合。

@export_group("Target")
## 跟随目标路径（相对本机位节点）；也可运行时用 set_target() 指定。
@export var target_path: NodePath = NodePath("../Player")
## 观察焦点在目标原点之上的高度（米），使角色位于画面中心而不是脚底居中。
@export_range(0.0, 4.0, 0.05) var focus_height: float = 1.0

@export_group("Framing")
## 相机相对焦点的固定偏移：约 (0, 22, 22) → 水平后上方 45° 斜俯视。
@export var follow_offset: Vector3 = Vector3(0.0, 22.0, 22.0)
## 正交相机垂直可视高度（米），初始约 26。
@export_range(4.0, 120.0, 0.5, "or_greater") var ortho_size: float = 26.0

@export_group("Follow")
## 平滑跟随系数（1/秒），越大相机越紧。
@export_range(0.0, 30.0, 0.1) var follow_smoothing: float = 7.0
## _ready 时是否立即贴合目标（避免开场从原点飞向玩家）。
@export var snap_on_ready: bool = true

@export_group("Nodes")
## 实际渲染用的正交 Camera3D 路径（相对本机位节点）。
@export var camera_path: NodePath = NodePath("Camera3D")

var _target: Node3D
var _camera: Camera3D
var _snap_pending: bool = true

func _ready() -> void:
	_camera = get_node_or_null(camera_path) as Camera3D
	if _camera:
		_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		_camera.size = ortho_size
		_camera.current = true
	if target_path != NodePath():
		_target = get_node_or_null(target_path) as Node3D
	_update_orientation()
	if snap_on_ready:
		snap_to_target()
	else:
		_update_camera_transform(0.0, true)

## 运行时指定/更换跟随目标。
func set_target(target: Node3D) -> void:
	_target = target

## 返回当前跟随目标（可能为 null）。
func get_target() -> Node3D:
	return _target

## 立即把机位贴合到目标（用于初始化、重生、场景切换）。
func snap_to_target() -> void:
	_snap_pending = true
	_update_camera_transform(0.0, true)

func _process(delta: float) -> void:
	_update_camera_transform(delta, false)

func _update_camera_transform(delta: float, force_snap: bool) -> void:
	if _camera == null:
		_camera = get_node_or_null(camera_path) as Camera3D
		if _camera == null:
			return
	if _camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	if not is_equal_approx(_camera.size, ortho_size):
		_camera.size = ortho_size
	_update_orientation()
	if _target == null or not is_instance_valid(_target) or not _target.is_inside_tree():
		return

	var focus := _target.global_position + Vector3(0.0, focus_height, 0.0)
	var desired := focus + follow_offset
	if force_snap or _snap_pending or follow_smoothing <= 0.0:
		global_position = desired
		_snap_pending = false
	else:
		var weight := 1.0 - exp(-follow_smoothing * delta)
		global_position = global_position.lerp(desired, weight)

## 朝向只由固定偏移决定：相机始终沿 -follow_offset 方向观察，与目标位置滞后/旋转都无关。
func _update_orientation() -> void:
	if follow_offset.length_squared() <= 0.000001:
		return
	var desired_basis := Basis.looking_at(-follow_offset, Vector3.UP)
	if not global_transform.basis.is_equal_approx(desired_basis):
		global_transform = Transform3D(desired_basis, global_position)
