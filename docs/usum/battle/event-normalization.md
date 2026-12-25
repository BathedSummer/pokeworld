# G3 事件归一化（Showdown 原始输出 → 契约事件）

> 实现：`javascript/showdown-sidecar/src/normalize.js`（`Normalizer.feed(line) → events[]`）、`src/battle.js`（帧处理与过滤）、`src/service.js`（动作层事件）。
> 契约依据：`docs/usum/battle/g3-contract.md` §3 事件表。字段以契约表为准；本文档说明**每一行 Showdown 输出去了哪里**、哪些被丢弃/去重、哪些事件由 sidecar 自己生成。

## 1. 数据流总览

```text
BattleStream chunk (type\n payload)
  ├─ "update"                     → 逐行 → Normalizer.feed → 事件（已去重）→ battle 事件缓冲
  ├─ "sideupdate"                 → 首行 p1|p2，其后行：
  │     "|request|{...}"          → 解析为 request（不是事件）：更新 hp/status/PP/可用招式/回合请求
  │     "|error|..."              → battle.errors（→ INTERNAL）
  ├─ "end"                        → JSON {winner:"P1"|"P2", turns} → _finalizeFromShowdown
  └─ 其它 chunk 类型              → 忽略
battle 事件缓冲
  ├─ 捕获失败回合：过滤掉 self 的 filler 招式 move 事件（隐藏 splash）
  ├─ 动作层自己 insert：ball / capture（捕获成功）、run（逃跑）
  └─ 响应 events[]（顺序即发生顺序）
```

- 初始 `start` 的事件：入场 `switch`×2 → 入场特性引发的 `ability` / `weather`（Showdown 对天气特性只发 `-weather`，不发 `-ability`）→ `turn 1`。
- 每次 `action(move)` 的 `events` **不含**上一回合结束时的 `turn N+1`（它已在上一响应的末尾）；失败/成功响应里 `turn` 事件只在 Showdown 发 `|turn|N` 时出现。
- 结束：Showdown 发 `|win|P1` 时，归一化为 `{"type":"end","winner":"self"}` 并作为该响应**最后一个事件**；`capture` / `run` 的最后一个事件分别是 `capture` / `run`（没有 `end` 事件，见 §5）。

## 2. 事件字段对照表（契约 §3）

`side` / `target` 取值：`"self"`（p1，玩家）或 `"opponent"`（p2，野生宝可梦）。Showdown ident（`p1a: Pikachu`）用 `toID` 判前缀：`p1*` → self，`p2*` → opponent；无法判定（例如空字符串）时该行丢弃。

| # | Showdown 行（`|` 分隔） | 归一化事件 | 字段来源 / 说明 |
|---|---|---|---|
| 1 | `\|turn\|N` | `{"type":"turn","turn":N}` | `N` 为整数；同时 `field.turn=N` |
| 2 | `\|switch\|p1a: Pikachu\|Pikachu, L5, M\|20/20` | `{"type":"switch","side":"self","speciesId":"pikachu","hp":20,"maxHp":20}` | `side` 由 ident 判定；`speciesId = toID(parts[3].split(",")[0])`；hp/maxHp 从 condition 解析（`25/25 par` → 25/25；`0 fnt` → 0）；写入 `field[side]` 并重置该侧 boosts |
| 3 | `\|move\|p1a: Pikachu\|Thunder Shock\|p2a: Rattata` | `{"type":"move","side":"self","moveId":"thundershock","moveName":"Thunder Shock","target":"opponent"}` | `moveId = toID(moveName)`；`target` 由第 5 段 ident 判定，若缺失/不可判定则不带 `target` 字段。**隐藏 filler 的 move 事件在捕获失败回合被过滤**（§6） |
| 4 | `\|-damage\|p1a: Pikachu\|15/20\|` 或 `\|-damage\|p1a: Pikachu\|0 fnt\|` | `{"type":"damage","target":"self","amount":5,"hp":15,"maxHp":20}` | `amount = max(0, 旧hp − 新hp)`（sidecar 自己维护 hp）；condition 带状态时一并更新 `field.status`；hp=0 时 `status=null`。`amount` 可为 0（例如替身/无效伤害行） |
| 5 | `\|-heal\|p1a: Pikachu\|18/20\|` | `{"type":"heal","target":"self","amount":3,"hp":18,"maxHp":20}` | `amount = max(0, 新hp − 旧hp)` |
| 6 | `\|-sethp\|p1a: Pikachu\|12/20\|` 或 `\|-sethp\|...\|0 fnt\|` | `damage` 或 `heal`（按差值符号） | 差值 0 → 不产生事件；新 hp 写入 field |
| 7 | `\|-status\|p1a: Pikachu\|par\|` | `{"type":"status","target":"self","status":"par"}` | 仅接受 `brn,par,slp,frz,psn,tox`（不在此集合的行丢弃）；写入 `field.status` |
| 8 | `\|-curestatus\|p1a: Pikachu\|par`（或 `-curestatus\|...\|[silent]`） | `{"type":"curestatus","target":"self"}` | `field.status=null` |
| 9 | `\|-boost\|p1a: Pikachu\|atk\|2\|` | `{"type":"boost","target":"self","stat":"atk","amount":2}` | `stat` 为 Showdown 缩写（atk/def/spa/spd/spe/accuracy/evasion）；内部记录每项 boost 值 |
| 10 | `\|-unboost\|p1a: Pikachu\|atk\|1\|` | `{"type":"boost","target":"self","stat":"atk","amount":-1}` | `amount = -raw` |
| 11 | `\|-setboost\|p1a: Pikachu\|atk\|-2\|` | `{"type":"boost","target":"self","stat":"atk","amount":delta}` | `delta = 新值 − 旧值`；delta=0 → 不产生事件 |
| 12 | `\|-clearboost\|...` / `-clearpositiveboost` / `-clearnegativeboost` / `-clearallboost` | 每个非零项一条 `boost`（`amount = −旧值`） | `-clearallboost` 对两侧所有非零项各发一条；无 boost 可清 → 无事件 |
| 13 | `\|-weather\|SunnyDay\|[upkeep]` | `{"type":"weather","weather":"sunnyday"}` | `weather = toID(parts[2])`；**与当前 weather 相同则丢弃**（所以晴天持续时的 `[upkeep]` 行不会重复发事件）；`field.weather` 初值 `"none"` |
| 14 | `\|-supereffective\|p2a: Rattata` | `{"type":"effectiveness","target":"opponent","value":2}` | 固定 2 |
| 15 | `\|-resisted\|p2a: Rattata` | `{"type":"effectiveness","target":"opponent","value":0.5}` | 固定 0.5 |
| 16 | `\|-immune\|p2a: Rattata` | `{"type":"effectiveness","target":"opponent","value":0}` | 固定 0 |
| 17 | `\|-crit\|p2a: Rattata` | `{"type":"crit","target":"opponent"}` | |
| 18 | `\|-miss\|p1a: Pikachu` | `{"type":"miss","target":"self"}` | `target` 是**未命中者**（攻击方） |
| 19 | `\|-fail\|p1a: Pikachu` | `{"type":"fail","target":"self"}` | 招式失败 |
| 20 | `\|cant\|p1a: Pikachu\|par` | `{"type":"cant","target":"self","reason":"par"}` | `reason` 原样取第 4 段（如 `par`/`slp`/`flinch`/`Disable`），可为空字符串 |
| 21 | `\|-faint\|p2a: Rattata\|0 fnt` | `{"type":"faint","target":"opponent","hp":0,"maxHp":19}` | `hp=0`，`status=null`；Showdown 在 Gen7 发 `-faint`（旧格式 `faint` 也接受） |
| 22 | `\|faint\|p2a: Rattata` | 同 21 | |
| 23 | `\|-ability\|p1a: Pikachu\|Static` | `{"type":"ability","target":"self","abilityId":"static"}` | `abilityId = toID(parts[3])`；特性名的 `[from]` 等后缀不在 parts[3] |
| 24 | `\|win\|P1` | `{"type":"end","winner":"self"}` | `P1` → self，其它（`P2`）→ opponent；作为最后一个事件 |
| 25 | `\|tie\|...` | `{"type":"end","winner":"opponent"}` | 1v1 范围内不会出现平局（Showdown tie 判 p2 胜）；仅为防御性映射 |
| 26 | 其它所有行 | 丢弃 | 见 §4 白名单/黑名单 |

字段类型：`turn` 整数；`hp/maxHp/amount` 整数（`amount` 恒 ≥0）；`value` 为 2 / 0.5 / 0；`status` 为上述 6 个小写缩写；`weather` 为 `sunnyday|raindance|sandstorm|hail|none`（其它 Showdown 天气 id 原样透传）；`stat` 为 Showdown 小写缩写；`reason`/`moveName`/`abilityId` 为原始/归一化字符串。

## 3. 去重与 `split` 处理

Showdown 对单打对战在 `|split|` 模式下把一回合输出拆成三段，避免把私密信息（如对手 request）漏给观察者：

```text
|split|p1
|request|{"side":{"id":"p1",...}, ...}        ← 仅 p1 可见的私有行（跳过）
|-damage|p2a: Rattata|12/19                  ← 共享行（正常解析）
```

`Normalizer.feed` 的确定性处理（逐场战斗一个 `Normalizer` 实例）：

1. 读到以 `|split|` 开头的行 → `splitStage = 1`，返回 `[]`。
2. 下一行（私有区）→ `splitStage = 2`，返回 `[]`（整行丢弃；`|request|`/`|error|` 的真值只来自 `sideupdate` 帧，不从 update 帧解析）。
3. 再下一行（共享区）→ `splitStage` 归 0，**照常解析**。注意共享区也可能出现与私有区相同的 `|-damage|` 等行（Showdown 的 split 结构在同一区块里重复了 switch/damage），所以没有任何特殊合并。
4. 每个事件产出前与 `lastEventKey`（`JSON.stringify(ev)`）比较：**与上一条已发出事件完全相同则丢弃**，否则更新 key 并发出。`lastEventKey` 跨 `feed` 调用保留（即跨帧/跨回合也生效），直到被不同事件覆盖。
   - 因此 `switch`/`damage`/`heal`/`effectiveness` 等因 split 重复出现的连续相同事件只保留第一条；同一回合内两次真正相同的连续事件（例如两段相同的 `|turn|`）也会被合并——对 1v1 无影响，属于可接受的保守去重。
   - 去重是"连续"级别：中间夹了别的事件就各自保留。

## 4. 丢弃的 Showdown 行（不进入事件流）

以下 tag 被显式忽略（`|` 后第一段）：

- **协议/元信息**：`t`（空行）、`""`、`upkeep`、`start`、`teamsize`、`player`、`gen`、`tier`、`gametype`、`clearpoke`、`poke`、`teampreview`、`rule`、`rated`、`raw`、`html`、`message`、`-message`、`-hint`、`-nothing`、`-anim`、`-block`、`-waiting`。
- **道具/特性/形态/回合内标记**：`-item`、`-enditem`、`-activate`、`-prepare`、`-start`、`-end`、`-singlemove`、`-singleturn`、`-fieldstart`、`-fieldend`、`-sidestart`、`-sideend`、`-mustrecharge`、`-hitcount`、`-ohko`、`-notarget`、`-zpower`、`-primal`、`-mega`、`-transform`、`-formechange`、`-copyvolatile`、`-cureteam`、`-clearfuturemove`、`-residual`、`-attract`、`-damage-heal`。
- **未列出的任何 tag**（例如 `-swapsideconditions`、`-primal` 等 1v1 不会出现的行）→ `_parse` 默认分支丢弃。新增 Showdown 行不会意外泄漏成未知事件。
- 不在 `sideupdate` 帧中的 `|request|` / `|error|` / `|` 帧行都不是事件（它们不经过 `Normalizer`）。
- `|split|` 后的私有行整行丢弃（§3）。
- `|-weather|` 与当前天气相同时丢弃（§2 #13）。
- `|-status|` 状态不在 6 种内时丢弃（§2 #7）。

## 5. sidecar 自己合成的事件（非 Showdown 行）

| 来源 | 事件 | 字段 |
|---|---|---|
| `action:"item"` 捕获判定后（成功/失败都发） | `ball` | `{"type":"ball","itemId":"pokeball"|"greatball"|"ultraball"|"masterball","shakes":0..3,"caught":true|false}` |
| 捕获成功 | `capture` | `{"type":"capture","speciesId":"<野生>","level":<野生等级>}`（随后战斗结束，`end.state.caught={speciesId,level,hp,maxHp}`） |
| `action:"run"` | `run` | `{"type":"run","ok":true}`（唯一事件；不与 Showdown 交互，故 `state.turn` 不变） |

- `ball.shakes`：失败时 0/1/2（破球发生在第 1/2/3 次摇晃后的概率判定，或 4 次全过但第 4 次失败——对外仍截断为 3 以内）；成功恒为 3。`masterball` 直接 `3/true`。
- 捕获成功/逃跑之后没有 Showdown `|win|` 行，因此**没有 `end` 事件**；结束由 `end.result`（`capture`/`run`）表达，与契约 §2.1 / §2.5 一致。`events` 的最后一个事件分别是 `capture` / `run`。
- 捕获成功后不推进 Showdown 回合（`state.turn` 与 `state.turns` 保持当前值）；捕获失败会推进一个完整回合（`state.turn` 增加），filler 相关事件被过滤（§6）。

## 6. 捕获失败回合的隐藏 filler 过滤

为了让野生宝可梦在玩家丢球失败后照常行动（按契约 §2.5），sidecar 给 p1 队伍附带一个**隐藏第 5 招**（默认 `splash`；若玩家 4 招已含 `splash`，依次改用 `celebrate` / `happyhour` / `focusenergy` / `magnetrise` / `laserfocus` 中第一个未被使用的 Gen7 招式）。该回合写入 `>p1 move <filler>` 与 `>p2 move <野生招式>`，Showdown 输出后：

- 过滤 `events` 中 **`ev.type==="move" && ev.side==="self" && ev.moveId===fillerId`** 的条目（例如 `|move|p1a: Pikachu|Splash|p1a: Pikachu`）。
- Showdown 随后的 `|-nothing` 本就在丢弃白名单中，因此无需额外处理。
- 玩家真实招式的 PP 不受影响；`state.self.moves` 从不包含 filler（见 `sidecar-protocol.md` §4）。`_selfOptions` 也排除 filler，玩家 `action:"move"` 选它 → `ACTION_INVALID`。
- 野生宝可梦的 `move`/`damage`/`status`/`cant` 等事件全部照常保留，`state.turn` 递增。

真实轨迹示例（`test-vectors.md` 的 `full-capture-balls` / `capture-fail`）：失败回合的事件序列为 `ball(shakes,caught:false)` → 对手 `move` → 可能的 `damage`/`effectiveness` 等 → `turn 2`，其中没有 self 的 `move`/`-nothing`。

## 7. 与契约 §3 的核对说明（实现细节）

- 契约事件表之外**没有**新增事件类型；sidecar 合成的事件（`ball`/`capture`/`run`）在契约 §2.5 / §3 中定义。
- `switch` 事件同时是初始入场事件（`hp/maxHp` 为满血）；它也会更新 `Normalizer` 的 `field[side]`（speciesId/hp/maxHp/status），后续 `damage`/`faint` 用它计算 `amount` 与 `hp`。
- `damage.amount` 由 sidecar 维护的 hp 差计算，不读取 Showdown 行里的 `[from]` 等额外段；`|-damage|...|0 fnt` 产生 `hp:0` 且 `status:null`。
- `-status` 只映射契约列的 6 种状态；`tox` 是 Showdown 的剧毒（`psn` 的变体）——在 `state.status` 和 `status` 事件中原样保留为 `"tox"`。
- `-boost`/`-unboost` 的 `amount` 为有符号整数；`stat` 为 Showdown 缩写（`accuracy`/`evasion` 也在其中）。
- `weather` 只有**变化**才发事件（相同天气的 `[upkeep]` 行不会重复）；`-weather|none` 会发 `{"type":"weather","weather":"none"}`（例如天气到期）。
- `end` 事件只来自 Showdown `|win|`（`winner` 相对 self）；`capture`/`run` 无 `end` 事件，见 §5。
- 结束响应中的 `state` 字段取自 `end.state`（含 `caught`）；进行中的 `state` 没有 `caught` 字段。`end` 对象没有 `winner` 字段，胜负由 `result` 表达。
- 未知行、含 `[from]`/`[of]` 等后缀的行不会产生额外字段；后缀段仅在需要取值（如 `parts[3]`/`parts[4]`）时被读取，不影响输出。

## 8. 事件测试

`javascript/showdown-sidecar/tests/events.test.js` 对 8 条真实 Showdown 轨迹断言**完整事件列表相等**并逐事件检查契约字段存在性与类型：

| 向量 | 触发的 Showdown 行 | 断言的事件序列要点 |
|---|---|---|
| `boost-growl` | `-unboost\|p2a: Rattata\|atk\|1`、`-boost\|p2a: Rattata\|atk\|1` | `move(self,growl)` → `boost(opponent,atk,-1)` → `move(opponent,*)` → … → `turn 2` |
| `heal-recover` | `-heal\|p1a: Chansey\|…` | `move(self,recover)` → `heal(self, amount)` |
| `cure-refresh` | `-curestatus\|p1a: Chansey\|par` + `-curestatus\|p1a: Chansey\|[silent]` 之一 | `move(self,refresh)` → `curestatus(self)` |
| `ability-intimidate` | `-ability\|p2a: Rattata\|Intimidate` + `-unboost\|p1a: Pikachu\|atk\|1` | `switch(opponent)` → `ability(opponent,intimidate)` → `boost(self,atk,-1)` |
| `resisted-ember` | `-resisted\|p2a: ...` | `move(self,ember)` → `effectiveness(opponent,0.5)` → `damage(...)` |
| `immune-tackle` | `-immune\|p2a: ...` | `move(self,tackle)` → `effectiveness(opponent,0)` |
| `weather-expire` | `-weather\|Sandstorm\|[upkeep]` 等 | 只出现变化时的 weather 事件，`[upkeep]` 不重复 |
| `boost-unboost2` | `-unboost\|p1a: ...\|def\|1`、`-unboost\|...\|atk\|2` | 两条 `boost`（amount −1 / −2），`stat` 与 `amount` 各自正确 |

完整轨迹（输入 + 全部事件）见 `test-vectors.md` 的「事件归一化」章节。
