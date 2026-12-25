# G3 sidecar 协议（Java 服务端 ↔ Showdown sidecar）

> 实现：`javascript/showdown-sidecar/src/main.js`（入口）。契约来源：`docs/usum/battle/g3-contract.md` §2。
> 本文档描述**已实现**的本地协议（stdio JSON 行）、错误码、每个 op 的字段与语义、示例与集成注意。
> 事件字段见 `event-normalization.md`；映射数据见 `data-mapping.md`；规则向量见 `test-vectors.md`。

## 1. 进程与传输

```text
node <repo>/javascript/showdown-sidecar/src/main.js
```

- **与 cwd 无关**：入口、依赖与映射路径都由 `import.meta.url` / `createRequire(import.meta.url)` 推导：
  - `pokemon-showdown` 解析自 `javascript/showdown-sidecar/node_modules`（`npm install --registry=https://registry.npmjs.org pokemon-showdown@0.11.11`；`node_modules/` 被 `javascript/showdown-sidecar/.gitignore` 忽略，不入库）。
  - 映射数据目录：`<repo>/data/usum/mapping`，可用环境变量 `POKEWORLD_MAPPING_DIR` 覆盖（测试/夹具用）。
  - 服务端在任意 cwd（如 `java/server` 目录）spawn 都能工作（`protocol.test.js` 有专门用例）。
- **stdin**：每行一个 UTF-8 JSON 请求（`\n` 或 `\r\n` 结尾；前后空白与空行忽略）。
- **stdout**：每行一个 UTF-8 JSON 响应，**只**写协议响应。入口把 `console.log` 重定向到 stderr，依赖或调试代码不会污染 stdout（`protocol.test.js` 有纯净性用例：stdout 每一行都能 `JSON.parse`）。
- **stderr**：诊断（启动首行 `[sidecar] ready`、`[sidecar] internal error (op=...)`、映射文件缺失提示等）。客户端/服务端不得解析 stderr 做业务判断。
- **串行**：`readline` 逐行读入 → Promise 队列按**到达顺序**逐个处理；一个请求的响应写完才开始下一个。响应中的 `id` 与请求一致，用于关联。
- **退出**：
  - `shutdown`：先写完响应 `{"id":...,"ok":true,"shutdown":true}`，然后 `process.exit(0)`（之后到达的 stdin 行不再处理）。
  - stdin EOF：处理完队列里已读到的请求后 `process.exit(0)`（进行中的战斗不阻塞退出）。
  - 未捕获异常 / 未处理 Promise 拒绝：stderr 打印后 `process.exit(1)`；stdout 管道断开（写失败）时安静退出 0。

## 2. 信封与错误码

请求（`id` 可省略，任意 JSON 值；服务端一般用整数或字符串）：

```json
{"id": 7, "op": "action", "battleId": "b-1a2b3c4d", "action": "move", "moveId": "thundershock"}
```

成功响应：`{"id":<原样回显>,"ok":true, ...op 的字段}`；失败响应：`{"id":<原样回显>,"ok":false,"error":{"code":"...","message":"..."}}`。
失败响应**没有** `events`/`state`/`end`，且出错的请求不产生副作用（例如被拒的 `action` 不推进回合，战斗仍可继续行动）。

| 错误码 | 触发条件（已实现） |
|---|---|
| `BAD_REQUEST` | 整行不是合法 JSON（此时 `id` 为 `null`）；JSON 不是对象；缺少/非字符串 `op`；未知 `op`；`dex`/`start` 的 `speciesId` 未知或缺失、`level` 不是 1..100 的整数、`moves` 不是 1..4 个互不重复的 Gen7 招式、`seed` 不是 4 个 0..4294967295 的整数；`start` 的 `battleId` 缺失或已存在；`action:"move"` 缺 `moveId`、`action:"item"` 缺 `itemId`、`action` 缺 action 字符串；`stop` 的 `battleId` 缺失 |
| `BATTLE_NOT_FOUND` | `action` / `stop` 的 `battleId` 不在进程内（从未 start、已 `stop`、或错误拼写） |
| `BATTLE_ALREADY_ENDED` | 战斗已经结束（`win`/`lose`/`capture`/`run`）后再次 `action`；battleId 仍可 `stop` 清理 |
| `ACTION_INVALID` | `action` 不是 `move` / `item` / `run`（例如 `switch`）；`moveId` 不在**当前可用招式**里（未知招式、被禁用、PP 为 0、或尝试选隐藏 filler）；`itemId` 不是 4 种球之一；当前没有可行动的回合 |
| `INTERNAL` | Showdown 流异常、Showdown 拒绝了 sidecar 写入的选择、`start` 时 Showdown 没有给出下一回合请求等内部错误。`message` 是诊断文本，调用方不应依赖其内容做业务判断 |

校验顺序（`action`）：`battleId` 存在 → 战斗未结束 → action 类型 → 具体字段 → 动作合法性。`stop` 对已结束但未 stop 的战斗仍成功（返回 `stopped:true` 并删除）。
请求中多带的字段（如 `damage`、`hp`、`events`、`end`、`ok`、`pong`）一律忽略，sidecar 只认自己的计算结果（有专门用例）。

## 3. op 一览

| op | 请求字段 | 成功响应字段 |
|---|---|---|
| `ping` | —（其余字段忽略） | `pong:true`、`engine:"pokemon-showdown"`、`version:"0.11.11"` |
| `dex` | `speciesId`、`level` | `speciesId`、`level`、`maxHp`、`types[]`、`moves[]` |
| `start` | `battleId`、`seed`、`self{speciesId,level,moves?}`、`opponent{speciesId,level,moves?}` | `battleId`、`events[]`、`state{}`、`end:null` |
| `action` | `battleId`、`action`、`moveId?`/`itemId?` | `battleId`、`events[]`、`state{}`、`end`（未结束为 `null`） |
| `stop` | `battleId` | `battleId`、`stopped:true` |
| `shutdown` | — | `shutdown:true`，写完响应后进程退出 0 |

### 3.1 `ping`

```json
{"id":1,"op":"ping"}
{"id":1,"ok":true,"pong":true,"engine":"pokemon-showdown","version":"0.11.11"}
```

`version` 读取自已安装的 `pokemon-showdown` 的 `package.json`。

### 3.2 `dex`

```json
{"id":"dex-1","op":"dex","speciesId":"pikachu","level":5}
{"id":"dex-1","ok":true,"speciesId":"pikachu","level":5,"maxHp":20,"types":["electric"],
 "moves":[{"id":"growl","name":"Growl","type":"normal","category":"status","power":null,"accuracy":100,"pp":64,"maxpp":64},
          {"id":"tailwhip","name":"Tail Whip","type":"normal","category":"status","power":null,"accuracy":100,"pp":48,"maxpp":48},
          {"id":"thundershock","name":"Thunder Shock","type":"electric","category":"special","power":40,"accuracy":100,"pp":48,"maxpp":48}]}
```

- `speciesId` 用 Showdown `toID` 归一（大小写/空格不敏感，`"Pikachu"` 也可）；未知物种或非法 level → `BAD_REQUEST`。
- `maxHp` 用契约 §2.2 的台面 set（IV 31 / EV 0 / 中性性格；Shedinja 固定 1）。
- `moves` 按契约 §2.2 **默认招式推导**（gen7 升级招式 `7L<n>`，取 ≤level 的最高等级，按等级降序、并列按 moveId 升序，前 4；一个都没有 → `tackle`）。`dex` 不接受自定义招式，永远返回默认招式（与 `start` 省略 `moves` 时一致）。
- 招式行的 `pp/maxpp` 是 **Showdown 满 PP 强化后的实际值**：`floor(基础 pp × 8 / 5)`（`noPPBoosts` 招式如 splash 除外）。Pikachu L5 的默认招式是 growl@5、tailwhip@1、thundershock@1（按等级降序 → 并列按 moveId 升序）。
- `types` 小写；`power` 为 `basePower > 0 ? basePower : null`；`accuracy` 不是数字时为 `null`。

### 3.3 `start`

| 字段 | 约束 |
|---|---|
| `battleId` | 非空字符串，**进程内唯一**；重复 start 同一 id → `BAD_REQUEST`（不会替换已有战斗） |
| `seed` | 4 个整数，各 `0..4294967295`；原样作为 Showdown `gen7customgame` 的 seed（Showdown 自己按 16 位使用） |
| `self` (p1) | `{speciesId, level, moves?}`；`speciesId` 必须是 Gen7 Dex 存在的物种（`rattataalola` 这类形态用 Showdown id）；`level` 整数 1..100；`moves` 省略/null → 2.2 默认招式，否则 1..4 个互不重复的 Gen7 招式（`recharge`/`struggle` 不可指定）。非法 → `BAD_REQUEST` |
| `opponent` (p2) | 同 `self` |

台面 set（两侧相同）：IV 31 / EV 0 / 中性（Hardy）性格 / 特性取该物种第一个非隐藏常规特性（槽 `0` 优先，其次 `1`，都没有则留空）/ 无携带道具；p1 名 `P1`，p2 名 `Wild`；格式 `gen7customgame`。

**隐藏第 5 招**：p1 的队伍额外附带一个"无声"招式（默认 `splash`；若玩家 4 招里已有 splash，则依次改用 `celebrate` / `happyhour` / `focusenergy` / `magnetrise` / `laserfocus` 中第一个未被玩家使用的 Gen7 招式），仅用于捕获失败回合让野生宝可梦行动。它不会出现在 `state.moves`，玩家选它 → `ACTION_INVALID`，失败回合的 filler `move` 事件会被过滤（见 `event-normalization.md`）。

成功响应：`battleId, events, state, end:null`。`events` 是初始入场序列：`switch(self)`、`switch(opponent)`、入场特性触发的 `ability`/`weather`（例如 Intimidate → `ability`；Drought/Drizzle → `weather`；Showdown 对天气特性不发 `ability` 行）、最后 `turn 1`。
示例：

```json
{"id":"b1","ok":true,"battleId":"demo-1",
 "events":[{"type":"switch","side":"self","speciesId":"pikachu","hp":20,"maxHp":20},
           {"type":"switch","side":"opponent","speciesId":"rattata","hp":15,"maxHp":15},
           {"type":"turn","turn":1}],
 "state":{"turn":1,"self":{"speciesId":"pikachu","level":5,"hp":20,"maxHp":20,"status":null,"moves":[...]},
          "opponent":{"speciesId":"rattata","level":3,"hp":15,"maxHp":15,"status":null}},
 "end":null}
```

（真实输出为单行，这里为阅读方便换行。）

### 3.4 `action`

| 字段 | 说明 |
|---|---|
| `battleId` | 已 start 且未结束的战斗 |
| `action` | `move` \| `item` \| `run`（`switch` 等 → `ACTION_INVALID`） |

**`move`**（`moveId` 必填）
- `moveId` 用 `toID` 归一后，必须属于**当前可用招式**：玩家真实 4 招中未被禁用（Showdown request 的 `disabled`）且 PP>0 的招式；否则 `ACTION_INVALID`（错误信息列出可用招式）。
- sidecar 同时为野生一方决定招式：在对手当前 request 的可用招式（未禁用、报告了 PP 时要求 PP>0；被锁定的招式条目没有 pp 字段仍可入选）中，用 **choice PRNG** 均匀选一个；无可用时写 `>p2 move 1`（契约 §2.1）。
- 写入 `>p1 move <moveId>` 与 `>p2 move <p2Move>`，收集本回合全部 Showdown 输出并归一化。回合结束时若未分出胜负，`state.turn` 已递增到下一回合。
- 若 Showdown 对选择回了 `|error|`，本次 action 返回 `INTERNAL`（不会返回半截状态）。

**`item`**（`itemId` 必填）
- `itemId` 用 `toID` 归一后必须是 `items.json` 中 `kind:"ball"` 的 4 种：`pokeball`×1.0、`greatball`×1.5、`ultraball`×2.0、`masterball`（必中）；其它 → `ACTION_INVALID`。
- sidecar **不检查、不扣减**背包球数（服务端责任：先扣球再发 action）。
- 捕获判定用独立的 **capture PRNG** 流（公式见 §5），不消耗 Showdown 战斗随机数。
- **成功**：`events = [{"type":"ball","itemId":...,"shakes":3,"caught":true}, {"type":"capture","speciesId":...,"level":...}]`；`end.result = "capture"`；`end.state.caught = {speciesId, level, hp, maxHp}`；**不再推进 Showdown 回合**（`state.turn` 不变）。`shakes` 为 0..3（成功恒为 3），`caught` 为 `true`。
- **失败**：`events[0] = {"type":"ball","itemId":...,"shakes":0|1|2,"caught":false}`，随后写 `>p1 move <隐藏 filler>` 与 `>p2 move <野生招式>` 进入下一回合：野生宝可梦照常行动（其 `move` 等事件保留），filler 的 `move` 事件与一切 `splash` 相关输出被过滤；`state.turn` 递增；`end:null`；不扣玩家真实招式 PP。
- 4 次摇晃全过即捕获（`shakes` 对外最多 3）；`masterball` 直接 `shakes:3, caught:true`；`a >= 255` 也是直接捕获（`shakes:3`）。

**`run`**
- 无额外字段。Gen7 野生逃跑必成功：`events = [{"type":"run","ok":true}]`（唯一一个事件），`end.result = "run"`，`end.state.caught = null`，`state.turn` 不变；不与 Showdown 交互。

`action` 成功响应示例（捕获成功，真实输出换行显示）：

```json
{"id":"c1-1","ok":true,"battleId":"demo-cap",
 "events":[{"type":"ball","itemId":"masterball","shakes":3,"caught":true},
           {"type":"capture","speciesId":"rattata","level":5}],
 "state":{"turn":1,"turns":1,"self":{...},"opponent":{"speciesId":"rattata","level":5,"hp":19,"maxHp":19,"status":null},
          "caught":{"speciesId":"rattata","level":5,"hp":19,"maxHp":19}},
 "end":{"result":"capture","state":{"turn":1,"turns":1,"self":{...},"opponent":{...},
          "caught":{"speciesId":"rattata","level":5,"hp":19,"maxHp":19}}}}
```

### 3.5 `stop`

删除一场战斗并关闭其 Showdown 流：`{"id":"s1","op":"stop","battleId":"demo-1"}` → `{"id":"s1","ok":true,"battleId":"demo-1","stopped":true}`。未知 battleId → `BATTLE_NOT_FOUND`。`stop` 之后该 battleId 的 `action` → `BATTLE_NOT_FOUND`（战斗已被删除，不再返回 `BATTLE_ALREADY_ENDED`）。
已结束（win/lose/capture/run）但未 stop 的战斗仍可 `stop`；结束后未 stop 直接 `action` → `BATTLE_ALREADY_ENDED`。

### 3.6 `shutdown`

`{"id":"end","op":"shutdown"}` → `{"id":"end","ok":true,"shutdown":true}`，stdout 写完后进程以 0 退出。

## 4. `state` 与 `end` 形状

进行中的 `state`（与契约 §2.3 一致；注意**没有** `caught` 字段）：

```json
{
  "turn": 1,
  "self": {"speciesId":"pikachu","level":5,"hp":20,"maxHp":20,"status":null,
           "moves":[{"id":"thundershock","name":"Thunder Shock","type":"electric","category":"special","power":40,"accuracy":100,"pp":48,"maxpp":48}]},
  "opponent": {"speciesId":"rattata","level":3,"hp":15,"maxHp":15,"status":null}
}
```

- `turn`：从 1 起；每当 Showdown 输出 `|turn|N` 就更新为该 N（即一回合动作完成后变为下一回合号）。捕获成功 / 逃跑不改变它。
- `self.moves`：**当前玩家可选择的真实招式**（隐藏 filler 永远不出现）。每次行动后取自最新的 Showdown `|request|`（`active[0].moves` 里去掉 filler）；战斗结束后取队伍 4 招 + sidecar 镜像的 PP。行字段：`id`、`name`（Showdown 英文名）、`type`（小写）、`category`（`physical|special|status`）、`power`（可为 `null`）、`accuracy`（可为 `null`）、`pp`（当前）、`maxpp`。
- **`pp/maxpp` 是 Showdown 实际值**：台面 set 默认满 PP 强化，`floor(基础 pp × 8 / 5)`（`noPPBoosts` 招式除外）。所以 thundershock 48、tackle 56、growl 64、discharge 24、thunderbolt 24、growl 64——与 `moves.json` 的基础 `pp` 不同（30/35/40/15/15/40）。
- `status`：`null` 或 `par|slp|brn|psn|tox|frz`（来自 `|request|` 的 condition 或归一化事件跟踪）。
- `opponent`：**不含 `moves`**（契约 §2.3）；字段为 `speciesId, level, hp, maxHp, status`。
- 结束后响应里的 `state` **就是** `end.state`（含 `caught` 字段）。

`end`（契约 §2.1）：

```json
{"result":"win","state":{"turn":1,"turns":1,"self":{...},"opponent":{...},"caught":null}}
```

- `result` 相对玩家（p1=self）：`win` 对手倒下、`lose` 自己倒下、`run` 逃跑、`capture` 捕获成功。
- `state.turns`：`win`/`lose` 取 Showdown `end` chunk 的 `turns`；`capture`/`run` 取当时的 `state.turn`。
- `state.caught`：仅 `capture` 时为 `{speciesId, level, hp, maxHp}`（被捕获的野生宝可梦，hp 为捕获瞬间的当前 HP），其余为 `null`。
- **`end` 形状里没有 `winner` 字段**（契约 §2.1 未定义）；胜负由 `result` 表达。事件流里的 `{"type":"end","winner":"self"|"opponent"}` 是另一回事，只在 Showdown `|win|` 时产生并作为**最后一个事件**（`capture`/`run` 的最后一个事件分别是 `capture` / `run`，没有 `end` 事件）。

## 5. 确定性

- 不使用 `Math.random()`、`Date`、系统时间或性能计时。唯一的 timer 是等待 Showdown 回包的 8 秒**死锁保护**（`unref`；正常路径同步完成、不会触发，且结果与时间无关）。
- 从 `seed` 派生两条**互相独立、也与 Showdown 战斗 PRNG 独立**的流（`src/rng.js`）：
  - `choice`：野生宝可梦选招——每次选择消耗 1 个随机数，`floor(r × 可选项数)` 取可用招式之一；
  - `capture`：捕获摇晃——`a < 255` 时最多 4 次，每次 `floor(r × 65536)` 得 `[0, 65535]` 的整数，与 `b` 比较（`r < b` 算通过一次，否则破球）。
  - 算法：`hashSeed(seed, label)`（`0x9e3779b9` 初值，混入 4 个 seed 整数与 label 字符，再末轮雪崩）→ mulberry32。
- Showdown 战斗随机数只来自 `>start {"formatid":"gen7customgame","seed":[...]}`；sidecar 不向其喂随机数。
- 结果：同 `seed` + 同队伍 + 同动作序列 → 同事件序列、同 `state`、同 `end`；`tests/determinism.test.js` 用两个全新进程跑同一请求脚本，stdout **逐字节相同**。

## 6. 真实会话示例

以下是一次真实运行（`node src/main.js`，stdin 依次写入左侧请求）的**原始 stdout 行**（除标明处外未改动；长行在此为阅读方便折行）：

```json
{"id":1,"op":"ping"}
{"id":"dex-1","op":"dex","speciesId":"pikachu","level":5}
{"id":"b1","op":"start","battleId":"demo-1","seed":[1,2,3,4],"self":{"speciesId":"pikachu","level":5},"opponent":{"speciesId":"rattata","level":3}}
{"id":"b1-1","op":"action","battleId":"demo-1","action":"run"}
{"id":"b1-2","op":"action","battleId":"demo-1","action":"item","itemId":"pokeball"}
{"id":"b1-3","op":"action","battleId":"demo-1","action":"move","moveId":"thundershock"}
{"id":"x","op":"stop","battleId":"nope"}
{"id":"end","op":"shutdown"}
```

```json
{"id":1,"ok":true,"pong":true,"engine":"pokemon-showdown","version":"0.11.11"}
{"id":"dex-1","ok":true,"speciesId":"pikachu","level":5,"maxHp":20,"types":["electric"],"moves":[{"id":"growl","name":"Growl","type":"normal","category":"status","power":null,"accuracy":100,"pp":64,"maxpp":64},{"id":"tailwhip","name":"Tail Whip","type":"normal","category":"status","power":null,"accuracy":100,"pp":48,"maxpp":48},{"id":"thundershock","name":"Thunder Shock","type":"electric","category":"special","power":40,"accuracy":100,"pp":48,"maxpp":48}]}
{"id":"b1","ok":true,"battleId":"demo-1","events":[{"type":"switch","side":"self","speciesId":"pikachu","hp":20,"maxHp":20},{"type":"switch","side":"opponent","speciesId":"rattata","hp":15,"maxHp":15},{"type":"turn","turn":1}],"state":{"turn":1,"self":{"speciesId":"pikachu","level":5,"hp":20,"maxHp":20,"status":null,"moves":[{"id":"growl","name":"Growl","type":"normal","category":"status","power":null,"accuracy":100,"pp":64,"maxpp":64},{"id":"tailwhip","name":"Tail Whip","type":"normal","category":"status","power":null,"accuracy":100,"pp":48,"maxpp":48},{"id":"thundershock","name":"Thunder Shock","type":"electric","category":"special","power":40,"accuracy":100,"pp":48,"maxpp":48}]},"opponent":{"speciesId":"rattata","level":3,"hp":15,"maxHp":15,"status":null}},"end":null}
{"id":"b1-1","ok":true,"battleId":"demo-1","events":[{"type":"run","ok":true}],"state":{"turn":1,"turns":1,"self":{"speciesId":"pikachu","level":5,"hp":20,"maxHp":20,"status":null,"moves":[{"id":"growl","name":"Growl","type":"normal","category":"status","power":null,"accuracy":100,"pp":64,"maxpp":64},{"id":"tailwhip","name":"Tail Whip","type":"normal","category":"status","power":null,"accuracy":100,"pp":48,"maxpp":48},{"id":"thundershock","name":"Thunder Shock","type":"electric","category":"special","power":40,"accuracy":100,"pp":48,"maxpp":48}]},"opponent":{"speciesId":"rattata","level":3,"hp":15,"maxHp":15,"status":null},"caught":null},"end":{"result":"run","state":{"turn":1,"turns":1,"self":{"speciesId":"pikachu","level":5,"hp":20,"maxHp":20,"status":null,"moves":[{"id":"growl","name":"Growl","type":"normal","category":"status","power":null,"accuracy":100,"pp":64,"maxpp":64},{"id":"tailwhip","name":"Tail Whip","type":"normal","category":"status","power":null,"accuracy":100,"pp":48,"maxpp":48},{"id":"thundershock","name":"Thunder Shock","type":"electric","category":"special","power":40,"accuracy":100,"pp":48,"maxpp":48}]},"opponent":{"speciesId":"rattata","level":3,"hp":15,"maxHp":15,"status":null},"caught":null}}}
{"id":"b1-2","ok":false,"error":{"code":"BATTLE_ALREADY_ENDED","message":"battle demo-1 has already ended"}}
{"id":"b1-3","ok":false,"error":{"code":"BATTLE_ALREADY_ENDED","message":"battle demo-1 has already ended"}}
{"id":"x","ok":false,"error":{"code":"BATTLE_NOT_FOUND","message":"unknown battle: nope"}}
{"id":"end","ok":true,"shutdown":true}
```

进程退出码 0；stderr 只有 `[sidecar] ready`。注意：同一批次里 `stop nope` 返回错误但不影响后续 `shutdown`。

## 7. 与服务端集成注意

- 服务端职责（契约 §2.6 / §5）：懒启动、5 s 请求超时、超时/退出的杀进程重拉、把 `BATTLE_*`/`ACTION_INVALID` 映射成线上错误码（`BATTLE_NOT_FOUND` / `BATTLE_ACTION_INVALID` 等）、扣背包球、把事件按 `seq` 转发并落库、按 `end.state` 回写队伍/session。
- 一次 `action` 的响应里 `events` 与 `end` 是原子的：要么同时成功，要么（错误时）什么都没变。
- `battleId` 在 sidecar 进程内唯一；服务端重拉 sidecar 后旧战斗全部丢失（契约 §2.6：进行中战斗按失败结束并写日志）。
- 事件顺序：`start` 的 events 里最后一条是 `turn 1`；`action` 的 events 里不再重复上一回合的 `turn`（`turn N+1` 出现在该动作的末尾）。跨响应的连续重复事件由 Normalizer 去重（同一场战斗内跨响应也生效）。
- 服务端**不必**把 sidecar 的 `error.message` 原样发给客户端（它是英文诊断）；用 `error.code`。

## 8. 协议测试

`javascript/showdown-sidecar/tests/protocol.test.js`（22 个用例，全部经真实进程 `node src/main.js` 走 stdio）：

- `ping` 字段与 id 回显（字符串/数字/Unicode）；无 id → `id:null`；未知 op / 缺 op → `BAD_REQUEST`。
- `dex`：pikachu L5 的 maxHp/types/默认招式；大小写不敏感；非法输入 `BAD_REQUEST`。
- 非法 JSON / 非对象 JSON → `id:null, BAD_REQUEST`；空行忽略；CRLF 与空白容忍；流水线请求按序响应。
- 客户端多带的 `ok/pong/events/damage/hp/state/end` 被忽略。
- `start` 输入校验（失败不注册战斗）；`start` 响应形状与初始事件。
- `action` 输入错误：`BATTLE_NOT_FOUND` / `ACTION_INVALID` / `BAD_REQUEST`；被拒动作后战斗仍可继续。
- `stop` 未知 → `BATTLE_NOT_FOUND`；stop 后 action → `BATTLE_NOT_FOUND`。
- `shutdown` 写完响应后退出 0；stdin EOF 正常退出 0；未关闭的战斗不阻塞退出。
- 从其它 cwd spawn 仍工作；stdout 行全是纯 JSON、stderr 承载诊断。

规则相关测试：`tests/dex.test.js`（默认招式/台面 set/PP）、`tests/vectors.test.js`（21 条规则向量）、`tests/events.test.js`（8 条事件归一化轨迹）、`tests/battle.test.js`（5 条完整战斗）、`tests/determinism.test.js`（逐字节确定性）。全部通过 `npm test` 运行。
