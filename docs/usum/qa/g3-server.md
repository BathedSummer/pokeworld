# G3 Server（Java 服务端战斗接入）— QA 证据记录

归属：Server（Java）。范围：`java/server/**`、本文件。契约：`docs/usum/battle/g3-contract.md`（Lead 定稿，2026-12-26 当前内容）。
未改动：`javascript/`、`data/`、`gdscript/`、`protocol/`、`CHANGELOG`、根 `.gitignore`、`addons/`、`project.godot`；未 commit/push。

## 1. 交付内容

| 文件（`java/server/` 下，除注明外均在 `src/main/java/pokeworld/server/`） | 职责 |
|---|---|
| `SidecarClient.java`（新） | 懒启动 sidecar：`ProcessBuilder(cfg.node(), cfg.sidecarScript())`，cwd=仓库根；stdin/stdout 行 JSON，`id`（`r-N`）关联；单请求超时 5000 ms；超时/进程退出 → 杀进程并抛 `SidecarException(unavailable)`，下次调用重拉起；`ok:false` → `SidecarException(code, message, false)` 不杀进程；stderr 逐行打印 `[sidecar] <line>`；同进程内多线程调用串行化（`synchronized call`）；`close()` 发 `shutdown` 等 ≤1 s 后销毁。**只有真正需要战斗时才 spawn**（G2 测试不依赖 Node）。 |
| `BattleService.java`（新） | 遇敌计数（`Map<characterId,Integer> steps`）、开战/行动/结束/放弃、`battle.start`/`battle.event`/`battle.end` 组帧、`battle_log` 与 `battle_sessions` 落库、party 写回与捕获入队、断线重连 `sendResume`、`battle.action` 限速（20 条 / 10 s 滑动窗口 → `RATE_LIMITED`）。 |
| `ServerConfig.java`（改） | 常量：`DEFAULT_ENCOUNTER_STEPS=8`、`DEFAULT_ENCOUNTER_SPECIES="rattata"`、`DEFAULT_ENCOUNTER_LEVEL=3`、`DEFAULT_BATTLE_SEED=20261226`、`DEFAULT_STARTER_SPECIES="pikachu"`、`DEFAULT_STARTER_LEVEL=5`、`DEFAULT_NODE="node"`、`SIDECAR_SCRIPT_RELATIVE="javascript/showdown-sidecar/src/main.js"`、`SIDECAR_TIMEOUT_MS=5000`、`BALL_IDS=[pokeball,greatball,ultraball,masterball]`、`STARTER_BALLS=10`、`PARTY_MAX=6`、`BATTLE_MAX_ACTIONS=20`、`BATTLE_ACTION_WINDOW_MS=10000`。新增 `BattleOptions`（可变字段：encounterSteps/encounterSpecies/encounterLevel/battleSeed/starterSpecies/starterLevel/node/sidecarScript）、`repoDir()`（`-Dpw.repo.dir` → `PW_REPO_DIR` → 从 serverDir / 代码源位置向上找同时含 `java/server` 与 `javascript` 的目录 → 回退 `serverDir/../..`）、`defaultSidecarScript()`；构造时校验（等级 1..100、物种 id `^[a-z0-9][a-z0-9-]{0,31}$`、seed ≥ 0、steps ≥ 0、node 非空），非法抛 `IllegalArgumentException` → CLI 退出码 2。 |
| `Main.java`（改） | 新参数 `--encounter-steps --encounter-species --encounter-level --battle-seed --starter-species --starter-level --node --sidecar`（全部可选）；`--help` 更新；未知参数仍报错退出 2。新增 `startServer(ServerConfig)`，保留 `startServer(port, dbPath, maps)` 重载（G2 测试不变）。 |
| `Db.java`（改） | 新表 `battle_log(battle_id TEXT NOT NULL, seq INTEGER NOT NULL, at INTEGER NOT NULL, event TEXT NOT NULL, PRIMARY KEY(battle_id, seq))`（`CREATE TABLE IF NOT EXISTS`）。新方法：`partySlot0/listParty/addPartyMember/partyCount/healPartySlot0/updatePartySlot0Hp/ballCounts/ballCount/ensureStarterBalls/consumeBall/insertBattleSession/updateBattleSessionState/endBattleSession/insertBattleLog/abandonOpenBattles`。既有表结构未改（`party.species_id` 为 INTEGER 亲和，SQLite 允许存文本物种 id，读取用 `getString`）。 |
| `GameHub.java`（改） | 构造 `SidecarClient` + `BattleService`；启动时 `db.abandonOpenBattles(now)` 放弃遗留未结束战斗（打印 `[server] 启动时放弃未结束战斗 N 场`）；`auth.login` 成功后 `db.ensureStarterBalls(characterId, 10)`（仅当 4 种球都无行时插 `pokeball × 10`，已有行绝不覆盖/不重复发）；`world.enter` 的 `sendSnapshot` 之后调用 `battles.sendResume(s)`；`applyMove` 广播之后（不卡广播）返回 `battles.onMoveAccepted(s)`；`shutdown` 先 `battles.onShutdown()` 再 `sidecar.close()`；`onClose` 不结算战斗。 |
| `ProtocolHandler.java`（改） | 新增 `battle.action` 分支；`player.move` / `world.map_change` 在认证后先检查进行中战斗 → `BATTLE_ACTIVE`（不广播、不改状态、不推进 seq）；`player.move` 的 `SIDECAR_UNAVAILABLE` 码回 `error`；`battle.action` 形状校验（`battleId` 1..64 字符、`action` 非空、`moveId`/`itemId` 若出现必须为 1..32 字符串，否则 `BAD_REQUEST`）；**payload 里其它字段（hp/damage/maxHp/pp/crit…）一概不读取**。错误信封沿用既有 `error {code,message,refId}`。 |
| `src/test/java/pokeworld/server/BattleTestSuite.java`（新） | G3 端到端测试（92 项），真实 server + 真实 WebSocket 客户端（复用 `ServerTestMain.Client`）+ 临时 SQLite（`%TEMP%\pokeworld-g3-test-*.db`）+ mock sidecar。无 Node 时打印 `NOTE` 并跳过（不计失败）。 |
| `src/test/java/pokeworld/server/ServerTestMain.java`（改） | G2 的 finally 之后调用 `BattleTestSuite.run()`，把 `pass/fail` 累加进 `SUMMARY pass=N fail=M`。G2 自身 52 项未改。 |
| `src/test/resources/mock-sidecar.js`（新） | Node 写的按契约最小 mock sidecar（`ping/dex/start/action/stop/shutdown`），只用于协议测试与 CLI 冒烟；规则见 §6。 |
| `README.md`（改） | 参数表、G3 协议、错误码、DB、测试、限制。 |
| `build.ps1` / `run.ps1` | 未改（`build.ps1` 自动编译 `src/main/java`、`src/test/java` 全部 `.java`）。 |

## 2. 行为（按契约 4、5 节）

### 2.1 遇敌与开战

- 每条**被接受并已广播**的 `player.move` → 该角色步数 +1（只在有进行中战斗时被拒之前的移动才计数；被 `STALE_SEQ`/`MOVE_REJECTED` 拒绝的不计）。`--encounter-steps 0` 关闭（不计数、不遇敌）。
- 步数达到阈值且**无**进行中战斗 → 步数清零并开战：
  1. party 槽 0 不存在（空队伍）→ `sidecar dex {speciesId: starter-species, level: starter-level}` 取 `maxHp` → `INSERT party(slot 0, species_id=starter, level=starter-level, hp=maxHp, max_hp=maxHp)`；已有槽 0 时不动 species/level/max_hp。
  2. `UPDATE party SET hp = max_hp WHERE character_id=? AND slot=0`（开战前回满）。
  3. `battleId = "b-" + 4 字节随机小写 hex`；`seed = [battle-seed, +1, +2, +3]`。
  4. `sidecar start {battleId, seed, self:{speciesId, level}, opponent:{speciesId: encounter-species, level: encounter-level}}`。
  5. `battle_sessions` 插入快照（`state` = `{turn, turns?, self, opponent, caught?, seq, seed, balls}`，`started_at=now, ended_at=NULL`）。
  6. 发 `battle.start {battleId, kind:"wild", self:{speciesId,level,hp,maxHp,status,moves}, opponent:{speciesId,level,hp,maxHp,status}, turn, resume:false, lastSeq:-1, balls:{...>0 的球，按 items 顺序}}`；`self` 的 hp/level/species 取自 party 槽 0，moves/status 取自 sidecar `state.self`；`opponent` 不带 moves。
  7. start 返回的 `events` 逐条发 `battle.event`（seq 0..）并写 `battle_log`；若 start 的 `end` 非空则直接走结束流程（正常为 null）。
  8. 事件发完后把 `battle_sessions.state` 更新为最新快照（seq 反映已发最大 seq）。
- 开战失败：`dex`/`start` 超时、进程退出、sidecar 返回错误 → 该 `player.move` 回 `error SIDECAR_UNAVAILABLE`（`refId` = 移动消息 id），不建 `battle_sessions` 行（若已建则标 ended_at），不保留内存战斗，日志 `[battle] 遇敌开战失败…`；party 懒建的回满仍保留。

### 2.2 `battle.action`（c→s）

`{battleId, action, moveId?, itemId?}`；必须已认证（否则 `NOT_AUTHENTICATED`）。

| 检查 | 失败错误码 |
|---|---|
| 限速：每连接 10 s 内 ≤ 20 条 | `RATE_LIMITED` |
| 无进行中战斗，或 `battleId != 当前战斗` | `BATTLE_NOT_FOUND` |
| `action="move"`：`moveId` 必须在 sidecar `state.self.moves` 中且 `pp > 0` | `BATTLE_ACTION_INVALID` |
| `action="item"`：`itemId` 必须是 4 种球之一、背包数量 > 0 | `BATTLE_ACTION_INVALID` |
| `action="run"`：合法 | — |
| 其它 `action`（`switch` 等） | `BATTLE_ACTION_INVALID` |
| `battleId`/`action` 缺失或类型错 | `BAD_REQUEST` |

- **客户端 payload 的任何数值/额外字段（hp、damage、maxHp、pp、crit…）都被忽略，不进入 `BattleService.action`，绝不转发 sidecar**；只组装 `{battleId, action, moveId|itemId}`。
- `item` 先 `db.consumeBall(characterId, itemId)`（1 个/次，最低 0；行保留），再调 sidecar；契约 5.2 要求先扣，故 sidecar 失败/不可用时不退球。
- sidecar 返回 `ACTION_INVALID` → `BATTLE_ACTION_INVALID`（战斗保留）；其它 sidecar 错误/超时/进程退出 → 放弃战斗（`battle_sessions.ended_at=now`、清内存引用、日志）→ `SIDECAR_UNAVAILABLE`。
- 成功：`events` 依次发 `battle.event {battleId, seq, event}`（seq 整场递增、重连不重置）并写 `battle_log`；`battle_sessions.state` 更新为最新快照。
- `end` 非空：在事件后发 `battle.end {battleId, result, state: end.state}` → `party` 槽 0 `hp = end.state.self.hp`（0 也写 0，下一场开战前再回满；`max_hp` 不变）→ 若 `end.state.caught` 非空且队伍 < 6 则 `INSERT party` 下一个空槽（species_id/level/hp/max_hp 取自 caught）→ `battle_sessions` `state=快照(含 end.state), ended_at=now` → 清内存战斗引用。队伍已满时仅在 `battle.end.state.caught` 里返回（日志记录）。
- 顺序注意：`battle.event`/`battle.end` 帧先发出、随后写库（同一次移动/行动处理内同步完成，毫秒级）；测试侧对"收帧后读库"的断言用轮询等待。

### 2.3 战斗中移动/切图

`player.move` / `world.map_change` 已认证后在限速/速度/seq 校验之前检查进行中战斗 → `error BATTLE_ACTIVE {refId}`；不广播、不更新位置/地图、不推进步数。战斗结束后自动恢复。

### 2.4 断线重连与服务端重启

- 连接断开（含 `onClose`）**不结算战斗**：内存战斗、sidecar 内战斗、`battle_sessions` 行（`ended_at IS NULL`）、`battle_log` 全部保留；下一次 `battle.action` 只要是由该角色新连接发出且 `battleId` 匹配即可继续。
- 该角色重新 `auth.login` → `world.enter` → 收 `world.snapshot` 后，服务端紧接着补发一帧 `battle.start`：`resume:true`，`lastSeq = 已发最大 seq`（`nextSeq-1`），`self`/`opponent`/`turn` 取当前 state（含 sidecar 里的 pp/status/HP），`balls` 为当前背包。**不重发旧事件、不重新扣球、不重新回满/回写**。若续战中 `battle.action` 的 `battleId` 不等于当前战斗 → `BATTLE_NOT_FOUND`。
- 服务端重启：启动时 `UPDATE battle_sessions SET ended_at=now WHERE ended_at IS NULL`（放弃），内存无战斗；客户端重连后不会收到 `battle.start`（战斗消失在服务端与 sidecar），可继续走动/触发新的遇敌。`battle_log` 保留历史。

## 3. 线上协议形态

- `battle.start`（s→c，同契约 4.1；resume 帧同形，`resume:true`，`lastSeq>=0`）
  `{"battleId":"b-xxxxxxxx","kind":"wild","self":{"speciesId":"pikachu","level":5,"hp":20,"maxHp":20,"status":null,"moves":[{"id","name","type","category","power","accuracy","pp","maxpp",...}]},"opponent":{"speciesId":"rattata","level":3,"hp":13,"maxHp":13,"status":null},"turn":1,"resume":false,"lastSeq":-1,"balls":{"pokeball":10}}`
- `battle.event` `{"battleId","seq","event":{...sidecar event 原样...}}`
- `battle.end` `{"battleId","result":"win|lose|run|capture","state":{...end.state 原样...}}`
- `battle.action` c→s `{"battleId","action","moveId"?,"itemId"?}`（多余字段忽略）。

## 4. 错误码（G3 新增）

`BATTLE_NOT_FOUND`、`BATTLE_ACTION_INVALID`、`BATTLE_ACTIVE`、`SIDECAR_UNAVAILABLE`（另有 `RATE_LIMITED`、`BAD_REQUEST`、`NOT_AUTHENTICATED` 沿用）。均走既有 `error {code,message,refId}` 信封。

## 5. 构建与测试

### 5.1 命令与结果

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\java\server\build.ps1 -Clean -Test
```

实际输出（节选）：

```
cleaned build outputs.
BUILD OK
  main classes : D:\Code\pokeworld\java\server\build\classes
  test classes : D:\Code\pokeworld\java\server\build\test-classes
  classpath    : D:\Code\pokeworld\java\server\build\classes;D:\Code\pokeworld\java\server\libs\sqlite-jdbc-3.46.1.3.jar
...（逐条 PASS，共 144 行）
[sidecar] Error: Cannot find module 'C:\Users\1\AppData\Local\Temp\pokeworld-no-such-sidecar-*.js'
SUMMARY pass=144 fail=0
TEST EXIT CODE: 0
```

- **144 项全部 PASS，0 FAIL，退出码 0**：G2 原有 **52** 项全过 + G3 新增 **92** 项。`-Xlint:all` 无警告。测试退出码 0。
- 测试用真实 HTTP/WebSocket（JDK `HttpClient`）客户端 + 进程内 `Main.startServer(...)` + 临时 SQLite；mock sidecar 由测试用 `node` 拉起（临时目录里不存在的脚本路径用于验证 `SIDECAR_UNAVAILABLE`，其 `[sidecar] Error: Cannot find module…` 是预期的 stderr 透传）。
- 无 Node 时：`BattleTestSuite` 打印 `NOTE: node 不可用，跳过 G3 战斗测试` 并以 0/0 返回（G2 52 项仍运行），不会让 G2 失败。

### 5.2 G3 用例清单（92 项，`PASS g3.*`）

| 组 | 断言要点 |
|---|---|
| `g3.mock_sidecar_present`、`g3.red.*`、`g3.blue.*`、`g3.yellow.*`、`g3.red_after_restart.*` | mock 存在；登录/进入（`auth.ok`、`world.snapshot`） |
| `g3.starter_balls.granted_10`、`g3.starter.lazy_created_party_slot0`、`g3.battle_sessions.open_row`、`g3.battle_sessions.state_shape` | 首登发 `pokeball×10`；首次遇敌懒建 party 槽 0（pikachu L5 hp20/max20）；`battle_sessions` 行 `ended_at IS NULL`、`started_at>0`、state 含 `seed=[20261226,20261227,20261228,20261229]`、`seq` 与 `turn`/`self`/`opponent`/`balls` |
| `g3.encounter.battle_start_received`、`g3.battle_start.battle_id_format`、`g3.battle_start.header`、`g3.battle_start.self_pikachu_moves`、`g3.battle_start.opponent_rattata`、`g3.battle_start.balls`、`g3.battle_start.events_seq_0_2`、`g3.encounter.blue_battle_start` | steps=1 时一次被接受的 move 触发；`battleId` 匹配 `^b-[0-9a-f]{8}$`；`kind=wild`、`resume=false`、`lastSeq=-1`、`turn=1`；`self`=pikachu L5 20/20 status null moves=[growl,tailwhip,thundershock]（含 power/accuracy/pp/maxpp）；`opponent`=rattata L3 13/13 status null 且**无 moves 键**；`balls={pokeball:10}`（size 1）；初始事件 seq 0,1,2 = switch,switch,turn |
| `g3.move.seq_3_7`、`g3.move.events_values`、`g3.move.opponent_counter`、`g3.extras.*` | 第一发 thundershock → seq 3..7 = move,damage,move,damage,turn；damage 事件 `amount=5,hp=8,maxHp=13`；反击 `amount=2,hp=18`；客户端夹带 `damage:999,hp:1,maxHp:1,opponentHp:0,target:0,slot:0,crit:true,amount:999,pp:0` 时：不提前结束、事件自增字段与不带时**逐字一致**（`sameEventJson`）、damage 仍为 5/hp 8 |
| `g3.capture.*` | masterball 必中：seq 8,9 = ball(shakes3,caught=true),capture；`battle.end result=capture`、`caught={rattata,3,hp:8,maxHp:13}`、`self.hp=18`；party 槽 1 = rattata L3 8/13、槽 0 hp=18、共 2 只；masterball 0、pokeball 10；session `ended_at!=NULL` 且 state.seq=9；`battle_log` 10 行 seq 0..9，seq9=capture、seq0=switch |
| `g3.battle_active.*` | 战斗中 `player.move` → `BATTLE_ACTIVE`（`refId` 回显）、对方 350 ms 内无 `player.move`；`world.map_change` → `BATTLE_ACTIVE`、对方无 `world.snapshot`、地图人数不变 |
| `g3.action.wrong_battle_id`、`switch_invalid`、`unknown_move_invalid`、`move_without_move_id_invalid`、`non_ball_item_invalid`、`ball_not_owned_invalid`、`missing_battle_id_bad_request`、`missing_action_bad_request`、`invalid_no_events_no_deduction`、`unauthenticated` | `BATTLE_NOT_FOUND`；`switch`/未知招式/缺 moveId/非球道具/未拥有的 greatball → `BATTLE_ACTION_INVALID`；缺 battleId/action → `BAD_REQUEST`；这些请求不产生事件、不扣球、不写日志（log 仍 8 行）；未认证 → `NOT_AUTHENTICATED` |
| `g3.move.t1_seq_8_12`、`g3.move.t2_seq_13_16_win_events`、`g3.defeat.*`、`g3.action.after_end_not_found` | 第二发 thundershock → seq 8..12（turn=3 事件段，opp hp 3、self hp 16）；第三发 → seq 13..16 = move,damage(amount 3,hp 0),faint,end；`battle.end result=win turn=3 self.hp=16 opponent.hp=0 caught=null`；party 槽 0 hp=16 maxHp=20；session 关闭且 state `turn=3, seq=16, seed, balls.pokeball=10, self.hp=16`；`battle_log` **17 行、seq 0..16 连续**、seq16=end、seq12=turn；结束时再用旧 battleId → `BATTLE_NOT_FOUND` |
| `g3.next_battle.new_id_and_healed`、`g3.capture2.*` | 结束后再移动 → 新 battleId、开战前回满 hp=20；masterball 捕获 → 事件 seq 3,4；`battle.end.state.caught.hp=13`；入队槽 1（rattata）：槽 0 hp 20、两队共 2 只；log 5 行 seq 0..4 |
| `g3.pokeball_fail.*`、`g3.pokeball_success.*` | 满血 pokeball 失败：事件 seq 3..6 = ball,move,damage,turn（caught=false、self hp 18）、无 `battle.end`、pokeball 10→9；后续两发 thundershock seq 7..11（hp 16）、seq 12..16（opp hp 3、self hp 14）；半血 pokeball 成功：seq 17,18 = ball,capture；`battle.end result=capture` 且 `caught.hp=3,maxHp=13,self.hp=14`；party 槽 2 = rattata L3 hp 3、槽 0 hp 14、pokeball=8；`battle_log` **19 行 seq 0..18** |
| `g3.run.*` | run：seq 3 = run 事件 + `battle.end result=run`（self.hp 20、caught=null）；party 槽 0 hp 20；log 4 行；session 关闭 |
| `g3.reconnect.*` | 断线前 seq 3..7（self.hp 18）；断开后战斗**未结算**（session `ended_at IS NULL`、log 8 行、party hp 仍 20）；重连登录不重复发球（pokeball 仍 8）；进入地图第一帧 `world.snapshot`、随后 `battle.start resume=true lastSeq=7 turn=2 self.hp=18 opponent.hp=8 balls.pokeball=8`、thundershock `pp=29`（sidecar 内存保留）；300 ms 内无旧 `battle.event` 重放；不重复扣球/回写（pokeball 8、party hp 20、log 8 行）；错误 battleId → `BATTLE_NOT_FOUND`；继续 thundershock seq 8..12（opp hp 3、self hp 16）、seq 13..16（win）、`battle.end result=win self.hp=16`；log 17 行 seq 0..16；party hp 16；session 关闭 |
| `g3.restart.*` | 新开一场战斗后 close 服务端；同库重启后该 session `ended_at != NULL`；重新登录不补发球；`world.enter` 后 400 ms 内无 `battle.start`；用旧 battleId action → `BATTLE_NOT_FOUND` |
| `g3.sidecar_unavailable.*` | sidecar 脚本不存在：移动触发遇敌 → `error SIDECAR_UNAVAILABLE`（`refId` 回显）、无 `battle.start`、action → `BATTLE_NOT_FOUND`、`ping` 仍回 `pong`；该库 `battle_sessions` 0 行、party 0 行、pokeball 10 |

### 5.3 关键断言值（与服务器输出交叉）

- **seq 连续**：`g3.capture.battle_log_10_rows`（0..9）、`g3.defeat.battle_log_17_rows_contiguous`（0..16）、`g3.pokeball_success.battle_log_19_rows`（0..18）、`g3.reconnect.log_17_rows_party_hp_16`（0..16）均为 `seqsContiguous` 断言（行数 = 最大值+1 且逐项 i）。
- **damage/hp 字段被忽略**：`g3.extras.ignored_events_identical` — 带 `damage:999,hp:1,maxHp:1,amount:999,pp:0,crit:true…` 的请求与不带时的 5 条事件 JSON 完全相同；`g3.move.events_values` 与 `g3.extras.client_damage_999_hp_1_ignored` 均为 `amount=5, hp=8, maxHp=13` / 反击 `amount=2, hp=18` / 类型 `move,damage,move,damage,turn`。
- **resume lastSeq**：`g3.reconnect.resume_start` — `resume=true`、`lastSeq=7`、`turn=2`、`self.hp=18`、`opponent.hp=8`、`balls.pokeball=8`；`g3.reconnect.continue_seq_8_12` 下一批从 seq 8 开始。
- **battle_log 行数**：bIdA 17、bIdB 10、bIdA2 5、bIdA3 19、bIdA4 4、bIdA5 17。

### 5.4 CLI 冒烟（mock sidecar）

```powershell
$srv = 'D:\Code\pokeworld\java\server'; $tmp = Join-Path $env:TEMP 'g3smoke'; $db = Join-Path $tmp 'smoke.db'
$java = 'D:\DevTool\Android\Android Studio\jbr\bin\java.exe'   # 本机 PATH 无 java，需用 JDK 全路径
$cp = "$srv\build\classes;$srv\libs\sqlite-jdbc-3.46.1.3.jar"
Start-Process $java -ArgumentList @('-Dfile.encoding=UTF-8','-cp',$cp,'pokeworld.server.Main','--port','47811','--db',$db,
  '--maps','area_3070,area_3080','--encounter-steps','1','--encounter-level','3',
  '--sidecar',"$srv\src\test\resources\mock-sidecar.js")
node client.mjs 47811   # 临时 WS 客户端：auth.login → world.enter → player.move → battle.action(thundershock×3)
```

实际输出：

```
server pid=7780 exited=False
battle.start battleId=b-7121816a kind=wild turn=1 resume=false lastSeq=-1 self=pikachu L5 20/20 moves=growl:40,tailwhip:30,thundershock:30 opponent=rattata L3 13/13 balls={"pokeball":10}
battle.event seq=0 type=switch hp=20
battle.event seq=1 type=switch hp=13
battle.event seq=2 type=turn
battle.event seq=3 type=move
battle.event seq=4 type=damage hp=8
battle.event seq=5 type=move
battle.event seq=6 type=damage hp=18
battle.event seq=7 type=turn
battle.event seq=8 type=move
battle.event seq=9 type=damage hp=3
battle.event seq=10 type=move
battle.event seq=11 type=damage hp=16
battle.event seq=12 type=turn
battle.event seq=13 type=move
battle.event seq=14 type=damage hp=0
battle.event seq=15 type=faint
battle.event seq=16 type=end
battle.end result=win turn=3 selfHp=16 oppHp=0
client exit=0
server stdout: POKEWORLD SERVER listening on ws://0.0.0.0:47811 db=...\g3smoke\smoke.db
server stderr: [sidecar] [mock-sidecar] started  (另有 JDK sqlite native-access WARNING，与 G2 相同)
```

冒烟后已删除临时目录 `%TEMP%\g3smoke`（含 `smoke.db`、`client.mjs`、日志）并确认无残留 mock node 进程；测试临时库 `%TEMP%\pokeworld-g3-*.db` 每次运行后自动删除（已确认计数 0）。

`--help` 实际输出：

```
PokeWorld G3 LAN server (protocol v1, ws://; single-player battle sidecar)
Usage: java -cp "build/classes;libs/sqlite-jdbc-3.46.1.3.jar" pokeworld.server.Main [options]
  --port <n>                listen port (default 7777)
  --db <path>               SQLite database file (default <serverDir>/build/data/pokeworld.db)
  --maps <a,b>              map registry, comma separated (default area_3070)
  --encounter-steps <n>     accepted moves per wild encounter, 0 disables encounters (default 8)
  --encounter-species <id>  wild species id (default rattata)
  --encounter-level <n>     wild level 1..100 (default 3)
  --battle-seed <n>         base seed; seed = [n, n+1, n+2, n+3] (default 20261226)
  --starter-species <id>    starter species for an empty party (default pikachu)
  --starter-level <n>       starter level 1..100 (default 5)
  --node <path>             Node executable for the sidecar (default node)
  --sidecar <path>          sidecar entry script (default <repo>/javascript/showdown-sidecar/src/main.js)
  --help, -h                show this help
```

### 5.5 真实 sidecar 冒烟（交付后补测）

sidecar 交付后（`javascript/showdown-sidecar/src/main.js` 出现）用同一冒烟客户端把 `--sidecar` 换成真实入口、`--encounter-steps 1` 跑了一遍，结果（节选）：

```
battle.start battleId=b-2faf415b kind=wild turn=1 resume=false lastSeq=-1 self=pikachu L5 20/20 moves=growl:64,tailwhip:48,thundershock:48 opponent=rattata L3 15/15 balls={"pokeball":10}
battle.event seq=0 type=switch hp=20 / seq=1 type=switch hp=15 / seq=2 type=turn
battle.event seq=3 type=move / seq=4 type=damage hp=8 amount=7 / seq=5 type=move / seq=6 type=boost / seq=7 type=turn
battle.event seq=8 type=move / seq=9 type=damage hp=1 amount=7 / seq=10 type=move / seq=11 type=damage hp=14 amount=6 / seq=12 type=turn
battle.event seq=13 type=move / seq=14 type=damage hp=0 amount=1 / seq=15 type=faint / seq=16 type=end
battle.end result=win turn=3 selfHp=14 oppHp=0 caught=null
```

另用直连探针核对真实 sidecar 返回：`ping`→`{pong:true,engine:"pokemon-showdown",version:"0.11.11"}`；`dex pikachu L5`→maxHp 20、`dex rattata L3`→maxHp 15；`start` 返回 keys `id,ok,battleId,events,state,end`，state keys `turn,self,opponent`（self keys `speciesId,level,hp,maxHp,status,moves`，opponent 无 moves）；`item masterball`→events `ball(shakes3,caught true)`+`capture`，`end.result="capture"` 且 `end.state.caught={speciesId:"rattata",level:3,hp:8,maxHp:15}`（**含 hp/maxHp**，满足入队条件）；`shutdown`→`{ok:true,shutdown:true}`。服务端 stderr 有 `[sidecar] [sidecar] ready`。冒烟后已清理临时库与脚本，无残留 sidecar node 进程。

## 6. 测试用 mock sidecar（`java/server/src/test/resources/mock-sidecar.js`）

按契约第 2 节的 stdio 行协议实现最小可玩规则，由测试经 `--sidecar` 注入（真实 sidecar 交付后 Lead 联调时替换该路径即可）：

- `dex`：maxHp = pikachu `4×level`（L5=20）、rattata `4×level+1`（L3=13）、其它 `4×level`。
- 招式：pikachu = growl（status，40pp，damage 0）/ tailwhip（status，30pp，0）/ thundershock（electric special，power 40，accuracy 100，30pp，damage 5）；其它 = tackle。对手固定 tackle（伤害 2）。power/accuracy 数值仅测试填充，`damage` 是 mock 私有字段（服务端不会依赖）。
- `start`：events `[switch self, switch opponent, turn 1]`；state `{turn:1,turns:1,self,opponent,caught:null}`；end null。
- `move`：pp−1 → `move`(self) → `damage`(opponent，amount=min(dmg,hp))；击倒 → `faint`(opponent) + `end`({winner:"self"})，`end.result="win"`；否则对手 `move`(tackle) → `damage`(self,2)；self 归零 → `faint`(self)+`end`({winner:"opponent"}), `end.result="lose"`；否则 `turn` 事件（turn+1）。
- `item`：masterball 必中；pokeball `hp*3<=maxHp`；greatball `hp*2<=maxHp`；ultraball `hp*4<=maxHp*3`。捕获 → `ball`(shakes 3,caught true) + `capture`，`end.result="capture"`、`state.caught={speciesId,level,hp,maxHp}`（hp 为捕获时剩余 HP）；失败 → `ball`(shakes 1,caught false) 后走对手反击（对手行动完 `turn`+1，无 `turn` 事件推进段）。
- `run`：`[run{ok:true}]` + `end{result:"run"}`。
- `ping` → `{pong:true,engine:"mock-sidecar",version:"0.0.1"}`；`stop` → `{stopped:true}`/`BATTLE_NOT_FOUND`；`shutdown` → `{bye:true}` 后退出。

## 7. 偏离 / 需要 Lead 知道的事

1. **真实 sidecar 尚未交付**（`javascript/showdown-sidecar/src/main.js` 不存在，仅有 README）：G3 全部协议/落库/重连测试与 CLI 冒烟均以 mock sidecar 完成。真实 sidecar 的事件/state 细节（字段名、`caught` 是否带 `hp/maxHp` 并随 `battle.end.state` 下发、开局事件是否含 `switch`/`turn`、`action` 失败是否返回 `ACTION_INVALID`）由 Lead 联调确认；服务端对事件内容零假设（原样广播+落库），只依赖 `state.{self,opponent,hp,maxHp,status,moves,turn}`、`events[].type`、`end.{result,state}`、`end.state.caught.{speciesId,level,hp,maxHp}`。
2. **`caught` 入队需要 hp/maxHp**：若真实 sidecar 的 `caught` 只有 `speciesId/level`，服务端会记日志并**不入队**（但 `battle.end.state.caught` 仍原样返回）。契约 2/4.1 写明 caught 为 `{speciesId,level,hp,maxHp}`，按此实现。
3. `battle.action` 的 `item` **先扣球**再调 sidecar（契约 5.2）；若 sidecar 返回 `BATTLE_ACTION_INVALID`/不可用，该次球不退（背包 1 个已消耗）——与"先扣再 onAction"的字面顺序一致，若 Lead 希望 invalid 时退球需改契约。
4. `battle.action` 限速：每连接 10 s 内 20 条（`BATTLE_MAX_ACTIONS=20 / BATTLE_ACTION_WINDOW_MS=10000`），超出 `RATE_LIMITED`（不改战斗状态）。现有测试里单连接连续 action 远低于 20。
5. 战斗中 `player.move`/`world.map_change` 的 `BATTLE_ACTIVE` 判定在速度/seq 校验**之前**（契约只要求战斗中拒绝）。
6. 服务端"先发帧、后写库"（同一次处理内同步完成）；`battle_sessions.state` 的 `seq` 是"已发最大 seq"，`battle_log` 每条事件一行，`at` 为服务端毫秒时间戳。
7. 重连时的 `battle.start` 在 `world.snapshot` 之后立即发送；`self` 的 hp 来自 party 槽 0（开战时已回满，战斗中不变），`maxHp` 来自 party 槽 0，level/species/moves/status 来自 sidecar state。若 party 槽 0 与 sidecar self 物种不一致（不应发生）以 party 槽 0 的 species/level/hp/max_hp 为准（按契约 4.1 注）。
8. `party.species_id` 列类型为 INTEGER（G2 遗留 schema）；SQLite 允许存文本物种 id，服务端读用 `getString`，G2 测试不受影响。
9. `battle_sessions` 无新列；`state` 快照字段：`turn, turns?, self, opponent, caught?, seq, seed, balls`（`balls` 只含 >0 的球，按 `pokeball, greatball, ultraball, masterball` 顺序；`caught` 仅在 end.state 含该键时出现）。
10. 捕获入队满 6 只时：只在 `battle.end.state.caught` 中返回，不插入 party（日志 `[battle] 队伍已满 6…`）。
11. 开战前"懒建 starter"使用 sidecar `dex` 的 `maxHp`；若 party 槽 0 已存在但 `max_hp` 与 sidecar 不一致（不可预见），以 party 槽 0 为准。
12. 测试里为验证 masterball 捕获，测试代码通过独立 JDBC 连接给 blue/red 的 `inventory` 插入 1 颗 masterball（初始只发 pokeball×10，符合契约 5.3）；这是测试夹具，不是服务端行为。
13. `--node` 默认 `node`（PATH 上需有 node；本机 node v26.15.1 可用）；`--sidecar` 默认 `<repo>/javascript/showdown-sidecar/src/main.js`（`repoDir()` 解析，本机解析为 `D:\Code\pokeworld`）。Windows 上 `ProcessBuilder` 直接起 `node <script>`，不经 shell。
14. `java/server/libs/sqlite-jdbc-3.46.1.3.jar`：`git check-ignore` 退出码 1（未被忽略，根 `.gitignore` 已有 `!java/server/libs/sqlite-jdbc-*.jar` 例外）。
15. 未改 `build.ps1`/`run.ps1`；`run.ps1` 暂未透传 G3 新参数（需要时直接 `java -cp … pokeworld.server.Main --sidecar …` 或后续补 `-Sidecar` 参数）。

## 8. 未完成 / 留给 Lead 联调

- 真实 sidecar（`javascript/showdown-sidecar/src/main.js`）联调：服务端按契约调用 `ping/dex/start/action`，`stop`/`shutdown` 已实现（`close()` 发 `shutdown`）；本次未验证真实 sidecar 的响应。
- GDScript 客户端 `battle.*` 接入与 UI 不在本子任务范围。
- `protocol/v1/schema.json` 未改（按任务约束不改 `protocol/`；线上信封 `additionalProperties:true` 已兼容）。
