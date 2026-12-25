# scripts/usum — USUM 地图加载 / 缓存读取 / 世界客户端（G1，Client-World 主写）

归属：Client-World。G1 交付：

- `usum_test.gd`（或场景根脚本）：`res://scenes/usum/usum_test.tscn` 的 2.5D 世界入口。
- 相机：透视相机，固定俯视（yaw 45° / pitch 40° / FOV 30°），支持缩放（FOV 24–40° 或距离缩放，G1 固定选一种并写测试），不自由旋转；平滑跟随玩家。
- 玩家：胶囊占位（半径/高度常量写入脚本与测试），WASD/方向键 + 手柄左摇杆，相机相对方向，八方向归一化；不做跳跃/攀爬/游泳。
- 行走：基于 Godot 物理（CharacterBody3D）与碰撞；坡度/台阶限制、水域阻挡（来自 walkable / collision 数据或占位判定）。
- 遮挡：相机→玩家射线/球体检测；命中遮挡物时临时透明或 cutaway，碰撞体保持启用。
- 缓存读取：从 `user://usum/maps/<mapId>/` 读取 `scene.gltf|scene.glb`（`GLTFDocument` / `PackedScene` 加载）、`meta.json`、`collision.json`、`walkable.json`；支持缺省占位地图以便无 CCI 环境跑测试。
- 双图预加载：见 G1-4（内部不切场景；邻图后台预加载 + 0.5–1s 淡入/镜头推移，不黑屏）。

约定：

- 地图显示名不硬编码，取 `meta.json` 的 `displayName`。
- 不改 `scripts/common/`、`scripts/stage2/`、`scripts/world/`（legacy 冻结）；可阅读以理解旧模块，但新世界代码自包含。
- 测试：`tests/usum/usum_world_smoke.gd|tscn`（由 Client-World 起草，QA 复用）。
- 启动必须走 `godot_*` 工具，不直接用 shell 跑 godot。
