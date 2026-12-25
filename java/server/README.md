# server — Java 服务端（G2，Server 主写）

G1 不实现（保留骨架与本 README）。G2 目标（规划 §9.4、§4.3、§4.4）：

- WebSocket 服务端（首版局域网 `ws://`，端口默认待定，写入启动参数）；文本 JSON 信封按 `protocol/v1/schema.json`。
- 登录/角色：`auth.login` → `auth.ok`（token）；密码哈希，不存明文；本地首版也用哈希。
- 世界：`world.enter` / `world.snapshot`、`world.map_change` / `world.map_changed`（服务端权威校验后给出生点）。
- 同步：`player.move` 上报 → 速度/边界校验 → 广播给同图其他玩家（不做逐帧物理仿真）。
- 聊天：`chat.send` → `chat.message`（地图频道），服务端按会话限速（阈值写入本 README）。
- 存档：SQLite 表 `accounts` / `characters` / `player_state` / `party` / `inventory` / `flags` / `battle_sessions`（语义见 ADR-003）。
- 错误：`error` 消息带 `code` / `message` / `refId`；未知 `type` 不断开。
- 断线重连：客户端提示「服务器不可用/重连中」；重连后恢复位置/存档。

约束：不保存、不接收、不转发 ROM 与官方素材；客户端不保存权威存档。
构建：Java 17 源码级；G2 开始时决定 Gradle（可用后）或沿用 `javac` 脚本（见 `docs/usum/environment.md`）。依赖（如 WebSocket 库、SQLite JDBC）从 Maven Central 获取（可达）。
