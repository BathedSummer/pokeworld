# 协议变更记录

格式：日期 / 版本 / 变更类型（add | clarify | breaking）/ 说明。

| 日期 | 版本 | 类型 | 说明 |
|---|---|---|---|
| 2026-12-25 | v1 | add | 初始冻结：信封 + 16 种消息（auth / world / player.move / chat / battle / ping-pong / error）；JSON Schema 与样例。 |
| 2026-12-26 | v1 | add | G3：新增 C→S `battle.request`（发起野生遭遇，可选 `mapId`/`encounterId`），既有消息与字段不变。 |
