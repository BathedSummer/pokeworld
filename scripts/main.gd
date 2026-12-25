class_name PokemonWorldMain
extends Node3D
## M1 主场景根节点：装配玩家、出生点、固定斜俯视相机，并挂载未白镇可探索场景。
##
## 场景树（见 scenes/main.tscn）：
##   Main
##   ├── WorldEnvironment / DirectionalLight3D
##   ├── WorldRoot       ← 世界挂载点
##   │   └── LittlerootTown（res://scenes/littleroot/littleroot.tscn，未白镇）
##   ├── PlayerSpawn     ← 玩家出生点 Marker3D（与城镇广场出生点对齐）
##   ├── Player          ← res://scenes/player.tscn 实例
##   ├── CameraRig       ← IsometricCameraRig（固定斜俯视）
##   │   └── Camera3D
##   └── HUD/HelpLabel
##
## t1 的一次性灰盒（Ground / PlayBounds / GrayboxMarkers / ground_grid 着色器）已在 t4 集成时移除；
## 地面、边界与地标碰撞现由 LittlerootTown 提供。

@export_group("Safety")
## 玩家低于该世界 Y 坐标时自动传送回出生点（掉落兜底保护）。
@export var fall_reset_y: float = -12.0
## 是否启用掉落重生。
@export var respawn_when_fallen: bool = true

@onready var _world_mount = $WorldRoot
@onready var _player_spawn = $PlayerSpawn
@onready var _player = $Player
@onready var _camera_rig = $CameraRig

func _ready() -> void:
	if _player_spawn and _player:
		_player.set_spawn_transform(Transform3D(Basis.IDENTITY, _player_spawn.global_position))
		_player.respawn()
	if _camera_rig and _player:
		_camera_rig.set_target(_player)
		_camera_rig.snap_to_target()

func _process(_delta: float) -> void:
	if respawn_when_fallen and _player and _player.global_position.y < fall_reset_y:
		respawn_player()

## 把玩家传送回出生点，并让相机立即贴合，避免长距离滑行。
func respawn_player() -> void:
	if _player == null:
		return
	_player.respawn()
	if _camera_rig and _camera_rig.has_method("snap_to_target"):
		_camera_rig.snap_to_target()

# ---------------------------------------------------------------------------
# 对外接口（world-core / 后续阶段使用）
# ---------------------------------------------------------------------------

## 世界挂载点：LittlerootTown 实例已添加为该节点的子节点（WorldRoot 位于原点、无旋转缩放）。
func get_world_mount() -> Node3D:
	return _world_mount

## 玩家出生点 Marker3D：调整其位置即可改变出生位置，玩家本体保持直立且不继承其旋转。
func get_player_spawn() -> Marker3D:
	return _player_spawn

## 当前玩家节点（PlayerController，CharacterBody3D）。
func get_player() -> Node3D:
	return _player

## 当前相机机位（IsometricCameraRig）。
func get_camera_rig() -> Node3D:
	return _camera_rig

## 方便脚本/测试读取的世界根挂载路径。
const WORLD_MOUNT_PATH := ^"WorldRoot"
const PLAYER_SPAWN_PATH := ^"PlayerSpawn"
