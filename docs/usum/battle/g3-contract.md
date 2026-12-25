# G3 内部契约：Showdown sidecar ↔ Java 服务端 ↔ Godot 客户端

> 状态：**Lead 定稿（2026-12-26）**。G3 三方按此实现；发现契约缺口先找 Lead 改本文档，不各自发明字段。
> 范围：1v1 野生 PvE（技能 / 精灵球 / 逃跑 / 状态 / 天气规则引擎）。不含训练家战、PvP、Z 招式、Mega、双打、经验升级。

## 1. 组件与文件归属

| 组件 | 归属 | 写路径 |
|---|---|---|
| Showdown sidecar + 映射数据 + 规则向量 | sidecar 子代理 | `javascript/showdown-sidecar/**`、`data/usum/mapping/**`、`docs/usum/battle/{sidecar-protocol,event-normalization,data-mapping,test-vectors}.md` |
| Java 服务端战斗接入 | server 子代理 | `java/server/**`、`docs/usum/qa/g3-server.md` |
| Godot 战斗 UI + 网络会话 | client 子代理 | `gdscript/net/**`、`gdscript/battle/**`、`gdscript/tests/**`、`scenes/usum/**`、`docs/usum/qa/g3-client.md` |
| 验收报告 / CHANGELOG / README / 版本 | Lead | `docs/usum/qa/g3-acceptance.md`、`CHANGELOG.md`、`README.md`、`docs/usum/team.md` |

依赖：`javascript/showdown-sidecar/package.json` 依赖 `pokemon-showdown@0.11.11`（npm registry 用 `--registry=https://registry.npmjs.org`；`node_modules/` 不入库，侧边 `.gitignore` 忽略）。Node 在本机为 v26.15.1。可把探针安装 `C:\Users\1\AppData\Local\Temp\ps_probe\node_modules` 复制过去省时间。

## 2. sidecar 内部协议（stdio JSON 行）

服务端 spawn：`node <repo>/javascript/showdown-sidecar/src/main.js`（入口文件就是 `src/main.js`），stdin 写请求、stdout 读响应；**一行一个 UTF-8 JSON**；诊断只写 stderr。请求串行处理，响应用 `id` 关联。

### 2.1 请求 / 响应

每个响应带 `{"id":"<同请求>","ok":true,...}` 或 `{"id":"<同请求>","ok":false,"error":{"code":"...","message":"..."}}`。错误码：`BATTLE_NOT_FOUND`、`BATTLE_ALREADY_ENDED`、`ACTION_INVALID`、`BAD_REQUEST`、`INTERNAL`。

| op | 请求字段 | 成功响应字段 |
|---|---|---|
| `ping` | — | `pong:true`、`engine:"pokemon-showdown"`、`version:"0.11.11"` |
| `dex` | `speciesId`、`level` | `maxHp`(int)、`types`(小写数组)、`moves`（同 2.3 的 moves 结构） |
| `start` | `battleId`、`seed`（4 个整数数组）、`self{speciesId,level,moves?}`、`opponent{speciesId,level,moves?}` | `battleId`、`events[]`、`state{}`、`end:null` |
| `action` | `battleId`、`action:"move"|"item"|"run"`、`moveId?`、`itemId?` | `battleId`、`events[]`、`state{}`、`end`（未结束为 `null`） |
| `stop` | `battleId` | `stopped:true` |
| `shutdown` | — | 写完响应后进程退出 |

`start` 的 `moves` 可选：不给则 sidecar 按 2.2 推导默认招式。`action` 只由服务端发 `action:"move"`（`moveId`）、`action:"item"`（`itemId`，只接受球）、`action:"run"`。**野生对手的选择由 sidecar 自己决定**（用战斗种子派生的 PRNG 从对手可用招式中随机选，PP>0 优先；无可用招式时用 `move 1`）。

`end` 形状：`{"result":"win"|"lose"|"run"|"capture","state":{"turn":n,"turns":n,"self":{...},"opponent":{...},"caught":{"speciesId","level","hp","maxHp"}|null}}`。`result` 语义相对玩家（p1=self）：对手倒下=`win`，自己倒下=`lose`，逃跑成功=`run`，捕获成功=`capture`。

### 2.2 默认招式推导（必须确定性）

对每个物种用 Showdown learnset（`Dex.data.Learnsets[id].learnset`）：每个招式取满足 `/^7L(\d+)$/` 且等级 ≤ 给定等级的最大等级，按该等级降序、并列按 `moveId` 升序，取前 4 个；一个都没有则 `["tackle"]`。例：pikachu L5 → `growl, tailwhip, thundershock`（growl@5 在前，tailwhip/thundershock@1 按字母序）。`dex` 与 `start` 用同一规则。台面 set：IV 31 / EV 0 / 中性性格 / 特性取该物种第一个非隐藏常规特性（没有就留空）/ 无携带道具；格式 `gen7customgame`。

### 2.3 `state` 形状（响应里与 `battle.start` 里都用它）

```json
{
  "turn": 1,
  "self": {"speciesId":"pikachu","level":5,"hp":20,"maxHp":20,"status":null,
           "moves":[{"id":"thundershock","name":"Thunder Shock","type":"electric","category":"special","power":40,"accuracy":100,"pp":30,"maxpp":30}]},
  "opponent": {"speciesId":"rattata","level":3,"hp":13,"maxHp":13,"status":null}
}
```

- `status`：`null` 或 `"par"|"slp"|"brn"|"psn"|"tox"|"frz"`。
- `type` 小写 id；`category`：`physical|special|status`。`power`/`accuracy` 可为 `null`（变化招式）。
- `moves` **不含**隐藏的 splash 槽（见 2.5）；`pp` 为当前剩余。
- 对手的 `moves` 不下发（客户端不需要）。

### 2.4 确定性

同 `seed` + 同队伍 + 同动作序列 → 同事件序列、同结果（sidecar 不得用 `Math.random()`、不得依赖系统时间）。捕获判定用从 `seed` 派生的独立 PRNG 序列，不污染 Showdown 战斗 PRNG。

### 2.5 行动语义

- **move**：提交 `>p1 move <moveId>` 与对手的选择，收集本回合全部 Showdown 输出并归一化（3 节）。
- **item**（精灵球）：球表：`pokeball`×1.0、`greatball`×1.5、`ultraball`×2.0、`masterball` 必中。Gen7 捕获率：
  `a = ((3*maxHp - 2*hp) * catchRate * ballBonus) / (3*maxHp) * statusBonus`；状态加成 `slp|frz`=2.0，`par|psn|brn`=1.5，其余 1.0；`a>=255` 直接捕获；否则 `b = 65536 / (255/a)^0.25`，4 次判定每次取 `[0,65535]` 随机数，`r < b` 继续，否则破球。事件先发 `ball`（`shakes` = 连续通过次数 0..3，`caught`），成功再发 `capture`，`end.result="capture"`（此时不再推进 Showdown 回合）；失败则本回合玩家不行动（**实现：p1 队伍追加隐藏第 5 招 `splash`，用 `>p1 move splash` 让野生宝可梦行动**，splash 相关事件不对外发），之后正常进入下一回合。
  - `catchRate` 取 `data/usum/mapping/species.json`；不在表内的物种默认 `45`。
  - 不认识的 `itemId` → `ACTION_INVALID`；`masterball` 直接 `shakes:3, caught:true`。
- **run**：Gen7 野生逃跑必定成功 → `events:[{"type":"run","ok":true}]`，`end.result="run"`；不与 Showdown 交互。
- **1v1 无 switch**：服务端不会发 `switch` 动作（收到回 `BATTLE_ACTION_INVALID`）。

### 2.6 生命周期（服务端责任）

懒启动：第一次需要 sidecar 时才 spawn（G2 测试不依赖 Node）。单个请求超时 5000 ms；超时/进程退出 → 杀掉重拉起，进行中的战斗按失败结束并写日志。服务退出时发 `shutdown`（或杀进程）。`node` 可执行文件与入口路径可配：`--node`（默认 `node`）、`--sidecar <main.js>`（默认从 server 目录推导 `<repo>/javascript/showdown-sidecar/src/main.js`）。

## 3. 归一化事件（`battle.event.payload.event`）

所有事件是对 `|...|` 输出行的解析结果；**不认识的 Showdown 行丢弃**（sidecar 可另写 stderr 调试）。`side`/`target` 取值 `"self"|"opponent"`（p1=self，p2=opponent）。连续重复事件去重（`split` 会重复下发 switch/damage）。必备字段：

| type | 字段 | 来源示例 |
|---|---|---|
| `turn` | `turn`(int) | `\|turn\|2` |
| `switch` | `side`,`speciesId`,`hp`,`maxHp` | `\|switch\|p1a: Pikachu\|Pikachu, L5, M\|20/20` |
| `move` | `side`,`moveId`,`moveName`,`target`? | `\|move\|p1a: Pikachu\|Thunder Shock\|p2a: Rattata` |
| `damage` | `target`,`amount`(≥0),`hp`,`maxHp` | `\|-damage\|p2a: Rattata\|5/13`（`amount`=之前 hp−现在 hp，sidecar 自行跟踪） |
| `heal` | `target`,`amount`,`hp`,`maxHp` | `\|-heal\|...` |
| `effectiveness` | `target`,`value`: `2|0.5|0` | `\|-supereffective\|`、`\|-resisted\|`、`\|-immune\|` |
| `status` | `target`,`status` | `\|-status\|p2a: Rattata\|par` |
| `curestatus` | `target` | `\|-curestatus\|...` |
| `boost` | `target`,`stat`,`amount`(可负) | `\|-boost\|` / `\|-unboost\|` |
| `faint` | `target` | `\|faint\|p2a: Rattata` |
| `weather` | `weather`:`"sunnyday"|"raindance"|"sandstorm"|"hail"|"none"` | `\|-weather\|SunnyDay` / `\|-weather\|none` |
| `crit` / `miss` / `fail` | `target` | `\|-crit\|`、`\|-miss\|`、`\|-fail\|` |
| `cant` | `target`,`reason`（原始文本） | `\|cant\|p1a: Pikachu\|par\|...` |
| `ability` | `target`,`abilityId` | `\|-ability\|p1a: Pikachu\|Static` |
| `ball` | `itemId`,`shakes`(0..3),`caught`(bool) | sidecar 自产 |
| `capture` | `speciesId`,`level` | sidecar 自产 |
| `run` | `ok`(true) | sidecar 自产 |
| `end` | `winner`:`"self"|"opponent"` | `\|win\|P1`（作为最后一个事件发） |

说明：`switch` 的初始入场也会发；`move` 的 `moveId` 用 `toID(moveName)`；`damage` 的 `hp/maxHp` 从行里的 `cur/max` 或 `0 fnt` 解析。捕获失败回合的 splash 相关 `move/-nothing` 事件必须过滤。

## 4. 线上协议（`protocol/v1/schema.json` 只做**可选字段**增强）

schema 里 `battle.start` 的 `self/opponent`（`$defs/battleSide`）和 payload 都是 `additionalProperties:true`，因此以下都是追加字段，不破坏兼容：

### 4.1 S→C `battle.start`（payload）

```json
{
  "battleId":"b-1a2b3c4d", "kind":"wild",
  "self":{"speciesId":"pikachu","level":5,"hp":20,"maxHp":20,"status":null,
          "moves":[{"id":"thundershock","name":"Thunder Shock","type":"electric","category":"special","power":40,"accuracy":100,"pp":30,"maxpp":30}]},
  "opponent":{"speciesId":"rattata","level":3,"hp":13,"maxHp":13,"status":null},
  "turn":1,
  "resume":false,
  "lastSeq":-1,
  "balls":{"pokeball":10}
}
```

- `lastSeq`：本场已发给该客户端的最后一个 `battle.event` 序号（新战斗 −1；重连恢复时是暂停前的序号）。
- `balls`：该角色当前背包里各球的数量（只列 >0 的球，按 `items.json` 顺序）。丢球时服务端扣背包。
- 重连恢复（`resume:true`）时字段同上，`self.hp/moves.pp`、`opponent.hp`、`turn` 取当前状态，`balls` 取当前背包。

### 4.2 S→C `battle.event`（不改形状）

`payload = {"battleId","seq","event":{...3 节...}}`，`seq` 每场从 0 单调递增，跨重连不重置。

### 4.3 S→C `battle.end`（payload）

`{"battleId","result":"win"|"lose"|"run"|"capture","state":{"turn","turns","self":{...},"opponent":{...},"caught":{...}|null}}`，`state` 直接用 sidecar 的 `end.state`。

### 4.4 C→S `battle.action`（已有形状，校验加严）

`payload = {"battleId","action":"move"|"item"|"run","moveId"?,"itemId"?}`。服务端必须忽略/拒绝客户端多带的任何数值字段（`damage`,`hp`,`maxHp`,`opponentHp` 等）——**永不转发**，以 sidecar 事件为准。校验失败回 `error`：
`BATTLE_NOT_FOUND`（id 不匹配/无战斗）、`BATTLE_ACTION_INVALID`（动作/招式不在当前可用列表/无 PP/球不在背包/switch）、`BATTLE_ACTIVE`（战斗中使用 `player.move`/`world.map_change` 等被拒）、`SIDECAR_UNAVAILABLE`（sidecar 起不来）。**客户端只发选择，不发伤害**。

## 5. 服务端行为（Java `pokeworld.server`）

### 5.1 遇敌触发（服务端权威，新 CLI 参数）

`--encounter-steps N`（默认 `8`，`0`=关闭遇敌）、`--encounter-species <showdown-id>`（默认 `rattata`）、`--encounter-level N`（默认 `3`）、`--battle-seed N`（默认 `20261226`）、`--starter-species <id>`（默认 `pikachu`）、`--starter-level N`（默认 `5`）。全部可选，缺省用默认值；未知参数仍报错。

- 每接受一条 `player.move`（已通过限速/速度/seq 校验并广播）→ 该角色步数 +1；达到 `encounter-steps` 且该角色无进行中战斗 → 清零步数并开始野生战斗（对手 `encounter-species/level`）。角色没有队伍时先建 Starter（见 5.3）。
- 战斗种子：`[battle-seed, battle-seed+1, battle-seed+2, battle-seed+3]`（每场相同，保证同输入同结果；测试固定）。
- 开战时把该角色 `party` 槽 0 的 `hp=maxHp` 回满（G3 简化：残血开战 G4 再做），`battleId = "b-" + 8 位小写十六进制随机`。
- 开战即向该角色连接发 `battle.start`；无进行中战斗时 `battle.action` 一律 `BATTLE_NOT_FOUND`。

### 5.2 回合与结算

`battle.action` → 校验（需已认证、战斗属于该角色、动作合法、球在背包）→ `item` 球时先扣背包球数（每丢一次扣 1）→ sidecar `action` → 依次发 `battle.event`（seq 递增）→ 若 `end` 非空再发 `battle.end`，并按 `end.state` 回写：
- `party` 槽 0：`hp = end.state.self.hp`（0 则记为倒下；G3 下次开战回满）、`max_hp` 保持。
- `capture`：`end.state.caught` 存在且队伍不足 6 只 → 新插入 `party` 行（`species_id`=caught.speciesId、`level`、`hp`、`max_hp`）；满 6 只则只在 `battle.end.state.caught` 里给出、不入队（首版不做箱子）。
- `battle_sessions.id`：`ended_at = now`，`state` 更新为最后状态。进行中的 `state` 每回合更新（`turn`、`self`、`opponent`、`seq`、`seed`）。
- 战斗日志表（新增，Db 建表）：`battle_log(battle_id TEXT NOT NULL, seq INTEGER NOT NULL, at INTEGER NOT NULL, event TEXT NOT NULL, PRIMARY KEY(battle_id, seq))`，每条发出去的 `battle.event` 都落库（含 `end` 事件）。
- 结束后清空该角色的进行中战斗引用（之后 `battle.action` → `BATTLE_NOT_FOUND`）。

### 5.3 角色初始存档（惰性，G3）

- 首次需要队伍时（遇敌前）若 `party` 为空：插入槽 0 Starter（`starter-species/level`），`max_hp/hp` 用 sidecar `dex` 的 `maxHp`。
- 首次登录（已有角色）时若 `inventory` 无任何球：插入 `pokeball` × 10（`item_id` 小写 showdown id）。不覆盖已有行。
- 角色 `party` 只使用槽 0 作为出战宝可梦（G3）。

### 5.4 断线重连（只支持客户端断线，不支持服务端重启恢复）

- 断线：战斗保留在服务端与 sidecar 内存中，不掉线结算；该角色重连 `auth.login`→`world.enter`→`world.snapshot` 之后，若仍有进行中战斗，服务端紧接着补发一帧 `battle.start`（`resume:true`，`lastSeq`=已发最大 seq，状态取当前）——**不重发旧事件、不重复扣球/回写**。
- 重连后 `battle.action` 的 `battleId` 必须等于当前战斗；`seq` 接着 `lastSeq+1` 继续。
- 服务端重启：`battle_sessions` 里 `ended_at IS NULL` 的遗留行在启动时标 `ended_at=now`（放弃），内存无战斗 → 客户端不会收到 `battle.start`。文档写明该限制。
- 战斗中 `player.move`/`world.map_change` → `error BATTLE_ACTIVE`（不广播、不改状态）。

### 5.5 测试（`java/server` 的 `ServerTestMain` 扩展）

新增用例至少覆盖：遇敌触发（steps=1、固定种子）、`battle.start` 形状（moves/balls/turn）、move 推进产生 `battle.event` + seq 递增、打残/击败→`battle.end result=win` + party 写回、捕获成功/失败（扣球、capture 入队）、逃跑 `result=run`、无战斗/错 battleId→`BATTLE_NOT_FOUND`、非法动作→`BATTLE_ACTION_INVALID`、客户端夹带 damage/hp 字段被忽略（事件与不带时一致）、战斗中移动被拒 `BATTLE_ACTIVE`、断线重连收到 `resume:true` 的 `battle.start` 且 seq 不重、战斗日志表有行、重连后继续 action 正常结束。测试需要 Node + sidecar 可运行（本机满足）；无 Node 的环境可跳过这些用例并打印说明（不能静默）。

## 6. 映射数据（`data/usum/mapping/`，sidecar 负责）

- `species.json`：`{"schema":1,"species":[{ "speciesId":"rowlet","nationalDex":722,"alolaDex":1,"nameZh":"木木枭","types":["grass","flying"],"catchRate":45,"baseStats":{"hp":68,"atk":55,"def":55,"spa":50,"spd":50,"spe":42}}]}` — 验证集 ≥ 30 只（阿罗拉图鉴前约 30 只 + 御三家全系 + 常见鸟/虫/鼠，如 pikipek 线、caterpie 线、yungoos 线、pichu/pikachu/raichu、rattata 等），字段来自 Showdown Dex + 自建 catchRate。
- `moves.json`：`{"schema":1,"moves":[{"moveId":"tackle","nameZh":"撞击","type":"normal","category":"physical","power":40,"accuracy":100,"pp":35}]}` — 至少覆盖验证集 30 只的默认招式（2.2 规则）+ 测试向量用到的招式（含 `splash`,`sunnyday`,`raindance`,`thunderwave`,`spore`,`hypnosis`,`sleep powder` 等所需）。
- `abilities.json`：`{"schema":1,"abilities":[{"abilityId":"static","nameZh":"静电"}]}` — 验证集 30 只的特性。
- `items.json`：`{"schema":1,"items":[{"itemId":"pokeball","nameZh":"精灵球","kind":"ball","catchMultiplier":1.0}]}` — 4 种球（顺序 pokeball, greatball, ultraball, masterball）。
- `differences.md`（`docs/usum/battle/`）：Showdown Gen7 vs USUM 差异与范围外项（无 Z/Mega、无训练家、无经验、无携带道具、无场地/天气特性；天气仅规则引擎级）。

## 7. 客户端（Godot）

- `gdscript/net/usum_net_client.gd`：新增信号 `battle_started(payload: Dictionary)`、`battle_event(payload: Dictionary)`、`battle_ended(payload: Dictionary)`，在 `_handle_message` 里对应 `battle.start`/`battle.event`/`battle.end` 分发（`message_received` 照旧发）。
- `gdscript/net/usum_net_client.gd`：新增 `send_battle_action(action: String, opts: Dictionary = {}) -> String`（内部 `send_message("battle.action", {...})`，payload 含 `battleId`、`action`、按需 `moveId`/`itemId`；无进行中战斗返回 `""` 不发）。
- `gdscript/net/usum_net_session.gd`：转发三个信号 `battle_started(payload)`、`battle_event(payload)`、`battle_ended(payload)`；在 `battle.start` 时锁住玩家输入（`_world.player.input_locked = true`，结束后若玩家未死且无转场则解锁——注意不要覆盖转场锁）；维护 `_battle: Dictionary`（battleId、state、balls）供 UI/测试读取；提供 `get_active_battle()`。
- `gdscript/battle/usum_battle_ui.gd` + 场景（挂到 `scenes/usum/usum_test.tscn` 世界场景下，或由 session 动态创建；也可无头调用）：
  - 显示：己方/对手名字（用 `data/usum/mapping/species.json` 的 `nameZh`，缺失回退 speciesId）、血条（当前/最大 HP）、状态标签（par/slp/brn/psn/tox/frz 中文）。
  - 按钮：`self.moves` 的招式按钮（文本取 `moves.json` 的 `nameZh`，缺失回退 `name`/`id`）、精灵球按钮×每球种（显示剩余数量，0 时禁用）、逃跑按钮。
  - 事件播放：`battle.event` 追加中文战报行（如 “皮卡丘 使出了 十万伏特！” “小拉达 受到了 5 点伤害” “小拉达 倒下了” “野生的 小拉达 被收服了！”）；可加速/跳过（可选，做一个 1x/2x 速度切换即可）。
  - `battle.start`（含 `resume:true`）→ 重建 UI；`battle.end` → 显示结果、关闭战斗 UI、恢复输入、回到地图（不切场景、不 reset 世界）。
  - 战斗期间不移动（输入锁）；战斗中不应再发 `player.move`（session 发送条件加“无进行中战斗”）。
- 客户端不得计算/发送任何伤害或 HP 数值。
- 测试：`gdscript/` 里至少一个无头脚本用 mock 事件验证 `battle.start` 建 UI、按钮发 `battle.action`、事件播放、`battle.end` 关闭；另写 `gdscript/tests/usum_battle_live.gd`（真实服务器端到端：登录→进入→发 `player.move` 触发遇敌（server 参数 `--encounter-steps 1`）→ 收到 battle.start → 按状态走完一场（打/球/逃任选，断言 `battle.end` 与 `seq` 连续）→ 回地图；由 Lead 运行）。
- 文档：`docs/usum/qa/g3-client.md`（文件清单、测试命令、真实输出、未测项）。

## 8. 验收映射（`docs/project-plan-v3.md` §9.5）

| 验收项 | 证据 |
|---|---|
| 固定种子+队伍：属性克制 / 麻痹 / 睡眠 / 晴天 / 雨天 各 3 例 | sidecar `tests/` 可重复运行 + `docs/usum/battle/test-vectors.md` |
| 完整闭环：遇敌→选技能→回合推进→击败/捕获/逃跑→回地图→存档可读 | server 测试 + client 端到端（Lead 运行）+ QA 报告 |
| 客户端发 `battle.action`；服务端不接受客户端伤害数值（抓包） | server 测试：夹带 damage/hp 被忽略；`world.state`/DB 只反映 sidecar 结果 |
| 断线重连恢复当前回合，不重复伤害/结算 | server 测试 + `resume:true` 形状 + seq 连续 |
| 战斗期间主线程不卡；事件播放可跳过/加速（可选） | 客户端 UI 事件播放非阻塞；可加速开关 |

## 9. 明确不做 / 偏差（G3）

- 残血开战（开战回满）、服务端重启恢复进行中战斗、经验/升级/学招式、携带道具、训练家战、PvP、双打、Z 招式、Mega、天气特性/场地、队伍满 6 只后的箱子、switch（1v1 无替换）、精灵球以外的背包道具、保底捕捉机制之外的 USUM 细节差异（记入 differences.md）。
- 不解析官方文本全文；映射表为项目自有数据。
