# data/usum — USUM 映射表与内容表（G1，Lead / World-Convert 维护）

**禁止**放入从 ROM 提取的原始素材（模型、贴图、文本、音频、字节转储）。这里只放手写或程序生成的**轻量映射/元数据**：

- 地图 ID ↔ 显示名 ↔ USUM 地点编号 / GARC 槽位候选（待 G1 用真实数据核对；起点默认好奥乐市，地点编号 0x12，槽位待验证）。
- 内容表：道具、招式、物种 ID 到 Showdown 标识的映射（G3 验证集约 30 只）。
- 缓存 schema 的示例 JSON（字段名同 ADR-003；`meta.json` 样例不含官方素材）。

命名：`<kind>.<version>.json`，字段带 `schemaVersion`；新增/改字段需在 ADR 或 `protocol/CHANGELOG.md` 留记录。
