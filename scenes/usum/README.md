# scenes/usum — USUM 测试入口与正式入口（G1，Client-World 主写）

G1 交付：

- `usum_test.tscn`：2.5D 测试入口（固定俯视镜头、胶囊占位玩家、坡度/台阶、水域阻挡、1 NPC 占位、1 触发点/占位对话、双图预加载/短转场）。
- 可引用 `user://usum/maps/<mapId>/scene.gltf|glb` 的测试地图；同时提供内置占位地图，使无 CCI 的环境也能启动并跑冒烟测试。

运行（通过 Godot 工具，非 shell）：

- `godot_run_headless(project_path="D:\\Code\\pokeworld", scene="scenes/usum/usum_test.tscn", quit_after=...)`
- `godot_run_project(project_path="D:\\Code\\pokeworld", scene="scenes/usum/usum_test.tscn")`

主场景 `scenes/main.tscn` 保持为 legacy 未白镇，G1 不改动（切换主场景由 Lead 在阶段评审后决定）。
