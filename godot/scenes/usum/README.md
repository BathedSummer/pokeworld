# scenes/usum — USUM 测试入口与正式入口（G1，Client-World 主写）

G1 交付：

- `usum_test.tscn`：2.5D 测试入口（固定俯视镜头、胶囊占位玩家、坡度/台阶、水域阻挡、1 NPC 占位、1 触发点/占位对话、双图预加载/短转场）。
- 可引用 `user://usum/maps/<mapId>/scene.gltf|glb` 的测试地图；同时提供内置占位地图，使无 CCI 的环境也能启动并跑冒烟测试。

运行（通过 Godot 工具，非 shell）：

- `godot_run_headless(project_path="D:\\Code\\pokeworld", scene="scenes/usum/usum_test.tscn", quit_after=...)`
- `godot_run_project(project_path="D:\\Code\\pokeworld", scene="scenes/usum/usum_test.tscn")`

主场景 `scenes/main.tscn` 保持为 legacy 未白镇，G1 不改动（切换主场景由 Lead 在阶段评审后决定）。

## 场景组装说明（Client-World）

- `usum_test.tscn` 只有一个根节点（`UsumTestWorld`，挂 `res://scripts/usum/usum_world.gd`），相机/玩家/地图/NPC/UI 全部由 `usum_world.gd` 的 `_ready()` 程序化构建。
- 导出属性（可在编辑器或实例上覆盖）：`start_map_id`（空 = 自动发现：有 `user://usum/manifest.json` 且缓存存在则用其主地图，否则 `placeholder_a`）、`control_mode`（`physics` 默认 / `test_step`）、`auto_trigger_enabled`、`auto_interact_enabled`。
- 占位地图：`placeholder_a`（起始镇：坡道+平台、0.25 m 台阶、建筑 A/B、水域、连接点 (12.5,0,0) 通 B、NPC 阿明、触发点）与 `placeholder_b`（东岸镇：建筑、水域、连接点 (-12.5,0,0) 通 A、NPC 小夏、触发点）。
- 缓存地图契约（`meta.json` / `collision.json` / `walkable.json` 字段与别名）、测试钩子、转场与相机常量见 `docs/usum/qa/g1-client-world.md`。
- 冒烟：`tests/usum/usum_world_smoke.tscn`、`tests/usum/usum_transition_smoke.tscn`。
