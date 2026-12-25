# legacy 文档索引（丰缘单机原型 V2.1）

旧工程（M1 未白镇 / Stage 2 区块流式）已于 G0 冻结，代码与文档**原位保留**以不破坏历史链接，不再演进。
基线：分支 `legacy/hoenn-v2.1`，tag `legacy-hoenn-v2.1`，提交 `2fac968`。

## 文档（位于 `docs/` 根，保留原路径）

| 文件 | 内容 |
|---|---|
| [../m1-architecture.md](../m1-architecture.md) | M1 架构、节点树、接口、控制键、运行命令与各阶段验证记录 |
| [../m1-integration-report.md](../m1-integration-report.md) | t4 集成与验收报告、实机读数与截图 |
| [../littleroot-build.md](../littleroot-build.md) | 未白镇 3D 场景设计、蓝图与构建说明 |
| [../littleroot-acceptance.md](../littleroot-acceptance.md) | 未白镇验收记录 |
| [../assets-littleroot.md](../assets-littleroot.md) | 布局、参考元格图集、地图数据来源与授权注意 |
| [../world-tools.md](../world-tools.md) | 通用世界构造工具 API / 配置 / 复用约定 |
| [../stage2-contract.md](../stage2-contract.md) | Stage 2 契约 |
| [../stage2-chunk-system.md](../stage2-chunk-system.md) | Stage 2 区块系统 |
| [../stage2-streaming-core.md](../stage2-streaming-core.md) | Stage 2 流式核心 |
| [../stage2-route-requirements.md](../stage2-route-requirements.md) | Stage 2 路线需求 |
| [../stage2-acceptance-report.md](../stage2-acceptance-report.md) | Stage 2 验收报告 |

## 证据与截图

- `docs/evidence/m1-qa/`：M1 QA headless 日志（m1-smoke、littleroot-smoke、world-tools-smoke 等）
- `docs/screenshots/`：各阶段真实渲染截图（`t4-littleroot-*.png` 为最终态）

## legacy 代码与测试

- 代码：`scripts/common/`、`scripts/stage2/`、`scripts/world/`、`scenes/littleroot/`、`scenes/stage2/`、`_legacy/`
- 测试：`tests/{world_tools_smoke,m1_smoke,littleroot_smoke,stage2_*}.tscn|gd`
- 入口：主场景 `res://scenes/main.tscn`（未白镇）；运行命令见根 `README.md`
- G0 回归结果：world_tools 14/14、littleroot 35/35、m1 48/49（1 项原有失败），见 `docs/usum/qa/g0-baseline.md`
