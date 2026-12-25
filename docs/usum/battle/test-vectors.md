# 测试向量（G3）

G3 的确定性验收向量放在 `data/usum/battle/test-vectors.json`，由
`javascript/showdown-sidecar/test/vectors.test.js` 通过**真实 stdio JSON Lines 链路**逐条重放
（子进程启动 `node src/sidecar.js`，走 `hello` → `battle.create` → `battle.action` → `battle.state` → `battle.destroy`）。

- 运行：`cd javascript/showdown-sidecar && node --test test/vectors.test.js`（或 `npm test` 跑全部用例）。
- 引擎：`pokemon-showdown@0.11.11`（`gen7customgame`），Node v26.15.1。
- 最近一次结果（2026-12-26）：**16 项通过 / 0 失败**（15 条向量 + 1 条元数据覆盖用例）。全部向量通过 `expect` 校验。

## 1. 向量格式与判据

每条向量字段：

| 字段 | 含义 |
|---|---|
| `id` / `category` / `title` / `description` | 标识、分类（`type-effectiveness` / `paralysis` / `sleep` / `weather`）、说明 |
| `seed` | 4 个 32 位整数，原样传给 `battle.create` |
| `p1` / `p2` | `{name, team:[{species, level, moves}]}`；不写 `ability/ivs/evs/nature`，由 sidecar 用 Gen7 Dex 默认值补齐 |
| `steps` | 依次发送的 `battle.action`（`side`、`choice`、`autoOpponent:true`）；每步后等回合推进或 `battle.end` |
| `expect.events` | **有序子序列**：每个模式都要匹配到比前一个更晚的归一化事件；中间允许无关事件 |
| `expect.absent` | 整场战斗任何事件都不得匹配这些模式 |
| `expect.occurrences` | 整场战斗匹配某模式的**精确次数** |
| `expect.between` | 在 `after` 标记之后、`before` 标记之前的区间内，`present` 必须出现、`absent` 不得出现 |
| `expect.final` | 对 `battle.state.ok` 的**子集匹配** |
| `observed` | 记录实测关键值（掉血、状态、天气序列、对照区间），供人工阅读；自动化判定以 `expect` 为准 |

所有 `choice` 中玩家侧固定 `p1`，对手由 `autoOpponent:true` 用 seed 派生的确定性随机选择合法招式
（不依赖 `Math.random`）；`moves` 的招式 ID 均为 `data/usum/battle/moves.json` 中的小写 ID。

## 2. 属性克制（4 例）

| ID | 固定队伍（p1 vs p2） | seed | 操作 | 预期关键结果 | 实测 |
|---|---|---|---|---|---|
| `type-electric-vs-water-flying-4x` 电系打水/飞行 4× | 皮卡丘 L20 `[thunderbolt]` vs 暴鲤龙 L50 `[splash]` | `[1,18,34,50]` | `p1 move thunderbolt` | 喷火龙→暴鲤龙登场（`switch p2`，170 HP，威吓 `boost p1 atk -1`）；`move thunderbolt` → `damage p2 amount=28 hp=142 maxHp=170` → `turn 2` | damage **28**（4× 非暴击区间 28–36），HP 142/170 |
| `type-water-vs-fire-2x` 水系打火系 2× | 杰尼龟 L20 `[watergun]` vs 小火龙 L20 `[growl]` | `[201,202,203,204]` | `p1 move watergun` | 小火龙 `growl`（`boost p1 atk -1`）→ `move watergun` → `damage p2 amount=26 hp=25 maxHp=51` → `turn 2` | damage **26**（2× 非暴击区间 24–30），HP 25/51 |
| `type-water-vs-water-resisted` 水系打水系 0.5× | 杰尼龟 L20 `[watergun]` vs 鲤鱼王 L20 `[splash]` | `[1,18,34,50]` | `p1 move watergun` | `move watergun` → `damage p2 amount=9 hp=35 maxHp=44` → `turn 2` | damage **9**（0.5× 非暴击区间 9–11），HP 35/44 |
| `type-electric-vs-ground-immune` 电系打地面无效 | 皮卡丘 L20 `[thunderbolt]` vs 穿山鼠 L20 `[scratch]` | `[301,302,303,304]` | `p1 move thunderbolt` | 双方各出招；仅 `damage p1 amount=13 hp=37 maxHp=50`（穿山鼠抓）；**无** `damage p2`、**无** `status p2`；`final.p2.hp=56/56` | p2 受伤 0、满血 56/56；p1 37/50（电系免疫走 `-immune` 原始行，不产生事件） |

## 3. 麻痹（4 例）

| ID | 固定队伍（p1 vs p2） | seed | 操作 | 预期关键结果 | 实测 |
|---|---|---|---|---|---|
| `par-nuzzle-guaranteed` 蹭蹭脸颊必麻痹 | 皮卡丘 L20 `[nuzzle,splash]` vs 小拉达 L20 `[tackle]` | `[501,502,503,504]` | `p1 move nuzzle` | `move nuzzle` → `damage p2 amount=9 hp=39 maxHp=48` → `status p2 par hp=39 maxHp=48` → 小拉达 `tackle` `damage p1 amount=13 hp=37/50` → `turn 2`；`status(p2,par)` 恰好 1 次 | damage 9、par HP 39/48、p1 37/50，状态计数 1 |
| `par-thunderwave-accurate` 电磁波命中并麻痹 | 妙蛙种子 L20 `[tackle]` vs 喵喵 L20 `[thunderwave]` | `[2,19,35,51]` | `p1 move tackle`（对手 auto 出电磁波） | 喵喵 `thunderwave` → `status p1 par hp=54 maxHp=54` → `move tackle damage p2 10 hp=42/52` → `turn 2`；final p1 54/54 par | 命中并麻痹；对照：同模板 seed `[1,18,34,50]` 下电磁波**未命中**（无 status 事件） |
| `par-idempotent-no-repeat` 重复麻痹不重复发状态事件 | 皮卡丘 L20 `[nuzzle,quickattack]` vs 小拉达 L20 `[tackle]` | `[601,602,603,604]` | `p1 move nuzzle` ×2 | 第 1 次 `status p2 par 39/48`；第 2 次只有 `move nuzzle` + `damage 9 → hp=30/48`，**无**第二个 status；整场 `status(p2,par)` 恰好 1 次；final turn 3，p2 30/48 par | p2 总伤害 18（9+9），status 事件 1 次 |
| `par-full-paralysis-turn-skip` 整回合无法行动 | 皮卡丘 L20 `[nuzzle,splash]` vs 小拉达 L20 `[tackle]` | `[15,32,48,64]` | `p1 move nuzzle`、`p1 move splash`、`p1 move splash` | turn 2→3 之间：p1 `splash` 出现，**p2 无 `move`**（整回合麻痹跳过）；turn 3→4 间小拉达恢复行动 `tackle damage p1 15 → hp=22/50`；final turn 4 | turn 2 小拉达未行动（`cant ... par` 原始行未映射）；turn 3 对 p1 伤害 15 |

## 4. 睡眠（3 例）

| ID | 固定队伍（p1 vs p2） | seed | 操作 | 预期关键结果 | 实测 |
|---|---|---|---|---|---|
| `slp-spore-and-wake` 蘑菇孢子催眠、睡眠中不能行动、醒来解除 | 妙蛙种子 L20 `[spore,splash]` vs 小火龙 L20 `[scratch]` | `[701,702,703,704]` | `p1 move spore`、`p1 move splash` ×4 | 小火龙先 `scratch`（p1 45/54）→ `move spore` → `status p2 slp hp=51 maxHp=51` → `turn 2`；turn 2 与 `curestatus` 之间 p1 有 `splash`、**p2 无 `move`**；之后 `curestatus p2 slp` → 小火龙恢复行动 `scratch damage p1 9 → 36/54`；`turn 6`；`status p2 slp` 与 `curestatus p2 slp` 各 1 次；final turn 6 双方无异常 | 睡眠持续 3 个完整回合，第 5 回合开始醒来并立即行动；final p1 36/54、p2 51/51 |
| `slp-sleeppowder-hit` 催眠粉命中 | 巴大蝶 L20 `[sleeppowder,splash]` vs 小火龙 L20 `[scratch]` | `[1,18,34,50]` | `p1 move sleeppowder` | `move sleeppowder` → `status p2 slp hp=51 maxHp=51` → `turn 2`；status 恰好 1 次；final p1 60/60、p2 51/51 slp | 命中（75%），小火龙本回合未行动 |
| `slp-powder-vs-grass-immune` 蘑菇孢子对草属性无效 | 妙蛙种子 L20 `[spore]` vs 妙蛙种子 L20 `[tackle]` | `[801,802,803,804]` | `p1 move spore` | 妙蛙种子 `tackle damage p1 10 → 44/54`、`move spore`、`turn 2`；**无任何 `status` 事件**；final p1 44/54、p2 54/54 status null | p2 未被催眠（粉末免疫走 `-immune` 原始行） |

## 5. 天气（4 例）

| ID | 固定队伍（p1 vs p2） | seed | 操作 | 预期关键结果 | 实测 |
|---|---|---|---|---|---|
| `weather-sunnyday-five-turns` 大晴天 5 回合 | 六尾 L20 `[sunnyday,splash]` vs 小火龙 L20 `[growl]` | `[901,902,903,904]` | `p1 move sunnyday`、`p1 move splash` ×5 | `move sunnyday` → `weather sunnyday` → `turn 2` … `weather none`（在 `turn 6` **之前**）→ `turn 6`、`turn 7`；`weather sunnyday` 与 `weather none` 各 1 次；final turn 7 | 天气事件序列 `["sunnyday","none"]`；`none` 在 turn 5 结束 upkeep 发出 |
| `weather-raindance-five-turns` 求雨 5 回合 | 杰尼龟 L20 `[raindance,splash]` vs 小火龙 L20 `[growl]` | `[1001,1002,1003,1004]` | `p1 move raindance`、`p1 move splash` ×5 | `move raindance` → `weather raindance` → `weather none` → `turn 6` → `turn 7`；`raindance` 与 `none` 各 1 次；final turn 7 | 天气事件序列 `["raindance","none"]` |
| `weather-sunny-then-rain-overwrite` 晴天被雨天覆盖 | 妙蛙种子 L20 `[sunnyday,raindance,splash]` vs 小火龙 L20 `[growl]` | `[1101,1102,1103,1104]` | `p1 move sunnyday`、`p1 move raindance` | `weather sunnyday` → `turn 2` → `move raindance` → `weather raindance` → `turn 3`；`sunnyday`、`raindance` 各 1 次，`none` 0 次；final turn 3 | 天气事件序列 `["sunnyday","raindance"]` |
| `weather-rain-boosts-water-damage` 雨天水系伤害 1.5× | 杰尼龟 L50 `[raindance,watergun]` vs 小火龙 L50 `[growl]` | `[1,18,34,50]` | `p1 move raindance`、`p1 move watergun` | `weather raindance` → `turn 2` → `move watergun` → `damage p2 amount=78 hp=36 maxHp=114` → `turn 3`；final p1 119/119、p2 36/114 | damage **78**（雨天 2× 非暴击区间 68–84；无天气同配置 24–30） |

所有队伍采用侧栏默认值（IV 31 / EV 0 / Serious / 第一个特性），L50 时 `maxHp = 种族值HP + 75`
（暴鲤龙 170、杰尼龟 119、小火龙 114、妙蛙种子 129），L20 时如妙蛙种子 54、杰尼龟 53、皮卡丘 50、小拉达 48、鲤鱼王 44、穿山鼠 56、暴鲤龙 170。

## 6. 重新运行与结果原文

```
$ cd javascript/showdown-sidecar
$ node --test test/vectors.test.js
✔ [type-effectiveness] type-electric-vs-water-flying-4x: 电系打水/飞行四倍克制（十万伏特 vs 暴鲤龙）
✔ [type-effectiveness] type-water-vs-fire-2x: 水系打火系两倍克制（水枪 vs 小火龙）
✔ [type-effectiveness] type-water-vs-water-resisted: 水系打水系抵抗（水枪 vs 鲤鱼王）
✔ [type-effectiveness] type-electric-vs-ground-immune: 电系打地面无效（十万伏特 vs 穿山鼠）
✔ [paralysis] par-nuzzle-guaranteed: 蹭蹭脸颊必定麻痹
✔ [paralysis] par-thunderwave-accurate: 电磁波命中并麻痹
✔ [paralysis] par-idempotent-no-repeat: 重复麻痹不重复发状态事件
✔ [paralysis] par-full-paralysis-turn-skip: 麻痹导致整回合无法行动
✔ [sleep] slp-spore-and-wake: 蘑菇孢子催眠、睡眠中不能行动、醒来解除
✔ [sleep] slp-sleeppowder-hit: 催眠粉命中
✔ [sleep] slp-powder-vs-grass-immune: 蘑菇孢子对草属性无效
✔ [weather] weather-sunnyday-five-turns: 大晴天持续 5 回合后结束
✔ [weather] weather-raindance-five-turns: 求雨持续 5 回合后结束
✔ [weather] weather-sunny-then-rain-overwrite: 天气被新天气覆盖（晴天 → 雨天）
✔ [weather] weather-rain-boosts-water-damage: 雨天水系伤害 1.5 倍
✔ every vector declares seed, non-empty teams and at least one expectation
ℹ tests 16
ℹ pass 16
ℹ fail 0
```

说明：`docs/usum/battle/event-normalization.md` 列出了未映射的原始行（`|-immune|`、`|-crit|`、`|cant|` 等），
因此部分判据用"缺少某事件 / 精确出现次数 / 区间内缺席"表达，而不是新增契约字段。
