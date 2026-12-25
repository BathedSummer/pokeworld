# docs/usum/battle — 战斗规则与 sidecar 文档（G3，Battle 主写）

G3 使用；G1 只保留目录。计划内容：

- `sidecar-protocol.md`：服务端 ↔ Showdown sidecar 的本地协议（stdio JSON 行或 127.0.0.1 端口）与消息序列。
- `event-normalization.md`：Showdown 事件 → `battle.event.payload.event` 的归一化映射；写入 `protocol/v1/schema.json` 时只增字段。
- `data-mapping.md`：物种/招式/特性/道具映射表（放 `data/usum/`）与验证集 30 只清单、差异记录。
- `test-vectors.md`：属性克制、麻痹、睡眠、晴天/雨天各 3 例及预期结果。

约束：不放官方素材；引用 ROM 的条目仅写路径/编号。
