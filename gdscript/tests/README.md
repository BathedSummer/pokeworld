# gdscript/tests — USUM 测试（G1 起）

归属：QA / Integration 主写；各模块 owner 可在此起草自己模块的冒烟测试（文件名带模块前缀，避免冲突）。

分层（规划 §10.1）：

1. **合成字节单测**（导入器，不依赖 CCI）：`java/importer/usum-core/src/test/java/`，由 `java/importer/build.ps1 -Test` 执行。
2. **真实 CCI 集成**（本地、手动）：环境变量 `POKEWORLD_USUM_CCI` 指向本地 CCI；默认跳过；结果记录到 `docs/usum/qa/`。CI 不上传/不使用 ROM。
3. **Godot 冒烟**（headless，经 `godot_*` 工具）：
   - `gdscript/tests/usum_world_smoke.gd|tscn`（G1-3，Client-World 起草）：场景可加载、相机参数（yaw/pitch/FOV/缩放）、玩家落地/行走/坡度/台阶/水域阻挡、NPC/触发点、无 `.godot` 缓存外的错误。
   - `gdscript/tests/usum_transition_smoke.gd|tscn`（G1-4）：双图预加载与短转场不黑屏、切换后位置正确。
   - 测试使用占位地图 +（可选）`user://usum/` 缓存地图；不把提取素材放进仓库。
4. **协议 schema 校验**：G2 起对 `protocol/v1/schema.json` + `examples.json` 做机器校验（可复用 G0 的 Node 脚本，后续放入 `gdscript/tests/`）。
5. **服务端/战斗单测**：G2/G3 各自目录。

运行约定：Godot 测试用 `godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/xxx.tscn")`，脚本需自行 `get_tree().quit()` 或传 `quit_after`。

## Client-World（G1-3 / G1-4）备注

- 运行：`godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/usum_world_smoke.tscn", timeout_ms=180000)`，`usum_transition_smoke.tscn` 同理。
- 两套都用 `control_mode = "test_step"` + `start_map_id = "placeholder_a"`（在 `add_child` 前设置），不受本机 `user://usum/` 缓存影响；输出 `PASS <name> [:: detail]` / `FAIL ...`，末行 `SUMMARY pass=N fail=M`，有失败时 `quit(1)`。
- `usum_world_smoke`：54 项断言（相机常量/缩放、玩家 4/6 m/s 与八方向、坡道/台阶/水域/边界/掉落复位、遮挡透明与恢复、NPC/触发点、缓存缺失回退、临时 glTF 缓存地图往返加载并清理 `user://usum/maps/__usum_loader_smoke__/`）。
- `usum_transition_smoke`：54 项断言（预加载状态机 IDLE→LOADING→READY→换图→IDLE、失败/取消、0.72 s 转场不黑屏（峰值 alpha 0.45）、FOV 推移 +4°、换图在 0.30 s、跨图出生点 ARRIVAL_B(-9,0,0)/ARRIVAL_A(9,0,0)、回程、UI 层序、无 `change_scene`）。
- 断言常量随 `gdscript/usum/usum_camera.gd` / `usum_player.gd` / `usum_transition.gd` 一起改；字段契约与测试钩子见 `docs/usum/qa/g1-client-world.md`。
