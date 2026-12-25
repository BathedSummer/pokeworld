# G2 Server（Java 局域网服务端）— QA 证据记录

归属：Server（Java）。范围：`java/server/**`、本文件。
本阶段不涉及 ROM / 密钥 / 官方素材：服务端只处理账号、角色、坐标、聊天文本与 SQLite 存档。未改动 `java/importer`、客户端、`protocol/`、`data/usum/`、`project.godot`。

## 1. 交付内容

| 文件（`java/server/` 下） | 职责 |
|---|---|
| `src/main/java/pokeworld/server/Main.java` | CLI：`--port`（默认 7777）、`--db`（默认 `<serverDir>/build/data/pokeworld.db`）、`--maps`（默认 `area_3070`）、`--help`；启动行 `POKEWORLD SERVER listening on ws://0.0.0.0:<port> db=<abs path>`；Ctrl+C shutdown hook；`startServer(port, dbPath, maps)` 供测试进程内启动，`Server.port()/close()` |
| `src/main/java/pokeworld/server/ServerConfig.java` | 常量：默认端口 7777、地图注册表与默认出生点 `area_3070 → (0.0471, 2.55, -0.0617, yaw 0)`、未知地图出生点回退 `(0,0,0,0)`、16 KiB 帧上限、12.0 m/s 速度上限 + 1.0 m 余量 + 0.05 s 最小 dt、seq 下限、坐标 ±5000、聊天 1..200 字符、5 条/10 s、DB 写节流 500 ms、token 有效期 |
| `src/main/java/pokeworld/server/WsServer.java` | 纯 JDK `ServerSocket` 的 RFC6455 服务端：`Upgrade: websocket` 握手与 `Sec-WebSocket-Accept`（SHA-1 + Base64）、文本帧 0x1、close 0x8、ping 0x9 → pong 0xA、pong 忽略、分片消息重组、客户端掩码解帧、16 KiB 上限（超出关闭 1009）、非法 UTF-8 关闭 1007、每连接一个 `Thread`、每连接独立发送队列（慢客户端不阻塞广播）、`broadcast` 助手 |
| `src/main/java/pokeworld/server/Json.java` | 最小 JSON 解析/序列化（JDK 实现，无第三方库）：对象保持插入顺序、`LinkedHashMap`、数字区分 long/double、可区分 `null` 与缺失键、拒绝畸形 JSON、字符串转义与 `\uXXXX`（含代理对）、控制字符转义输出 |
| `src/main/java/pokeworld/server/Db.java` | SQLite JDBC（`org.sqlite.JDBC`，`libs/sqlite-jdbc-3.46.1.3.jar`）；建表（见 §4）；账号注册/登录（PBKDF2WithHmacSHA256，16 字节随机盐，120000 轮，32 字节哈希，常量时间比较）；首登自动建账号 + 1 个角色（name = username 截断 24 字符、map_id = 第一个配置地图）；`player_state` 读写；`party/inventory/flags/battle_sessions` 表与查询辅助 |
| `src/main/java/pokeworld/server/GameHub.java` | 在线会话表（token → session）、地图房间、登录/进入/移动/切图/聊天/断线逻辑、快照组装与广播、聊天限速窗口、DB 写节流（≥500 ms 落盘，断线/切图/停服强制落盘） |
| `src/main/java/pokeworld/server/ProtocolHandler.java` | 单连接读循环与消息分发：信封解析（`v=1`、`id` 匹配 `^[cs]-[A-Za-z0-9_.-]+$`、`type`、`payload` 为对象）、各消息字段校验、错误回复（id 一律以 `s-` 开头，带 `refId` 回显原 id） |
| `src/test/java/pokeworld/server/ServerTestMain.java` | 端到端测试主程序（52 项），JDK `HttpClient.newWebSocketBuilder()` 客户端 + 进程内真实服务端 + 临时 SQLite 文件 + 随机端口 |
| `build.ps1` | 查找 JDK（`%JAVA_HOME%\bin` → `D:\DevTool\Android\Android Studio\jbr\bin` → PATH）；编译 `src\main\java` → `build\classes`，`src\test\java` → `build\test-classes`；写 `build\classpath.txt` / `build\test-classpath.txt`；`-Clean` 清 `build\`；`-Test` 编完即跑测试 |
| `run.ps1` | `-Port`（默认 7777）、`-Db`、`-Maps`；classpath 缺失时自动先编译；设置 `-Dpw.server.dir=<server 目录>` 后启动 `pokeworld.server.Main` |
| `libs/sqlite-jdbc-3.46.1.3.jar` | 唯一第三方依赖（Maven Central 3.46.1.3，14,127,503 字节；SLF4J 缺失警告由 `--enable-native-access=ALL-UNNAMED` 与静默处理，不影响功能） |
| `README.md` | 构建/运行/测试/参数/限制速查 |

### 本阶段未改动的既有文件

`protocol/v1/schema.json`、`protocol/README.md`、`docs/usum/decisions/ADR-003-protocol-and-cache-version.md`、`java/importer/**`、根 `.gitignore`。

## 2. 协议流程（c2s → s2c）

所有消息为文本 JSON 信封 `{v:1, id, type, payload}`；服务端回复 `id` 形如 `s-<原id或序号>`，错误回复带 `refId` = 客户端原 `id`。

| 客户端发送（c2s） | 前置条件 | 服务端回复（s2c） |
|---|---|---|
| `auth.login {username, password}` | 无 | 成功：`auth.ok {token(64 hex), character:{id,name,mapId}, expiresAt(ISO-8601 UTC)}`；失败：`error AUTH_FAILED "用户名或密码错误"`；字段缺失/类型错/为空：`error BAD_REQUEST` |
| `world.enter {mapId, entranceId?}` | 已认证 | 给请求者：`world.snapshot {mapId, self, players:[该图全部在线玩家含自己], serverTime}`；并向同图其他成员各广播一份新 `world.snapshot`（各人的 `self` 为自己）。未认证 `NOT_AUTHENTICATED`；未知地图 `UNKNOWN_MAP`。位置：`player_state` 中已存 `map_id == mapId` 则用存档位置/朝向，否则该图默认出生点 |
| `player.move {seq, pos:{x,y,z}, yaw}` | 已认证 | 通过校验：更新内存与（节流）DB，向同图**其他**玩家广播 `player.move {characterId, name, pos, yaw, serverTime}`，不回显给自己；`seq < 已接受最大值` → `STALE_SEQ`；速度/坐标超限 → `MOVE_REJECTED`（不广播、不更新状态、不推进 seq） |
| `world.map_change {toMapId, entranceId}` | 已认证 | 成功：给请求者 `world.map_changed {mapId, entranceId, spawn:{x,y,z,yaw}}`，随后分别向旧图成员与新图成员广播新快照；未知地图 `UNKNOWN_MAP` |
| `chat.send {text}` | 已认证 | 广播 `chat.message {channel:"map", from:{characterId,name}, text, serverTime}` 给发送者所在图**全部**成员（含发送者）；trim 后为空/超 200 字符 → `BAD_REQUEST`；10 s 内第 6 条 → `RATE_LIMITED "发送太快了，请稍后再试"`（不广播） |
| `ping {nonce?}` | 无（认证前也接受） | `pong {nonce?}`（原样回显 nonce，若带） |
| 其他任何 `type`（含 `world.snapshot`、`auth.ok` 等服务端消息类型） | — | `error UNKNOWN_TYPE "未知消息类型: <type>"`，连接保持 |
| 非 JSON 文本 / JSON 语法错误 | — | `error BAD_JSON` |
| 非对象 payload、缺失 v/id/type/payload 或 v≠1、id 不合规 | — | `error BAD_ENVELOPE` |
| 连接断开 | — | 从地图移除，向该图剩余成员广播新快照，强制 flush `player_state` |

`playerState` 形状：`{characterId, name, mapId, pos:{x,y,z}, yaw}`。
`world.snapshot` 中 `self` 与 `players[i]` 均为 `playerState`（`players` 必含 `self`）。
`player.move` 的 c2s 与 s2c 同名：c2s 只有 `seq/pos/yaw`；s2c 由服务端附加 `characterId/name/serverTime`。

## 3. 校验规则

- **登录**：username 1..32 字符且非空白、password 1..128 字符（不 trim 密码）；首登自动注册（账号 + 一个角色），之后只校验密码；错误信息不区分「用户不存在 / 密码错」。
- **密码存储**：`PBKDF2WithHmacSHA256`，`SecureRandom` 16 字节盐，120000 轮，256 bit 哈希；十六进制存储（`password_hash` 64 hex、`salt` 32 hex）；比较用常量时间 `MessageDigest.isEqual`。库中任何位置都不保存明文密码。
- **令牌**：32 字节 `SecureRandom` → 64 位十六进制，仅内存，重启即失效（客户端重连须重新登录）；不在库中落盘。
- **移动**：`pos.x/y/z` 必须为有限数且 `|·| ≤ 5000`（非有限数/类型错 → `BAD_REQUEST`，超界 → `MOVE_REJECTED`）；`yaw` 有限数并归一化到 [-π, π)；`seq` 为非负整数且 `≥` 上次接受值（否则 `STALE_SEQ`）；单步位移距离 ≤ `12.0 × max(dt, 0.05) + 1.0` 米，`dt` 为两次被接受移动之间的服务端时间差（毫秒级 `System.nanoTime`）。状态以服务端校验过的最后位置为准，拒绝的包不推进状态与 seq。
- **帧与消息**：单条 WebSocket 消息（含重组后的分片）> 16 KiB → close 1009；文本帧非法 UTF-8 → close 1007；二进制帧忽略/关闭（非协议消息）。
- **聊天**：trim 后 1..200 字符；每连接滑动窗口 10 秒内最多 5 条，超出 `RATE_LIMITED`。
- **广播范围**：`player.move` / `chat.message` 仅同图；`world.snapshot` 给同图所有成员；切换地图时旧图与新图分别收新快照。
- **持久化节流**：移动后最多每角色每 500 ms 写一次 `player_state`；断线、切图、服务端关闭时强制写入。移动前若本次变动距上次写入 < 500 ms 且服务关闭，`close()` 会 flush 所有内存状态。

## 4. SQLite 表结构（`java/server/src/.../Db.java` 建表语句）

```sql
CREATE TABLE IF NOT EXISTS accounts(
  username TEXT PRIMARY KEY, password_hash TEXT NOT NULL, salt TEXT NOT NULL,
  iterations INTEGER NOT NULL, created_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS characters(
  id INTEGER PRIMARY KEY AUTOINCREMENT, account TEXT NOT NULL, name TEXT NOT NULL,
  map_id TEXT NOT NULL, created_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS player_state(
  character_id INTEGER PRIMARY KEY, map_id TEXT NOT NULL,
  x REAL NOT NULL, y REAL NOT NULL, z REAL NOT NULL, yaw REAL NOT NULL,
  seq INTEGER NOT NULL, updated_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS party(
  id INTEGER PRIMARY KEY AUTOINCREMENT, character_id INTEGER NOT NULL, slot INTEGER NOT NULL,
  species_id INTEGER NOT NULL, level INTEGER NOT NULL, hp INTEGER NOT NULL,
  max_hp INTEGER NOT NULL, UNIQUE(character_id, slot));
CREATE TABLE IF NOT EXISTS inventory(
  id INTEGER PRIMARY KEY AUTOINCREMENT, character_id INTEGER NOT NULL,
  item_id TEXT NOT NULL, count INTEGER NOT NULL, UNIQUE(character_id, item_id));
CREATE TABLE IF NOT EXISTS flags(
  character_id INTEGER NOT NULL, flag TEXT NOT NULL, value TEXT NOT NULL,
  PRIMARY KEY(character_id, flag));
CREATE TABLE IF NOT EXISTS battle_sessions(
  id TEXT PRIMARY KEY, character_id INTEGER NOT NULL, state TEXT NOT NULL,
  started_at INTEGER NOT NULL, ended_at INTEGER);
```

`accounts.created_at`、`characters.created_at`、`player_state.updated_at`、`battle_sessions.started_at/ended_at` 为 epoch 毫秒（INTEGER）。`player_state` 行在首次进入地图时创建，之后随移动（节流）更新。

## 5. 如何运行

```powershell
# 编译
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\java\server\build.ps1
# 编译 + 跑测试
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\java\server\build.ps1 -Test
# 启动服务端（默认端口 7777，默认库 build\data\pokeworld.db）
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\java\server\run.ps1 -Port 7777 -Db build\data\pokeworld.db -Maps area_3070,area_3080
```

直接调 `Main`：`java -Dpw.server.dir=<server 目录> -cp "build\classes;libs\sqlite-jdbc-3.46.1.3.jar" pokeworld.server.Main --port 7777 --db <path> --maps area_3070,area_3080`。
（注意：在 PowerShell 中请用参数数组把 `-D...` / `-cp` 传给 java，避免 `-D` 被当作 PowerShell 参数；`build.ps1`/`run.ps1` 已处理好。）
默认 DB 路径：`<serverDir>\build\data\pokeworld.db`，`serverDir` 取 `-Dpw.server.dir` → 环境变量 `PW_SERVER_DIR` → 当前工作目录，相对 `--db` 相对 `serverDir` 解析。
JDK：本机为 `D:\DevTool\Android\Android Studio\jbr\bin`（OpenJDK 25.0.4.1，`--release 17` 编译，无 gradle、无模块）。

smoke（本机 2026-12-26 实测）：启动后 stdout 仅一行
`POKEWORLD SERVER listening on ws://0.0.0.0:7799 db=D:\Code\pokeworld\java\server\build\data\cli-smoke.db`
stderr 为空，TCP 端口可连，库文件生成 61440 字节；`--help` 退出码 0；`--port 99999` 报 `error: port out of range 1..65535: 99999` 退出码 2。该冒烟库在 `build\data\`（已被 `.gitignore` 忽略）。

## 6. 测试命令与结果

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\java\server\build.ps1 -Clean -Test
```

输出（2026-12-26 实跑，临时库 `%TEMP%\pokeworld-g2-test-*.db`，测试结束自动删除）：

```
JDK: D:\DevTool\Android\Android Studio\jbr\bin
cleaned build outputs.
compiling main (7 files)...
compiling tests (1 files)...
BUILD OK
running tests: pokeworld.server.ServerTestMain
server1 port=59459 db=C:\Users\1\AppData\Local\Temp\pokeworld-g2-test-my36tk0k.db
PASS login.ok_replies_auth_ok
PASS login.token_64_hex
PASS login.character_name_is_username
PASS login.expiresAt_iso8601
PASS login.reply_envelope_shape
PASS login.bad_password_rejected
PASS login.error_refid_echo
PASS enter.default_spawn
PASS enter.snapshot_single_self
PASS login.second_account_ok
PASS enter.second_client_sees_two_players
PASS enter.first_client_notified_two_players
PASS login.third_account_ok
PASS enter.third_client_sees_three_players
PASS enter.existing_clients_notified_three_players
PASS move.broadcast_to_other_two
PASS move.no_echo_to_sender
PASS move.speed_hack_rejected
PASS move.speed_hack_not_broadcast
PASS move.small_step_after_reject_accepted
PASS move.stale_seq_rejected
PASS move.stale_seq_not_broadcast
PASS chat.broadcast_to_map_incl_sender
PASS chat.rate_limited_6th_message
PASS chat.rate_limited_not_broadcast
PASS chat.blank_text_bad_request
PASS protocol.unknown_type
PASS protocol.connection_usable_after_unknown_type
PASS protocol.unauthenticated_enter_rejected
PASS protocol.unauthenticated_chat_rejected
PASS protocol.bad_json
PASS protocol.bad_envelope_missing_payload
PASS protocol.bad_envelope_version
PASS protocol.ping_before_auth_without_nonce
PASS protocol.enter_unknown_map
PASS protocol.map_change_unknown_map
PASS map_change.reply_map_changed
PASS map_change.mover_gets_new_map_snapshot
PASS map_change.old_peers_snapshot_without_mover
PASS reconnect.disconnect_removes_from_map
PASS reconnect.same_character_id
PASS reconnect.enter_restores_saved_position
PASS map_change.back_to_map_uses_default_spawn
PASS map_change.new_map_peers_snapshot_with_mover
PASS move.after_map_change_broadcast
PASS disconnect.room_emptied
server2 port=59475 (restarted on same db)
PASS restart.login_same_character
PASS restart.snapshot_saved_map_and_position
PASS sqlite.password_not_plaintext
PASS sqlite.three_accounts
PASS sqlite.player_state_rows
PASS sqlite.ash_state_persisted
SUMMARY pass=52 fail=0
TEST EXIT CODE: 0
```

**结果：52 项通过 / 0 项失败，退出码 0。**

测试覆盖对照（需求条目 → 通过项）：

| 需求场景 | 对应 PASS 项 |
|---|---|
| 错误密码 AUTH_FAILED；登录成功 auth.ok、token 64 hex、角色 id/name、expiresAt 为 ISO-8601、回复信封含 `s-` id 与 `refId` | `login.*`（7 项） |
| world.enter 默认出生点（0.0471, 2.55, -0.0617, yaw 0）；第二、第三人进入后双方快照分别 2/3 人且含自己 | `enter.*`（7 项） |
| player.move 广播给同图其他 2 人且不回显发送者；瞬移（速度超限）→ MOVE_REJECTED 且不广播；拒绝后小步仍可被接受；过期 seq → STALE_SEQ 且不广播 | `move.*`（7 项） |
| chat.send 广播到同图含发送者；第 6 条 → RATE_LIMITED 且不广播；空消息 BAD_REQUEST | `chat.*`（4 项） |
| 未知 type → UNKNOWN_TYPE 且连接后续可用；未认证 world.enter/chat → NOT_AUTHENTICATED；非 JSON → BAD_JSON；缺 payload/版本错 → BAD_ENVELOPE；ping（认证前、无 nonce）有 pong；未知地图 enter/map_change → UNKNOWN_MAP | `protocol.*`（9 项） |
| map_change 到 area_3080（服务端 `--maps area_3070,area_3080`）：回复 world.map_changed 带出生点；收新图快照；旧图同伴快照不再含移动者；新图同伴看到移动者；切图后移动仍能广播 | `map_change.*`（6 项） |
| 断线从地图移除并通知同伴；重连同用户名得同 character id；重新 enter 恢复已保存位置（移动已落盘）；切到别的图再回来用默认出生点 | `reconnect.*`（3 项）+ `map_change.back_to_map_uses_default_spawn` + `disconnect.room_emptied` |
| 服务端重启（关闭后在**同一 db 文件**、**新端口**起新实例）：重新登录角色相同、进入后恢复保存的 map 与位置（验证 SQLite 持久化） | `restart.*`（2 项） |
| SQLite 直查（JDBC）：`accounts` 中 password_hash 非明文（64 hex）、3 个账号；`player_state` 行数 ≥ 1；Ash 的存档行为 map=area_3070、x=2.0471、yaw=1.25 | `sqlite.*`（4 项） |

测试实现说明：`ServerTestMain` 在同一 JVM 内以 `Main.startServer(0, tmpDb, List.of("area_3070","area_3080"))` 起服务（端口 0 由 OS 分配）；客户端为 `java.net.http.HttpClient` WebSocket，独立读线程把消息放进队列，按类型/错误码/谓词等待；测试账号为 `ash/pallet123`、`misty/cerulean1`、`brock/pewter1`；失败项打印 `FAIL <name> - <reason>`，结尾 `SUMMARY pass=N fail=M`，有失败则退出码 1。

## 7. 已知限制 / 缺口

- 传输层为明文 `ws://`，无 TLS/`wss`；仅面向局域网/本地（公网使用前需加 TLS 与连接限流）。
- 令牌只存在内存、有效期固定（`ServerConfig` 常量，约 24 小时），服务端重启后所有令牌失效，客户端需重新登录（协议允许，无 refresh 流程）。
- 无更强反作弊：只有服务端独立计时的速度上限、seq 单调、坐标范围与有限数校验；不做地图碰撞/可行走区域校验、不做心跳超时踢出、不做移动队列回放；客户端时间不参与判定。
- 聊天无持久化、无历史、无屏蔽词；限速按连接（同一连接重登不重置窗口）；无 `party`/`trade`/私聊频道。
- `party` / `inventory` / `flags` / `battle_sessions` 仅建表并提供基础辅助方法，协议 v1 无对应消息；无 PvE 对战、无宝可梦数据同步（留待 G3+）。
- 无地图热加载：地图注册表由启动参数 `--maps` 给定；`entranceId` 仅回显，不做入口定位（出生点统一用地图默认出生点）。
- `player_state.seq` 每次落盘写入当时的 seq；节流期间被拒绝/被合并的中间 seq 不落盘（仅内存最终值保证正确）。
- 账号无删除/改密/多角色选择、无登录失败锁定；`characters` 每账号固定 1 个角色。
- 纯 JDK 手写 WebSocket，只支持文本帧、close/ping/pong，未实现扩展（permessage-deflate 等）；单连接消息 > 16 KiB 直接关闭（1009）。
- 无自动化 CI 接入（本地脚本 `build.ps1 -Test` 即全部）。
- 仓库根 `.gitignore` 的 `*.jar` 会忽略 `java/server/libs/sqlite-jdbc-3.46.1.3.jar`（`git check-ignore` 已证实）；本阶段未改根 `.gitignore`，提交该 jar 需 Lead 执行 `git add -f`（或调整忽略规则）。
- 构建/运行需 `powershell -ExecutionPolicy Bypass`（本机默认执行策略禁止直接运行 .ps1）；脚本均为纯 ASCII。

**安卓真机/局域网两台设备联调：未测（由 Lead 后续安排）。**
