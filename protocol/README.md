# 协议 v1（协议契约）

> 状态：**冻结**（G0，2026-12-25）。G2 服务端与客户端按此实现；G3 的 battle 消息同样走本信封。

## 信封

所有消息都是 UTF-8 JSON 文本帧：

```json
{"v":1,"id":"c-000123","type":"chat.send","payload":{"text":"你好"}}
```

| 字段 | 类型 | 说明 |
|---|---|---|
| `v` | int | 协议主版本，当前 `1`；不匹配即拒绝 |
| `id` | string | 发送方唯一消息 id；客户端 `c-` 前缀、服务端 `s-` 前缀 |
| `type` | string | 消息类型（见下表） |
| `payload` | object | 载荷；同一 `v` 内可增加可选字段，未知字段忽略 |

- 服务端对缺 `v`/`type`、非法 JSON 返回 `error`（`BAD_MESSAGE`）；未知 `type` 返回 `error`（`UNKNOWN_MESSAGE_TYPE`）且不断开。
- 首版文本 JSON 便于调试；事件文本不得当作 HTML 渲染。
- 限速：服务端按连接会话限速（G2 实现并在 `java/server/README.md` 写明阈值）。

## 消息类型

| 方向 | type | 用途 | 关键 payload 字段 |
|---|---|---|---|
| C→S | `auth.login` | 本地账号登录 | `username`, `password` |
| S→C | `auth.ok` | 返回 token、角色摘要 | `token`, `character{id,name,mapId}`, `expiresAt?` |
| C→S | `world.enter` | 请求进入地图/入口 | `mapId`, `entranceId?` |
| S→C | `world.snapshot` | 当前地图、坐标、玩家列表 | `mapId`, `self{}`, `players[]`, `serverTime` |
| C↔S | `player.move` | C→S 移动意图/位置上报；S→C 广播他人位置 | `pos{x,y,z}`, `yaw`, `seq?` / `characterId`, `name?`, `serverTime` |
| C→S | `world.map_change` | 请求通过连接点切图 | `toMapId`, `entranceId` |
| S→C | `world.map_changed` | 确认切图并给出生点 | `mapId`, `entranceId`, `spawn{x,y,z,yaw}` |
| C→S | `chat.send` | 地图聊天 | `text`（1–200 字符） |
| S→C | `chat.message` | 广播聊天 | `channel`, `from{characterId,name}`, `text`, `serverTime` |
| C→S | `battle.request` | 发起野生遭遇（服务端按地图/遇敌表创建战斗） | `mapId?`, `encounterId?` |
| C→S | `battle.action` | 选择技能/精灵球/逃跑 | `battleId`, `action`, `moveId?`, `target?` |
| S→C | `battle.start` | 战斗开始 | `battleId`, `kind`, `self{}`, `opponent{}`, `turn` |
| S→C | `battle.event` | 战斗事件流 | `battleId`, `seq`, `event{}` |
| S→C | `battle.end` | 结算 | `battleId`, `result`, `state{}` |
| C→S / S→C | `ping` / `pong` | 心跳 | `nonce?` |
| S→C | `error` | 可展示错误 | `code`, `message`, `refId?` |

完整字段与校验： [`v1/schema.json`](v1/schema.json)（JSON Schema 2020-12）。
样例： [`v1/examples.json`](v1/examples.json)。

## 错误码

| code | 含义 |
|---|---|
| `BAD_MESSAGE` | JSON 非法 / 缺少必填字段 |
| `UNKNOWN_MESSAGE_TYPE` | 未知 `type` |
| `PROTOCOL_VERSION_UNSUPPORTED` | `v` 非当前支持版本 |
| `AUTH_REQUIRED` / `AUTH_FAILED` | 未登录 / 凭证错误 |
| `RATE_LIMITED` | 超过会话限速 |
| `MAP_NOT_FOUND` / `MAP_CHANGE_REJECTED` | 地图不存在 / 切图非法 |
| `MOVE_REJECTED` | 移动超速/越界 |
| `BATTLE_NOT_FOUND` / `BATTLE_ACTION_INVALID` | 战斗不存在 / 非法行动 |
| `INTERNAL` | 服务端内部错误 |

## 版本与兼容规则

1. 同一 `v` 内**只增不改**：新增可选字段或新消息类型；解析端忽略未知字段。
2. 删字段、改语义/类型、改必填 → 升 `v`，并在本目录提供 `v2/`。
3. 每次改 schema 先在 [`CHANGELOG.md`](CHANGELOG.md) 写条目（日期 + 变更类型 + 说明）。
4. 缓存 manifest / 地图 meta 的版本规则见 `docs/usum/decisions/ADR-003-protocol-and-cache-version.md`。

## 文件

| 路径 | 内容 |
|---|---|
| `v1/schema.json` | 信封与 16 种消息的 JSON Schema（2020-12） |
| `v1/examples.json` | 代表性消息样例 |
| `CHANGELOG.md` | 协议变更记录 |
