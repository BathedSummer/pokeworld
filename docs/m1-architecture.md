# PokemonWorld M1 架构与交接约定

> 范围：第一阶段 `t1 [foundation-core]` —— Godot 4.8 工程基线、可复用玩家控制器、固定斜俯视正交摄像机、未白镇挂载点 / 出生点接口，以及可独立运行的最小灰盒地面。
> 本文档记录的是**已落地并验证**的实现；整座未白镇由 `t3 (world-core)` 接入，灰盒由 `t4` 清理，不在本任务范围内。

## 1. 工程现状与兼容性决策

审计时工程为 Godot 4.8（Mobile 渲染、Jolt 物理、Windows D3D12 驱动），不是 git 仓库，已有 `addons/godot_ai` 插件、`_mcp_game_helper` 自动加载，`test.tscn` 引用了不存在的 `sprite_2d.gd` / `sprite_2d1.gd`，没有配置主场景。

| 项目 | 处理 | 说明 |
| --- | --- | --- |
| `addons/godot_ai` 插件 | **原样保留** | `editor_plugins/enabled` 未改动，插件源码未修改 |
| `_mcp_game_helper` 自动加载 | **原样保留** | `application/config/autoload/_mcp_game_helper` 未改动 |
| Mobile / Jolt / D3D12 | **原样保留** | `rendering_method="mobile"`、`physics/3d/physics_engine="Jolt Physics"`、`rendering_device/driver.windows="d3d12"` |
| 主场景 | 新增 `application/run/main_scene="res://scenes/main.tscn"` | 仅此一项运行配置变更（另有输入映射） |
| 输入映射 | 在 `project.godot` 的 `[input]` 新增 5 个动作 | 见 §4 |
| 旧 `test.tscn` | **原样隔离**到 `_legacy/test.tscn.bak`，说明见 `_legacy/README.md` | `res://test.tscn` 已不存在，缺失脚本引用不再进入资源扫描与启动日志；原始内容逐字节保留，可随时恢复 |
| 其他配置（窗口、拉伸、图标等） | 未改动 | 没有整文件覆盖 `project.godot` |

> 没有执行 `git init` / `git commit` / `git push`，也没有触碰插件源码与 `.agent-teams` 状态。

## 2. 目录结构（M1 新增）

```
D:\Code\pokemworld\
├── project.godot                    # 既有配置 + main_scene + [input] 动作
├── scenes/
│   ├── main.tscn                    # 主场景（3D，可独立运行）
│   └── player.tscn                  # 可复用玩家预制体（CharacterBody3D）
├── scripts/
│   ├── main.gd                      # class_name PokemonWorldMain
│   ├── player_controller.gd         # class_name PlayerController
│   └── isometric_camera_rig.gd      # class_name IsometricCameraRig
├── shaders/
│   └── ground_grid.gdshader         # M1 灰盒程序化网格地面（世界空间）
├── tests/
│   ├── m1_smoke.tscn                # 自动化冒烟测试入口（无头运行）
│   └── m1_smoke.gd                  # 41 项检查
├── docs/
│   ├── m1-architecture.md           # 本文件
│   └── screenshots/
│       ├── m1-main-start.png        # 实机初始画面（D3D12/Mobile，1152×648）
│       └── m1-sprint-follow.png     # 实机冲刺移动中画面（平滑跟随滞后）
└── _legacy/
    ├── test.tscn.bak                # 原损坏 test.tscn 的备份
    └── README.md
```

## 3. 主场景树与节点职责

```
Main (Node3D, PokemonWorldMain, group "m1_main")
├── WorldEnvironment               # 浅蓝灰背景 + 环境光（ambient 0.55）
├── DirectionalLight3D             # 暖白主光，开启阴影
├── Ground (StaticBody3D, group "m1_graybox")           ← 灰盒，t4 清理
│   ├── CollisionShape3D           # BoxShape3D 512×1×512，中心 y=-0.5 → 顶面 y=0
│   └── Mesh (MeshInstance3D)      # BoxMesh 512×1×512 + ground_grid ShaderMaterial
├── PlayBounds (StaticBody3D, group "m1_graybox")       ← 灰盒隐形边界，t4 清理
│   ├── North / South              # BoxShape3D 224×6×2，中心 z=∓101，内侧面 z=∓100
│   └── West / East                # BoxShape3D 2×6×224，中心 x=∓101，内侧面 x=∓100
├── GrayboxMarkers (Node3D, group "m1_graybox")         ← 灰盒参照块，t4 清理
│   └── MarkerNW / MarkerNE / MarkerSE / MarkerSW      # ±8,±8 四个橙色参照块
├── WorldRoot (Node3D)             ← 未白镇场景挂载点（初始为空，位于原点、无旋转缩放）
├── PlayerSpawn (Marker3D)         ← 玩家出生点，默认位置 (0, 0.05, 0)
├── Player (player.tscn 实例, group "player")
│   ├── CollisionShape3D           # CapsuleShape3D radius 0.4, height 1.8，中心 y=0.9
│   └── Visual (Node3D)            # 仅视觉节点，负责朝向（本地 +Z 为正面）
│       ├── Body (MeshInstance3D)  # CapsuleMesh 蓝色身体
│       └── Visor (MeshInstance3D) # 黄色面罩，位于 +Z 侧，用于辨认朝向
├── CameraRig (Node3D, IsometricCameraRig)
│   └── Camera3D                   # 正交投影、size 26、current=true
└── HUD (CanvasLayer)
    └── HelpLabel (Label)          # “WASD / Arrow Keys: Move      Shift: Sprint”
```

## 4. 坐标约定与输入

### 4.1 世界坐标（单位：米）

- Y 轴向上。地面碰撞顶面在 `y = 0`；**玩家节点原点在脚底**，场景中 `Player` 初始 `y = 0.05`，首帧落地贴到 `y ≈ 0`。
- 屏幕右 = `+X`，屏幕左 = `-X`，屏幕远（上）= `-Z`，屏幕近（下）= `+Z`。移动轴是固定的世界 XZ 轴，与固定斜俯视相机方向一致。
- 玩家模型正面 = 本地 `+Z`；`Visual.rotation.y = atan2(dir.x, dir.z)`，例：向 `+X` 走 yaw = 1.571，向 `-X` 走 yaw = -1.571。
- **玩家本体（CharacterBody3D）永不旋转**（`Player.rotation` 恒为 0），只有 `Visual` 子节点转向；相机只读取玩家位置。
- `WorldRoot`/`PlayerSpawn` 均为 `Main` 的直接子节点，世界变换与 `Main` 一致。

### 4.2 输入动作（`project.godot` `[input]`）

| 动作 | 按键 | 移动方向 |
| --- | --- | --- |
| `move_left` | `A` 或 `←` | `-X` |
| `move_right` | `D` 或 `→` | `+X` |
| `move_up` | `W` 或 `↑` | `-Z` |
| `move_down` | `S` 或 `↓` | `+Z` |
| `sprint` | `Shift`（左右 Shift 均可） | 仅改变速度倍率 |

- 绑定为 `InputEventKey` 的 `keycode`（按字符/逻辑键，非 physical_keycode），`deadzone = 0.5`。
- 输入只通过 `InputMap` 读取；动作名可在玩家 Inspector 的 `Input` 分组重映射。
- 手柄、鼠标、触摸、改键 UI 不在 M1 范围。

### 4.3 移动手感参数（默认值）

| PlayerController 导出属性 | 默认 | 说明 |
| --- | --- | --- |
| `walk_speed` | 6.0 | 步行最高速度（m/s） |
| `sprint_multiplier` | 1.6 | 按住 `sprint` 时的倍率 → 9.6 m/s；可运行时修改（测试中设为 2.0 → 12.0） |
| `ground_acceleration` | 40.0 | 地面加速度（m/s²） |
| `ground_deceleration` | 50.0 | 松键后地面减速度（m/s²） |
| `air_acceleration` | 12.0 | 空中水平加速度 |
| `gravity` | 30.0 | 重力加速度（m/s²），与项目全局重力解耦 |
| `max_fall_speed` | 40.0 | 最大下落速度 |
| `rotate_model_to_movement` | true | 是否让 `Visual` 转向移动方向（纯视觉） |
| `model_turn_speed` | 14.0 | 模型朝向指数平滑系数；0 为立即转向 |
| `model_pivot_path` | `Visual` | 模型枢轴路径 |
| `input_enabled` | true | 关闭后忽略输入并自然减速（过场/UI 可用） |
| `move_*_action` / `sprint_action` | 见 §4.2 | 动作名 |

运动逻辑（`_physics_process`）：

1. `Input.get_vector(move_left, move_right, move_up, move_down)` → `Vector3(x, 0, y)`，长度 > 1 时归一化，因此任意斜向速度上限仍为 `walk_speed`（6.0，而非 6√2）。
2. 有输入：水平速度以 `ground_acceleration`（空中用 `air_acceleration`）向 `direction * walk_speed * (sprint_multiplier if sprinting else 1)` 做 `move_toward`；无输入：以 `ground_deceleration` 减速到 0。
3. `sprint` 只有在按住且存在有效移动输入时才为 `is_sprinting = true`（公开只读状态 + `sprint_state_changed(bool)` 信号）。
4. 垂直方向：在地面且 `velocity.y < 0` 时清零；否则 `velocity.y = max(velocity.y - gravity * delta, -max_fall_speed)`。
5. `move_and_slide()`，Jolt 处理碰撞与斜坡；`floor_max_angle = 45°`、`floor_snap_length = 0.3`。

## 5. 固定斜俯视相机（IsometricCameraRig）

### 5.1 取景模型

- `Camera3D` 为正交投影（`PROJECTION_ORTHOGONAL`，`size = 26`，`current = true`），本地零偏移。
- 焦点 `focus = target.global_position + (0, focus_height, 0)`，默认 `focus_height = 1.0`（让角色身体居中而非脚底居中）。
- 机位 `CameraRig.global_position = focus + follow_offset`，默认 `follow_offset = (0, 22, 22)` → 位于焦点后上方，俯角 45°（`rig.basis.z · UP = 0.70711`）。
- **朝向严格固定**：`_update_orientation()` 用 `Basis.looking_at(-follow_offset, Vector3.UP)` 计算基座，只取决于 `follow_offset`，与玩家位置滞后、移动方向、玩家/模型旋转完全无关。运行中相机旋转变化实测为 0。
- **位置指数平滑**：`weight = 1 - exp(-follow_smoothing * delta)`，`global_position = global_position.lerp(desired, weight)`，默认 `follow_smoothing = 7.0`（1/s，帧率无关）；`<= 0` 表示硬贴合。
- 平滑只带来位置滞后：移动中角色会相对画面中心向移动方向略微前移（步行稳态约 0.8–0.9 m，冲刺约 1.3–1.4 m），镜头角度始终不变；松键后指数收敛。
- `snap_to_target()`：立即硬贴合（初始化、重生、场景切换调用）。
- 只跟随位置，**不继承目标的旋转/缩放**。

### 5.2 参数

| IsometricCameraRig 导出属性 | 默认 | 说明 |
| --- | --- | --- |
| `target_path` | `../Player` | 跟随目标路径；运行时可用 `set_target(node)` |
| `focus_height` | 1.0 | 观察焦点相对目标原点的高度 |
| `follow_offset` | (0, 22, 22) | 机位相对焦点的固定偏移；修改后朝向自动重算 |
| `ortho_size` | 26.0 | 正交垂直可视高度（米），每帧同步到 Camera3D |
| `follow_smoothing` | 7.0 | 位置平滑系数（1/s） |
| `snap_on_ready` | true | 开场直接贴合目标，避免从原点飞入 |
| `camera_path` | `Camera3D` | 机位下的相机路径 |

主场景 `CameraRig` 节点上覆盖了 `ortho_size=26.0`、`follow_offset=(0,22,22)`、`focus_height=1.0`、`follow_smoothing=7.0`。

## 6. 对外接口约定（world-core / t3 / t4 必读）

### 6.1 `PokemonWorldMain`（`res://scripts/main.gd`，挂在 `res://scenes/main.tscn` 根节点）

| 成员 | 签名 / 类型 | 说明 |
| --- | --- | --- |
| `get_world_mount()` | `-> Node3D` | 返回 `WorldRoot`：**未白镇场景挂载点**。原点、无旋转缩放，初始无子节点 |
| `get_player_spawn()` | `-> Marker3D` | 返回 `PlayerSpawn`：玩家出生点。改其 `position` 即改变出生位置 |
| `get_player()` | `-> Node3D` | 返回 `Player`（实际为 `PlayerController`/`CharacterBody3D`） |
| `get_camera_rig()` | `-> Node3D` | 返回 `CameraRig`（实际为 `IsometricCameraRig`） |
| `respawn_player()` | `-> void` | 玩家回到出生点、清速度与模型朝向，并让相机 `snap_to_target()` |
| `WORLD_MOUNT_PATH` / `PLAYER_SPAWN_PATH` | `NodePath` 常量 | `"WorldRoot"` / `"PlayerSpawn"` |
| `fall_reset_y` / `respawn_when_fallen` | 导出 `-12.0` / `true` | 掉落保护阈值与开关（`_process` 检测到 `player.y < fall_reset_y` 自动 `respawn_player()`） |

启动时序（`_ready`）：把玩家出生变换设为 `(Basis.IDENTITY, PlayerSpawn.global_position)` → `player.respawn()` → 相机 `set_target(player)` + `snap_to_target()`。

### 6.2 t3（world-core）接入方式

1. 实例化未白镇场景，`add_child` 到 `main.get_world_mount()`（`WorldRoot`）。`WorldRoot` 在原点、无旋转缩放，城镇场景坐标即世界坐标。
2. 若要调整出生位置：设置 `main.get_player_spawn().position`（保持在 `WorldRoot` 同一坐标空间）。玩家原点在脚底，建议 `y = 0.05` 左右自然落地；玩家本体忽略出生点旋转。
3. **不要**重复实例化 `Player`、`CameraRig` 或另一个主场景；玩家与相机脚本由本任务提供，t3 只需摆放场景与碰撞体。
4. 城镇静态碰撞体请使用默认碰撞层 1（`StaticBody3D` + `CollisionShape3D`），与玩家默认 `collision_layer/collision_mask = 1` 匹配；`WorldRoot` 下新增节点建议自带网格/材质/灯光，主场景已有 `WorldEnvironment` 与 `DirectionalLight3D` 可复用。
5. 城镇地面若自带碰撞（`y = 0` 附近），可与灰盒地面共存至 t4 清理；若高度不同，请在交付说明中写明，由 t4 移除 `m1_graybox` 组并校验落差/出生点。
6. `PlayBounds` 是 ±100 的临时隐形墙，防止基线测试走出灰盒；**t4 必须把它与灰盒一起清理**，避免限制城镇范围。
7. 建议集成时用 `main.get_player()` / `main.get_camera_rig()` 做行为验证，而不是依赖节点路径；相机与玩家配置保持在场景节点上，不必改脚本。

### 6.3 玩家与相机脚本公开 API

`PlayerController`（`CharacterBody3D`，`class_name PlayerController`）：

- 信号：`sprint_state_changed(is_sprinting: bool)`
- 只读状态：`is_sprinting: bool`
- 方法：`set_spawn_transform(spawn: Transform3D)`（仅取位置，保持直立）、`get_spawn_position() -> Vector3`、`respawn()`、`set_input_enabled(enabled: bool)`、`get_move_input() -> Vector2`、`get_current_max_speed(sprinting: bool) -> float`、`is_sprinting_action_pressed() -> bool`
- 节点约定：`Visual` 为模型枢轴（本地 +Z 为正面），`CollisionShape3D` 为胶囊；替换外观时保留 `Visual` 结构与玩家根不旋转的约定。

`IsometricCameraRig`（`Node3D`，`class_name IsometricCameraRig`）：

- 方法：`set_target(target: Node3D)`、`get_target() -> Node3D`、`snap_to_target()`
- 约束：每帧把 `ortho_size` 同步给 `Camera3D.size`；`Camera3D.projection` 强制为正交；`follow_offset` 决定恒定朝向，请保持 `follow_offset` 非零且不平行于 `UP`。

### 6.4 t4 灰盒清理清单

所有灰盒节点都在组 `m1_graybox`：`Ground`、`PlayBounds`、`GrayboxMarkers`。清理时：

- 从 `main.tscn` 移除上述三个节点及仅其使用的子资源（`BoxShape3D_ground`、`BoxMesh_ground`、`ShaderMaterial_ground`、`StandardMaterial3D_marker`、`BoxMesh_marker`、`BoxShape3D_bound_z`、`BoxShape3D_bound_x`）以及不再被引用的 `shaders/ground_grid.gdshader`（含 `.uid`）。
- `HUD/HelpLabel` 为 M1 临时操作提示，可在 t4 替换为正式 HUD；`fall_reset_y` 掉落保护可保留。
- `tests/m1_smoke.gd` 中与灰盒绑定的检查（「灰盒地面…」「灰盒边界阻挡…」以及“旧 test.tscn 隔离”之外的场景断言）需随清理同步更新或迁移为城镇集成测试；`WorldRoot`、`PlayerSpawn`、`Player`、`CameraRig`、`Camera3D`、`HUD` 节点名与 `get_*` 接口保持不变。
- **不要删除** `_legacy/test.tscn.bak`（历史备份，不在资源路径内）或改动 `addons/godot_ai`、`_mcp_game_helper`。

## 7. 自动化测试与验证

### 7.1 实际运行的命令

```powershell
# 1) 无头冒烟测试（41 项：配置/输入/结构/接口/可见性/落地/相机/移动/冲刺/跟随/边界/掉落/挂载点）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' res://tests/m1_smoke.tscn

# 2) 无头启动主场景 30 帧后退出（验证启动日志无缺失引用/解析错误）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' --quit-after 30

# 3) 本地手动游玩 / 真实渲染启动（使用 Mobile 渲染 + D3D12）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --path 'D:\Code\pokemworld'
```

另外用已连接的 Godot AI 会话（`pokemworld@6f273b992a4c9442`）做了真实渲染运行验证：`scene_open("res://scenes/main.tscn")` → `project_run(mode="main")`（工程在 D3D12/Mobile 下运行，helper live，`recent_errors=[]`）→ `game_eval` 读取运行态 → `input_action` 注入真实动作状态 → `editor_screenshot(source="game")` 截图 → `logs_read(source="game"/"editor")` → `project_manage(stop)`。全程未修改插件源码。

### 7.2 实测结果（最终代码）

| 检查 | 结果 |
| --- | --- |
| 无头冒烟测试 | **PASS，41/41**，`M1_SMOKE_RESULT: PASS (41/41 checks passed)`，进程 EXIT=0，无 ERROR / LEAK 行 |
| 无头启动主场景 | EXIT=0，仅输出 banner 与 `[godot_ai game_helper] registered mcp capture (debugger active=false, logger=true)` |
| 保留既有配置 | 测试断言 `mobile` / `Jolt Physics` / `d3d12`、`godot_ai` 启用、`_mcp_game_helper` autoload 均在 |
| 真实渲染日志 | `source="game"` 仅 1 行 helper 注册信息；`source="editor"` 0 行错误；每次 `project_run` 的 `recent_errors=[]` |
| 实机初始取景（1152×648） | `player_pos=(0, -0.0, 0)`、`on_floor=true`；`rig_pos=(0, 23.00003, 22.0)`；`cam size=26, projection=1, current=true`；`rig.basis.z=(0, 0.707107, 0.707107)`；`ground_has_material=true` |
| 实机冲刺右移中（按住 `D`+`Shift`） | `speed=9.6`、`velocity=(9.6, 0, 0)`、`is_sprinting=true`、`on_floor=true`、`player_body_rot=(0,0,0)`、`visual_yaw=1.571`、`player_pos=(16.52666, -0.0, 0)`、`rig_pos=(15.24208, 23.00003, 22.0)`（滞后约 1.285 m）、`rig_basis.z=(0, 0.707107, 0.707107)`（不变）、玩家屏幕投影 `(608.02, 325.76)` 相对画面中心 `(576, 324)` 右偏约 32 px（即平滑跟随滞后，角度不变） |
| 实机停止输入后 | 6 个动作状态全部为 `false`（`input_state` 确认已释放） |

自动化测试中额外量化的证据（无头）：

- 落地：`y=-0.0000`，`is_on_floor=true`；地面无穿透。
- 四方向各按住 30 物理帧：沿轴位移 2.600 m、侧偏 0.0000、水平速度 6.000、`on_floor=true`、`y≈0.0002`；松键后 15 帧内水平速度 → 0.0000。
- 斜向（右+上）：`velocity=(4.24264, 0, -4.24264)`，`|v|=6.0000`；斜向（左+下）：`(-4.24264, 0, 4.24264)`，`|v|=6.0000`。
- 冲刺：`9.6000`、`is_sprinting=true`；把 `sprint_multiplier` 改为 2.0 → `12.0000`；松开 Shift 回落 `6.0000`。
- 模型转向：向 +X 移动后 `Visual.yaw=1.571`，`Player.rotation=(0,0,0)`，相机基座旋转差 `0.000000` rad。
- 相机静止贴合误差 `0.00387`（阈值 < 0.01）；移动中（按住 36 物理帧）滞后 `0.7900` m、相机位移 `2.3100` m、朝向变化 `0.000000` rad、`rig.basis.z·UP=0.70711`；松键后收敛误差 `0.00397`。
- 掉落保护：把玩家置于 `(3, -25, 4)` 后自动回到出生点 `(0, 0.05, 0)` 并落地，相机立即贴合（误差 `0.00199`）。
- 边界阻挡：把玩家放到 `(0, 0.05, -95)`，向 `-Z` 按住 `W` 90 物理帧后停在 `(0, 0.000195, -99.59993)`，水平速度 `0.0000`、`on_floor=true`，不越界不掉落。North 墙实测，South/West/East 为同构对称碰撞体。
- 挂载点：向 `get_world_mount()` `add_child` 一个探针 `Node3D` 成功。

### 7.3 实机截图

初始画面（玩家胶囊居中、灰盒网格地面、四个橙色参照块、HUD 操作提示）：

![M1 初始画面](screenshots/m1-main-start.png)

冲刺右移中（模型转向 +X，相机平滑跟随使玩家略偏画面中心右侧约 32 px，镜头角度保持 45° 斜俯视）：

![M1 冲刺跟随中](screenshots/m1-sprint-follow.png)

## 8. 已知限制与范围外

- 固定斜俯视：相机朝向严格恒定（由 `follow_offset` 决定），无缩放、旋转、抖动或镜头切换；`follow_offset` 若改成零向量或垂直向量将不更新朝向（保持默认即可）。
- 平滑跟随带来的画面偏移属于预期行为（不影响碰撞与输入轴）；若要更紧的跟随可调大 `follow_smoothing`（如 10–12）或设为 0 硬贴合。
- 移动轴为世界轴，不是任意相机朝向的相对轴；因相机永不旋转，当前等价于屏幕方向。鼠标瞄准/ WASD 相对相机的自由相机不在 M1 范围。
- 玩家无跳跃、无动画、无交互/对话/捕捉；无战斗、联网、存档、Android 导出等范围外内容。
- 模型转向仅视觉：`Visual` 平滑旋转，不参与碰撞与相机计算；`Player` 本体基座恒为单位基座。
- 边界碰撞只自动化测了 North 墙；其余三面同构。掉落保护始终兜底（`fall_reset_y=-12`）。
- 无头测试运行在 Dummy 显示驱动下（其视口尺寸与实机不同），只验证视锥/投影成员关系与逻辑，不替代真实渲染截图；真实 D3D12/Mobile 渲染结果见 §7.2 与截图。
- （t1 基线记录，已被 t4 取代）未实现整座未白镇；`WorldRoot` 当时为空，`Ground`/`PlayBounds`/`GrayboxMarkers` 为临时灰盒。最终状态见 §9：`WorldRoot` 已挂载 `LittlerootTown`，灰盒已清理。
- 当前目录不是 git 仓库；没有做任何提交或推送。

## 9. t4 集成与验收补记（最终运行态）

> §7 的 41 项结果和灰盒截图是 t1 基线的历史记录，保留用于追溯；第一阶段最终以本节为准。

### 9.1 主场景最终结构

`res://scenes/main.tscn` 仍是工程 `application/run/main_scene`，根节点 `Main` 挂载 `res://scripts/main.gd`：

```text
Main (Node3D, scripts/main.gd)
├── WorldEnvironment                    # t1 环境光/天空/色调
├── DirectionalLight3D                  # t1 主光
├── WorldRoot (Node3D)                  # get_world_mount()；唯一子节点为 LittlerootTown
│   └── LittlerootTown (littleroot.tscn 实例)
│       ├── TownGround / TerrainVisuals / Landmarks / ScenicPond / TownBounds / TownHUD
│       ├── Vegetation (Trees ×327, Flowers ×18) / Signs
│       └── ForegroundOccluders (Node, scripts/littleroot_occluders.gd，运行时自动装配)
├── PlayerSpawn (Marker3D)              # (0.75, 0.10, 1.15)
├── Player (CharacterBody3D)            # t1 player_controller.gd + 胶囊/朝向标记
├── CameraRig (Node3D, isometric_camera_rig.gd)
│   └── Camera3D                        # orthogonal, size=27.0（t3 地图尺度覆盖 t1 默认 26）
└── HUD (CanvasLayer)
    └── HelpLabel                       # 「WASD / 方向键：移动     Shift：奔跑」
```

- 对外接口不变：`get_world_mount() -> WorldRoot`、`get_player_spawn() -> PlayerSpawn`、`get_player() -> Player`、`get_camera_rig() -> CameraRig`、`respawn_player()`；`LittlerootTown.get_spawn_point()` 与 `PlayerSpawn` 对齐。
- t1 灰盒已清理：主场景无 `Ground` / `PlayBounds` / `GrayboxMarkers` 节点，`m1_graybox` 组为空；`shaders/ground_grid.gdshader` 及其 `.uid` 已删除，`main.tscn` 中对应临时子资源一并移除。
- `CameraRig` 参数未被 t3/t4 改写：`follow_offset=(0,22,22)`、`ortho_size=27.0`；出生点实机 `rig.global_position=(0.75, 23.04064, 23.15)`、`rig.basis.z=(0, 0.707107, 0.707107)`，相机朝向不随玩家或相机跟随位置变化。
- 正式 HUD 由 `LittlerootTown/TownHUD` 提供（右上「未白镇 / LITTLEROOT TOWN · 丰缘地区 · M1」铭牌 + 底部上下文提示）；左上 `HUD/HelpLabel` 保留为操作提示。
- 玩家、输入映射（A/←、D/→、W/↑、S/↓、Shift）、掉落保护、碰撞层（layer 1 / mask 1）全部沿用 t1 控制器；26 个 StaticBody3D（地形/建筑/树干/水面/镇界/门柱）均在同层。

### 9.2 固定相机下的前景遮挡处理

t4 实机巡检发现：相机固定从南侧 45° 俯视，玩家走到某些“相机与角色之间”的高物体北侧时，胶囊会被完全或大部分挡住（自己家屋顶后只露头顶、101 号道路拱门招牌下几乎全被遮住、南/东/西镇界的前景树冠遮住玩家）。这在俯视探索中属于可玩性缺陷，因此在 t4 范围内做了集成修补：

- 失败方案：`GeometryInstance3D.transparency` 在当前 `Mobile + D3D12` 运行态对屋顶不生效；逐网格复制材质调 alpha 对多片 ShaderMaterial 屋顶也不可靠，且会改动共享材质。因此不采用淡出。
- 最终方案（`scenes/littleroot/scripts/littleroot_occluders.gd`，由 `LittlerootTown._ensure_built()` 在 `_build_hud()` 后自动 `add_child` 为 `ForegroundOccluders`，场景文件无需手写该节点）：
  - 每帧把玩家胶囊投影为屏幕包围矩形（半宽 0.46 m、脚底到 1.86 m），用 `Camera3D.unproject_position` 与以下遮挡体做屏幕空间重叠测试；只处理位于玩家南侧（中心 `z > 玩家 z + 0.04`，即相机与玩家之间）的物体。
  - **三栋建筑**：世界 AABB 投影重叠玩家 → 整个建筑视觉收起（`PlayerHome` / `RivalHome` / `BirchLab`）。碰撞形状保持启用，仍不能穿墙。
  - **101 号道路拱门**：`Route101Gate` 下只收起顶梁、顶帽、招牌框/牌面/文字与两根斜撑；两根木柱、柱脚、柱帽、灯笼全部保留，走到门下仍能看出门的位置。
  - **前景树**：327 棵树按 8 个球形叶团逐一测试屏幕圆-矩形重叠，只收起真正挡住玩家的那一棵（或几棵），森林其余部分不动。每帧先做 `dx/dz` 粗筛，只对候选树调用投影。
  - **滞回**：建筑收起后需离开投影 14 px 才恢复；树需离开叶团半径 12% 且 5 px 才恢复，避免边界抖动。
  - 不修改任何材质、shader、碰撞体、玩家脚本或相机参数；离开遮挡区自动恢复，出生点与常规行走位置无任何隐藏。实现是“即时收起/恢复”的 cutaway（非渐隐），属于 M1 可玩性兜底，后续如需渐隐可在不改接口的前提下替换内部表现。

### 9.3 最终验证

实际执行命令（均在本机 `D:\Code\pokemworld`）：

```powershell
# 1) t1+t4 冒烟测试（49 项；最后 5 项为前景遮挡回归）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' res://tests/m1_smoke.tscn

# 2) t3 未白镇真实物理探索回归（35 项，原样通过）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' res://tests/littleroot_smoke.tscn

# 3) 无头启动最终主场景 30 帧
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' --quit-after 30

# 4) 真实渲染游玩（D3D12 / Mobile）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --path 'D:\Code\pokemworld'
```

结果摘要：

| 检查 | 结果 |
| --- | --- |
| `scripts/littleroot_occluders.gd`、`scripts/littleroot.gd` 脚本校验 | `valid=true`，0 个解析错误 |
| `tests/m1_smoke.tscn`（无头） | **PASS 49/49**，`M1_SMOKE_RESULT: PASS (49/49 checks passed)`，EXIT=0，无 ERROR/LEAK，stderr 为空 |
| `tests/littleroot_smoke.tscn`（无头） | **PASS 35/35**，`LITTLEROOT_SMOKE_RESULT: PASS (35/35 checks passed)`，EXIT=0，stderr 为空；真实行走/冲刺/绕行/碰撞/池塘/四向边界/门柱全部未回归 |
| 无头启动最终主场景 | EXIT=0，无错误 |
| 实机启动（MCP `project_run`，autosave=false） | `helper_live=true`、`recent_errors=[]`；`source="game"` 仅 helper 注册 1 行，`source="editor"` 0 行 |
| 实机初始态（1152×648） | 场景 `res://scenes/main.tscn`；玩家 `(0.75, 0.040625, 1.15)`、`on_floor=true`；相机 `projection=1(Orthogonal)`、`size=27.0`、`current=true`；`rig=(0.75, 23.04064, 23.15)`、`rig.basis.z=(0, 0.707107, 0.707107)`；灰盒节点 0、`m1_graybox` 组 0；遮罩处理器 `boxes=4, trees=327, hidden_boxes=[], hidden_trees=0` |
| 实机真实输入（最终代码） | 从出生点按住 `move_right`+`sprint`：移动到 `(11.56, 0.040625, 1.15)` 后松开；`on_floor=true`、`visual_yaw=1.571`、玩家本体不旋转、`rig` 贴合 `(11.55998, 23.04064, 23.15)`、`rig.basis.z` 始终 `(0, 0.707107, 0.707107)`；停止后动作状态全部 `false`，`respawn_player()` 回到出生点 |
| 遮挡实机①自己家后 `(-8.8,-9.8)` | `hidden_boxes=["PlayerHome"]`，玩家蓝胶囊完整可见；`PlayerHome.visible=false` 但 `Collision` 仍在场景树、后续 t3 回归碰撞测试全部通过 |
| 遮挡实机②邻居家后 / 研究所后 | `["RivalHome"]` / `["BirchLab"]`；对应 `Collision/HouseBodyShape`、`Collision/LabBodyShape` 保持 `disabled=false`（m1_smoke） |
| 遮挡实机③北门触发点 `(1.6,-14.15)` | `hidden_boxes=["Route101Gate"]`：招牌/顶梁/斜撑收起、立柱与灯笼保留，玩家完整可见，底部提示仍为「101 号道路 · 北侧出口（通往宝可梦世界的旅程后续开放）」 |
| 遮挡实机④南镇界 `(0,15.5)` / 东 `(15.5,0)` / 西 `(-15.5,0)` | 南 `hidden_trees=1`、东 `hidden_trees=1`、西 `hidden_trees=1`；玩家完整可见、自然嵌入森林缺口，贴地 `y=0.04` |
| 遮挡恢复 | 离开北门后 `Route101Gate.visible=true`；回到出生点 `hidden_boxes=[]`、`hidden_trees=0`，所有可见性恢复 |
| 既有配置保留 | `godot_ai` 插件仍启用、`_mcp_game_helper` 自动加载不变、Mobile/Jolt/D3D12 配置不变；旧 `test.tscn` 仍在 `_legacy/test.tscn.bak`（资源路径外）；未做 git 提交/推送 |

### 9.4 实机截图（最终代码，1152×648）

出生点初始画面（完整未白镇、玩家胶囊居中、中文 HUD、无灰盒无缺失资源）：

![t4 最终初始画面](screenshots/t4-littleroot-start.png)

玩家走到自己家后方 → 自己家自动收起、玩家完整可见、邮箱仍保留：

![t4 屋后前景收起](screenshots/t4-littleroot-occluder-home.png)

玩家站在 101 号道路北门触发点 → 招牌与顶梁收起、两根立柱与灯笼保留、底部提示仍显示：

![t4 北门前景收起](screenshots/t4-littleroot-occluder-gate.png)

玩家走到南侧镇界 → 挡住玩家的前景树自动收起，森林缺口自然、玩家可见：

![t4 南镇界前景收起](screenshots/t4-littleroot-occluder-south.png)

东侧镇界巡检（东侧前景树收起、北门已恢复显示）：

![t4 东镇界巡检](screenshots/t4-littleroot-east-boundary.png)

### 9.5 t4 改动清单与遗留说明

- 修改：`scenes/main.tscn`、`scripts/main.gd`、`tests/m1_smoke.gd`、`scenes/littleroot/scripts/littleroot.gd`（仅添加 `Occluders` 预加载与子节点挂载）、`docs/m1-architecture.md`。
- 删除：`shaders/ground_grid.gdshader`、`shaders/ground_grid.gdshader.uid`（t1 灰盒网格 shader，已无引用）。
- 新增：`scenes/littleroot/scripts/littleroot_occluders.gd`（及 Godot 自动生成的 `.uid`）、`docs/screenshots/t4-*.png`（5 张）、`docs/m1-integration-report.md`、`README.md`（打开/启动/操作/范围/资源来源入口）。
- 未修改：`addons/godot_ai/**`、`_mcp_game_helper`、`scenes/player.tscn`、`scripts/player_controller.gd`、`scripts/isometric_camera_rig.gd`、`project.godot`、t3 城镇几何/美术/测试脚本（`tests/littleroot_smoke.gd` 保持原样且通过）。
- 遗留/风险：cutaway 为即时显隐而非渐隐；隐藏整栋建筑后原址露出草地/小径，属预期取舍；遮挡判定基于屏幕包围矩形/叶团球，极少数镜头边缘可能多隐藏一棵树或少隐藏叶团边角；`ForegroundOccluders` 依赖固定的南向相机与 `WorldRoot/LittlerootTown` 节点层级，后续若引入可旋转相机或替换场景结构需同步调整或移除。无战斗、联网、Android 导出等范围外内容。

## 10. M1.1 通用世界构造工具抽取（后 t4 重构）

在不改变主场景节点树、玩家/相机脚本、HUD、碰撞与遮挡行为的前提下，把跨区域可复用的构造逻辑迁到 `scripts/common/world/`：

| 公共模块 | 负责 | 未白镇调用点 |
| --- | --- | --- |
| `ground_builder.gd` (`GroundBuilder`) | 地形碰撞、重复平铺地表、整幅喷绘地面 | `scenes/littleroot/scripts/littleroot.gd` 的 `_build_terrain()` |
| `tree_builder.gd` (`TreeBuilder`) + `nature_palette.gd` (`NaturePalette`) | 4 树型、8 叶团、可选碰撞、语义材质缓存 | `littleroot.gd` 的 `_add_tree()` |
| `flower_patch_builder.gd` (`FlowerPatchBuilder`) | 可配风格、数量、随机种子、调色板的花丛 | `littleroot.gd` 的花圃构建 |
| `cottage_builder.gd` (`CottageBuilder`) + `shaders/roof_tiles.gdshader` | 可配宽深高/台基/颜色/材质/门廊/招牌/碰撞的小屋与共享瓦片材质 | `littleroot_buildings.gd::build_cottage()` 薄包装 |
| `world_kit.gd` (`WorldKit`) | 通用材质、网格、标签、静态碰撞原语 | 旧 `littleroot_kit.gd` 继承为别名；各构建器内部使用 |

边界：`scripts/common/world/` 不加载 `scenes/littleroot/` 下任何文件，也不承载未白镇布局或玩法；未白镇的研究所、信箱、告示牌、北门、池塘、HUD、遮挡器仍在 `scenes/littleroot/`。旧 `littleroot_kit.gd` / `littleroot_buildings.gd` / `littleroot_nature.gd` 保留旧路径和签名作兼容包装；原 `scenes/littleroot/shaders/roof_tiles.gdshader(.uid)` 已删除，仅 `pond_water.gdshader` 留在城镇目录。未白镇 `scenes/main.tscn`、`scripts/main.gd`、`scripts/player_controller.gd`、`scripts/isometric_camera_rig.gd`、`project.godot` 与 HUD 未改。

重构后验证：新增 `tests/world_tools_smoke.tscn/.gd` **14/14 PASS**（独立自建节点，不加载未白镇，覆盖地板碰撞/平铺/uv/atlas、树布局/碰撞/确定性/材质覆盖/细分、花丛、小屋默认比例与自定义尺寸/材质/开关、共享 shader、旧包装兼容）；原 `tests/m1_smoke.tscn` **49/49 PASS**、`tests/littleroot_smoke.tscn` **35/35 PASS**。通用工具 API、参数与迁移约定见 [world-tools.md](world-tools.md)。
