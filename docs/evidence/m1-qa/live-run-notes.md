# t5 / phase1-qa — 真实窗口运行记录（Godot AI MCP）

- 时间：2026-12-25 09:47–09:50（Asia/Shanghai）
- 引擎：Godot 4.8-stable (official) `6b1d9928d`，Mobile 渲染 + D3D12（实机 `RenderingServer.get_current_rendering_method() == "mobile"`、driver `d3d12`）
- 窗口 / 视口：1152×648
- 场景：`res://scenes/main.tscn`（由 `project_run(mode="main", autosave=false)` 启动的真实主场景，非自定义测试场景）
- 运行标识：`run_token=3`，`run_id=r3895587-3`，`started_by=mcp`
- 启动前：`project_manage(op="stop")` 停止旧运行；`editor_manage(op="logs_clear")` 清除 29 条插件缓冲日志。

## 启动结果

- `project_run`：`live`、`helper_live=true`、`recent_errors=[]`、`current_run_errors=[]`、`window=(1152,648)`、`viewport=(1152,648)`。
- `logs_read(source="game", since_run_id="r3895587-3")`：仅 1 行
  `[godot_ai game_helper] registered mcp capture (debugger active=true, logger=true)`；`dropped_count=0`，无 error / warning。
- `logs_read(source="editor")`：0 行。
- 运行约 110 秒后再次读取：`source="game"` 仍 `total_count=1 / returned_count=1`、无异常；`source="editor"` 仍 0 行；`helper_live=true`、`session_active=true`。

## 初始运行态（game_eval）

| 项 | 实测值 |
| --- | --- |
| current_scene | `res://scenes/main.tscn` |
| renderer / driver | `mobile` / `d3d12` |
| Player.global_position | `(0.75, 0.040625, 1.15)`（PlayerSpawn 位置） |
| Player.is_on_floor / velocity | `true` / `(0,0,0)` |
| CameraRig.global_position | `(0.75, 23.04066, 23.15)`（= 注视点 + (0,22,22)） |
| CameraRig.basis.z | `(0, 0.707107, 0.707107)`（恒定 45° 斜俯视） |
| Camera3D.size / projection / current | `27.0` / `1`（正交） / `true` |
| CameraRig 配置 | `ortho_size=27.0`（t3 从 t1 的 26 微调取景）、`follow_offset=(0,22,22)`、`follow_smoothing=7.0`、`focus_height=1.0` |
| ForegroundOccluders | `boxes=4, hidden_boxes=[], hidden_trees=0, trees=327` |
| `m1_graybox` 组节点数 | `0` |
| HUD 帮助文本 | `WASD / 方向键：移动     Shift：奔跑` |
| HUD 初始提示 | `欢迎来到未白镇 · 沿着暖色石板小径，去拜访两栋小屋和小田卷研究所吧` |

## 场景巡览（传送玩家 + `snap_to_target()`，仅用于定位截图，不改变产品逻辑）

所有定位落地后 `on_floor=true`、`rig.basis.z=(0,0.707107,0.707107)`。

| 定位 | Player 实测位置 | 提示文本 | 前景遮挡处理状态 |
| --- | --- | --- | --- |
| 出生点 `(0.75,1.15)` | `(0.75, 0.040625, 1.15)` | 开场欢迎语 | `hidden_boxes=[]`, `hidden_trees=0` |
| 自宅门口 `(-7.15,-1.15)` | `(-7.15, 0.040039, -1.15)` | 自己的家 · 橙瓦屋檐下是温暖的门廊（室内将于后续阶段开放） | `hidden_boxes=["BirchLab"]`（位于屏幕前景的研究所收起屋顶/上部，不遮玩家） |
| 邻居门口 `(7.15,-1.15)` | `(7.15, 0.040039, -1.15)` | 邻居家 · 门口的鲜花刚刚浇过水（后续阶段开放室内） | `hidden_boxes=[]`, `hidden_trees=0` |
| 研究所门口 `(-3.9,11.72)` | `(-3.9, 0.040039, 11.72)` | 小田卷研究所 · 灰绿大屋顶下是宝可梦研究的大门（后续开放室内） | `hidden_boxes=[]`, `hidden_trees=0` |
| 池塘西岸 `(4.62,7.45)` | `(4.62, 0.040039, 7.45)` | 小镇池塘 · 荷叶与芦苇在微风中摇曳（M1 景观扩展） | `hidden_boxes=[]`, `hidden_trees=0`（未入水、未穿进水岸碰撞） |
| 101 号道路出口 `(1.6,-14.15)` | `(1.6, 0.040039, -14.15)` | 101 号道路 · 北侧出口（通往宝可梦世界的旅程后续开放） | `hidden_boxes=["Route101Gate"]`（只收门楣/招牌，立柱保留），`hidden_trees=0` |
| 自宅后方 `(-8.8,-9.8)` | `(-8.8, 0.040039, -9.8)` | 无活动 spot，提示面板淡出（`modulate.a=0.0`） | `hidden_boxes=["PlayerHome"]`（自己家屋顶收起），玩家完整可见 |

> 提示面板离开 spot 后 `TownHUD/PromptPanel.modulate.a` 淡出到 `0.0`；`PromptLabel.text` 保留上一次文案是 `scenes/littleroot/scripts/littleroot.gd:589-613` 的既有实现（无新文案时不改写 label，仅淡出面板），截图中无文字残留，不是视觉缺陷。

## 真实输入（`game_manage(op="input_action")`）

### 1) 按 `D` 从出生点直行至东侧世界边界

- 按下 `move_right=true`，在 eval 时玩家已走到 `player_pos=(15.59846, 0.040039, 1.15)`。
- `velocity=(0,0,0)`、水平速度 `0.0`、`on_floor=true`：被东侧边界（x≈15.60）挡住；`body_rot=(0,0,0)`、`visual_yaw=1.571`（朝 +X）。
- `CameraRig.global_position=(15.39331, 23.04007, 23.15)` 已跟随，`basis.z=(0,0.707107,0.707107)` 不变，玩家屏幕投影 `(580.92, 325.70)` 接近视口中心 `(576,324)`。
- 随后释放 `move_right=false`。

### 2) 行进中采样（传送至西侧 `(-12.0,1.15)` 起步后按住 `D`）

| 项 | 行进中实测 |
| --- | --- |
| Player.global_position | `(3.800007, 0.040039, 1.15)` |
| velocity / speed | `(6.0, 0.0, 0.0)` / `6.0 m/s` |
| on_floor | `true` |
| Player.rotation / Visual.rotation.y | `(0,0,0)` / `1.571`（模型朝 +X，本体与相机不旋转） |
| CameraRig.global_position | `(2.917998, 23.04007, 23.15)` |
| CameraRig.basis.z | `(0, 0.707107, 0.707107)`（与初始完全一致） |
| 相机相对玩家的水平（XZ）滞后 | `0.709 m`（相机位移 1.19 m 时玩家位移 1.90 m；平滑跟随非硬贴） |
| 玩家屏幕投影 | `(597.1682, 325.6976)`，相对视口中心 `(576, 324)` 向右滞后约 21 px |
| Camera3D.size | `27.0` |

对应截图：`docs/screenshots/qa-m1-walk-live.png`。

### 3) 释放 `D` 后收敛（等待 60 物理帧）

- `move_right_state=false`、`sprint_state=false`。
- `player_pos=(15.59993, 0.040039, 1.15)`（边界阻挡后停住）、`velocity=(0,0,0)`、`on_floor=true`。
- `CameraRig.global_position=(15.59992, 23.04006, 23.15)`，与玩家水平（XZ）距离 `22.0`（只剩固定 `follow_offset.z=22`，X 方向滞后已收敛）。
- `CameraRig.basis.z=(0, 0.707107, 0.707107)` 不变。
- `PromptPanel.modulate.a=0.0`（出生点/路中无活动 spot，提示已淡出）。

## 真实窗口截图证据（均为 1152×648 PNG，位于 `docs/screenshots/`）

| 文件 | 大小 | 内容 |
| --- | --- | --- |
| `qa-m1-start.png` | 414842 B | 初始未白镇全景：蓝胶囊居中、两栋小屋、研究所、池塘、林带、101 号道路牌、HUD |
| `qa-m1-home.png` | 405625 B | 自宅门口：玩家可见，提示“自己的家…”，前景研究所屋顶收起 |
| `qa-m1-rival.png` | 433954 B | 邻居家门口：玩家可见，提示“邻居家…” |
| `qa-m1-lab.png` | 395542 B | 研究所正门：玩家可见，提示“小田卷研究所…” |
| `qa-m1-pond.png` | 416683 B | 池塘西岸：玩家站岸边未入水，提示“小镇池塘…” |
| `qa-m1-route101.png` | 406239 B | 北出口触发区：前景门楣/招牌自动收起，玩家完整可见，提示“101 号道路…” |
| `qa-m1-occluder.png` | 384211 B | 自宅后方：自己家屋顶收起，蓝胶囊完整可见 |
| `qa-m1-walk-live.png` | 419141 B | 真实按住 D 行进中：玩家朝右、相机滞后跟随，固定 45° 斜俯视 |

## 说明与限制

- 传送（直接设置 `Player.global_position` + `CameraRig.snap_to_target()`）只用于把玩家放到各交互点以核验提示/遮挡/渲染；真实移动与平滑跟随另由真实输入（`input_action`）与无头真实键盘事件（`Input.parse_input_event(InputEventKey)`）验证。
- 无头测试使用 Dummy 显示驱动（视口 1152×1152），仅用于逻辑/物理/视锥断言；渲染与可读性结论来自本文件的真实 D3D12 窗口截图。
- t5 未修改任何产品脚本/场景/资源/插件；本记录与截图仅写入 `docs/` 与 `tests/m1_acceptance.*`。
