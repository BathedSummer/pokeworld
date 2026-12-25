# server — Java 服务端（G3 权威战斗闭环）

G2 的可运行最小服务端：WebSocket 文本 JSON（协议 v1）、SQLite 存档、内置 `placeholder_a` / `placeholder_b` 两张占位地图。G3 起在服务端接入**权威战斗闭环**：服务端管理战斗会话、校验动作、做 run/capture 判定与持久化，**规则计算交给 Node sidecar**（`javascript/showdown-sidecar`，JSON Lines over stdin/stdout）；服务端不实现伤害/命中计算，也不接受客户端提供的任何数值（伤害、血量等）。

- 协议以 `protocol/v1/schema.json` / `protocol/v1/examples.json` 为准（v1 冻结，服务端不改 schema、不新增非 schema 字段）。
- 源码包 `pokeworld.server`，Java 17 源码级，无 Gradle；用 `javac` + PowerShell 脚本构建。
- 战斗 sidecar 契约见 `docs/usum/battle/sidecar-protocol.md`。

## 目录

| 路径 | 内容 |
| --- | --- |
| `src/main/java/pokeworld/server/Main.java` | 入口：`--host`/`--port`/`--db`/`--help`，参数非法退出码 2 |
| `src/main/java/pokeworld/server/GameServer.java` | 核心：会话、地图成员、各消息处理器、限速、广播、持久化调度 |
| `src/main/java/pokeworld/server/WsEndpoint.java` | Java-WebSocket 端点（64 KB 帧上限）与 `WebSocketServer` 启停 |
| `src/main/java/pokeworld/server/Protocol.java` | 信封解析/校验、Gson 配置（`Strictness.STRICT`）、字段类型校验、错误码常量 |
| `src/main/java/pokeworld/server/Database.java` | SQLite 建表（`accounts`/`characters`/`player_state` 等）、登录/自动注册、状态读写 |
| `src/main/java/pokeworld/server/PasswordHasher.java` | PBKDF2WithHmacSHA256 哈希与校验 |
| `src/main/java/pokeworld/server/Maps.java`、`GameMap.java` | 内置地图表、出生点/入口/边界 |
| `src/main/java/pokeworld/server/ClientSession.java` | 单连接会话状态（角色、位置、seq、限速窗口、token） |
| `src/main/java/pokeworld/server/ServerConfig.java` | 配置（host/port/db 与 sidecar 的 node/脚本/工作目录/环境变量）与默认值 |
| `src/main/java/pokeworld/server/ProtocolError.java` | 协议错误（`code`/`protocolCode`/`message`/`refId`） |
| `src/main/java/pokeworld/server/SidecarProcess.java` | battle sidecar 进程管理：`ProcessBuilder` 启动、stdin/stdout JSON Lines 收发、stderr 日志、失败/超时/重连、关闭清理 |
| `src/main/java/pokeworld/server/BattleRules.java` | sidecar 不可用或开发兜底用的**确定性**伤害/捕获判定（真正的规则以 sidecar 为准） |
| `src/main/java/pokeworld/server/BattleSession.java` | 单场战斗的内存状态：battleId、seed、地图、双方队伍、turn、lastState、lastSentSeq、pendingEvents、动作缓冲、captureAttempts 等 |
| `src/main/java/pokeworld/server/BattleManager.java` | 战斗会话管理：`battle.request`/`battle.action`、每角色至多一场活跃战斗、sidecar 事件转发与终局落库、断线快照恢复 |
| `src/test/java/pokeworld/server/ServerTest.java` | 无 JUnit 依赖的可执行测试（`main`，814 项断言，33 个场景；T25–T33 为 G3 战斗） |
| `src/test/resources/fake-sidecar.js` | 测试用假 sidecar：确定性 `battle.create`/`battle.action`/`battle.state`/`battle.forceEnd` 与事件/终局通知，支持 crash/fail-create/stall 故障注入 |
| `build.ps1` / `run.ps1` / `test.ps1` | 构建 / 启动 / 测试 |
| `lib/`、`out/`、`out-test/`、`data/` | 下载的依赖、编译产物、测试产物、默认数据库（均不提交） |

## 构建

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File java/server/build.ps1
```

- 需要 JDK 17 及以上（本机用 `D:\DevTool\Android\Android Studio\jbr`，JDK 25，编译用 `--release 17`）。脚本先找 `JAVA_HOME`，否则回退到上述 JBR，再否则报错退出。
- 本机 PowerShell 执行策略是 `Restricted`，所以用 `-ExecutionPolicy Bypass` 运行脚本（直接 `.\build.ps1` 会被策略阻止）。
- 缺失依赖会自动从 Maven Central 下载到 `java/server/lib/`（`Invoke-WebRequest`，直连失败时会尝试 `HTTPS_PROXY` 环境变量）。依赖清单（`build.ps1` 的 `$Deps`）：
  - `org.java-websocket:Java-WebSocket:1.6.1`
  - `org.xerial:sqlite-jdbc:3.55.0.0`
  - `com.google.code.gson:gson:2.13.2`
  - `com.google.errorprone:error_prone_annotations:2.41.0`（Gson 2.13.2 的必需依赖，`-Xlint:all` 下缺它会编译失败）
  - `org.slf4j:slf4j-api:2.0.17`、`org.slf4j:slf4j-nop:2.0.17`（Java-WebSocket 的日志门面 + 静默实现）
- 产物输出到 `java/server/out/`。

## 运行

```powershell
# 构建并启动，默认 0.0.0.0:8765，数据库 java/server/data/pokeworld.db
powershell -NoProfile -ExecutionPolicy Bypass -File java/server/run.ps1

# 自定义
powershell -NoProfile -ExecutionPolicy Bypass -File java/server/run.ps1 -ListenHost 127.0.0.1 -Port 8766 -Db D:\tmp\pw.db

# 跳过构建
powershell -NoProfile -ExecutionPolicy Bypass -File java/server/run.ps1 -NoBuild

# 直接跑 Java（工作目录为仓库根）
java -cp "java/server/out;java/server/lib/*" pokeworld.server.Main --host 0.0.0.0 --port 8765 --db java/server/data/pokeworld.db
```

| 命令行参数 | 默认值 | 说明 |
| --- | --- | --- |
| `--host <addr>` | `0.0.0.0` | 监听地址；仅本机联调可用 `127.0.0.1` |
| `--port <port>` | `8765` | 1..65535；`0` 会启动失败 |
| `--db <path>` | `java/server/data/pokeworld.db`（相对当前工作目录） | SQLite 文件；父目录不存在会自动创建 |
| `--node <exe>` | `node` | 启动 battle sidecar 的 Node 可执行文件（按 PATH 解析或绝对路径） |
| `--sidecar <js>` | `javascript/showdown-sidecar/src/sidecar.js` | sidecar 入口脚本；相对 sidecar 工作目录或绝对路径 |
| `--sidecar-dir <dir>` | 当前工作目录（从仓库根启动即仓库根） | sidecar 进程工作目录 |

- `run.ps1` 对应参数 `-ListenHost`/`-Port`/`-Db`/`-Node`/`-Sidecar`/`-SidecarDir`；不传时使用默认值。
- sidecar 默认在**仓库根**作为工作目录启动 `node javascript/showdown-sidecar/src/sidecar.js`；服务器从仓库根启动时工作目录即仓库根。sidecar 启动失败/中途退出不会让服务器崩溃：启动时只记录日志，`battle.request`/`battle.action` 返回 `BATTLE_UNAVAILABLE`，其他功能（登录、移动、聊天）不受影响；下一次 `battle.request` 会尝试重新拉起 sidecar。`Database` 启动时清空上次遗留的 `battle_sessions` 行（sidecar 进程已不在，无法恢复）。

- `run.ps1` 的 `-ListenHost` 不叫 `-Host`，避免和 PowerShell 自动变量 `$Host` 冲突；`-Db` 缺省时脚本传的是 `java/server/data/pokeworld.db` 的绝对路径。
- 停止：Ctrl+C（SIGINT）。关闭钩子会把仍在线的角色位置落库、广播 `close(1001, "server shutting down")` 并关闭数据库。
- 客户端连接地址：局域网 `ws://<服务器IP>:8765/`（路径不参与路由，任意路径均可）。
- 端口/防火墙：Windows 首次监听会弹防火墙提示，允许"专用网络"即可；跨机联调需放行 TCP 8765（自定端口同理），并确认路由器/AP 未开启客户端隔离。

## 测试

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File java/server/test.ps1
```

- 先编译，再运行 `pokeworld.server.ServerTest`。测试用**临时目录里的 SQLite** 和**随机空闲端口**（`ServerSocket(0)`），不碰默认库、不碰 8765；退出码 0 = 全过，非 0 = 有失败；`--keep-db` 保留临时数据库便于排查。
- 覆盖场景（T01–T24）：ping/pong、未知类型、未认证拒绝、坏 JSON/信封错误且连接保持、`auth.login` 参数校验与自动注册、密码哈希落库形态、错误密码、同账号再登录、用户名截断 24 码点、`world.enter` 与未知地图、A/B 同图互见（`players` 不含 self）、第三客户端 C 加入后互见、移动广播（不回显给发送者）、无效移动（越界/瞬移/重复 seq/负数/非有限数/缺字段）、聊天同图广播且跨图隔离、聊天限速 5 条/2 秒与冷却后恢复、`world.map_change`（回执、旧图/新图 snapshot、DB 落库）、未知地图切换、地图 b 移动隔离、断线移除 + 位置落库、重连恢复位置、**用同一 DB 重启服务端**后位置/地图恢复、服务端停止时在线角色落库。
- 覆盖场景（T25–T33，G3 战斗，使用 `src/test/resources/fake-sidecar.js` 确定性假 sidecar，不依赖真实 showdown sidecar）：`battle.request` → `battle.start` + 初始事件 1..3 + DB 快照 + 重复 request 重发快照；`battle.action` move 推进（事件 seq 连续、客户端伪造的 damage/hp/seq 被忽略、turn 2 快照、DB 快照更新）；run；item pokeball 确定性捕获（含满血永不捕获）；sidecar 等待对手时的二次 action 被拒（非玩家回合）且 run 仍可用；断线重连后 `world.enter` 重发 `battle.start` 快照（turn/hp 来自 `battle.state`）且不重放事件；sidecar 崩溃不崩服（错误 `BATTLE_UNAVAILABLE`、不泄露引擎原文、DB 记 `abandoned`）；同 DB 重启后正常运行且新战斗使用新 battleId；引擎 create 失败不泄露内部信息；两个角色战斗事件互不串线。
- 最近一次实测：`PASSED=814 FAILED=0`（退出码 0；详见 `docs/usum/qa/g3-server.md`）。

## 开发模式账号（重要）

G2 是开发模式，**没有独立注册接口**：

- `auth.login` 的用户名不存在时，**自动注册**该账号并自动创建一个角色：角色名 = 用户名截断到 24 个 Unicode 码点，初始地图 `placeholder_a`（首次进入 `world.enter` 时落位）。
- 用户名已存在则按密码校验；密码错误回 `AUTH_FAILED`（不泄露用户名是否存在）。
- 用户名 1..32 字符、密码 1..128 字符（按 schema；按 UTF-16 长度校验），不符合回 `BAD_MESSAGE`。
- **密码不落明文**：`accounts.password_hash` 形如 `pbkdf2_sha256$120000$<16字节随机盐 base64>$<32字节派生密钥 base64>`，PBKDF2WithHmacSHA256、120,000 次迭代、`SecureRandom` 随机盐；日志里也不打印密码。
- `auth.ok` 返回 `token`（32 字节 `SecureRandom`，base64url 无填充，43 字符）、`character{id,name,mapId}`、`expiresAt`（ISO-8601 UTC，当前时间 + 24 小时）。**token 只签发、不落库**；v1 没有"用 token 认证"的消息，重连仍需 `auth.login`（会话在 `auth.login` 成功后即视为已认证）。过期时间仅作展示/后续扩展用。
- 角色存档由服务端在 `player_state` 中保存（地图、x/y/z/yaw、更新时间），客户端不持有权威存档。

## 协议 v1 消息语义

信封固定为 `{v:1, id, type, payload}`：

- `v` 必须为 `1`；`id` 必须匹配 `^[cs]-[A-Za-z0-9_.-]+$`（客户端 `c-*`，服务端 `s-*`，1..64 字符）；`type` 为字符串；`payload` 为对象；不允许额外顶层字段（`additionalProperties:false`）。
- 服务端每条响应/错误都带自己的 `s-*` id；`error.payload` 含 `{code, message, refId?}`（`refId` = 触发错误请求的 id，可解析时回填；信封本身无法解析时不带），部分错误另带 `protocolCode`（schema 里的稳定别名：`UNKNOWN_MESSAGE_TYPE`、`MAP_NOT_FOUND`、`MOVE_REJECTED`）。
- 错误一律不断开连接；只有超大帧（>16 KB UTF-8）或 WebSocket 协议破坏才由库/服务端关闭（1009/1002 等）。

错误码（`error.payload.code`）：

| code | 触发 | protocolCode |
| --- | --- | --- |
| `BAD_MESSAGE` | JSON 可解析但字段类型/范围不对、缺必填字段、客户端发了 S→C 类型 | — |
| `INVALID_ENVELOPE` | 信封结构不合法（含顶层多余字段、id 不合规、payload 非对象、非对象 JSON） | — |
| `PROTOCOL_VERSION_UNSUPPORTED` | `v != 1` | — |
| `UNKNOWN_TYPE` | 未知 `type`（连接保持） | `UNKNOWN_MESSAGE_TYPE` |
| `AUTH_REQUIRED` | 未 `auth.login` 就发 `world.*` / `player.*` / `chat.*` / `battle.*` | — |
| `NOT_IN_WORLD` | 已登录但未 `world.enter` 就发 `player.move` / `chat.send` / `world.map_change` | — |
| `AUTH_FAILED` | 用户名存在但密码错误 | — |
| `UNKNOWN_MAP` | `world.enter` / `world.map_change` 的 mapId 未知 | `MAP_NOT_FOUND` |
| `BAD_MOVE` | seq 非递增/为负、坐标或 yaw 非有限数、越界、超过速度上限 | `MOVE_REJECTED` |
| `RATE_LIMITED` | 聊天超过 5 条/2 秒 | — |
| `BATTLE_NOT_FOUND` | `battle.action` 的 battleId 不存在/已结束/已换角色（也用于断线后战斗已不可恢复时的旧 battleId） | — |
| `BATTLE_ACTION_INVALID` | `battle.action` 的 action/moveId/itemId 非法，或当前不在玩家回合，或战斗结束后仍有动作 | — |
| `BATTLE_CAPTURE_MISSED` | 精灵球没有捕获成功；正常战斗反馈，战斗仍开启、回合不推进，客户端应解锁并允许重新选择行动 | — |
| `BATTLE_UNAVAILABLE` | sidecar 不可用（启动失败、崩溃、超时、create/action/state/forceEnd 失败），或断线重连时发现 sidecar 已不支持该战斗 | — |
| `INTERNAL` | 服务端内部异常（兜底，不断连） | — |

### 逐消息

| 方向 | type | payload | 服务端行为 |
| --- | --- | --- | --- |
| C→S | `auth.login` | `{username, password}` | 注册/校验；成功回 `auth.ok {token, expiresAt, character{id,name,mapId}}` |
| C→S | `world.enter` | `{mapId, entranceId?}` | 校验 mapId；若存档地图 == 请求地图且坐标在地图边界内 → 用存档位置，否则用该图**默认出生点**；`entranceId` 只为兼容 schema 接受，不改变落点。给进入者发 `world.snapshot`，并给**同图所有在线客户端**各发一份新的 `world.snapshot`（含进入者自己，顺序：进入者优先） |
| S→C | `world.snapshot` | `{mapId, self{characterId,name,pos{x,y,z},yaw}, players[同图其他玩家…], serverTime}` | **`players` 永远不含 `self`**；每个接收者的 `self` 都是它自己；`players` 按 `characterId` 升序 |
| C→S | `player.move` | `{seq, pos{x,y,z}, yaw}` | 见下方校验；成功则更新服务端状态并广播 `player.move {characterId,name,pos,yaw,serverTime}` 给**同图其他客户端，不回显给发送者**；失败回 `error` 且不广播、不推进 seq |
| C→S | `chat.send` | `{text}` | 文本 1..200 字符；按会话限速 **5 条 / 2 秒**（滑动窗口，跨地图共用）；通过则广播 `chat.message {channel:"map", from{characterId,name}, text, serverTime}` 给**同图所有客户端，含发送者**（便于回显）；超限回 `RATE_LIMITED`，不广播 |
| C→S | `world.map_change` | `{toMapId, entranceId}`（`entranceId` 必填，1..64 字符） | 校验 toMapId；出生点 = `entranceId` 对应的到达点（未知 entranceId 回退到目标图默认出生点）；给发送者回 `world.map_changed {mapId, entranceId, spawn{x,y,z,yaw}}`；然后向**旧地图**和**新地图**的在线客户端分别广播 `world.snapshot`（各自 `self` 不同、`players` 不含 self）；立即写库 |
| C→S | `ping` | `{nonce?}` | 回 `pong {nonce}`（原样回显；不带 nonce 则 `pong` 不带该字段） |
| C→S | `battle.request` | `{}`（无必填字段；被忽略） | 校验：未认证 `AUTH_REQUIRED`、未 `world.enter` `NOT_IN_WORLD`。若该角色已有活跃战斗 → 直接重发当前 `battle.start` 快照（断线恢复用），不重复生成事件。否则按当前地图的遇敌表生成野生对手（`placeholder_a`→`rattata`、`placeholder_b`→`pidgey`，level 3–5，固定表+按 battleId 取确定性等级），调用 sidecar `battle.create`，回 `battle.start`（含 self/opponent、turn、moves、可选 status）并把 sidecar 的初始事件以 `battle.event` 按 seq 转发 |
| C→S | `battle.action` | `{battleId, action, moveId?, itemId?}` | 校验 battleId（必须属于该角色活跃战斗）、action ∈ {move,item,run,switch?}、moveId ∈ 队伍招式、itemId = "pokeball"；**只转发选择给 sidecar，不接受任何客户端伤害/血量数值**。`move` → 映射 moveId 到队伍招式序号后向 sidecar 发 `battle.action {battleId, side:"p1", choice:"move N", autoOpponent:true}`；`item` → 服务端确定性捕获判定（失败不消耗回合、记入 captureAttempts 并返回 `BATTLE_CAPTURE_MISSED` 错误，成功后 `battle.end {result:"capture"}`）；`run` → 服务端直接 `forceEnd` 并回 `battle.end {result:"run"}`；无效/非玩家回合回 `BATTLE_ACTION_INVALID`，battleId 不匹配回 `BATTLE_NOT_FOUND` |
| S→C | `battle.start` | `{battleId, kind:"wild", turn, self{…,moves[]}, opponent{…,moves[]}}` | 战斗开始/快照重发（来自 `battle.state` 或 `battle.create`）；`battleId` 形如 `b-<12 hex>` |
| S→C | `battle.event` | `{battleId, seq, event{type,…}}` | sidecar 归一化事件的顺序转发（seq 从 1 单调递增、每玩家每战斗独立）；`event.type` 至少含 `turn`/`switch`/`move`/`damage`/`heal`/`faint`/`status`/`end` 等 |
| S→C | `battle.end` | `{battleId, result, state{…}}` | 终局：sidecar `battle.end` 的 p1→`win`、p2→`lose`、tie→`tie`、其余→`abandoned`；服务端结算的 `run` / `capture` 直接由服务端发；`state` 含 reason/turn/self/opponent（与 sidecar 的 state 结构一致） |

WebSocket 层：只处理文本帧；二进制帧回 `BAD_MESSAGE`（不关闭）；单条文本 > 16 KB UTF-8 回 `BAD_MESSAGE` 后以 1009 关闭（Java-WebSocket 帧上限 64 KB，更大由库直接 1009）；库自动应答 WebSocket ping/pong，30 秒无响应判为断线（`CONNECTION_LOST_TIMEOUT_SECONDS=30`）。

### 移动校验（`player.move`）

- `seq` 初始为 -1；要求 `>= 0` 且**严格大于**上一次被接受的 seq；`world.enter` 和 `world.map_change` 会把它重置为 -1（进入地图后从 0 开始）。
- `pos`/`yaw` 必须是有限数（NaN/Infinity/1e400 等回 `BAD_MESSAGE` 或 `BAD_MOVE`，不会崩）。
- 边界：`x,z ∈ [-20,20]`，`y ∈ [-100,1000]`。
- 速度：`dist ≤ 15 m/s × dt + 0.5 m`（`dt` = 距上次被接受移动或进入地图的服务器时间），且单步 `dist ≤ 20 m`；不满足回 `BAD_MOVE`（`MOVE_REJECTED`）。拒绝的移动不改变位置，也不更新计时基准。
- 限速是服务端时间判定的粗粒度防瞬移，不做逐帧物理仿真；客户端可自由以低于 15 m/s 的速度移动。

### 聊天限速

每个 WebSocket 会话一个滑动窗口：**2 秒内最多 5 条 `chat.send`**；第 6 条起回 `RATE_LIMITED`；2 秒后恢复。限速按会话（不是按角色、不是按地图），重连后重置。

### 断线与持久化

- 断线：从地图成员移除、向同图其他客户端广播新的 `world.snapshot`（`players` 不再含该角色）、把当前位置写库。
- 在线期间：有待保存改动时约每 1 秒批量落库（`PERSIST_INTERVAL_NANOS`）；`world.map_change`、断线、关服立即写。
- 重连：同一账号重新 `auth.login` → `auth.ok.character.mapId` 是存档地图 → 对同一地图 `world.enter` 恢复存档位置（坐标不在边界内等无效存档回退默认出生点）。
- 服务端重启（同一 `--db`）：在线角色在关服时已落库，重启后按上述路径恢复。

## G3 战斗闭环（Java 服务端 ↔ Node sidecar）

服务端只做**权威会话与决策**，伤害/命中/回合顺序等规则计算全部在 sidecar；服务端从不接受客户端提交的伤害、血量或结果数值。契约见 `docs/usum/battle/sidecar-protocol.md`（JSON Lines over stdin/stdout：请求 `{v:1, id, op, …平铺字段}`，如 `battle.create {battleId, seed, p1, p2}`、`battle.action {battleId, side:"p1", choice:"move N", autoOpponent:true}`、`battle.state {battleId}`、`battle.forceEnd {battleId, result:"run"|"capture"}`；ok 响应为 `{id, ok:true, op:"<op>.ok", …}`；异步通知为 `{op:"battle.event", battleId, seq, event}` 与 `{op:"battle.end", battleId, result, winner?, reason?}`）。

### 启动与故障

- 启动：`GameServer.start()` 调 `BattleManager.start()` → `SidecarProcess` 用 `ProcessBuilder(node, script)` 在仓库根启动，环境变量附加 `SidecarProcess` 配置；启动即发 `hello` 握手。握手失败只记录日志，服务器照常启动（`battle.*` 返回 `BATTLE_UNAVAILABLE`，其他功能正常）。
- 运行：独立 reader 线程解析 stdout（JSON Lines）、独立 stderr 线程逐行写日志；请求按 id 关联、带超时（`REQUEST_TIMEOUT_MS=5000`，各 op 统一 5 秒），超时/进程退出 → 该请求失败。
- 进程意外退出：`BattleManager.onEngineUnavailable` 把依赖它的活跃战斗逐个结束——给在线玩家发 `error{code:"BATTLE_UNAVAILABLE", message:"battle engine unavailable"}`（不转发 sidecar 内部错误原文）、DB 写 `battle_results(result="abandoned", reason="sidecar_lost")` 并删 `battle_sessions` 行；服务器本身不受影响，下一次 `battle.request` 会尝试重新拉起 sidecar。
- 关闭：`GameServer.stop()` 先 `BattleManager.stop()`（终止子进程，destroy → 等待 → destroyForcibly），再关连接和 DB。
- 可配置：`ServerConfig`（`withSidecar(node, script, env)`、`withSidecarWorkdir`）或命令行 `--node/--sidecar/--sidecar-dir`。

### 会话与动作

- **每角色至多一场活跃战斗**（`BattleManager` 以 characterId 建索引）；重复 `battle.request` 不新建，只重发当前 `battle.start` 快照（不重放 `battle.event`）。
- `battle.request`（未认证 `AUTH_REQUIRED`、未进世界 `NOT_IN_WORLD`）：按当前地图的遇敌表生成野生对手（`placeholder_a`→`rattata`、`placeholder_b`→`pidgey`，level 3–5，确定性）；玩家队伍当前为默认队伍（pikachu L5，moves `["thunderbolt","quickattack"]`，ability `static`；后续接 `party` 表）；生成 `battleId`（`b-` + 12 位十六进制，SecureRandom）、`seed`；调 sidecar `battle.create`，再 `battle.state` 取权威初始状态；回 `battle.start {battleId, kind:"wild", turn, self, opponent}`，随后按 seq 转发 sidecar 初始事件（fake sidecar 为 `turn,switch,switch`）。
- `battle.action`：校验 battleId 属于该角色活跃战斗（否则 `BATTLE_NOT_FOUND`）；`run` 无需轮到玩家，服务端直接 `battle.forceEnd` 并对玩家发 `battle.end {result:"run", state:{reason:"run", turn, self, opponent}}`；其余动作要求**当前轮到玩家**且没有未决的引擎动作（否则 `BATTLE_ACTION_INVALID`）。`move` 需 `moveId` 在队伍招式中（映射为序号 `move N`，发 `battle.action {battleId, side:"p1", choice:"move N", autoOpponent:true}`）；`item` 首版只接受 `itemId:"pokeball"`；`switch` 首版被拒绝（单人默认队伍无替补）。任何额外的 `damage`/`hp`/`seq` 等字段一律忽略。
- 捕获判定（服务端确定性）：`captureChance = 1 - hp/maxHp`（满血 0，hp≤1 为 1），掷点 `captureRoll = hash(battleId + "#" + attempt)`（attempt 从 1 递增，只在失败时 +1），成功则服务端 `battle.forceEnd` 并给玩家发 `battle.end {result:"capture", state:{reason:"capture", …}}`；失败不消耗回合、不发 `battle.event`，但会返回 `error {code:"BATTLE_CAPTURE_MISSED", refId:<本次 action id>}` 作为正常反馈（客户端解锁后可立即重新选择行动，下次 action 重试掷点）。满血时无论多少次都不会成功（由 `BattleRules` 单测兜底）。
- 事件顺序：sidecar 每个 `battle.event` 先按 seq 缓冲；`BattleManager.pump` 从 `lastSentSeq+1` 起连续取事件，**先更新 DB 快照（含 lastSentSeq）再逐条发** `battle.event {battleId, seq, event}`；`turn` 事件到达即当前动作轮结束（该玩家可再次 action）。同一玩家同一连接上事件与 action 序列一致（动作校验期间引擎事件只会追加在缓冲区，pump 在动作提交后、动作入口处与锁内串行化）。
- 终局映射：sidecar `battle.end` 的 `p1`→`win`、`p2`→`lose`、`tie`→`tie`、其他/未知→`abandoned`；服务端发 `battle.end {battleId, result, state}`（`state` 为 sidecar 给的最终状态或服务端组装的最小状态），随后清内存会话、删除 `battle_sessions` 行、写 `battle_results`（battle_id 主键去重，重复 end 不重复结算）。

### 断线 / 重连 / 重启

- 断线**不结束战斗**：活跃会话留在内存与 DB，`player_state` 照旧落库。
- 重连后 `world.enter`：若该角色有活跃战斗且 sidecar 仍在，`BattleManager` 调 `battle.state` 取当前权威状态，向该玩家重发 `battle.start` 快照（battleId/turn/当前 hp 等，字段结构同首发的 `battle.start`），**不重放历史 `battle.event`**；若 sidecar 已不可用或 `battle.state` 失败：给玩家发 `error BATTLE_UNAVAILABLE`，并 `finish(..., "abandoned", "sidecar_lost")` 清理/记录结果，之后可重新 `battle.request` 开新战斗（不会卡死）。
- 服务端重启（同一 DB）：sidecar 是子进程，重启后旧会话无法恢复；`Database` 初始化时清空遗留 `battle_sessions` 行并记日志，玩家重新 `world.enter` 不会再收到旧战斗快照，可重新 `battle.request`（新 battleId）。
- 重启前已结束的战斗结果保留在 `battle_results`（`battle_id` 主键，不会重复结算）。

## 地图表

| mapId | 默认出生点 (x,y,z) / yaw | 边界 x,z | 边界 y | 入口 arrival（`entranceId`） |
| --- | --- | --- | --- | --- |
| `placeholder_a` | (2, 0, 7) / 0 | [-20,20] | [-100,1000] | `to_placeholder_a`、`from_placeholder_b` → (9, 0, 0) / yaw 0 |
| `placeholder_b` | (0, 0, 0) / 0 | [-20,20] | [-100,1000] | `to_placeholder_b`、`from_placeholder_a` → (-9, 0, 0) / yaw 0 |

未列出的 `entranceId`（含 `default`）回退到目标图默认出生点。地图定义目前是内置常量（`Maps.java`），G2 不提供外部地图配置。

## SQLite 表结构

库文件默认 `java/server/data/pokeworld.db`（打开时设置 `PRAGMA journal_mode=WAL`、`foreign_keys=ON`、`busy_timeout=5000`；单连接、`Database` 方法 `synchronized`；启动时 `CREATE TABLE IF NOT EXISTS`）：

| 表 | 列 | 用途 |
| --- | --- | --- |
| `accounts` | `id INTEGER PK AUTOINCREMENT`, `username TEXT UNIQUE NOT NULL`, `password_hash TEXT NOT NULL`, `created_at INTEGER` | 账号（`created_at` 为 epoch 秒） |
| `characters` | `id INTEGER PK AUTOINCREMENT`, `account_id INTEGER NOT NULL REFERENCES accounts(id)`, `name TEXT NOT NULL`, `created_at INTEGER` | 角色；索引 `idx_characters_account(account_id)`；G2 每账号自动建 1 个角色 |
| `player_state` | `character_id INTEGER PK REFERENCES characters(id)`, `map_id TEXT`, `x REAL`, `y REAL`, `z REAL`, `yaw REAL`, `updated_at INTEGER` | 权威位置存档（epoch 秒） |
| `party` | `character_id`, `slot`, `species_id`, `level`, `moves_json`, `hp`, `status` | 预留（G2 不读写，表已建） |
| `inventory` | `character_id`, `item_id`, `count` | 预留 |
| `flags` | `character_id`, `key`, `value` | 预留 |
| `battle_sessions` | `id TEXT PK`（battleId `b-…`）, `character_id INTEGER NOT NULL REFERENCES characters(id)`, `state_json TEXT NOT NULL`, `updated_at INTEGER NOT NULL` | 活跃战斗快照（G3）：`state_json` 最小 JSON 含 `battleId/seed/mapId/kind/turn/p1/p2/lastTurn/lastState/lastSentSeq/pendingEvents/actions/captureAttempts/lastActionSeq/updatedAt`；每回合/每次捕获尝试/断线重连快照时更新；终局或 sidecar 丢失时删除；服务器启动时清空遗留行 |
| `battle_results` | `battle_id TEXT PK`, `character_id INTEGER NOT NULL REFERENCES characters(id)`, `result TEXT NOT NULL`, `reason TEXT`, `state_json TEXT NOT NULL`, `finished_at INTEGER NOT NULL` | 终局结果（G3）：`result` ∈ `win`/`lose`/`tie`/`run`/`capture`/`abandoned`（其他未知引擎结果落 `abandoned`），`reason` 记 `run`/`capture`/`battle_end`/`sidecar_lost` 等；索引 `idx_battle_results_character(character_id)`；`INSERT OR REPLACE` 保证同 battleId 不重复结算 |

密码哈希格式：`pbkdf2_sha256$<iterations>$<saltBase64>$<hashBase64>`，当前 `iterations=120000`、盐 16 字节、派生 256 位；校验用常量时间比较（`MessageDigest.isEqual`）。迭代次数写在哈希串里，便于以后提升参数。

## 已知限制

- **无 TLS**：`ws://` 明文，仅适合局域网/本机开发；不要暴露到公网。
- **战斗规则在 sidecar**：Java 端只做一个确定性兜底/捕获判定与协议编排；`javascript/showdown-sidecar` 尚未合并到本分支时，默认的 `battle.request` 会拿到 `BATTLE_UNAVAILABLE`（集成点即 `docs/usum/battle/sidecar-protocol.md` 的 JSON Lines 契约；测试用 `src/test/resources/fake-sidecar.js` 自洽通过）。`switch` 首版不支持（队伍无替补），`party`/`inventory`/`flags` 表仍为空壳，玩家默认队伍写死在 `BattleRules`。服务端不做命中/伤害数值计算、不做多角色 PV P 战斗、战斗中也未禁止玩家移动/聊天（由客户端体验决定）。
- **服务端重启不恢复战斗**：sidecar 为子进程，重启会清空遗留 `battle_sessions`，已进行的战斗丢失（已结束的结果保留在 `battle_results`）。
- **真实 sidecar 联调**：需要 Node（>=18，ESM），入口 `javascript/showdown-sidecar/src/sidecar.js`；可用 `--sidecar`/`--sidecar-dir` 指向其他路径。若 sidecar 的 `battle.state`/`battle.end` 字段名与 fake 不同，只需改 `BattleManager.buildStartFromState`/`buildEndState`（协议层不变）。
- **开发模式自动注册**：任何用户名+密码都能创建账号，无邮箱/验证码/管理员审批；角色名自动生成；无改密、删号、找回密码接口。
- **token 只签发不使用**：v1 没有 token 认证消息；`token`/`expiresAt` 不参与后续鉴权，重连必须 `auth.login`。会话级"已认证"只绑定在 WebSocket 连接上。
- **无生产部署安全加固**：无 Origin 校验、无连接数/IP 限速、无登录失败锁定、无审计日志、无指标/健康检查端点；错误消息可能回显部分输入（截断）。
- **限速粒度**：聊天按会话 5 条/2 秒；移动只做速度/边界校验（15 m/s + 0.5 m 宽限、单步 20 m），没有频率上限、没有碰撞/地形（y 仅范围校验）。
- **单进程单库**：SQLite 单连接串行写入，不支持多实例同时写同一库；人多时写库是瓶颈。
- **广播**：每次 enter/leave/map_change 给全图客户端发全量 `world.snapshot`，玩家很多时消息量 O(N²)；G2 占位地图规模可接受。
- **客户端约定**：`world.enter` 忽略 `entranceId`（始终按"同图存档位置 / 否则默认出生点"）；`world.map_change` 的 `entranceId` 必填，未知值回退默认出生点。
- **依赖下载**：构建需要能访问 Maven Central（或用 `HTTPS_PROXY`）；`services.gradle.org` 不可达，所以不用 Gradle。
- JDK 25 运行 sqlite-jdbc 会打印 native-access 警告（`--enable-native-access=ALL-UNNAMED` 可消除），不影响功能。
