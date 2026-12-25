# G3 服务端战斗接入 — 测试证据（java/server）

日期：2026-12-26 · 分支 `feature/g3-battle` · 范围：`java/server/**`、`docs/usum/qa/g3-server.md`

## 结论

- Java 服务端权威战斗闭环（sidecar 进程管理、会话管理、action 校验、事件转发、run/capture 服务端结算、DB 持久化、断线重连快照重发）已接入，规则计算交给 sidecar。
- 全量测试：`PASSED=814 FAILED=0`，退出码 `0`（原 352 项断言 + G3 战斗断言；T11 中原“battle.action 返回 NOT_SUPPORTED”断言已按新语义改为 `battle.request` 未进世界报 `NOT_IN_WORLD` / 未知 battleId 报 `BATTLE_NOT_FOUND` / 非法 action 报 `BATTLE_ACTION_INVALID`）。
- 测试使用 `java/server/src/test/resources/fake-sidecar.js` 假 sidecar（确定性，Node 运行），不依赖尚未合并的真实 `javascript/showdown-sidecar`。

## 运行命令与结果

```powershell
$env:JAVA_HOME='D:\DevTool\Android\Android Studio\jbr'
powershell.exe -NoProfile -ExecutionPolicy Bypass -File java/server/test.ps1
```

实测输出（尾部）：

```
== T25 battle.request creates a wild battle: battle.start, initial events, DB snapshot, resend
== T26 battle.action move -> events in seq order -> turn 2; invalid choices and forged numbers
== T27 battle.action run settles server-side with result=run
== T28 battle.action item pokeball -> deterministic capture; full HP never captures
== T29 battle.action while the engine waits for the opponent -> BATTLE_ACTION_INVALID, run still works
== T30 world.enter after reconnect resends battle.start from battle.state, no replayed events
== T31 sidecar crash abandons the battle, tells the player, keeps the world alive
== T32 restart with a healthy sidecar: new battles work; stale battle_sessions cleared at startup
== T33 engine create failure hides internal detail; two characters' events stay separate
PASSED=814 FAILED=0
test exit code: 0
```

## 新增测试（T25–T33，9 个场景）

| 场景 | 覆盖点 | 关键断言 |
| --- | --- | --- |
| T25 | `battle.request` → `battle.start`、初始事件、DB 快照、重复 request 重发 | 未进世界 `NOT_IN_WORLD`；未知 battleId `BATTLE_NOT_FOUND`；`hack` → `BATTLE_ACTION_INVALID`；self = pikachu L5 hp/maxHp 30、moves `[thunderbolt,quickattack]`；opponent = rattata L3–5、`hp==maxHp==4*level+10`；初始事件 seq1 `turn`、seq2/3 `switch`；`battle_sessions.state_json` 含 battleId/seed/p1/p2/actions/`"turn":1`；重复 request 同 battleId、turn 1、静默（不重放事件） |
| T26 | `move` 推进回合、非法选择、伪造数值 | `tackle`/缺 moveId → `BATTLE_ACTION_INVALID`；`b-deadbeef` → `BATTLE_NOT_FOUND`；`item potion`/缺 itemId/`switch slot1` → `BATTLE_ACTION_INVALID`；这些都不产生战斗消息；带伪造 `damage:999,hp:0,opponentHp:0,seq:999` 的 move 仍只按 sidecar 结果：对 p2 伤害恰为 7（`hp=maxHp-7`）、p1 受伤 2（hp 28）、事件恰 5 条且 seq 4..8、末事件 `turn` 2；快照 turn 2/self.hp 28/opp.hp=maxHp-7；DB 快照含 `"turn":2`、`"moveId":"thunderbolt"`、`"lastSentSeq":8`、`"captureAttempts":0` |
| T27 | `run` | `battle.end {battleId, result:"run", state:{reason:"run", turn, opponent.hp}}`；无后续 `battle.event`；`battle_sessions` 行删除、`battle_results` 记 result/reason=`run`；旧 battleId 再 action → `BATTLE_NOT_FOUND` |
| T28 | `item pokeball` 确定性捕获 | 先用 `BattleRules.captureSucceeds` 预测首次成功 attempt；前 N-1 次失败各回 `error {code:"BATTLE_CAPTURE_MISSED", refId:<action id>}`，不推进回合/seq、无 `battle.event`；第 N 次 → `battle.end {result:"capture", state.opponent.hp}`；DB `battle_results.result=capture`、`battle_sessions` 删除；满血时 20 次 pokeball 全部回 `BATTLE_CAPTURE_MISSED`、turn 仍 1、DB `captureAttempts:20` |
| T29 | 非玩家回合校验 | sidecar 阻塞时（fake 的 stall 开关）第一次 move 进入等待；第二次 move / item 在等待期间 → `BATTLE_ACTION_INVALID` 且不推进 turn；`run` 仍可结算 `run` |
| T30 | 断线重连 | 断线后重新登录→`world.enter`：收到 `world.snapshot` 后收到 `battle.start` 快照（同 battleId、turn 2、self.hp 28、opp.hp 同步、moves 完整），不再重放 `battle.event`（静默 250ms）；重连后 move 从 seq 9 继续推进；run 正常结算 |
| T31 | sidecar 崩溃不崩服 | 触发 fake sidecar 崩溃 → 玩家收到 `error{code:"BATTLE_UNAVAILABLE", message:"battle engine unavailable"}`，不含 `exit=`/`SECRET`/内部错误原文，无 `battle.end`；DB `battle_results(result=abandoned, reason=sidecar_lost)`、`battle_sessions` 清空；旧 battleId → `BATTLE_NOT_FOUND`，新 `battle.request` → `BATTLE_UNAVAILABLE`；`ping` 与 `player.move` 仍正常；`stop()` 干净返回 |
| T32 | 重启与遗留快照 | 同一 DB 重启服务端（健康 sidecar）：启动时清理遗留 `battle_sessions`（不再重发旧战斗快照，静默 200ms）；`battle.request` 在 `placeholder_b` 得到 pidgey 且 battleId 全新；DB 仅一条活跃行 |
| T33 | 引擎错误不泄露、多角色隔离 | fake 的 create 失败 → `BATTLE_UNAVAILABLE` / `battle engine unavailable`，不含 `SECRET_INTERNAL_DETAIL`；`battle_sessions` 行数不变；故障解除后可再开战；两个角色各自战斗：c3 的 move 事件不会出现在 c4，c4 的 `battle.end` 不会出现在 c3；DB 最终 `battle_sessions=0`、`battle_results>=5` |

## 测试环境事实

- 测试临时目录下独立 SQLite：`<tmp>/battle/battle.db`（不复用主库）；服务端使用随机空闲端口（`ServerSocket(0)`）。
- fake sidecar 路径解析：先试 `src/test/resources/fake-sidecar.js`（相对 CWD），否则 `java/server/src/test/resources/fake-sidecar.js`；通过 `ServerConfig.withSidecar("node", script, env)` 注入，env 里给故障注入文件路径。
- 旧场景 T01–T24 全部保留通过；G3 新增断言见 T25–T33（T28 捕获失败现由 `BATTLE_CAPTURE_MISSED` 显式反馈，覆盖 20 次满血失败）。

## 已知限制 / 集成点

1. **真实 sidecar 尚未在本分支合并**：默认配置启动时会把 `javascript/showdown-sidecar/src/sidecar.js` 拉起，若文件不存在则握手失败 → 仅日志提示，`battle.*` 返回 `BATTLE_UNAVAILABLE`，服务器不崩。真实 sidecar 合并后，按 `docs/usum/battle/sidecar-protocol.md` 的 op 与字段对齐：`hello`、`battle.create`、`battle.action`（sidecar 侧 op 名；Java → 客户端仍叫 `battle.action`，sidecar 请求体 `{v:1,id,op:"battle.action",battleId,side:"p1",choice:"move N",autoOpponent:true}`）、`battle.state`、`battle.forceEnd`，以及 `battle.event`/`battle.end` 通知；只需核对 `BattleManager.buildStartFromState`/`buildEndState` 对字段名的假设。
2. `switch` 首版拒绝（默认队伍无替补）；玩家队伍当前为 `BattleRules` 中的固定 pikachu L5（`party` 表尚未接线）；对手遇敌表固定两张占位地图。
3. sidecar 请求超时统一为 5 秒（`BattleManager.REQUEST_TIMEOUT_MS=5000`），超时视为引擎不可用。
4. 捕获判定在 Java 端确定性实现（chance = 1 - hp/maxHp，掷点 = 哈希(battleId#attempt)），不向 sidecar 请求概率；失败不消耗回合，不发 `battle.event`，但返回 `BATTLE_CAPTURE_MISSED` 让客户端立即解锁重试。
5. 服务端重启后不恢复进行中的战斗（sidecar 子进程随 JVM 退出，遗留 `battle_sessions` 被清空），已结束结果保留在 `battle_results`。
6. 事件转发与 action 顺序：同一玩家连接上，引擎事件在动作提交后按 seq 缓冲并串行转发（`BattleManager.pump` 先写 DB 快照再发送）；跨角色事件由各自 session 隔离，测试 T33 验证。

## 修改/新增文件清单

- 新增 `java/server/src/main/java/pokeworld/server/SidecarProcess.java`
- 新增 `java/server/src/main/java/pokeworld/server/BattleRules.java`
- 新增 `java/server/src/main/java/pokeworld/server/BattleSession.java`
- 新增 `java/server/src/main/java/pokeworld/server/BattleManager.java`
- 新增 `java/server/src/test/resources/fake-sidecar.js`
- 修改 `java/server/src/main/java/pokeworld/server/ServerConfig.java`（sidecar 配置、`withSidecar`/`withSidecarWorkdir`）
- 修改 `java/server/src/main/java/pokeworld/server/GameServer.java`（battle.request/action 路由、world.enter 战斗快照重发、stop 清理 sidecar、错误发送辅助方法）
- 修改 `java/server/src/main/java/pokeworld/server/Database.java`（`battle_sessions`/`battle_results` 表与读写方法、启动清空遗留会话）
- 修改 `java/server/src/main/java/pokeworld/server/Protocol.java`（`BATTLE_NOT_FOUND`/`BATTLE_ACTION_INVALID`/`BATTLE_CAPTURE_MISSED`/`BATTLE_UNAVAILABLE` 常量）
- 修改 `java/server/src/main/java/pokeworld/server/Main.java`、`java/server/run.ps1`（`--node`/`--sidecar`/`--sidecar-dir`）
- 修改 `java/server/src/test/java/pokeworld/server/ServerTest.java`（T11 新语义 + T25–T33）
- 修改 `java/server/README.md`
- 新增 `docs/usum/qa/g3-server.md`（本文件）
