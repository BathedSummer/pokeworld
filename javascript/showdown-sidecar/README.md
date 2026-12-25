# showdown-sidecar — Node.js Showdown Gen7 规则适配（G3，Battle 主写）

G1/G2 不实现（保留骨架与本 README）。G3 目标（规划 §6、§9.5）：

- 基于 Pokémon Showdown（Gen7）的本地 sidecar：stdio JSON 行或 `127.0.0.1` 内部端口（G3 开工前定稿并写入本文档）。
- 与服务端的消息：`battle.start` / `battle.action` / `battle.event` / `battle.end`，映射进 `protocol/v1/schema.json` 的 `payload`（只增字段）。
- 首版 PvE：1v1 野生战斗，服务端权威；客户端只发 `move` / `switch` / `item` / `run` 等选择。
- 数据映射：物种/招式/特性/道具，至少验证集 30 只（阿罗拉图鉴前约 30 只 + 御三家 + 常见鸟/虫/鼠）；映射表放 `data/usum/`（不含官方素材）。
- 规则测试向量：属性克制、麻痹、睡眠、晴天/雨天各 3 例；差异记录到 `docs/usum/battle/`。
- 运行环境：当前 Node v26.15.1（G3 先验证；失败用 nvm 切 20 LTS）。依赖仅可来自 npm registry（可达）。

禁止：把 ROM 内的官方文本/模型/贴图放入本目录；只做规则与事件适配。
