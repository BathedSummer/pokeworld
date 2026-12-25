# G3 规则差异与范围说明（USUM ↔ Showdown Gen7 引擎）

> 依据：[`docs/usum/battle/g3-contract.md`](g3-contract.md) §6；规划 [`docs/project-plan-v3.md`](../../project-plan-v3.md) §6.4、§9.5。
> 同源内容也写在 [`data-mapping.md`](data-mapping.md) §7；本文件为独立成文版本，两者若不一致以本文件 + 实现为准。
> 作用：说明 G3 首版战斗由 **Showdown Gen7（`gen7customgame` 格式）规则引擎**结算，与 3DS 上的 USUM 卡带存在哪些差异、哪些是有意简化，以及如何验证。

## 1. 范围性差异（契约有意为之）

- **只支持 1v1 野生 PvE**：无训练家对战、无换人（`battle.action` 的 `switch` 返回 `BATTLE_ACTION_INVALID`）、无特性触发换人、无队伍多只（sidecar 每场战斗只有 p1 一只在前台 + p2 一只野生）。
- **无 Mega / Z 招式 / 极巨化**。
- **无携带道具**：道具只做精灵球（`pokeball` / `greatball` / `ultraball` / `masterball`）。
- **无经验、升级、进化、学习招式**（G3 范围外，留 G4）。
- **无 PvP、无天气手/场地招式、无双打**。
- **对手是野生宝可梦**：由 sidecar 用种子 PRNG 在可用招式中均匀选择，不使用 USUM 原版 AI 权重（契约 §2.1 约定，换取确定性）。
- **逃走在 Gen6+ 野生战中必成功**：sidecar 直接结束（`result: "run"`），不经过 Showdown 回合结算。

## 2. 数值与机制差异

- **PP**：Showdown 台面默认满 PP 强化（`floor(base_pp × 8/5)`），不同于卡带里未做 PP 提升的真实值。例：`thundershock` 48、`tackle` 56、`growl` 64。`data/usum/mapping/moves.json` 保留基础 PP，映射表不改变 Showdown 行为；`battle.start.self.moves[].pp/maxpp` 与 `state.moves` 取 Showdown 实际值。
- **捕获**：采用 Gen7 公式（`a/b` 四次摇晃）与独立 PRNG（由战斗种子派生，不污染 Showdown 战斗 PRNG）。捕获失败时，玩家这一回合以隐藏 filler 招式（默认 `splash`，占用时按 `celebrate / happyhour / focusenergy / magnetrise / laserfocus` 取首个未用招式）代替，并把该招式相关输出从事件流中过滤；真实 USUM 中丢球会消耗回合，但玩家下一次指令仍可照常下达。球倍率：`pokeball` 1.0、`greatball` 1.5、`ultraball` 2.0、`masterball` 必中；状态修正 `slp`/`frz` ×2，`par`/`psn`/`brn` ×1.5；`catchRate` 取 `species.json`，缺省 45。
- **伤害/属性**：由 Showdown Gen7 规则引擎计算（属性相克、状态、命中、会心、能力等级等），**不是** USUM 卡带逐帧复刻；`gen7customgame` 为通用规则格式而非 USUM 专属格式。
- **状态**：`slp` / `frz` / `par` / `psn` / `tox` / `brn` 由 Showdown 结算；`tox` 归一化为 `status` 事件；混乱、束缚、替身等 volatile 由 Showdown 正常生效，但归一化事件表只输出契约列出的事件类型，未列事件丢弃（见 `event-normalization.md`）。
- **天气**：只输出 Showdown 的 `sunnyday / raindance / sandstorm / hail / none`；特性触发的天气（Drought / Drizzle 等）由 Gen7 规则自动生效；不处理场地（Electric / Grassy / Misty / Psychic Terrain）。
- **特性**：Showdown 自动触发（Drought / Drizzle / Intimidate / Static 等），归一化只输出契约列出的 `ability` 事件。
- **特性列表**：`abilities.json` 覆盖 95 个特性，未收录的特性仍由 Showdown 按其 Gen7 数据生效，只是中文名回退显示。

## 3. 数据映射差异

- **中文名**取自 PokeAPI 官方简体中文（`zh-hans`）译名；阿罗拉形态采用「基础名（阿罗拉的样子）」。少数旧译名以 PokeAPI 为准（如「乘龙」→「拉普拉斯」）。
- **对齐 USUM 图鉴**：`species.json` 96 条中 84 条带 `alolaDex`；`alolaDex` 为 `null` 的 12 条（关都御三家、超梦等不在阿罗拉图鉴内）在 `data-mapping.md` §4 列出。
- **覆盖规模**：物种 96（验收要求 ≥30 达成）、招式 377、特性 95、道具 4。
- **默认招式推导**：`start` 未给 `moves` 时，按 `Dex.data.Learnsets[id].learnset` 中 `/^7L(\d+)$/` 且等级 ≤ 当前等级的最高等级招式推导（不纳入 TM/蛋招/教学招）。
- 映射数据为项目自建表（`data/usum/mapping/*.json`，`schema: 1`），不含官方文本全文；来源与生成命令见 `data-mapping.md` §2、§6。

## 4. 协议层差异 / 约定

- sidecar 的 `end` 响应**无 `winner` 字段**：胜负由 `result`（`win` / `lose` / `run` / `capture`）表达；`winner: "self" | "opponent"` 只出现在事件 `{"type":"end", ...}`（由 Showdown `|win|` 产生）。
- `end` 事件只在 Showdown 分出胜负时出现；`capture` / `run` 的最后事件分别是 `capture` / `run`，没有 `end` 事件。
- 重复 `battleId` 调 `start` → `BAD_REQUEST`（契约未规定，实现约束）。
- Showdown 无「pass / 跳过回合」选择（`|error|[Invalid choice] Can't pass ...`），因此捕获失败回合用 filler 招式实现（见 §2）。
- `dex` 响应附带 `speciesId`、`level`。

## 5. 不影响首版验收的差异

- `sandstorm` / `hail` 可由 Showdown 产生，但 G3 验收向量只要求晴天/雨天（各 ≥3 例已覆盖）。
- 天气/场地类招式被当作未列入事件表而丢弃（见 §2）。
- 对手选招均匀随机，不做 AI 难度分级。

## 6. 验证

- sidecar：`cd javascript/showdown-sidecar && npm test` → 69/69（9 suites，全部经真实子进程 `node src/main.js` stdio）；规则向量 22 例（effectiveness 5、par 4、slp 4、sunnyday 4、raindance 4），见 [`test-vectors.md`](test-vectors.md)。
- 服务端：`java/server/build.ps1 -Clean -Test` → 144/144（52 G2 + 92 G3，mock sidecar；另含真实 sidecar 冒烟与端到端 live）。
- 端到端 live：`usum_battle_live` → 34/0（真实服务端 + 真实 sidecar + Godot 客户端），见 [`docs/usum/qa/g3-acceptance.md`](../qa/g3-acceptance.md)。
