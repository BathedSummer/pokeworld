# G3 规则测试向量与完整事件轨迹

> 本文档由 `node tools/dump-test-vectors-doc.mjs` 从**真实 sidecar 进程**（`node src/main.js`，固定 seed）生成，每次运行结果逐字节一致。
> 对应的自动断言：`javascript/showdown-sidecar/tests/vectors.test.js`（21 条规则向量）、`tests/events.test.js`（8 条事件归一化向量）、`tests/battle.test.js`（5 条完整战斗）。测试断言的是关键事件/结果子集；本文档列出**每一步的完整事件序列**。

## 运行方式

```powershell
cd javascript/showdown-sidecar
npm test                        # 全部测试（6 个测试文件，69 个用例）
node --test tests/vectors.test.js
node --test tests/events.test.js
node --test tests/battle.test.js
node tools/dump-test-vectors-doc.mjs   # 重新生成本文档
```

## 约定

- 字段定义见 `docs/usum/battle/g3-contract.md` §3 与 `docs/usum/battle/sidecar-protocol.md`；`p1 = self`（玩家）、`p2 = opponent`（野生宝可梦）。
- 一条「完整事件序列」= `start` 响应的 `events`，后跟每个动作响应的 `events`，按顺序拼接。`start` 的末尾总是 `turn 1`。
- 事件按契约规定去重（连续重复事件只保留一条；`|split|` 造成的重复 switch/damage 已处理）。
- 状态里的 hp/pp 取 Showdown Gen7 引擎实际值：等级 5 起 IV 31/EV 0、满 PP 强化（`pp = floor(基础pp × 8 / 5)`），所以 `maxpp` 比招式表 `pp` 大（如 thundershock 48、tackle 56、growl 64）。
- 野生对手的招式由 sidecar 用 seed 派生的 PRNG 决定（不使用 `Math.random()`，不消耗 Showdown 战斗随机数）；捕获判定用另一条独立的 seed 派生 PRNG 流。
- 结果：`end=null` 表示仍在进行；`end.state.turns` 为回合数；`end.state.caught` 只在 `capture` 时非空。

## 覆盖矩阵（契约 §8 要求的 5 类，每类 ≥ 3 例）

| 类别 | 数量 | 向量 id |
|---|---|---|
| effectiveness（属性克制（effectiveness 2）） | 5 | `sup-fire`、`sup-water`、`sup-electric`、`sup-flying`、`sup-fighting` |
| par（麻痹（par）） | 4 | `par-nuzzle-opp`、`par-nuzzle-self`、`par-thunderwave`、`par-glare` |
| slp（睡眠（slp）） | 4 | `slp-spore-opp`、`slp-spore-self`、`slp-hypnosis`、`slp-sleeppowder` |
| sunnyday（晴天（sunnyday）） | 4 | `sun-vulpix`、`sun-castform`、`sun-drought`、`sun-ninetales` |
| raindance（雨天（raindance）） | 4 | `rain-squirtle`、`rain-castform`、`rain-drizzle`、`rain-wingull` |
| 事件归一化（boost/heal/fail/curestatus/ability/effectiveness 0.5·0/weather 到期） | 8 | `boost-growl`、`heal-recover`、`cure-refresh`、`ability-intimidate`、`resisted-ember`、`immune-tackle`、`weather-expire`、`boost-unboost2` |
| 完整战斗（win/lose/capture/run） | 5 | `full-win`、`full-lose`、`full-capture-master`、`full-capture-balls`、`full-run` |

断言函数 `hasEvent(events, {type, match})`：事件 `type` 相同且 `match` 的每个键值都相等。`expect` 为主断言，`also` 为次级断言；`expectEnd` 为期望的 `end.result`（`null` 表示应保持未结束）。

## 1. 规则向量（21 条，`tests/vectors.test.js`）

### effectiveness — 属性克制（effectiveness 2）（5 条）

### `sup-fire` — 火 → 草/毒（ember on bulbasaur）2×

- **关键断言**：`effectiveness {"target":"opponent","value":2}；expectEnd=null`
- **seed**：`[101,102,103,104]`
- **我方 self (p1)**：`{"speciesId":"charmander","level":10,"moves":["ember"]}`
- **对手 opponent (p2)**：`{"speciesId":"bulbasaur","level":5,"moves":["tackle"]}`
- **动作序列**：`move ember`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 9 条；start 的 3 条 + 各动作 6）：

```text
 1. switch self charmander hp=30/30
 2. switch opponent bulbasaur hp=21/21
 3. turn 1
 4. move self ember target=opponent
 5. effectiveness opponent value=2
 6. damage opponent amount=20 hp=1/21
 7. move opponent tackle target=self
 8. damage self amount=3 hp=27/30
 9. turn 2
```

### `sup-water` — 水 → 火（watergun on charmander）2×，击倒

- **关键断言**：`effectiveness {"target":"opponent","value":2}；expectEnd=win`；次级：end {"winner":"self"}
- **seed**：`[201,202,203,204]`
- **我方 self (p1)**：`{"speciesId":"squirtle","level":10,"moves":["watergun"]}`
- **对手 opponent (p2)**：`{"speciesId":"charmander","level":5,"moves":["scratch"]}`
- **动作序列**：`move watergun`
- **结果**：`end="win"`，`state.turn=1`，`turns=1`，`caught=null`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self squirtle hp=31/31
 2. switch opponent charmander hp=20/20
 3. turn 1
 4. move self watergun target=opponent
 5. effectiveness opponent value=2
 6. damage opponent amount=20 hp=0/20
 7. faint opponent
 8. end winner=self
```

### `sup-electric` — 电 → 水（thundershock on poliwag）2×，击倒

- **关键断言**：`effectiveness {"target":"opponent","value":2}；expectEnd=win`；次级：faint {"target":"opponent"}；end {"winner":"self"}
- **seed**：`[301,302,303,304]`
- **我方 self (p1)**：`{"speciesId":"pikachu","level":10,"moves":["thundershock"]}`
- **对手 opponent (p2)**：`{"speciesId":"poliwag","level":5,"moves":["bubble"]}`
- **动作序列**：`move thundershock`
- **结果**：`end="win"`，`state.turn=1`，`turns=1`，`caught=null`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self pikachu hp=30/30
 2. switch opponent poliwag hp=20/20
 3. turn 1
 4. move self thundershock target=opponent
 5. effectiveness opponent value=2
 6. damage opponent amount=20 hp=0/20
 7. faint opponent
 8. end winner=self
```

### `sup-flying` — 飞行 → 虫（gust on caterpie）2×，含 crit

- **关键断言**：`effectiveness {"target":"opponent","value":2}；expectEnd=win`；次级：crit {"target":"opponent"}
- **seed**：`[401,402,403,404]`
- **我方 self (p1)**：`{"speciesId":"pidgey","level":10,"moves":["gust"]}`
- **对手 opponent (p2)**：`{"speciesId":"caterpie","level":5,"moves":["tackle"]}`
- **动作序列**：`move gust`
- **结果**：`end="win"`，`state.turn=1`，`turns=1`，`caught=null`
- **完整事件序列**（共 9 条；start 的 3 条 + 各动作 6）：

```text
 1. switch self pidgey hp=31/31
 2. switch opponent caterpie hp=21/21
 3. turn 1
 4. move self gust target=opponent
 5. effectiveness opponent value=2
 6. crit opponent
 7. damage opponent amount=21 hp=0/21
 8. faint opponent
 9. end winner=self
```

### `sup-fighting` — 格斗 → 一般（karatechop on rattata）2×，击倒

- **关键断言**：`effectiveness {"target":"opponent","value":2}；expectEnd=win`；次级：end {"winner":"self"}
- **seed**：`[451,452,453,454]`
- **我方 self (p1)**：`{"speciesId":"machop","level":10,"moves":["karatechop"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":5,"moves":["tackle"]}`
- **动作序列**：`move karatechop`
- **结果**：`end="win"`，`state.turn=1`，`turns=1`，`caught=null`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self machop hp=37/37
 2. switch opponent rattata hp=19/19
 3. turn 1
 4. move self karatechop target=opponent
 5. effectiveness opponent value=2
 6. damage opponent amount=19 hp=0/19
 7. faint opponent
 8. end winner=self
```

### par — 麻痹（par）（4 条）

### `par-nuzzle-opp` — nuzzle（100%）麻痹对手；三回合内对手均未陷入 fully paralyzed

- **关键断言**：`status {"target":"opponent","status":"par"}；expectEnd=null`
- **seed**：`[501,502,503,504]`
- **我方 self (p1)**：`{"speciesId":"pikachu","level":20,"moves":["nuzzle"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":20,"moves":["tackle"]}`
- **动作序列**：`move nuzzle` → `move nuzzle` → `move nuzzle`
- **结果**：`end=null`，`state.turn=4`
- **完整事件序列**（共 19 条；start 的 3 条 + 各动作 6 + 5 + 5）：

```text
 1. switch self pikachu hp=50/50
 2. switch opponent rattata hp=48/48
 3. turn 1
 4. move self nuzzle target=opponent
 5. damage opponent amount=9 hp=39/48
 6. status opponent par
 7. move opponent tackle target=self
 8. damage self amount=13 hp=37/50
 9. turn 2
10. move self nuzzle target=opponent
11. damage opponent amount=9 hp=30/48
12. move opponent tackle target=self
13. damage self amount=15 hp=22/50
14. turn 3
15. move self nuzzle target=opponent
16. damage opponent amount=9 hp=21/48
17. move opponent tackle target=self
18. damage self amount=13 hp=9/50
19. turn 4
```

### `par-nuzzle-self` — 野生皮卡丘的 nuzzle 麻痹玩家（target=self）；同时电→水 2×

- **关键断言**：`status {"target":"self","status":"par"}；expectEnd=null`；次级：effectiveness {"target":"self","value":2}
- **seed**：`[601,602,603,604]`
- **我方 self (p1)**：`{"speciesId":"magikarp","level":20,"moves":["splash"]}`
- **对手 opponent (p2)**：`{"speciesId":"pikachu","level":20,"moves":["nuzzle"]}`
- **动作序列**：`move splash` → `move splash`
- **结果**：`end=null`，`state.turn=3`
- **完整事件序列**（共 14 条；start 的 3 条 + 各动作 6 + 5）：

```text
 1. switch self magikarp hp=44/44
 2. switch opponent pikachu hp=50/50
 3. turn 1
 4. move opponent nuzzle target=self
 5. effectiveness self value=2
 6. damage self amount=14 hp=30/44
 7. status self par
 8. move self splash target=self
 9. turn 2
10. move opponent nuzzle target=self
11. effectiveness self value=2
12. damage self amount=14 hp=16/44
13. move self splash target=self
14. turn 3
```

### `par-thunderwave` — thunderwave（90%）命中并麻痹；同回合对手 cant(par)

- **关键断言**：`status {"target":"opponent","status":"par"}；expectEnd=null`；次级：cant {"target":"opponent","reason":"par"}
- **seed**：`[701,702,703,704]`
- **我方 self (p1)**：`{"speciesId":"pikachu","level":20,"moves":["thunderwave"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":20,"moves":["tackle"]}`
- **动作序列**：`move thunderwave` → `move thunderwave`
- **结果**：`end=null`，`state.turn=3`
- **完整事件序列**（共 12 条；start 的 3 条 + 各动作 4 + 5）：

```text
 1. switch self pikachu hp=50/50
 2. switch opponent rattata hp=48/48
 3. turn 1
 4. move self thunderwave target=opponent
 5. status opponent par
 6. cant opponent reason=par
 7. turn 2
 8. move self thunderwave target=opponent
 9. fail opponent
10. move opponent tackle target=self
11. damage self amount=15 hp=35/50
12. turn 3
```

### `par-glare` — glare 麻痹对手（对手先手 tackle 命中）

- **关键断言**：`status {"target":"opponent","status":"par"}；expectEnd=null`
- **seed**：`[801,802,803,804]`
- **我方 self (p1)**：`{"speciesId":"dunsparce","level":20,"moves":["glare"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":20,"moves":["tackle"]}`
- **动作序列**：`move glare`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self dunsparce hp=76/76
 2. switch opponent rattata hp=48/48
 3. turn 1
 4. move opponent tackle target=self
 5. damage self amount=10 hp=66/76
 6. move self glare target=opponent
 7. status opponent par
 8. turn 2
```

### slp — 睡眠（slp）（4 条）

### `slp-spore-opp` — spore（100%）催眠对手；对手当回合 cant(slp)，第二回合 spore 对已睡眠目标 fail

- **关键断言**：`status {"target":"opponent","status":"slp"}；expectEnd=null`；次级：cant {"target":"opponent","reason":"slp"}
- **seed**：`[901,902,903,904]`
- **我方 self (p1)**：`{"speciesId":"paras","level":25,"moves":["spore"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":10,"moves":["tackle"]}`
- **动作序列**：`move spore` → `move spore`
- **结果**：`end=null`，`state.turn=3`
- **完整事件序列**（共 11 条；start 的 3 条 + 各动作 4 + 4）：

```text
 1. switch self paras hp=60/60
 2. switch opponent rattata hp=29/29
 3. turn 1
 4. move self spore target=opponent
 5. status opponent slp
 6. cant opponent reason=slp
 7. turn 2
 8. move self spore target=opponent
 9. fail opponent
10. cant opponent reason=slp
11. turn 3
```

### `slp-spore-self` — 野生 paras 的 spore 催眠玩家（target=self）

- **关键断言**：`status {"target":"self","status":"slp"}；expectEnd=null`；次级：cant {"target":"self","reason":"slp"}
- **seed**：`[1001,1002,1003,1004]`
- **我方 self (p1)**：`{"speciesId":"magikarp","level":10,"moves":["splash"]}`
- **对手 opponent (p2)**：`{"speciesId":"paras","level":25,"moves":["spore"]}`
- **动作序列**：`move splash` → `move splash`
- **结果**：`end=null`，`state.turn=3`
- **完整事件序列**（共 11 条；start 的 3 条 + 各动作 4 + 4）：

```text
 1. switch self magikarp hp=27/27
 2. switch opponent paras hp=60/60
 3. turn 1
 4. move opponent spore target=self
 5. status self slp
 6. cant self reason=slp
 7. turn 2
 8. move opponent spore target=self
 9. fail self
10. cant self reason=slp
11. turn 3
```

### `slp-hypnosis` — hypnosis（60%）：第 1 次 miss，第 2 次命中催眠

- **关键断言**：`status {"target":"opponent","status":"slp"}；expectEnd=null`；次级：miss {"target":"self"}；effectiveness {"target":"self","value":0}
- **seed**：`[1101,1102,1103,1104]`
- **我方 self (p1)**：`{"speciesId":"gastly","level":20,"moves":["hypnosis"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":10,"moves":["tackle"]}`
- **动作序列**：`move hypnosis` → `move hypnosis`
- **结果**：`end=null`，`state.turn=3`
- **完整事件序列**（共 12 条；start 的 3 条 + 各动作 5 + 4）：

```text
 1. switch self gastly hp=48/48
 2. switch opponent rattata hp=29/29
 3. turn 1
 4. move self hypnosis target=opponent
 5. miss self
 6. move opponent tackle target=self
 7. effectiveness self value=0
 8. turn 2
 9. move self hypnosis target=opponent
10. status opponent slp
11. cant opponent reason=slp
12. turn 3
```

### `slp-sleeppowder` — sleeppowder（75%）命中催眠

- **关键断言**：`status {"target":"opponent","status":"slp"}；expectEnd=null`；次级：cant {"target":"opponent","reason":"slp"}
- **seed**：`[1151,1152,1153,1154]`
- **我方 self (p1)**：`{"speciesId":"butterfree","level":20,"moves":["sleeppowder"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":10,"moves":["tackle"]}`
- **动作序列**：`move sleeppowder` → `move sleeppowder`
- **结果**：`end=null`，`state.turn=3`
- **完整事件序列**（共 11 条；start 的 3 条 + 各动作 4 + 4）：

```text
 1. switch self butterfree hp=60/60
 2. switch opponent rattata hp=29/29
 3. turn 1
 4. move self sleeppowder target=opponent
 5. status opponent slp
 6. cant opponent reason=slp
 7. turn 2
 8. move self sleeppowder target=opponent
 9. fail opponent
10. cant opponent reason=slp
11. turn 3
```

### sunnyday — 晴天（sunnyday）（4 条）

### `sun-vulpix` — vulpix 使用 sunnyday

- **关键断言**：`weather {"weather":"sunnyday"}；expectEnd=null`
- **seed**：`[1201,1202,1203,1204]`
- **我方 self (p1)**：`{"speciesId":"vulpix","level":20,"moves":["sunnyday"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":10,"moves":["tackle"]}`
- **动作序列**：`move sunnyday`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self vulpix hp=51/51
 2. switch opponent rattata hp=29/29
 3. turn 1
 4. move self sunnyday target=self
 5. weather sunnyday
 6. move opponent tackle target=self
 7. damage self amount=6 hp=45/51
 8. turn 2
```

### `sun-castform` — castform 使用 sunnyday

- **关键断言**：`weather {"weather":"sunnyday"}；expectEnd=null`
- **seed**：`[1301,1302,1303,1304]`
- **我方 self (p1)**：`{"speciesId":"castform","level":25,"moves":["sunnyday"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":10,"moves":["tackle"]}`
- **动作序列**：`move sunnyday`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self castform hp=77/77
 2. switch opponent rattata hp=29/29
 3. turn 1
 4. move self sunnyday target=self
 5. weather sunnyday
 6. move opponent tackle target=self
 7. damage self amount=3 hp=74/77
 8. turn 2
```

### `sun-drought` — groudon 的 Drought 特性在入场时放晴（start 的 events 里出现 weather）

- **关键断言**：`weather {"weather":"sunnyday"}；expectEnd=null`
- **seed**：`[1351,1352,1353,1354]`
- **我方 self (p1)**：`{"speciesId":"groudon","level":50,"moves":["earthquake"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":5,"moves":["tackle"]}`
- **动作序列**：（无动作，仅 start）
- **结果**：`end=null`，`state.turn=1`
- **完整事件序列**（共 4 条；start 的 4 条 + 各动作 0）：

```text
 1. switch self groudon hp=175/175
 2. switch opponent rattata hp=19/19
 3. weather sunnyday
 4. turn 1
```

### `sun-ninetales` — ninetales 使用 sunnyday

- **关键断言**：`weather {"weather":"sunnyday"}；expectEnd=null`
- **seed**：`[1381,1382,1383,1384]`
- **我方 self (p1)**：`{"speciesId":"ninetales","level":20,"moves":["sunnyday"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":10,"moves":["tackle"]}`
- **动作序列**：`move sunnyday`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self ninetales hp=65/65
 2. switch opponent rattata hp=29/29
 3. turn 1
 4. move self sunnyday target=self
 5. weather sunnyday
 6. move opponent tackle target=self
 7. damage self amount=4 hp=61/65
 8. turn 2
```

### raindance — 雨天（raindance）（4 条）

### `rain-squirtle` — squirtle 使用 raindance

- **关键断言**：`weather {"weather":"raindance"}；expectEnd=null`
- **seed**：`[1401,1402,1403,1404]`
- **我方 self (p1)**：`{"speciesId":"squirtle","level":20,"moves":["raindance"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":10,"moves":["tackle"]}`
- **动作序列**：`move raindance`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self squirtle hp=53/53
 2. switch opponent rattata hp=29/29
 3. turn 1
 4. move self raindance target=self
 5. weather raindance
 6. move opponent tackle target=self
 7. damage self amount=4 hp=49/53
 8. turn 2
```

### `rain-castform` — castform 使用 raindance

- **关键断言**：`weather {"weather":"raindance"}；expectEnd=null`
- **seed**：`[1501,1502,1503,1504]`
- **我方 self (p1)**：`{"speciesId":"castform","level":25,"moves":["raindance"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":10,"moves":["tackle"]}`
- **动作序列**：`move raindance`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self castform hp=77/77
 2. switch opponent rattata hp=29/29
 3. turn 1
 4. move self raindance target=self
 5. weather raindance
 6. move opponent tackle target=self
 7. damage self amount=3 hp=74/77
 8. turn 2
```

### `rain-drizzle` — kyogre 的 Drizzle 特性在入场时下雨（start 的 events 里出现 weather）

- **关键断言**：`weather {"weather":"raindance"}；expectEnd=null`
- **seed**：`[1551,1552,1553,1554]`
- **我方 self (p1)**：`{"speciesId":"kyogre","level":50,"moves":["surf"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":5,"moves":["tackle"]}`
- **动作序列**：（无动作，仅 start）
- **结果**：`end=null`，`state.turn=1`
- **完整事件序列**（共 4 条；start 的 4 条 + 各动作 0）：

```text
 1. switch self kyogre hp=175/175
 2. switch opponent rattata hp=19/19
 3. weather raindance
 4. turn 1
```

### `rain-wingull` — wingull 使用 raindance

- **关键断言**：`weather {"weather":"raindance"}；expectEnd=null`
- **seed**：`[1581,1582,1583,1584]`
- **我方 self (p1)**：`{"speciesId":"wingull","level":20,"moves":["raindance"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":10,"moves":["tackle"]}`
- **动作序列**：`move raindance`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self wingull hp=52/52
 2. switch opponent rattata hp=29/29
 3. turn 1
 4. move self raindance target=self
 5. weather raindance
 6. move opponent tackle target=self
 7. damage self amount=6 hp=46/52
 8. turn 2
```

## 2. 事件归一化向量（8 条，`tests/events.test.js`）

### `boost-growl` —

- **紧凑轨迹（测试断言）**：`switch:self:pikachu | switch:opponent:rattata | turn→1 | move:self:growl>opponent | boost:opponent:atk-1 | move:opponent:tackle>self | dmg:self:10→40/50 | turn→2`
- **seed**：`[11,12,13,14]`
- **我方 self (p1)**：`{"speciesId":"pikachu","level":20,"moves":["growl","tackle"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":20,"moves":["tackle"]}`
- **动作序列**：`move growl`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self pikachu hp=50/50
 2. switch opponent rattata hp=48/48
 3. turn 1
 4. move self growl target=opponent
 5. boost opponent atk -1
 6. move opponent tackle target=self
 7. damage self amount=10 hp=40/50
 8. turn 2
```

### `heal-recover` —

- **紧凑轨迹（测试断言）**：`switch:self:mewtwo | switch:opponent:rattata | ability:self:pressure | turn→1 | move:self:recover | fail:self | move:opponent:tackle>self | dmg:self:4→143/147 | turn→2 | move:self:recover>self | heal:self:4→147/147 | move:opponent:tackle>self | dmg:self:4→143/147 | turn→3`
- **seed**：`[21,22,23,24]`
- **我方 self (p1)**：`{"speciesId":"mewtwo","level":40,"moves":["recover","psychic"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":20,"moves":["tackle"]}`
- **动作序列**：`move recover` → `move recover`
- **结果**：`end=null`，`state.turn=3`
- **完整事件序列**（共 14 条；start 的 4 条 + 各动作 5 + 5）：

```text
 1. switch self mewtwo hp=147/147
 2. switch opponent rattata hp=48/48
 3. ability self pressure
 4. turn 1
 5. move self recover
 6. fail self
 7. move opponent tackle target=self
 8. damage self amount=4 hp=143/147
 9. turn 2
10. move self recover target=self
11. heal self amount=4 hp=147/147
12. move opponent tackle target=self
13. damage self amount=4 hp=143/147
14. turn 3
```

### `cure-refresh` —

- **紧凑轨迹（测试断言）**：`switch:self:rattata | switch:opponent:pikachu | turn→1 | move:opponent:nuzzle>self | dmg:self:9→39/48 | st:self=par | move:self:tackle>opponent | dmg:opponent:15→35/50 | turn→2 | move:opponent:nuzzle>self | dmg:self:9→30/48 | move:self:refresh>self | cure:self | turn→3`
- **seed**：`[31,32,33,34]`
- **我方 self (p1)**：`{"speciesId":"rattata","level":20,"moves":["refresh","tackle"]}`
- **对手 opponent (p2)**：`{"speciesId":"pikachu","level":20,"moves":["nuzzle"]}`
- **动作序列**：`move tackle` → `move refresh`
- **结果**：`end=null`，`state.turn=3`
- **完整事件序列**（共 14 条；start 的 3 条 + 各动作 6 + 5）：

```text
 1. switch self rattata hp=48/48
 2. switch opponent pikachu hp=50/50
 3. turn 1
 4. move opponent nuzzle target=self
 5. damage self amount=9 hp=39/48
 6. status self par
 7. move self tackle target=opponent
 8. damage opponent amount=15 hp=35/50
 9. turn 2
10. move opponent nuzzle target=self
11. damage self amount=9 hp=30/48
12. move self refresh target=self
13. curestatus self
14. turn 3
```

### `ability-intimidate` —

- **紧凑轨迹（测试断言）**：`switch:self:rattata | switch:opponent:gyarados | ability:opponent:intimidate | boost:self:atk-1 | turn→1`
- **seed**：`[41,42,43,44]`
- **我方 self (p1)**：`{"speciesId":"rattata","level":10,"moves":["tackle"]}`
- **对手 opponent (p2)**：`{"speciesId":"gyarados","level":20,"moves":["tackle"]}`
- **动作序列**：（无动作，仅 start）
- **结果**：`end=null`，`state.turn=1`
- **完整事件序列**（共 5 条；start 的 5 条 + 各动作 0）：

```text
 1. switch self rattata hp=29/29
 2. switch opponent gyarados hp=74/74
 3. ability opponent intimidate
 4. boost self atk -1
 5. turn 1
```

### `resisted-ember` —

- **紧凑轨迹（测试断言）**：`switch:self:charmander | switch:opponent:squirtle | turn→1 | move:self:ember>opponent | eff:opponent=0.5 | dmg:opponent:3→28/31 | move:opponent:tackle>self | dmg:self:6→24/30 | turn→2 | move:self:ember>opponent | eff:opponent=0.5 | dmg:opponent:3→25/31 | move:opponent:tackle>self | dmg:self:6→18/30 | turn→3`
- **seed**：`[51,52,53,54]`
- **我方 self (p1)**：`{"speciesId":"charmander","level":10,"moves":["ember"]}`
- **对手 opponent (p2)**：`{"speciesId":"squirtle","level":10,"moves":["tackle"]}`
- **动作序列**：`move ember` → `move ember`
- **结果**：`end=null`，`state.turn=3`
- **完整事件序列**（共 15 条；start 的 3 条 + 各动作 6 + 6）：

```text
 1. switch self charmander hp=30/30
 2. switch opponent squirtle hp=31/31
 3. turn 1
 4. move self ember target=opponent
 5. effectiveness opponent value=0.5
 6. damage opponent amount=3 hp=28/31
 7. move opponent tackle target=self
 8. damage self amount=6 hp=24/30
 9. turn 2
10. move self ember target=opponent
11. effectiveness opponent value=0.5
12. damage opponent amount=3 hp=25/31
13. move opponent tackle target=self
14. damage self amount=6 hp=18/30
15. turn 3
```

### `immune-tackle` —

- **紧凑轨迹（测试断言）**：`switch:self:gastly | switch:opponent:rattata | turn→1 | move:self:lick>opponent | eff:opponent=0 | move:opponent:tackle>self | eff:self=0 | turn→2`
- **seed**：`[61,62,63,64]`
- **我方 self (p1)**：`{"speciesId":"gastly","level":20,"moves":["lick"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":20,"moves":["tackle"]}`
- **动作序列**：`move lick`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self gastly hp=48/48
 2. switch opponent rattata hp=48/48
 3. turn 1
 4. move self lick target=opponent
 5. effectiveness opponent value=0
 6. move opponent tackle target=self
 7. effectiveness self value=0
 8. turn 2
```

### `weather-expire` —

- **紧凑轨迹（测试断言）**：`switch:self:vulpix | switch:opponent:rattata | turn→1 | move:self:sunnyday>self | weather:sunnyday | move:opponent:splash>opponent | turn→2 | move:self:splash>self | move:opponent:splash>opponent | turn→3 | move:self:splash>self | move:opponent:splash>opponent | turn→4 | move:self:splash>self | move:opponent:splash>opponent | turn→5 | move:self:splash>self | move:opponent:splash>opponent | weather:none | turn→6`
- **seed**：`[71,72,73,74]`
- **我方 self (p1)**：`{"speciesId":"vulpix","level":20,"moves":["sunnyday","splash"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":10,"moves":["splash"]}`
- **动作序列**：`move sunnyday` → `move splash` → `move splash` → `move splash` → `move splash`
- **结果**：`end=null`，`state.turn=6`
- **完整事件序列**（共 20 条；start 的 3 条 + 各动作 4 + 3 + 3 + 3 + 4）：

```text
 1. switch self vulpix hp=51/51
 2. switch opponent rattata hp=29/29
 3. turn 1
 4. move self sunnyday target=self
 5. weather sunnyday
 6. move opponent splash target=opponent
 7. turn 2
 8. move self splash target=self
 9. move opponent splash target=opponent
10. turn 3
11. move self splash target=self
12. move opponent splash target=opponent
13. turn 4
14. move self splash target=self
15. move opponent splash target=opponent
16. turn 5
17. move self splash target=self
18. move opponent splash target=opponent
19. weather none
20. turn 6
```

### `boost-unboost2` —

- **紧凑轨迹（测试断言）**：`switch:self:rattata | switch:opponent:magikarp | turn→1 | move:opponent:splash>opponent | move:self:tailwhip>opponent | boost:opponent:def-1 | turn→2`
- **seed**：`[81,82,83,84]`
- **我方 self (p1)**：`{"speciesId":"rattata","level":20,"moves":["tailwhip","tackle"]}`
- **对手 opponent (p2)**：`{"speciesId":"magikarp","level":20,"moves":["splash"]}`
- **动作序列**：`move tailwhip`
- **结果**：`end=null`，`state.turn=2`
- **完整事件序列**（共 7 条；start 的 3 条 + 各动作 4）：

```text
 1. switch self rattata hp=48/48
 2. switch opponent magikarp hp=44/44
 3. turn 1
 4. move opponent splash target=opponent
 5. move self tailwhip target=opponent
 6. boost opponent def -1
 7. turn 2
```

## 3. 完整战斗向量（5 条，`tests/battle.test.js`）

### `full-win` — complete battle → win（discharge 一击击倒野生 magikarp）

- **seed**：`[11,22,33,44]`
- **我方 self (p1)**：`{"speciesId":"pikachu","level":40,"moves":["discharge","thundershock","quickattack","tailwhip"]}`
- **对手 opponent (p2)**：`{"speciesId":"magikarp","level":5}`
- **动作序列**：`move discharge`
- **结果**：`end="win"`，`state.turn=1`，`turns=1`，`caught=null`
- **完整事件序列**（共 8 条；start 的 3 条 + 各动作 5）：

```text
 1. switch self pikachu hp=90/90
 2. switch opponent magikarp hp=18/18
 3. turn 1
 4. move self discharge target=opponent
 5. effectiveness opponent value=2
 6. damage opponent amount=18 hp=0/18
 7. faint opponent
 8. end winner=self
```

### `full-lose` — complete battle → lose（野生 rayquaza 的 extremespeed 先手击倒 magikarp）

- **seed**：`[31,32,33,34]`
- **我方 self (p1)**：`{"speciesId":"magikarp","level":2,"moves":["extremespeed"]}`
- **对手 opponent (p2)**：`{"speciesId":"rayquaza","level":70,"moves":["extremespeed"]}`
- **动作序列**：`move extremespeed`
- **结果**：`end="lose"`，`state.turn=1`，`turns=1`，`caught=null`
- **完整事件序列**（共 8 条；start 的 4 条 + 各动作 4）：

```text
 1. switch self magikarp hp=13/13
 2. switch opponent rayquaza hp=248/248
 3. ability opponent airlock
 4. turn 1
 5. move opponent extremespeed target=self
 6. damage self amount=13 hp=0/13
 7. faint self
 8. end winner=opponent
```

### `full-capture-master` — capture（masterball 必中 shakes=3 caught=true）

- **seed**：`[5,6,7,8]`
- **我方 self (p1)**：`{"speciesId":"pikachu","level":20,"moves":["thundershock","quickattack","tailwhip","growl"]}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":5}`
- **动作序列**：`item masterball`
- **结果**：`end="capture"`，`state.turn=1`，`turns=1`，`caught={"speciesId":"rattata","level":5,"hp":19,"maxHp":19}`
- **完整事件序列**（共 5 条；start 的 3 条 + 各动作 2）：

```text
 1. switch self pikachu hp=50/50
 2. switch opponent rattata hp=19/19
 3. turn 1
 4. ball masterball shakes=3 caught=true
 5. capture rattata level=5
```

### `full-capture-balls` — capture 失败 ×2（shakes 0 / 2，野生宝可梦行动）后第 3 球成功（shakes 3）

- **seed**：`[101,102,103,104]`
- **我方 self (p1)**：`{"speciesId":"pikachu","level":30,"moves":["nuzzle","spark","doubleteam","feint"]}`
- **对手 opponent (p2)**：`{"speciesId":"magikarp","level":5}`
- **动作序列**：`item pokeball` → `item pokeball` → `item pokeball`
- **结果**：`end="capture"`，`state.turn=3`，`turns=3`，`caught={"speciesId":"magikarp","level":5,"hp":18,"maxHp":18}`
- **完整事件序列**（共 11 条；start 的 3 条 + 各动作 3 + 3 + 2）：

```text
 1. switch self pikachu hp=70/70
 2. switch opponent magikarp hp=18/18
 3. turn 1
 4. ball pokeball shakes=0 caught=false
 5. move opponent splash target=opponent
 6. turn 2
 7. ball pokeball shakes=2 caught=false
 8. move opponent splash target=opponent
 9. turn 3
10. ball pokeball shakes=3 caught=true
11. capture magikarp level=5
```

### `full-run` — run（Gen7 野生逃跑必成功，不与 Showdown 交互）

- **seed**：`[4,4,4,4]`
- **我方 self (p1)**：`{"speciesId":"pikachu","level":5}`
- **对手 opponent (p2)**：`{"speciesId":"rattata","level":5}`
- **动作序列**：`run`
- **结果**：`end="run"`，`state.turn=1`，`turns=1`，`caught=null`
- **完整事件序列**（共 4 条；start 的 3 条 + 各动作 1）：

```text
 1. switch self pikachu hp=20/20
 2. switch opponent rattata hp=19/19
 3. turn 1
 4. run ok=true
```

