# 更新记录（大版本修改说明）

> 规则：每个大阶段（G0 / G1 / G2 / G3）结束时才推送一次远程仓库，并在此文件追加该阶段的**大版本修改说明**。
> 阶段内只做本地提交；不推送。

## 未发布 — G1（开发中）

### 变更
- 代码按编程语言分目录（ADR-004）：`scripts/usum` → `gdscript/usum`、`tests/usum` → `gdscript/tests`、`scripts/{net,battle,ui}` → `gdscript/{net,battle,ui}`、`importer-java/` → `java/importer/`、`server/` → `java/server/`、`tools/usum/` → `python/usum/`、`showdown-sidecar/` → `javascript/showdown-sidecar/`；`.gd`/`.tscn` 的 `res://` 路径、`.gitignore`、README 与 QA 文档同步更新。legacy（`scripts/{common,stage2,world}`、旧 `tests/`、`tools/{assets,littleroot,world}`）原位冻结不搬。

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
