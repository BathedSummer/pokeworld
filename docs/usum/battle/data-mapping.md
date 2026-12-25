# G3 映射数据（USUM ↔ Showdown）说明

> 数据目录：`data/usum/mapping/`；生成器：`javascript/showdown-sidecar/tools/gen-mapping.js`。
> 契约格式：`docs/usum/battle/g3-contract.md` §6。本文档说明**数据来源、字段语义、覆盖清单、如何重新生成**，以及契约 §6 中 `differences.md` 的内容概要（见 §7）。

## 1. 文件与规模（当前生成结果）

| 文件 | 顶层 | 条目数 | 大小 |
|---|---|---|---|
| `data/usum/mapping/species.json` | `{"schema":1,"species":[...]}` | 96（其中 84 条有 `alolaDex`） | 32528 B |
| `data/usum/mapping/moves.json` | `{"schema":1,"moves":[...]}` | 377 | 68211 B |
| `data/usum/mapping/abilities.json` | `{"schema":1,"abilities":[...]}` | 95 | 6869 B |
| `data/usum/mapping/items.json` | `{"schema":1,"items":[...]}` | 4 | 520 B |

全部 UTF-8、2 空格缩进、文件尾换行、`schema:1`。生成器每次运行会打印：

```text
wrote D:\Code\pokeworld\data\usum\mapping\species.json
wrote D:\Code\pokeworld\data\usum\mapping\moves.json
wrote D:\Code\pokeworld\data\usum\mapping\abilities.json
wrote D:\Code\pokeworld\data\usum\mapping\items.json
species=96 (alolaDex set: 84/96) moves=377 abilities=95 items=4
```

## 2. 数据来源

| 内容 | 来源 | 说明 |
|---|---|---|
| 属性、种族值、全国图鉴号 | 已安装的 `pokemon-showdown@0.11.11` 的 Gen7 Dex（`Dex.mod('gen7').species`） | 与 sidecar 运行时同一份数据，保证 2.2 默认招式推导、伤害计算、属性克制一致 |
| 招式（属性/分类/威力/命中/PP） | 同上 `Dex.mod('gen7').moves` | `power`/`accuracy` 对状态招式或必中招为 `null` |
| 特性列表 | `Dex.mod('gen7').abilities` | 验证集物种的**全部**特性槽（含隐藏特性） |
| 中文名（宝可梦/招式/特性/道具） | PokeAPI 社区数据集（`https://pokeapi.co/api/v2/`）的 `names` 中 `language.name` 以 `zh-hans` 开头者 | 官方简体中文译名；如「木木枭」「吸取」「适应力」 |
| 捕获率 `catchRate` | PokeAPI `pokemon-species.capture_rate`（缺省回退 45） | Showdown Dex 的 `species.get()` 不带捕获率，因此落在映射表 |
| `alolaDex`（USUM 阿罗拉图鉴编号） | PokeAPI `pokemon-species.pokedex_numbers` 中 `pokedex.name === "updated-alola"` | 不在阿罗拉图鉴的宝可梦（关都御三家、超梦等 12 只）为 `null` |
| 道具 | 手工表（4 种球） | `catchMultiplier`：精灵球 1、超级球 1.5、高级球 2、大师球 `null`（必中，运行时特判） |

没有使用任何 ROM 抓取或游戏文件提取物；PokeAPI 是社区维护的公开数据。缓存位于 `javascript/showdown-sidecar/tools/pokeapi-cache.json`（`fetchedAt`/`source` 字段可追溯）。

## 3. 字段定义与示例

### 3.1 `species.json`

```json
{
  "schema": 1,
  "species": [
    {
      "speciesId": "rowlet",
      "nationalDex": 722,
      "alolaDex": 1,
      "nameZh": "木木枭",
      "types": ["grass", "flying"],
      "catchRate": 45,
      "baseStats": { "hp": 68, "atk": 55, "def": 55, "spa": 50, "spd": 50, "spe": 42 }
    }
  ]
}
```

| 字段 | 类型 | 说明 |
|---|---|---|
| `speciesId` | string | Showdown 归一化 id（小写字母数字）：`pikachu`、`rattataalola`、`raichualola`、`vulpixalola`…；与 `dex`/`start` 的输入 id 一致 |
| `nationalDex` | int | 全国图鉴号（形态取其基础物种的编号，如 `rattataalola`=19） |
| `alolaDex` | int \| null | USUM 阿罗拉图鉴编号；不在阿罗拉图鉴为 `null` |
| `nameZh` | string | 简体中文名；阿罗拉形态为 `基础名（阿罗拉的样子）` |
| `types` | string[] | 1–2 个 Showdown 属性 id，小写 |
| `catchRate` | int | Gen7 捕获率基数（0..255）；缺失时为 45 |
| `baseStats` | object | `hp/atk/def/spa/spd/spe` 六项种族值 |

### 3.2 `moves.json`

```json
{
  "schema": 1,
  "moves": [
    { "moveId": "absorb", "nameZh": "吸取", "type": "grass", "category": "special", "power": 20, "accuracy": 100, "pp": 25 }
  ]
}
```

`moveId` 为 Showdown id；`type` 小写属性；`category` 为 `physical|special|status`；`power`/`accuracy` 可为 `null`；**`pp` 是基础 PP**（见 §5 的 PP 说明）。

### 3.3 `abilities.json`

```json
{ "schema": 1, "abilities": [ { "abilityId": "adaptability", "nameZh": "适应力" } ] }
```

### 3.4 `items.json`

```json
{
  "schema": 1,
  "items": [
    { "itemId": "pokeball", "nameZh": "精灵球", "kind": "ball", "catchMultiplier": 1 },
    { "itemId": "greatball", "nameZh": "超级球", "kind": "ball", "catchMultiplier": 1.5 },
    { "itemId": "ultraball", "nameZh": "高级球", "kind": "ball", "catchMultiplier": 2 },
    { "itemId": "masterball", "nameZh": "大师球", "kind": "ball", "catchMultiplier": null }
  ]
}
```

顺序固定为精灵球 → 超级球 → 高级球 → 大师球；`masterball.catchMultiplier` 为 `null` 表示必中（sidecar 特判，不参与公式）。`kind` 目前只有 `ball`。

## 4. 覆盖清单

### 4.1 物种（96）

**A. 阿罗拉地区新增/形态（36）**：`rowlet, dartrix, decidueye, litten, torracat, incineroar, popplio, brionne, primarina, pikipek, trumbeak, toucannon, yungoos, gumshoos, grubbin, charjabug, vikavolt, crabrawler, crabominable, oricorio, cutiefly, ribombee, rockruff, lycanroc, wishiwashi, mareanie, toxapex, mudbray, mudsdale, dewpider, araquanid, fomantis, lurantis, morelull, shiinotic, salandit, salazzle`——其中包含三条御三家全系（木木枭/火斑喵/球球海狮各 3 阶）。

**B. 经典关都/城都/神奥等线（48）**：`caterpie, metapod, butterfree, weedle, kakuna, beedrill, pidgey, pidgeotto, pidgeot, rattata, raticate, pichu, pikachu, raichu, zubat, golbat, spearow, fearow, magikarp, gyarados, eevee, snorlax, lapras, smeargle, diglett, meowth, psyduck, abra, machop, geodude, grimer, gastly, vulpix, sandshrew, marowak, exeggutor, muk, persian, golem, dugtrio`。

**C. 阿罗拉形态（7）**：`rattataalola, raticatealola, raichualola, diglettalola, meowthalola, vulpixalola, sandshrewalola`。

**D. 测试向量补充物种（12）**：`bulbasaur, charmander, squirtle, poliwag, paras, dunsparce, castform, ninetales, wingull, groudon, kyogre, mewtwo`。其中 castform（飘浮泡泡）用于晴天/雨天形态验证，dunsparce 用于麻痹/睡眠验证，groudon/kyogre/mewtwo 用于高等级必胜场景，ninetales/wingull 用于天气特性（Drought/Drizzle），poliwag/paras 等用于低等级场景。

`alolaDex` 为 null 的 12 只：`weedle, kakuna, beedrill, pidgey, pidgeotto, pidgeot, bulbasaur, charmander, squirtle, groudon, kyogre, mewtwo`（它们不在 USUM 阿罗拉图鉴，但作为对战数据保留）。

**新增物种步骤**：在 `javascript/showdown-sidecar/tools/catalog.js` 的 `SPECIES_CATALOG` 里加 Showdown id → 运行 `node tools/fill-cache-pokeapi.mjs`（只补缺失条目）→ `node tools/gen-mapping.js`（自检会自动把该物种 L1..L100 的默认招式并入 moves.json，并加入其全部特性）。

### 4.2 招式（377）

覆盖范围 = 验证集 96 只物种**在 L1..L100 所有等级按契约 §2.2 推导出的全部默认招式**的并集 + 9 个测试向量/隐藏 filler 所需招式：`splash, celebrate, holdhands, protect, surf, waterfall, thunderbolt, flamethrower, glare`。生成器自检会验证任意等级的默认招式都能在 `moves.json` 找到；不满足则报错退出。

按字母序排列（`absorb` … `zenheadbutt`），单条为 `{moveId,nameZh,type,category,power,accuracy,pp}`，中文名来自 PokeAPI `move.names`（zh-hans）。

### 4.3 特性（95）

覆盖验证集物种的全部特性槽（Slot 0/1/隐藏，通过 Showdown `species.abilities` 的 `0/1/H` 键遍历）。注意命中率/免疫类特性（如 `drizzle`、`drought`、`intimidate`、`static`）在验证集中都包含，供天气/入场/接触类向量使用。

### 4.4 道具（4）

`pokeball, greatball, ultraball, masterball`（见 §3.4）。

## 5. 运行时使用方式与注意事项

- sidecar 的 `data.js` 只从 `species.json` 读 `catchRate`（缺失回退 45）、从 `items.json` 读 `kind:"ball"` 的条目（缺失时用内置默认 4 球）。招式/特性/宝可梦的中文名仅给服务端与客户端展示用；sidecar 不读取 `nameZh` 做逻辑。
- 服务端/客户端展示中文名时按 id 查表，查不到时回退英文名（`moves.json`/`abilities.json`/`species.json` 是 G3 展示层的数据来源）。
- `alolaDex` 是展示用的阿罗拉图鉴号，不参与战斗逻辑。
- **PP 说明**：`moves.json` 的 `pp` 是招式基础 PP（如 thundershock 30、tackle 35、growl 40、discharge 15、thunderbolt 15）；sidecar 运行时构造 Gen7 台面 set 时 Showdown 会默认给每招做满 PP 强化，实际 `state.moves[].pp/maxpp` 为 `floor(基础 pp × 8 / 5)`（如 thundershock 48、tackle 56、growl 64、discharge 24），`noPPBoosts` 招式（如 splash）不变。契约 §2.3 的示例值（如 thundershock 30/30）是示意，遵循"`pp/maxpp` 为 Showdown 实际值"的约定以保证 sidecar 与 Showdown 一致；`dex` 返回的招式 `pp/maxpp` 同样是 Showdown 实际值。`test-vectors.md` 的向量已按此数值书写。
- 捕获率缺省 45 与契约 §2.5 一致；`items.json` 的 `catchMultiplier` 决定 `ballBonus`，大师球 `null` 直接判捕获（`shakes:3,caught:true`）。

## 6. 如何重新生成 / 校验

前置：`javascript/showdown-sidecar` 下已安装依赖（`pokemon-showdown@0.11.11`）：

```powershell
cd D:\Code\pokeworld\javascript\showdown-sidecar
npm install --registry=https://registry.npmjs.org pokemon-showdown@0.11.11
```

三步：

```powershell
# 1) 增量补全 PokeAPI 缓存（只补 catalog 中缺失的物种/招式/特性；联网，走 pokeapi.co）
node tools/fill-cache-pokeapi.mjs
# 2) 由缓存 + Showdown Gen7 Dex + catalog 生成四个 JSON，并做覆盖自检
node tools/gen-mapping.js
# 3) 验证：任意侧断言 + 运行测试套件
npm test
```

- **离线生成**：`tools/pokeapi-cache.json` 已入库（48 KB），直接运行 `node tools/gen-mapping.js` 即可离线重建四个文件；缓存里没有的中文名会让生成器报 `problems` 并退出码 1（不静默写半成品）。
- `tools/fetch-pokeapi.js` 是**全量重建**缓存用的脚本（从 `raw.githubusercontent.com/PokeAPI/pokeapi` 拉 CSV），本机网络无法访问该域名，仅作备用；日常用 `fill-cache-pokeapi.mjs`（增量、pokeapi.co）。
- 覆盖自检（`gen-mapping.js` 末尾）：① 每个 catalog 物种在 L1..L100 的默认招式都在 `moves.json`；② 每个 catalog 物种的每个特性槽都在 `abilities.json`；③ 所有物种/招式/特性有中文名。任一失败都会打印明细并以 1 退出。
- 校验命令示例：

```powershell
node -e "const s=require('./data/usum/mapping/species.json'),m=require('./data/usum/mapping/moves.json');console.log(s.schema,s.species.length,m.schema,m.moves.length)"
node --check tools/gen-mapping.js
```

- **数据版本**：`pokemon-showdown@0.11.11`（Gen7 Dex）、PokeAPI（packed cache `fetchedAt` 见 `tools/pokeapi-cache.json`）。

## 7. 与 USUM 的差异 / 范围说明（契约 §6 `differences.md` 内容）

契约 §6 提到 `docs/usum/battle/differences.md`，但本任务写入范围只包含 `data-mapping.md` 等四份文档，故把差异说明并入本节，不另建文件（若 Lead 需要独立文件，可由 Lead 从本节拆出）：

- **只支持 1v1 野生 PvE**：无 `switch`（`ACTION_INVALID`）、无训练家对战、无换人、无特性触发换人、无 Mega/Z 招式、无极巨化、无道具携带、无经验/升级/进化、无队伍多只（sidecar 内每场战斗只有 p1 一只 + p2 一只）。
- **天气**：只映射 Showdown 输出的 `sunnyday/raindance/sandstorm/hail/none`（属性/天气特性如 Drought/Drizzle 由 Gen7 规则自动生效）；不处理地图场地/地形（Electric/Grassy/Misty/Psychic Terrain）与场地类招式，遇到相关 Showdown 行会按"未知行丢弃"处理。
- **捕获**：使用 Gen7 公式（`a/b` 四次摇晃），属性克制/伤害等由 Showdown Gen7 规则引擎计算（`gen7customgame` 格式，非 USUM 卡带逐帧复刻）。捕获失败时玩家回合以隐藏 filler 招式代替（契约允许的简化），真实 USUM 中丢球后玩家仍有下一次指令。
- **PP**：Showdown 台面默认满 PP 强化（`floor(base pp × 8/5)`），与卡带中未使用 PP 提升时不同；`moves.json` 保留基础 PP，映射表不改变 Showdown 行为。
- **对手 AI**：野生宝可梦由种子 PRNG 在可用招式中均匀选择，不使用 USUM 原版 AI 权重；这是契约 §2.1 的约定，换来了确定性。
- **中文名**：来自 PokeAPI 官方简体中文译名；阿罗拉形态采用「基础名（阿罗拉的样子）」。关都/城都部分老译名（如「乘龙/拉普拉斯」取「拉普拉斯」）以 PokeAPI 为准。
- **未覆盖**：道具（除 4 种球）、状态 `tox` 以外的 volatile（混乱/束缚/替身等由 Showdown 正常结算但归一化事件表只列契约事件；未列事件丢弃）、击倒后的换人/胜负之外的结算（无队伍）、进化/学习招式。
