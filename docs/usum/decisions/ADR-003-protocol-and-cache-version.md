# ADR-003 协议版本与缓存 manifest 约定

- 状态：已接受（Accepted）
- 日期：2026-12-25
- 决策者：Lead / 架构（依据规划 V3.0 §4.3、§4.5、§5.2）

## 背景

G2（联机）与 G3（战斗）都依赖同一套消息信封；G1 的导入缓存会被 G2/G3 继续读取，并可能被后续版本重建。
必须在 G0 冻结版本号与兼容规则，避免到 G2 才发现客户端/服务端/缓存不匹配。

## 决策

### 1. 协议版本

- 统一 JSON 信封：`{"v":1,"id":"c-000123","type":"chat.send","payload":{"text":"你好"}}`。
  - `v`：协议主版本（整数）；`id`：发送方唯一消息 id（`c-` 前缀客户端，`s-` 前缀服务端）；`type`：消息类型；`payload`：对象。
- 首版 `v = 1`，实现冻结在 `protocol/v1/schema.json`，样例在 `protocol/v1/examples.json`。
- 消息类型：`auth.login` / `auth.ok` / `world.enter` / `world.snapshot` / `player.move` / `world.map_change` / `world.map_changed` / `chat.send` / `chat.message` / `battle.action` / `battle.start` / `battle.event` / `battle.end` / `ping` / `pong` / `error`。
- 兼容规则：
  - **同一 `v` 内可加字段**（新增可选字段不影响旧端；解析端忽略未知字段）。新消息类型也视为加字段。
  - 删除字段、改语义、改类型、改必填 → **升 `v`**（`v=2`），旧端必须被明确拒绝（`error.code = PROTOCOL_VERSION_UNSUPPORTED`），不得静默错配。
  - 服务端对未知 `type` 返回 `error`（`UNKNOWN_MESSAGE_TYPE`），不断开连接；对非法 JSON/缺字段返回 `BAD_MESSAGE`。
  - 所有消息必带 `v`、`type`；服务端按会话做速率限制（首版阈值在服务端实现时写入 `server/README.md`，但限速机制必须在 G2 前启用）。
- 变更记录：改 `protocol/v1/schema.json` 前先在 `protocol/CHANGELOG.md` 写一条（日期 + 类型 + 说明）。

### 2. 缓存 manifest 与版本

缓存根：`user://usum/`（Android 为 App 私有存储；必要时可映射到 Godot 导出路径，但不得复制 CCI）。

```
user://usum/
  manifest.json
  maps/<mapId>/{scene.gltf|scene.glb, textures/*, collision.json|collision.bin, walkable.json, meta.json, conversion-report.json}
  species/<id>/{model.glb, textures/*}
  npcs/<id>/*
  text/zh-hans.json
  audio/*
```

- `manifest.json` 顶层字段（`manifestVersion = 1`）：
  `manifestVersion`、`importerVersion`、`cacheVersion`、`productCode`、`titleId`、`source{}`（`size`、可选 `sha256`）、`importedAt`、`maps[]`（已导入 mapId 列表）等。
- `meta.json`（`schemaVersion = 1`）至少：`mapId`、`displayName`、`neighbors[]`、`entrances[]`、`spawn`、`bgm`、`encounterTable`。
- `conversion-report.json` 至少：源 GARC 路径/条目号、原始字节、解压后字节、三角面数、材质数、贴图数、坐标范围、转换工具及版本、失败项。
- 兼容规则：
  - `manifestVersion` 变化 → 旧客户端/导入器拒绝读取，提示重建缓存；`cacheVersion` 变化（同一 manifest 版本下的内容布局变化）→ 导入器重建对应条目，客户端拒绝旧条目并提示重新导入。
  - 缺 `manifest.json`、产品码/Title ID 不匹配、`cacheVersion` 不识别 → 明确报错并走「删除缓存 + 重新导入」，不得读半成品。
  - 缓存可随时删除；删除后必须能从同一 CCI 重建。缓存与 CCI 只读，不写回 CCI。
  - 地图显示名不硬编码在 GDScript，统一取 `meta.json` 或服务端内容表。

### 3. 存档表（服务端，语义冻结）

`accounts(id, username, password_hash, created_at)`、`characters(id, account_id, name, created_at)`、`player_state(character_id, map_id, x, y, z, yaw, updated_at)`、`party(character_id, slot, species_id, level, moves_json, hp, status, ...)`、`inventory(character_id, item_id, count)`、`flags(character_id, key, value)`、`battle_sessions(id, character_id, state_json, updated_at)`。
密码不存明文；客户端本地只保存 token 与设置，不保存权威存档。

## 后果

- G1 导入器必须写出 `manifest.json`（哪怕只导入了 1 张图）与每图 `meta.json` / `conversion-report.json`。
- G2 的客户端/服务端必须引用 `protocol/v1/schema.json`；改字段遵循上述规则。
- 任何版本规则变更需新 ADR 取代本 ADR。

## 修订记录

| 日期 | 变更 |
|---|---|
| 2026-12-25 | 初始版本（G0） |
