# 更新记录（大版本修改说明）

> 规则：每个大阶段（G0 / G1 / G2 / G3）结束时才推送一次远程仓库，并在此文件追加该阶段的**大版本修改说明**。
> 阶段内只做本地提交；不推送。

## v3.1.0 — G1 / Phase 1：PC 单地图 2.5D 原型（2026-12-25）

**主线**：CCI → Java 导入器 → World-Convert（GFModel → glTF）→ Godot 2.5D 世界（真实 `area_3070` 缓存加载 + 60 s 行走）首次贯通；双图预加载/短转场、占位 NPC/触发点/对话、相机遮挡与高度差冒烟全绿。

### 新增

- **导入器核心（Java，`java/importer/`）**：`usum-core` 纯 Java 零依赖实现 NCSD/NCCH/RomFS/GARC/LZ11/CCI 读取；`cli` 支持 `inventory` / `extract` / `cache` / `cache-info`；`build.ps1 -Task build|test|inventory|...`（JBR 25，`--release 17`）；合成字节单测 + `requires-local-rom` 真实 CCI 集成测试（未设 `POKEWORLD_USUM_CCI` 自动 SKIP）。
- **World-Convert（Python，`python/usum/`）**：`wc_garc.py` / `wc_parse.py`（BG/PC/CM 统一 GFModel、材质、mesh、ETC1/ETC1A4/RGBA8/L8 等贴图解码）/ `wc_convert.py`（手写 GLB：`scene.glb` + `textures/*.png` + `meta.json` + `walkable.json` + `conversion-report.json`，含 `timings.totalMs`）/ `wc_verify.py`（GLB 结构、accessor、贴图、报告一致性校验；缺失文件与失败信息中文可读、exit code 区分）。
- **Godot 2.5D 世界（`gdscript/usum/`、`scenes/usum/`）**：`usum_test.tscn` 测试入口；`usum_world.gd`（地图加载/切换、双图预加载状态机、短转场编排、对话/触发点、失败回退 warning）、`usum_camera.gd`（yaw 45°/pitch 40°/FOV 30° 固定俯视透视，FOV 24–40° 缩放，球形遮挡扫掠拉近）、`usum_player.gd`（胶囊占位，WASD/手柄八方向归一化，坡道/台阶/水域/越界阻挡，掉落复位）、`usum_map_loader.gd`（`user://usum/maps/<id>/` 缓存读取，缺失回退占位图，trimesh 碰撞 + 遮挡元数据）、`usum_placeholder_maps.gd`、`usum_transition.gd`（0.72 s 非黑屏转场，峰值 alpha 0.45）、`usum_occlusion.gd`（遮挡透明 alpha 0.25，碰撞保持启用）。
- **测试**：`gdscript/tests/usum_world_smoke.*`（54 项）、`usum_transition_smoke.*`（54 项）、`usum_cache_smoke.*`（17 项：真实缓存加载 + 60 s 行走/边界，无缓存 SKIP）。
- **文档**：`docs/usum/qa/g1-importer.md`、`g1-world-convert.md`、`g1-client-world.md`、`g1-acceptance.md`（G1 验收 6 项逐条证据、命令、性能读数、已知限制）；`docs/usum/decisions/ADR-004-language-directories.md`。

### 变更

- 代码按编程语言分目录（ADR-004）：`scripts/usum` → `gdscript/usum`、`tests/usum` → `gdscript/tests`、`scripts/{net,battle,ui}` → `gdscript/{net,battle,ui}`、`importer-java/` → `java/importer/`、`server/` → `java/server/`、`tools/usum/` → `python/usum/`、`showdown-sidecar/` → `javascript/showdown-sidecar/`；`.gd`/`.tscn` 的 `res://` 路径、`.gitignore`、README 与 QA 文档同步更新。legacy（`scripts/{common,stage2,world}`、旧 `tests/`、`tools/{assets,littleroot,world}`）原位冻结不搬。
- 玩家朝向插值由 `Vector3.slerp()` 改为归一化叉积轴的 `rotated()`（规避 Godot 4.8 slerp 传未归一化轴给 `Basis.set_axis_angle` 的报错刷屏）。
- `wc_convert` 报告新增 `timings.totalMs`；`wc_verify` 增加 `__main__` 友好错误（缺参/缺文件/校验失败，中文提示 + 不同 exit code）。
- README 当前阶段、G1 入口与验收索引更新。

### 修复

- `usum_map_loader.gd` trimesh 遮挡回退在节点未入树时调用 `mi.get_path()` 报错 → `is_inside_tree()` 判断兜底。
- 真实缓存加载后玩家可站地、行走 60 s 不穿地、不出界、无回落复位（`usum_cache_smoke`）。

### 验证（2026-12-25，本机）

- 导入器：无 ROM `74/74`；带 `POKEWORLD_USUM_CCI` `76/76`；`inventory` 747 文件 / 333 GARC / `CTR-P-A2AA`。
- `wc_convert`：`area_3070` → 412 面 / 437 顶点 / 2 mesh / 3 材质 / 4 贴图 / 范围 `[-31.453,0,-32.562]..[31.453,44.375,32.562]`；`timings.totalMs` 1284–1336 ms；两次运行产物 SHA-256 一致。
- `wc_verify`：`ok:true`；删缓存后重建流程 exit 0 且可读错误路径验证通过。
- Godot：`usum_world_smoke` 54/54；`usum_transition_smoke` 54/54（0.720 s / 44 帧，peak alpha 0.45）；`usum_cache_smoke` 17/17（含 60 s 行走：`min_y=2.500`、`resets=0`、`max_abs_x=26.57`、`max_abs_z=29.97`、`on_floor=true`）。

### 已知限制 / 下一步

- 真实图 `meta.json` 的 `neighbors/entrances/npc/trigger` 为空（区域表未解码）；真实双图切换、NPC、触发点目前只在占位图生效。
- 未做骨骼/蒙皮、材质颜色常量、UV 变换、贴图过滤寻址；`water/blocked` 矩形为空。
- 性能只有 headless 读数；**PC 1080p/60fps 未实测**，需带渲染会话补测（详见 `docs/usum/qa/g1-acceptance.md` §6）。
- 跨机可复现未实测。
- 下一步：G2（Android + 局域网联机）。

## v3.0.0 — G0 / Phase 0：地基冻结与 USUM 新规划落地（2026-12-25）

**范围切换**：项目由「丰缘单机 3D 原型（V2.1）」转为「USUM / 阿罗拉 2.5D 宝可梦网游（V3.0 方案 A）」。

### 新增
- 项目唯一执行规划 `docs/project-plan-v3.md`（V3.0）与主方案 `docs/usum/implementation-plan-A.md` 入库。
- USUM 资源基线证据 `docs/usum/evidence/usum-inventory.json` 与研究探针 `python/usum/usum_probe.py` 入库。
- V3.0 目录骨架（`gdscript/{usum,net,battle,ui,tests}`、`scenes/{usum,ui}`、`data/usum`、`shaders/usum`、`java/importer/`、`java/server/`、`javascript/showdown-sidecar/`、`python/usum/`、`protocol/`、`docs/usum/`、`docs/legacy/`）及各自 README。
- 协议 v1：`protocol/v1/schema.json`（信封 + 消息载荷）、`protocol/v1/examples.json`、变更规则。
- 文档：`docs/usum/environment.md`（本机环境基线）、`docs/usum/team.md`（角色/所有权/G1 分工）、`docs/usum/qa/g0-baseline.md`（G0 验收证据）。
- ADR-001（首版范围）、ADR-002（目录与 Godot 留根）、ADR-003（协议版本与缓存 manifest）。

### 变更
- 仓库迁移到 `D:\Code\pokeworld`（Godot 工程根 = 仓库根，`project.godot` 保留根目录；`config/name` 改为 `pokeworld`）。
- `.gitignore` 增加任务中心 `.agents/`；rom/keys/提取物禁提交规则保持。
- 根 `README.md` 重写为 V3.0 入口（当前阶段、结构、启动/测试命令、发布节奏）。

### 冻结 / 保留
- 旧丰缘工程冻结为基线提交 `2fac968`、分支 `legacy/hoenn-v2.1`、tag `legacy-hoenn-v2.1`；旧代码与文档原位保留，不再演进。
- legacy 回归：world_tools 14/14，littleroot 35/35，m1 48/49（1 项原有失败，见 G0 基线记录）。

### 已知缺口 / 下一步
- GitHub 仓库 `BathedSummer/pokeworld` 尚不存在且当前 token 无建仓权限 → 本阶段提交已备好，待建仓后推送。
- 工具链：无 JDK 17/21（仅 Android Studio JBR 25）、无 Gradle、`services.gradle.org` 不可达、Node 为 26.15.1（非 20 LTS）、无 Godot Android 导出模板、无 AVD/真机 → 见 `docs/usum/environment.md` 处置方案。
- G1 首战：Java 导入核心（NCSD/NCCH/RomFS/GARC/LZ11）→ BG/BCH 转换 spike → Godot 2.5D 场景。
