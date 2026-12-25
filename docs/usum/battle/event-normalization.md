# Showdown 事件归一化（G3）

本文说明 `javascript/showdown-sidecar/` 如何把 **Pokémon Showdown Gen7 原始协议行**（`|...|`，下文表格中写作
`\|...\|` 以免与 Markdown 表格分隔符冲突）转换为 `docs/usum/battle/sidecar-protocol.md` 约定的归一化事件，
以及哪些原始信息**有意不映射**。

- 实现：`javascript/showdown-sidecar/src/normalizer.js`（`Normalizer`），接线在 `src/sidecar.js` 的 `BattleSession`。
- 契约以 `docs/usum/battle/sidecar-protocol.md` 为准；本文只描述映射与限制，不新增字段。
- 引擎：`pokemon-showdown@0.11.11`，格式 `gen7customgame`，单打 1v1，双方各 1 只。

## 1. 管道与序号

```
BattleStream(omniscient) ──原始行──▶ Normalizer.feed(line, names) ──▶ 0..n 个归一化事件
                                                             └─▶ BattleSession._emit(ev)
```

- 每条归一化事件作为一条 `battle.event` 发出：
  `{"op":"battle.event","battleId":"b-1","seq":<n>,"event":{...}}`（**没有** `id` 字段——事件是异步推送，不是请求响应）。
- `seq` 每场战斗从 `1` 开始，**只对已发出的 `battle.event` 连续 +1**（含 `end` 事件）。`battle.end` 行不带 `seq`。
- 引擎自然结束（`|win|` / `|tie|`）：先把归一化的 `end` 作为 `battle.event` 发出，再发一条
  `{"op":"battle.end","battleId":"b-1","result":"p1|p2|tie","winner":"p1|p2|tie","reason":"faint|tie"}`。
- 服务端 `battle.forceEnd`（`run` / `capture`）：**先回 `battle.forceEnd.ok`**，再发终局 `end` 事件
  `{"type":"end","winner":"p1","reason":"run"|"capture"}`，再发
  `{"op":"battle.end","battleId":"b-1","result":"run"|"capture","winner":"p1","reason":"run"|"capture"}`。
  顺序由服务端消费方式决定：服务端收到 ack 后自行结算 run/capture；若 `battle.end` 先到，会被当作引擎判负。
- 结束之后不再产生任何事件；`battle.action` 返回 `BAD_REQUEST`（`battle is already finished`）。
- 归一化器只跟踪 `p1a` / `p2a` 两个槽位（1v1 单打）；`|switch|` 之前的 HP/状态不存在时按 0 处理。

## 2. 归一化事件一览

字段与契约 `docs/usum/battle/sidecar-protocol.md` 一致；`side`/`target` 只有 `p1` / `p2`（不带槽位字母）。

| type | 字段 | 说明 |
|---|---|---|
| `turn` | `turn:int` | 回合开始 |
| `move` | `side`, `move:<move id>`, `name:<显示名>` | 一次出招；`move` 为显示名的 `toID` |
| `damage` | `target`, `amount>=0`, `hp`, `maxHp` | 真实掉血（差值由归一化器按已跟踪 HP 计算），含天气/状态/道具等来源 |
| `heal` | `target`, `amount>=0`, `hp`, `maxHp` | 回复（含剩饭等，不区分来源） |
| `status` | `target`, `status`, `hp`, `maxHp` | 异常状态：`par` 麻痹 / `slp` 睡眠 / `psn` 中毒 / `brn` 烧伤 / `frz` 冰冻 |
| `curestatus` | `target`, `status` | 异常状态解除（含睡眠醒来、治愈铃声、焕然一新等） |
| `boost` | `target`, `stat`, `amount` | 能力等级变化；`stat` 为 Showdown 缩写（`atk/def/spa/spd/spe/accuracy/evasion`）；`amount` 带符号，可超过 ±1 |
| `weather` | `weather` | `sunnyday` / `raindance` / `sandstorm` / `hail` / `none`（未收录的天气名原样透传） |
| `faint` | `target` | 濒死 |
| `switch` | `side`, `speciesId`, `level`, `hp`, `maxHp`, `status` | 登场/强制换人/幻觉揭示；`status` 为 `null` 或异常状态 ID |
| `message` | `text` | 战斗消息：去 HTML 标签、解实体、去控制字符、去首尾空白，超过 300 字符截断并追加 `…` |
| `end` | `winner`, `reason` | 终局：引擎判定 `winner=p1\|p2\|tie`、`reason=faint\|tie`；强制结束 `winner=p1`、`reason=run\|capture` |

HP 规则：`maxHp` 来自 Showdown 的 `hp/maxHp` 条件串；契约里 `hp`、`maxHp`、`amount` 都是整数，掉血不会小于 0。
L50、IV 31、EV 0 时 `maxHp = 种族值HP + 75`（如皮卡丘 L50 = 50，暴鲤龙 L50 = 170），测试据此校验。

## 3. 原始协议 → 归一化事件映射

| Showdown 原始行（示例） | 归一化事件 | 备注 |
|---|---|---|
| `\|player\|p1\|Ash` | （无） | 只更新 `names` 表，用于 `\|win\|` 姓名匹配 |
| `\|turn\|2` | `{"type":"turn","turn":2}` | |
| `\|move\|p1a: Pikachu\|Thunderbolt\|thunderbolt` | `{"type":"move","side":"p1","move":"thunderbolt","name":"Thunderbolt"}` | `move` 由显示名 `toID` 得到；`name` 为原始显示名 |
| `\|switch\|p1a: Pikachu\|Pikachu, L50, M\|50/50` | `{"type":"switch","side":"p1","speciesId":"pikachu","level":50,"hp":50,"maxHp":50,"status":null}` | 等级从 `, L<n>` 解析（缺省 100）；`\|drag\|`、`\|replace\|` 同样映射为 `switch`，但 `replace`（幻觉揭示）不重置能力等级 |
| `\|-damage\|p2a: Gyarados\|142/170` | `{"type":"damage","target":"p2","amount":28,"hp":142,"maxHp":170}` | `amount = 上一 HP − 新 HP`（≥0）；带 `[from]` 的天气/状态/道具伤害同样映射 |
| `\|-damage\|p2a: Rattata\|39/48 par` | `damage` 后跟 `{"type":"status","target":"p2","status":"par","hp":39,"maxHp":48}` | 条件串带状态且与已跟踪状态不同、HP 非 0 时，追加 `status` |
| `\|-heal\|p1a: X\|120/120` | `{"type":"heal","target":"p1","amount":…,"hp":120,"maxHp":120}` | `amount = 新 HP − 上一 HP` |
| `\|-sethp\|p1a: X\|…` | `damage` 或 `heal` | 按新旧 HP 大小判定方向；相等则不发事件 |
| `\|-status\|p2a: Rattata\|par\|[from]` | `{"type":"status","target":"p2","status":"par","hp":39,"maxHp":48}` | HP 取已跟踪值 |
| `\|-curestatus\|p2a: Rattata\|slp\|[from]` | `{"type":"curestatus","target":"p2","status":"slp"}` | 状态 ID 取原始参数，缺失时回退到已跟踪状态 |
| `\|-cureteam\|p1` | 每个有状态的已跟踪槽位各一条 `curestatus` | 团队范围解除 |
| `\|-boost\|p1a: X\|atk\|1\|[from]` | `{"type":"boost","target":"p1","stat":"atk","amount":1}` | 绝对值 / 带符号；内部等级夹在 [-6, 6]，事件 `amount` 为原始步长 |
| `\|-unboost\|p1a: X\|spe\|1\|[from]` | `{"type":"boost","target":"p1","stat":"spe","amount":-1}` | 负号由 `-unboost` 决定 |
| `\|-setboost\|p1a: X\|atk\|3` | `{"type":"boost","target":"p1","stat":"atk","amount":<新值−旧值>}` | 差值为 0 时不发事件 |
| `\|-clearboost\|p1a: X` / `\|-invertboost\|p1a: X` | 每个非零能力各一条 `boost` | 分别为 `-cur` 与 `-2*cur`（反转后等级取反） |
| `\|-clearallboost` | 双方每个非零能力各一条 `boost` | |
| `\|-weather\|SunnyDay\|[from]` | `{"type":"weather","weather":"sunnyday"}` | `toID` 后查表：`sunnyday/raindance/sandstorm/hail/none`，未知名原样透传；仅在与当前跟踪天气**不同**时发出 |
| `\|faint\|p2a: Gyarados` | `{"type":"faint","target":"p2"}` | 同时把已跟踪 HP 置 0 |
| `\|win\|Ash` | `{"type":"end","winner":"p1","reason":"faint"}` | 姓名与 `\|player\|` 记录的 `p1`/`p2` 比对（精确或 `toID` 后相等），无法匹配则为 `tie` |
| `\|tie\|` | `{"type":"end","winner":"tie","reason":"tie"}` | |
| `\|message\|…` / `\|-message\|…` | `{"type":"message","text":"…"}` | 清洗规则见上表 `message` |

`move` 事件里的 `move` 是显示名的 `toID`（例如 `Thunderbolt`→`thunderbolt`、`U-turn`→`uturn`、
`Hidden Power Ice`→`hiddenpowerice`），与 `data/usum/battle/moves.json` 的 `id` 同一规则。

（表格中的 `\|` 在 Markdown 渲染后即为字面量 `|`。）

## 4. 未映射 / 有意丢弃的原始行

下列原始行不满足契约事件模型，归一化器直接忽略（`default` 分支）：

| 类别 | 原始命令（示例，`\|` 渲染为竖线） | 丢弃原因 |
|---|---|---|
| 表现/时间/分隔 | `\|c:\|…`、`\|:\|…`、`\|t:\|…`、`\|-anim\|…`、`\|-singleturn\|…`、`\|-singlemove\|…` | 无战斗状态语义，纯表现或时间戳 |
| 伤害细节 | `\|-crit\|…`、`\|-supereffective\|…`、`\|-resisted\|…`、`\|-immune\|…`、`\|-nothing\|…`、`\|-hitcount\|…`、`\|-miss\|…`、`\|-fail\|…` | 契约没有对应事件；克制/暴击只能从 `damage.amount` 与 `hp` 推断 |
| 无法行动 | `\|cant\|p2a: X\|par`、`\|cant\|…\|slp`、`\|cant\|…\|flinch` | 归一化后用"该侧本回合没有 `move` 事件"表达 |
| 特性/道具/状态变化细节 | `\|-ability\|…`、`\|-item\|…`、`\|-enditem\|…`、`\|-start\|…`、`\|-end\|…`、`\|-activate\|…`、`\|-prepare\|…`、`\|-mustrecharge\|…`、`\|-formechange\|…`、`\|-transform\|…`、`\|-mega\|…` | 不属于契约事件；`\|-start\|`/`\|-end\|` 的 volatile 状态不跟踪 |
| 回复/道具来源 | 无独立命令；`-heal` 的统一映射不区分来源 | 见上表 `heal` |
| 错误 | `\|error\|…` | 非法选择由 sidecar 同步校验并以协议错误返回，不进入事件流 |
| 其他槽位 | `p3a` / `p4a` 等 | 1v1 单打不存在；`sideOf` 对非 `p1`/`p2` 返回 `null`，整行忽略 |

由此带来的可观察后果：

- **属性免疫**（如电系打地面）：只有 `move` 事件，没有 `damage`；目标 HP 不变（测试向量 `type-electric-vs-ground-immune`）。
- **2× / 4× / 抵抗 / 暴击**：都只体现在 `move` 之后的 `damage.amount`；事件不带倍率与暴击标记。
- **麻痹整回合跳过**（`|cant|…|par`）与**睡眠中不能行动**（`|cant|…|slp`）：表现为该回合缺少该侧的 `move` 事件；
  睡眠醒来由 `|-curestatus|…|slp` 产生 `curestatus`。
- **粉末对草属性无效**（`|-immune|`）：没有 `status` 事件（测试向量 `slp-powder-vs-grass-immune`）。
- 状态条 `0 fnt` 不携带异常状态：`switch`/`damage` 后由 `faint` 事件表达倒下，`status` 保持之前或 `null`。

## 5. 已知限制与行为说明

1. **天气到期顺序**：晴天/求雨等由 Showdown 在回合结束的 upkeep 阶段解除，因此 `weather:none` 出现在
   `turn:6` **之前**（5 回合天气：`turn:5` 的出招 → `weather:none` → `turn:6`），而不是 `turn:6` 之后。
2. **天气去重**：`weather` 事件只在变化时发出（初始为 `none`）；重复设置同一天气不会重复发事件，除非中途被覆盖。
3. **HP 差值依赖已跟踪状态**：`-damage` / `-heal` 的 `amount` 基于归一化器自己跟踪的 HP；
   首次见到某槽位就收到 `-damage`（无 `switch` 前置）时 `amount=0`。1v1 流程下 `switch` 总是先到。
4. **`-boost` 事件 `amount` 不夹紧**：内部等级夹在 [-6, 6]，但事件记录 Showdown 给出的原始步长（通常为 ±1 或 ±2）。
5. **`switch` 等级缺省**：原始 `|switch|` 行没有等级时默认 100（1v1 自定义队伍行会带 `L<n>`）。
6. **`win` 判定依赖玩家名**：`|player|` 给出的名字与 `|win|` 的名字做精确/`toID` 匹配；匹配不上或对局平局时 `winner=tie`。
   服务端还将 `tie` 结算为玩家负（服务端逻辑，不在本 sidecar 内）。
7. **强制结束的终局**：不经过 Showdown，`end` 事件固定 `winner=p1`、`reason=run|capture`；
   `battle.end.result` 为请求值 `run`/`capture`（引擎自然结束时为 `p1`/`p2`/`tie`）。服务端在 `forceEnd` 流程中以 ack 结算，不依赖该 `result`。
8. **`message` 文本**：会去掉 HTML 标签并解 `&amp; &lt; &gt; &quot; &#39; &nbsp;`，不会做本地化；超过 300 字符截断。
9. **未映射特性/道具**：特性只作为队伍合法性输入（选择与判定由 Showdown 完成），特性触发不会产生额外事件；
   当前协议不支持携带道具，道具相关原始行仅通过 `-damage` / `-heal` / 忽略体现。
10. **确定性**：事件流只取决于 seed、双方队伍与 action 序列；归一化器不使用任何随机源，
    `move` 的显示名与 `switch` 的 speciesId 由 Showdown Dex 的 `toID` 决定。

## 6. 相关测试

- `javascript/showdown-sidecar/test/protocol.test.js`：事件信封、`seq` 连续、ack 先于事件、`forceEnd` 顺序。
- `javascript/showdown-sidecar/test/battle.test.js`：开局 `switch/switch/turn`、完整战斗到 `end`、确定性重放、
  HP 不越界、麻痹/睡眠 `status`、晴天/雨天 `weather`。
- `javascript/showdown-sidecar/test/vectors.test.js`：15 条向量（克制/麻痹/睡眠/天气）逐一重放，见
  `docs/usum/battle/test-vectors.md`。
