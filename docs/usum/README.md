# USUM / 阿罗拉 2.5D 文档索引

唯一执行规划：[../project-plan-v3.md](../project-plan-v3.md)（V3.0）
主方案：[implementation-plan-A.md](implementation-plan-A.md)

## 本目录

| 文件 | 内容 |
|---|---|
| [decisions/ADR-001-scope.md](decisions/ADR-001-scope.md) | 首版范围与非目标（G0–G3 / 不做什么） |
| [decisions/ADR-002-repo-layout.md](decisions/ADR-002-repo-layout.md) | 仓库目录、Godot 留根、legacy 处理 |
| [decisions/ADR-003-protocol-and-cache-version.md](decisions/ADR-003-protocol-and-cache-version.md) | 协议版本、缓存 manifest 与兼容规则 |
| [environment.md](environment.md) | 本机环境基线（已确认 / 缺口 / 处置） |
| [team.md](team.md) | 角色、所有权、G1 分工、工作规则与 DoD |
| [qa/g0-baseline.md](qa/g0-baseline.md) | G0 验收证据（git、测试、目录） |
| [qa/g1-acceptance.md](qa/g1-acceptance.md) | G1 验收汇总（导入器 / 世界转换 / Godot 世界 / 60 s 行走 / 性能读数） |
| [qa/g1-importer.md](qa/g1-importer.md) · [qa/g1-world-convert.md](qa/g1-world-convert.md) · [qa/g1-client-world.md](qa/g1-client-world.md) | G1 分项 QA 记录 |
| [decisions/ADR-004-language-directories.md](decisions/ADR-004-language-directories.md) | 代码按编程语言分目录 |
| [android-saf.md](android-saf.md) | G2 Android SAF 导入插件、无 Gradle 构建与校验 |
| [qa/g2-server.md](qa/g2-server.md) | G2 Java 权威服务端 QA（24 场景 / 352 断言） |
| [qa/g2-client.md](qa/g2-client.md) | G2 Godot 网络客户端与真实服务端冒烟（333 / 36 / 41） |
| [qa/g2-android.md](qa/g2-android.md) | G2 Android SAF 插件与 Godot 包装自检（104 / 35） |
| [qa/g3-server.md](qa/g3-server.md) | G3 Java 战斗编排与 Showdown sidecar 接线 QA（814 断言） |
| [qa/g3-client.md](qa/g3-client.md) | G3 Godot 战斗状态机 / UI / 真实服务端 E2E QA（207 / 165 / 58 / 15） |
| [qa/g3-local-assets.md](qa/g3-local-assets.md) | G3.5 本地 USUM 素材解析、模型槽位与正式工程 3D 验证 |
| [qa/g3.7-town-route.md](qa/g3.7-town-route.md) | G3.7 好奥乐市 ↔ 1 号道路可玩闭环（场景、传送、设施、遇敌、服务端地图） |
| [battle/sidecar-protocol.md](battle/sidecar-protocol.md) | 服务端 ↔ Showdown sidecar JSON Lines 协议与事件归一化契约 |
| [battle/event-normalization.md](battle/event-normalization.md) · [data-mapping.md](battle/data-mapping.md) · [test-vectors.md](battle/test-vectors.md) | G3 事件映射、数据来源与向量 |
| [evidence/usum-inventory.json](evidence/usum-inventory.json) | 2026-12-25 对本地 CCI 的实测清单（747 文件 / 333 GARC） |

## 协议与缓存契约

- 协议 v1：[../../protocol/README.md](../../protocol/README.md)、[../../protocol/v1/schema.json](../../protocol/v1/schema.json)、[../../protocol/v1/examples.json](../../protocol/v1/examples.json)
- 缓存布局：`user://usum/`，见 ADR-003 与规划 §4.5、§5.2。

## 变更流程

- 范围/架构变更：在 `decisions/` 新增 `ADR-00X-<slug>.md`，并在本文档索引追加一行。
- 协议变更：改 `protocol/v1/schema.json` 前先写 `protocol/CHANGELOG.md` 条目（见 protocol/README.md）。
- 验收证据：放 `docs/usum/qa/`；日志放 `docs/usum/qa/` 或 `docs/usum/evidence/`。
