# server — Java G3 局域网服务端（协议 v1 + 战斗 sidecar 接入）

`ws://` 明文 WebSocket + 文本 JSON 信封（`protocol/v1/schema.json`），JDK 自带 HTTP/WebSocket 之外零框架依赖，仅 SQLite JDBC 一个 jar。
不读取、不接收、不转发 ROM / 官方素材；客户端不保存权威存档，权威状态在本服务端 SQLite 中。
战斗由独立的 Node sidecar（`<repo>/javascript/showdown-sidecar/src/main.js`，stdio JSON 行协议）模拟，服务端经 `SidecarClient` 懒启动并按行调用（契约见 `docs/usum/battle/g3-contract.md`）。

## 构建

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1          # 只编译
powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Clean   # 清 build/ 后编译
powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Test    # 编译 + 跑 ServerTestMain（含 G2 + G3）
```

- JDK 查找顺序：`%JAVA_HOME%\bin` → `D:\DevTool\Android\Android Studio\jbr\bin` → PATH 上的 `javac/java`（源码级 `--release 17`，无模块、无 gradle）。
- 产物：`build\classes`（主代码）、`build\test-classes`（测试）、`build\classpath.txt`、`build\test-classpath.txt`。`build.ps1` 自动编译 `src\main\java`、`src\test\java` 下全部 `.java`，新类无需改脚本。
- 依赖：`libs\sqlite-jdbc-3.46.1.3.jar`（唯一第三方 jar）。`git check-ignore java/server/libs/sqlite-jdbc-3.46.1.3.jar` 退出码 1（未被忽略，根 `.gitignore` 有 `!java/server/libs/sqlite-jdbc-*.jar` 例外；本目录 `.gitignore` 只忽略 `build/` 与 `data/`）。
- 运行期需要 Node（v26.15.1 已验证；默认命令 `node`，可用 `--node` 覆盖）。**只有真正触发/进行战斗时才会 spawn sidecar**，无战斗的 G2 场景不依赖 Node。

## 运行

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File run.ps1 -Port 7777 -Database build\data\pokeworld.db -Maps area_3070,area_3080
```

`run.ps1` 参数：`-Port`（默认 7777）、`-Database`（注意：不能写 `-Db`，与 powershell.exe 的 `-Debug` 别名冲突）（默认 `build\data\pokeworld.db`，相对 server 目录）、`-Maps`（默认 `area_3070`，逗号分隔，第一个为默认地图）。`build\classes` 不存在时脚本会先自动编译一次，然后以 `-Dpw.server.dir=<server 目录>` 启动 `pokeworld.server.Main`。`run.ps1` 未透传 G3 新参数；需要时直接：

```powershell
java -cp "build\classes;libs\sqlite-jdbc-3.46.1.3.jar" pokeworld.server.Main `
  --port 7777 --db build\data\pokeworld.db --maps area_3070,area_3080 `
  --encounter-steps 8 --encounter-species rattata --encounter-level 3 `
  --battle-seed 20261226 --starter-species pikachu --starter-level 5 `
  --sidecar D:\Code\pokeworld\javascript\showdown-sidecar\src\main.js
```

### `Main` 参数（全部可选；未知参数/越界值 → stderr + 退出码 2）

| 参数 | 默认 | 说明 |
|---|---|---|
| `--port <n>` | 7777 | 监听端口 1..65535（0 表示随机端口，供测试） |
| `--db <path>` | `<serverDir>/build/data/pokeworld.db` | SQLite 文件；相对路径相对 serverDir |
| `--maps <a,b>` | `area_3070` | 地图注册表，逗号分隔，第一个为默认地图 |
| `--encounter-steps <n>` | 8 | 每条被接受并广播的 `player.move` 计 1 步；达到阈值开战并清零；`0` 关闭遇敌 |
| `--encounter-species <id>` | `rattata` | 野生宝可梦物种 id（`^[a-z0-9][a-z0-9-]{0,31}$`） |
| `--encounter-level <n>` | 3 | 野生等级 1..100 |
| `--battle-seed <n>` | 20261226 | 种子基数，`seed = [n, n+1, n+2, n+3]`（n ≥ 0） |
| `--starter-species <id>` | `pikachu` | 空队伍时懒建 starter 的物种 id |
| `--starter-level <n>` | 5 | starter 等级 1..100 |
| `--node <path>` | `node` | sidecar 用的 Node 可执行文件 |
| `--sidecar <path>` | `<repo>/javascript/showdown-sidecar/src/main.js` | sidecar 入口脚本；`<repo>` 解析：`-Dpw.repo.dir` → 环境变量 `PW_REPO_DIR` → 从 serverDir/代码位置向上找同时含 `java/server` 与 `javascript` 的目录 → `serverDir\..\..` |
| `--help`, `-h` | — | 打印帮助 |

DB 路径解析：绝对路径原样使用；相对路径相对 `serverDir`（`-Dpw.server.dir` → 环境变量 `PW_SERVER_DIR` → 当前工作目录，依次回退）。
启动成功打印：`POKEWORLD SERVER listening on ws://0.0.0.0:<port> db=<绝对路径>`；启动时若 `battle_sessions` 有 `ended_at IS NULL` 的遗留战斗会标记为放弃并打印行数。Ctrl+C 触发 shutdown hook（关闭监听与 DB、向 sidecar 发 `shutdown` 或杀进程）。

## 战斗接入（G3，按契约 4/5 节）

### 遇敌与开战

1. 每条被接受并已广播的 `player.move` → 该角色步数 +1（被 `STALE_SEQ`/`MOVE_REJECTED`/`BATTLE_ACTIVE` 拒绝的不计）。遇敌判定在广播之后执行，不阻塞广播。
2. 步数达 `--encounter-steps` 且无进行中战斗 → 清零并开战：空队伍时调 sidecar `dex` 取 starter 的 `maxHp` 懒建 party 槽 0；`party` 槽 0 `hp = max_hp` 回满；`battleId = "b-" + 8 位小写 hex`；`seed = [base, base+1, base+2, base+3]`；调 sidecar `start`；写 `battle_sessions`（`state` 为快照 `{turn, turns?, self, opponent, caught?, seq, seed, balls}`）；给该角色连接发 `battle.start`；把 start 返回的 events 发成 `battle.event` 并写 `battle_log`。
3. 开战失败（sidecar 缺 Node/脚本不存在/超时/错误）→ 该 `player.move` 回 `error SIDECAR_UNAVAILABLE`（`refId` 回显），不保留内存战斗，写日志 `[battle] 遇敌开战失败…`。

### `battle.start`（s→c）

```json
{"battleId":"b-1a2b3c4d","kind":"wild",
 "self":{"speciesId":"pikachu","level":5,"hp":20,"maxHp":20,"status":null,
         "moves":[{"id":"thundershock","name":"Thunder Shock","type":"electric","category":"special","power":40,"accuracy":100,"pp":30,"maxpp":30}]},
 "opponent":{"speciesId":"rattata","level":3,"hp":13,"maxHp":13,"status":null},
 "turn":1,"resume":false,"lastSeq":-1,"balls":{"pokeball":10}}
```

- `self` 的 `speciesId/level/hp/maxHp` 取自 party 槽 0，`moves/status` 取自 sidecar `state.self`；`opponent` 无 `moves`；`balls` 只含数量 > 0 的球，顺序 `pokeball, greatball, ultraball, masterball`。
- 断线重连后补发的 `battle.start` 同形，`resume:true`、`lastSeq` = 已发最大 seq、`self/opponent/turn` 取当前 state（**不重发旧事件、不重复扣球/回写**）。

### `battle.action`（c→s）

`{"battleId","action":"move|item|run","moveId"?,"itemId"?}`

| 检查 | 错误码 |
|---|---|
| 未认证 | `NOT_AUTHENTICATED` |
| `battleId`/`action` 缺失或类型错；`moveId`/`itemId` 出现但非 1..32 字符串 | `BAD_REQUEST` |
| 限速：每连接 10 s 内 > 20 条 | `RATE_LIMITED` |
| 无进行中战斗或 `battleId` 不等于当前战斗 | `BATTLE_NOT_FOUND` |
| `move`：`moveId` 不在 sidecar 当前 `state.self.moves` 或 `pp <= 0` | `BATTLE_ACTION_INVALID` |
| `item`：`itemId` 非 4 种球之一，或背包数量 ≤ 0 | `BATTLE_ACTION_INVALID` |
| 其它 `action`（`switch`…） | `BATTLE_ACTION_INVALID` |
| sidecar 超时/进程崩溃/非 `ACTION_INVALID` 错误 | `SIDECAR_UNAVAILABLE`（放弃当前战斗：`battle_sessions.ended_at=now`、清内存） |

- **客户端 payload 中的任何数值/额外字段（hp、damage、pp、crit…）都被忽略，不转发 sidecar**；只转发 `{battleId, action, moveId|itemId}`，结果以 sidecar 为准。
- `item` 先扣背包球数 1 个（最低 0，行保留），再调 sidecar；sidecar 返回 `ACTION_INVALID` → `BATTLE_ACTION_INVALID`（战斗保留、球不退）。
- 成功：`events` 依次发 `battle.event {battleId, seq, event}`（seq 整场从 0 单调递增，重连不重置）并写 `battle_log`；更新 `battle_sessions.state`。
- `end` 非空：发 `battle.end {battleId, result, state}`；`party` 槽 0 `hp = end.state.self.hp`（0 写 0，下一场开战前再回满）；`end.state.caught` 非空且队伍 < 6 → 入队下一空槽；`battle_sessions.ended_at = now`、`state` 落 end.state 快照；清进行中战斗引用。
- 战斗中的 `player.move` / `world.map_change`（已认证）→ `error BATTLE_ACTIVE`（不广播、不改位置/地图、不计步）。
- 断线不结算；重连 `auth.login` → `world.enter` → `world.snapshot` 之后补发 resume `battle.start`。服务端重启时遗留未结束战斗被放弃（不再能 resume）。

## 参数与限制（常量见 `ServerConfig.java`）

| 项 | 值 |
|---|---|
| 默认端口 | 7777 |
| 默认地图 / 出生点 | `area_3070` → x=0.0471, y=2.55, z=-0.0617, yaw=0（未知地图出生点回退 0,0,0,0） |
| 单条 WebSocket 消息上限 | 16 KiB（超出关闭 1009） |
| 登录 | username 1..32 字符、password 1..128 字符；PBKDF2-HMAC-SHA256，16 字节随机盐，120000 轮，32 字节哈希，常量时间比较；库里不存明文 |
| 令牌 | 64 位十六进制随机串，仅内存，重启失效（重连需重新 `auth.login`） |
| `player.move` 速度校验 | 单步位移 ≤ 12.0 m/s × max(dt, 0.05 s) + 1.0 m（相对上次被接受的位置与服务端时间），超出 → `MOVE_REJECTED`，不更新不广播 |
| 坐标范围 | 有限数，\|x\|,\|y\|,\|z\| ≤ 5000 |
| seq | 必须 ≥ 已接受的最大 seq，否则 `STALE_SEQ` |
| 存档写节流 | 最多每角色每 500 ms 写一次 `player_state`；断线、切图、停服时强制落盘 |
| 聊天 | trim 后 1..200 字符；每连接 10 s 窗口内最多 5 条，第 6 条 → `RATE_LIMITED` |
| 初始球 | 首次登录（已认证角色）时若背包无任何球 → 插 `pokeball × 10`；已有球行永不覆盖/不重复发；球行数量减到 0 后保留行（不会再次触发首登补发） |
| 战斗 sidecar 超时 | 单请求 5000 ms（`SIDECAR_TIMEOUT_MS`）；超时/崩溃杀进程并 `SIDECAR_UNAVAILABLE`，下次调用重拉起 |
| `battle.action` 限速 | 每连接 10 s 内最多 20 条（`BATTLE_MAX_ACTIONS=20`, `BATTLE_ACTION_WINDOW_MS=10000`），第 21 条 → `RATE_LIMITED` |
| 队伍上限 | 6（`PARTY_MAX`）；满了捕获只在 `battle.end.state.caught` 里返回 |
| 球 id | `pokeball, greatball, ultraball, masterball`（顺序即 `balls` 顺序） |

错误码：`AUTH_FAILED`、`BAD_REQUEST`、`BAD_ENVELOPE`、`BAD_JSON`、`NOT_AUTHENTICATED`、`UNKNOWN_MAP`、`STALE_SEQ`、`MOVE_REJECTED`、`RATE_LIMITED`、`UNKNOWN_TYPE`、`BATTLE_NOT_FOUND`、`BATTLE_ACTION_INVALID`、`BATTLE_ACTIVE`、`SIDECAR_UNAVAILABLE`。

## 数据库（`Db.java`）

- G2 既有表：`accounts`、`characters`、`player_state`、`party(id, character_id, slot, species_id, level, hp, max_hp, UNIQUE(character_id, slot))`、`inventory(id, character_id, item_id, count, UNIQUE(character_id, item_id))`、`flags`、`battle_sessions(id TEXT PK, character_id, state, started_at, ended_at)`。
- G3 新表（`CREATE TABLE IF NOT EXISTS`）：`battle_log(battle_id TEXT NOT NULL, seq INTEGER NOT NULL, at INTEGER NOT NULL, event TEXT NOT NULL, PRIMARY KEY(battle_id, seq))`。
- `battle_sessions.state` 为快照 JSON：`{turn, turns?, self, opponent, caught?, seq, seed, balls}`（`seq` = 已发最大 seq；`balls` 只含 >0）。
- 写库顺序：`battle.event`/`battle.end` 帧先发给客户端，随后同步写库（同一次处理内完成，无异步队列）。
- `party.species_id` 列为 INTEGER 亲和（G2 schema），SQLite 允许存文本物种 id，服务端以 `getString` 读取。

## 测试

`build.ps1 -Test` 编译并运行 `pokeworld.server.ServerTestMain`（进程内起真实服务端 + 临时 SQLite 文件 + JDK `HttpClient` WebSocket 客户端，随机端口）。输出逐条 `PASS <name>`，结尾 `SUMMARY pass=N fail=M`；全部通过退出码 0，否则 1。
当前：**144 项全部通过**（G2 原有 52 项 + G3 新增 92 项，均为真实 WS 客户端端到端）。

- G2 用例：`docs/usum/qa/g2-server.md`；G3 用例：`docs/usum/qa/g3-server.md`。
- G3 测试（`BattleTestSuite`）需要 `node` 在 PATH 上运行 `src/test/resources/mock-sidecar.js`；无 Node 时打印 `NOTE` 并跳过 G3（不计失败），G2 52 项照常运行。
- 测试临时库：`%TEMP%\pokeworld-g2-test-*.db`、`%TEMP%\pokeworld-g3-test-*.db`、`%TEMP%\pokeworld-g3-bad-*.db`，结束自动删除。`--sidecar` 指向不存在脚本的用例会打印预期的 `[sidecar] Error: Cannot find module …`。
- 测试用 mock sidecar 规则见 `docs/usum/qa/g3-server.md` §6；真实 sidecar 交付后用 `--sidecar <repo>/javascript/showdown-sidecar/src/main.js` 替换即可联调。

## 源码结构

| 文件（`src/main/java/pokeworld/server/`） | 职责 |
|---|---|
| `Main.java` | 参数解析（G2 + G3 新参数）、启动/关闭、`startServer(ServerConfig)` 与 `startServer(port, dbPath, maps)` 供测试进程内调用；`Server` 提供 `port()` / `close()` |
| `ServerConfig.java` | 地图注册表、默认出生点、限速/帧长/速度常量、G3 战斗默认值与 `BattleOptions`、`repoDir()`/`defaultSidecarScript()` |
| `WsServer.java` | `ServerSocket` + RFC6455 握手、掩码解帧/组帧、分片、ping/pong/close、16 KiB 上限、每连接一线程、按连接的发送队列、广播助手 |
| `Json.java` | 最小 JSON 解析/序列化（对象保持插入顺序，数字为 long/double，拒绝畸形 JSON，null 值与缺失键区分） |
| `Db.java` | SQLite 建表/升级兜底；账号/角色/`player_state`/`party`/`inventory`/`battle_sessions`/`battle_log` 读写辅助；synchronized |
| `GameHub.java` | 在线会话表、地图房间、登录/进入/移动/切图/聊天/断线逻辑、快照广播、限速窗口、节流落盘；持有 `SidecarClient`/`BattleService`，登录发初始球、进入地图补发 resume、移动后遇敌、启动放弃遗留战斗、停服关 sidecar |
| `BattleService.java` | 遇敌计数、开战/行动/结束/放弃、`battle.*` 组帧与落库、party 写回与捕获入队、resume、action 限速 |
| `SidecarClient.java` | Node sidecar 进程管理与 stdio JSON 行协议（懒启动、id 关联、5000 ms 超时、崩溃重拉起、stderr 透传 `[sidecar] `、关闭钩子 shutdown） |
| `ProtocolHandler.java` | 单连接读循环：解析信封与分发、校验字段、`battle.action`、战斗中移动/切图拒绝、错误回复（带 `refId`） |
| `src/test/java/pokeworld/server/ServerTestMain.java` | G2 端到端测试（52 项）+ 调用 `BattleTestSuite` |
| `src/test/java/pokeworld/server/BattleTestSuite.java` | G3 端到端测试（92 项） |
| `src/test/resources/mock-sidecar.js` | 测试/冒烟用 mock sidecar（Node） |

## 尚未做 / 已知限制

明文 `ws://`（无 TLS、无 wss）；token 不持久化；除速度/seq/坐标范围外无更强反作弊；无好友/组队/交易；聊天无历史与持久化；`flags` 仍仅建表未接入协议。
战斗：单人对野生宝可梦（无 PvP/训练家对战）；`switch` 不支持（`BATTLE_ACTION_INVALID`）；战斗中断线不结算但服务端重启会放弃（`ended_at=now`，不可 resume）；sidecar 不可用时放弃当前战斗，退球不返还；`party` 槽 0 为唯一出战位，捕获入队仅按空槽追加；GDScript 客户端 `battle.*` 接入/UI 不在此仓库模块；真实 sidecar 联调待 sidecar 交付（本机测试用 mock）。
