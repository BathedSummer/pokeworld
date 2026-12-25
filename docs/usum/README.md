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
| [qa/g2-acceptance.md](qa/g2-acceptance.md) | G2 验收汇总（PC 联机闭环实测通过；Android 插件层完成、构建/真机遗留） |
| [qa/g2-server.md](qa/g2-server.md) · [qa/g2-client-net.md](qa/g2-client-net.md) · [qa/g2-android.md](qa/g2-android.md) | G2 分项 QA 记录 |
| [qa/g3-acceptance.md](qa/g3-acceptance.md) | G3 验收汇总（战斗端到端 / 规则向量 / 重连 / 已知限制） |
| [qa/g3-server.md](qa/g3-server.md) · [qa/g3-client.md](qa/g3-client.md) | G3 分项 QA 记录 |
| [battle/g3-contract.md](battle/g3-contract.md) | G3 内部契约（sidecar ↔ 服务端 ↔ 客户端：协议、事件、遇敌、存档、重连） |
| [battle/sidecar-protocol.md](battle/sidecar-protocol.md) · [battle/event-normalization.md](battle/event-normalization.md) | G3 sidecar 协议与事件归一化 |
| [battle/data-mapping.md](battle/data-mapping.md) · [battle/test-vectors.md](battle/test-vectors.md) · [battle/differences.md](battle/differences.md) | G3 数据映射、规则测试向量、USUM ↔ Showdown 差异 |
| [decisions/ADR-004-language-directories.md](decisions/ADR-004-language-directories.md) | 代码按编程语言分目录 |
| [evidence/usum-inventory.json](evidence/usum-inventory.json) | 2026-12-25 对本地 CCI 的实测清单（747 文件 / 333 GARC） |

## 协议与缓存契约

- 协议 v1：[../../protocol/README.md](../../protocol/README.md)、[../../protocol/v1/schema.json](../../protocol/v1/schema.json)、[../../protocol/v1/examples.json](../../protocol/v1/examples.json)
- 缓存布局：`user://usum/`，见 ADR-003 与规划 §4.5、§5.2。

## 变更流程

- 范围/架构变更：在 `decisions/` 新增 `ADR-00X-<slug>.md`，并在本文档索引追加一行。
- 协议变更：改 `protocol/v1/schema.json` 前先写 `protocol/CHANGELOG.md` 条目（见 protocol/README.md）。
- 验收证据：放 `docs/usum/qa/`；日志放 `docs/usum/qa/` 或 `docs/usum/evidence/`。
