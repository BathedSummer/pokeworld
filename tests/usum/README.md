# tests/usum — USUM 测试（G1 起）

归属：QA / Integration 主写；各模块 owner 可在此起草自己模块的冒烟测试（文件名带模块前缀，避免冲突）。

分层（规划 §10.1）：

1. **合成字节单测**（导入器，不依赖 CCI）：`importer-java/usum-core/src/test/java/`，由 `importer-java/build.ps1 -Test` 执行。
2. **真实 CCI 集成**（本地、手动）：环境变量 `POKEWORLD_USUM_CCI` 指向本地 CCI；默认跳过；结果记录到 `docs/usum/qa/`。CI 不上传/不使用 ROM。
3. **Godot 冒烟**（headless，经 `godot_*` 工具）：
   - `tests/usum/usum_world_smoke.gd|tscn`（G1-3，Client-World 起草）：场景可加载、相机参数（yaw/pitch/FOV/缩放）、玩家落地/行走/坡度/台阶/水域阻挡、NPC/触发点、无 `.godot` 缓存外的错误。
   - `tests/usum/usum_transition_smoke.gd|tscn`（G1-4）：双图预加载与短转场不黑屏、切换后位置正确。
   - 测试使用占位地图 +（可选）`user://usum/` 缓存地图；不把提取素材放进仓库。
4. **协议 schema 校验**：G2 起对 `protocol/v1/schema.json` + `examples.json` 做机器校验（可复用 G0 的 Node 脚本，后续放入 `tests/usum/`）。
5. **服务端/战斗单测**：G2/G3 各自目录。

运行约定：Godot 测试用 `godot_run_headless(project_path="D:\\Code\\pokeworld", scene="tests/usum/xxx.tscn")`，脚本需自行 `get_tree().quit()` 或传 `quit_after`。
