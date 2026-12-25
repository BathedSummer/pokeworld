# 更新记录（大版本修改说明）

> 规则：每个大阶段（G0 / G1 / G2 / G3）结束时才推送一次远程仓库，并在此文件追加该阶段的**大版本修改说明**。
> 两个大版本之间改动超过 1000 行时，阶段代码先提交到 `release` 的子分支 `feature/<阶段>`，验收后合并进 `release`。
> 阶段内只做本地提交；不推送。

## v3.1.0 — G1 / Phase 1：PC 单地图 2.5D 原型（2026-12-25）

**目标**：读 USUM CCI → 转出一张阿罗拉地图 → 在 Godot 2.5D 里走起来。

### 仓库结构（按编程语言分目录）
- 仓库重组为按语言分目录：`godot/`（GDScript Godot 工程）、`java/importer/`、`java/server/`、`python/tools/usum/`、`javascript/showdown-sidecar/`、`protocol/`、`docs/`。
- Godot 工程根移到 `godot/`，`project.godot` 的 `run/main_scene` 改为 `res://scenes/usum/usum_test.tscn`，移除旧仓库的 MCP 编辑器插件 autoload；输入映射（WASD/方向键/Shift）保留。
- `.gitignore` 维持 ROM / keys / 提取物 / 构建产物禁提交规则。

### 新增：Java 导入器（`java/importer/`）
- `pokeworld.usum.core`：NCSD、NCCH、RomFS、GARC（CRAG/OTAF/BTAF）、LZ11、`UsumCci`、`Inventory`、`Manifest`、JSON 读写。
- `pokeworld.usum.cli.Main`：`inventory | extract | cache | cache-info | help | version`。
- 无 Gradle 构建：`build.ps1`（JBR JDK 25 `--release 17`，零第三方依赖），任务 `build/test/inventory/extract/cache/cache-info/clean`。
- 自研断言 runner + 合成字节单测（LZ11 / NCSD / NCCH / RomFS / GARC / 错误路径 / 合成 CCI 端到端）+ 真实 CCI 集成测试（`POKEWORLD_USUM_CCI`）。
- 实测：无 ROM 74 通过 / 0 失败；带 CCI 76 通过 / 0 失败。真实盘：747 文件 / 333 GARC / `CTR-P-A2AA` / `00040000001B5000`；`a/0/8/6` 1500 条目、852 带数据，entry 1 sub 0 LZ11 3584 → 14208 字节。

### 新增：世界转换 spike（`python/tools/usum/`）
- 纯标准库脚本 `wc_*.py`：GARC 读取、BG/PC/CM 模型解析、纹理索引、GLB 导出、校验与探针（`usum_probe.py`）。
- 实测样例：`a/0/8/2` 条目 3070 → `scene.glb` 31620 字节 / 412 三角形 / 出生点 (2100, -20, 2130.73)；`a/0/8/6[672]`；PC `a/0/9/4[1]` ↔ tex[2]；CM `a/2/0/0[2]`。
- 输出到 `user://usum/maps/<map_id>/`：`scene.glb`、纹理、`meta.json`、`collision` / `walkable.json`（当前为 AABB / 占位）。
- 已知限制：无蒙皮、材质颜色与 UV 变换未完整还原，碰撞/可行走尚未接入真实网格。

### 新增：Godot 2.5D 客户端（`godot/`）
- `scripts/usum/`：`usum_world`（连接点、地图切换、预加载）、`usum_map_loader`（读 `scene.glb` + meta，回退占位图）、`usum_placeholder_maps`、`usum_camera`（固定俯视 yaw 45° / pitch 40° / FOV 30°）、`usum_player`（胶囊体、走 4 / 跑 6、坡度 46°、台阶 0.3）、`usum_transition`（0.72s 淡入淡出 + FOV 轻推）、`usum_occlusion`。
- `scenes/usum/usum_test.tscn` 入口场景；`tests/usum/` 两套无头冒烟（`usum_world_smoke`、`usum_transition_smoke`）均 54/54 通过。
- 真实 `scene.glb` 尚未接入自动缓存映射，使用占位地图验证镜头/移动/转场链路。

### 文档
- 新增 G1 QA：`docs/usum/qa/g1-importer.md`、`g1-world-convert.md`、`g1-client-world.md`。
- 收录项目规划 V3.0（`docs/project-plan/`）；保留 ADR-001/002/003、环境基线、团队分工与 G0 基线。
- 根 `README.md` 重写：语言分目录结构、分支/发布规则、G1 跑法与文档索引。

### 已知缺口 / 下一步（G2）
- 真实网图（BG/BCH → glTF）与缓存写入端到端接线、碰撞/可行走真实数据。
- Android 构建链与 SAF、Java 服务端（WebSocket + SQLite）、协议 v1 联机最小闭环。
- 工具链环境：无 Gradle、JDK 仅 JBR 25（以 `--release 17` 锁定）、Node 26、无 Android 导出模板/真机。
