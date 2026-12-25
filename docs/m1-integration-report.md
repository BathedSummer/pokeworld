# PokemonWorld M1 · t4 集成与验收报告

任务：`t4 [foundation-integrate]` — 清理 t1 灰盒，将 t3 未白镇接入 t1 主场景并完成第一阶段实机验收。
项目目录：`D:\Code\pokemworld`（非 git 仓库，未做 commit/push）。
引擎：`D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`（Godot 4.8.stable.official）。

## 1. 结果

- 主场景 `res://scenes/main.tscn` 已是完整的未白镇 M1 可运行原型：`WorldRoot` 挂载 `LittlerootTown` 实例，玩家出生在镇中心 `(0.75, 0.10, 1.15)`（落地后 `y≈0.0406`），t1 胶囊玩家、输入、物理、固定 45° 正交相机平滑跟随全部保留。
- t1 灰盒 `Ground` / `PlayBounds` / `GrayboxMarkers` 已从主场景移除，`shaders/ground_grid.gdshader` 及 `.uid` 删除；`m1_graybox` 组为空。
- `godot_ai` 插件、`_mcp_game_helper` 自动加载、Mobile / Jolt / D3D12 设置、`_legacy/test.tscn.bak` 均未动。
- 实机巡检发现的三处前景遮挡问题（屋后屋顶、北门招牌、镇界树冠）已在 t4 范围内补齐“前景遮挡自动收起”；碰撞、材质、相机参数与玩家脚本均未改。
- 无头测试：`m1_smoke` **49/49 PASS**，`littleroot_smoke` **35/35 PASS**，主场景无头启动 30 帧 EXIT=0；真实渲染 `Mobile + D3D12` 下 `helper_live=true`、`recent_errors=[]`、游戏日志仅 helper 注册行、编辑器错误日志 0 行。

## 2. 场景与接口

最终主场景树（详见 `docs/m1-architecture.md` §9.1）：

```text
Main (Node3D, scripts/main.gd)
├── WorldEnvironment
├── DirectionalLight3D
├── WorldRoot
│   └── LittlerootTown (littleroot.tscn)
│       ├── TownGround / TerrainVisuals / Landmarks / ScenicPond / TownBounds / TownHUD
│       ├── Vegetation (Trees 327 / Flowers 18) / Signs
│       └── ForegroundOccluders (运行时装配，littleroot_occluders.gd)
├── PlayerSpawn (Marker3D)
├── Player (CharacterBody3D, player_controller.gd)
├── CameraRig (Node3D, isometric_camera_rig.gd)
│   └── Camera3D (orthogonal, size=27.0)
└── HUD/HelpLabel
```

保留接口：`get_world_mount()`、`get_player_spawn()`、`get_player()`、`get_camera_rig()`、`respawn_player()`；`LittlerootTown.get_spawn_point()` 与 `PlayerSpawn` 对齐（`(0.75, 0.10, 1.15)`）。相机 rig 参数仍为 `follow_offset=(0,22,22)`、`ortho_size=27.0`（t3 地图尺度覆盖 t1 默认 26）。

## 3. 前景遮挡修补

问题（真实渲染可见）：

1. 玩家走到自己家/邻居家/研究所北侧时，屋顶完全遮住胶囊（只露头顶）。
2. 玩家站在 101 号道路北门触发点 `(1.6, -14.15)` 时，拱门招牌遮住玩家。
3. 玩家走到南/东/西镇界时，前景树冠覆盖玩家。

方案：新增 `scenes/littleroot/scripts/littleroot_occluders.gd`，由 `LittlerootTown._ensure_built()` 自动挂载为 `ForegroundOccluders`。每帧用当前 `Camera3D.unproject_position` 求玩家胶囊屏幕矩形，只对“位于玩家南侧（中心 z > 玩家 z + 0.04）且投影重叠”的物体做视觉收起：

- 建筑（`PlayerHome` / `RivalHome` / `BirchLab`）：整栋视觉 `visible=false`，碰撞体保持启用；离开重叠后自动恢复。
- `Route101Gate`：只收起顶梁/顶帽/招牌框/牌面/文字/斜撑，木柱、柱脚、柱帽、灯笼保留；门柱碰撞不变。
- 树（327 棵）：按每棵树的 8 个球形叶团做屏幕圆-矩形重叠测试，只收起挡住玩家的树。
- 滞回：建筑 14 px；树半径 ×1.12 且额外 5 px，避免边界闪烁。
- 未用 `GeometryInstance3D.transparency` 淡出：实测在 `Mobile + D3D12` 下对屋顶无效，材质 alpha 又无法可靠处理多片 ShaderMaterial 屋面；即时显隐更稳且零共享材质副作用。

限制：cutaway 是即时显隐而非渐隐；建筑隐藏后原址露出草地/小径；判定基于投影包围矩形与叶团球，边缘可能多隐藏一棵树或少隐藏叶团边角；实现依赖固定南向相机与 `WorldRoot/LittlerootTown` 层级。

## 4. 实际执行命令与结果

```powershell
# 脚本校验（godot_validate_script / script_manage）：littleroot_occluders.gd、littleroot.gd 均 valid=true, error_count=0

# 冒烟测试（含最后 5 项前景遮挡回归）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' res://tests/m1_smoke.tscn
# -> EXIT=0, stderr="", M1_SMOKE_RESULT: PASS (49/49 checks passed)

# t3 未白镇真实物理探索回归（未改测试）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' res://tests/littleroot_smoke.tscn
# -> EXIT=0, stderr="", LITTLEROOT_SMOKE_RESULT: PASS (35/35 checks passed)

# 最终主场景无头启动 30 帧
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' --quit-after 30
# -> EXIT=0, stderr="", 仅 banner 与 "[godot_ai game_helper] registered mcp capture (debugger active=false, logger=true)"

# 真实渲染游玩（t4 验收由已连接的 Godot AI MCP 会话执行 project_run(mode="main") + game_eval + input_action + editor_screenshot）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --path 'D:\Code\pokemworld'
```

`m1_smoke` 新增 5 项：

1. 前景遮挡处理器已装配：4 个建筑/门遮挡组 + 327 棵树，出生点不误隐藏。
2. 玩家走到三栋屋后时对应建筑自动收起、`HouseBodyShape` / `LabBodyShape` 仍 `disabled=false` 且玩家贴地。
3. 北门触发点仅招牌/顶梁/斜撑收起，立柱（`Collision/PostWest` 为 CollisionShape3D）保留，提示与碰撞仍在。
4. 南侧镇界至少 1 棵前景树收起，玩家 `is_visible_in_tree()` 且贴地。
5. 回到出生点后所有隐藏恢复为 0/0。

## 5. 实机验证记录（最终代码）

| 项目 | 实机读数 |
| --- | --- |
| 引擎/渲染 | Godot 4.8.stable，`RenderingServer.get_current_rendering_method()="mobile"`、driver `"d3d12"` |
| 实机启动 | `project_run(mode="main", autosave=false)`：`helper_live=true`、`recent_errors=[]`；`logs_read(source="game")` 1 行（helper 注册）；`logs_read(source="editor", since_cursor=0)` 0 行 |
| 初始态 1152×648 | 玩家 `(0.75, 0.040625, 1.15)`、`on_floor=true`、`velocity=(0,0,0)`；相机 `projection=1`、`size=27.0`、`current=true`；`rig=(0.75, 23.04064, 23.15)`、`rig.basis.z=(0, 0.707107, 0.707107)`；`fader={boxes:4, trees:327, hidden_boxes:[], hidden_trees:0}` |
| HUD | `HelpLabel.text="WASD / 方向键：移动     Shift：奔跑"`；`TownHUD` 标题「未白镇」，底部欢迎语正常 |
| 真实输入移动 | `input_action("move_right", true)` + `input_action("sprint", true)`：玩家从出生点移动到 `(11.56, 0.040625, 1.15)`，`on_floor=true`、`visual_yaw=1.571`、玩家本体不旋转；松开后 `rig` 平滑收敛至 `(11.55998, 23.04064, 23.15)`，`rig.basis.z` 全程不变；动作状态均 `false`；`respawn_player()` 回到出生点 |
| 屋后遮挡 | 家后 `(-8.8, -9.8)` → `hidden_boxes=["PlayerHome"]`；邻居家后 `(8.8, -9.8)` → `["RivalHome"]`；研究所后 `(-5.6, 1.6)` → `["BirchLab"]`；玩家均贴地可见 |
| 北门遮挡 | `(1.6, -14.15)`、`(1.6, -15.55)` → `hidden_boxes=["Route101Gate"]`，仅立柱/灯笼保留，底部提示「101 号道路 · 北侧出口（通往宝可梦世界的旅程后续开放）」；离开后 `Route101Gate.visible=true` |
| 镇界树木 | 南 `(0,15.5)` → `hidden_trees=1`；东 `(15.5,0)` → `1`；西 `(-15.5,0)` → `1`；池塘岸 `(4.9,6.2)` → `0`；回出生点全部恢复 `0/0` |

## 6. 截图

- `docs/screenshots/t4-littleroot-start.png`：最终初始画面（完整未白镇 + 中文 HUD + 蓝胶囊居中）。
- `docs/screenshots/t4-littleroot-occluder-home.png`：自己家后屋顶收起、玩家完整可见。
- `docs/screenshots/t4-littleroot-occluder-gate.png`：北门触发点招牌收起、立柱与灯笼保留、提示仍在。
- `docs/screenshots/t4-littleroot-occluder-south.png`：南镇界前景树收起后的自然缺口。
- `docs/screenshots/t4-littleroot-east-boundary.png`：东镇界前景树收起、北门恢复显示。

以上均为最终代码在 `Mobile + D3D12` 真实渲染下通过 `editor_screenshot(source="game")` 截取的 1152×648 PNG。

## 7. 改动文件

- 修改：`scenes/main.tscn`、`scripts/main.gd`、`tests/m1_smoke.gd`、`scenes/littleroot/scripts/littleroot.gd`、`docs/m1-architecture.md`。
- 删除：`shaders/ground_grid.gdshader`、`shaders/ground_grid.gdshader.uid`。
- 新增：`scenes/littleroot/scripts/littleroot_occluders.gd`（及 Godot 自动 `.uid`）、`docs/m1-integration-report.md`、`README.md`、`docs/screenshots/t4-littleroot-*.png`（5 张）。
- 未改：`addons/godot_ai/**`、`_mcp_game_helper`、`project.godot`、`scripts/player_controller.gd`、`scripts/isometric_camera_rig.gd`、`scenes/player.tscn`、`scenes/littleroot/littleroot.tscn`、t3 美术/几何/测试脚本。Godot 自动生成的 `.uid`/`.import` 缓存未手工编辑。
