# 数据映射（G3）

G3 sidecar 只识别 **Showdown Gen7 ID**（小写、无标点），中文名仅用于界面展示。映射数据放在
`data/usum/battle/`，由 `javascript/showdown-sidecar/test/data.test.js` 逐项与 Gen7 Dex 校验。

| 文件 | 内容 |
|---|---|
| `data/usum/battle/species.json` | 82 个 Gen7 物种：`id`、`num`、`name`、`nameZh`、`types`、`baseStats`、`abilities` |
| `data/usum/battle/moves.json` | 53 个 Gen7 招式：`id`、`num`、`name`、`nameZh`、`type`、`category`、`power`、`accuracy`、`pp`、`priority`、`target` |
| `data/usum/battle/test-vectors.json` | 15 条可自动重放的确定性向量（见 `docs/usum/battle/test-vectors.md`） |

- 来源：`pokemon-showdown@0.11.11` 的 Gen7 Dex（`Dex.mod('gen7')`）；只收录标准（非 Nonstandard）条目。
- 中文名是社区通用译名的手工映射（简体），不复制官方文本/贴图/模型。
- 重新生成/校验的方法见文末。

## 1. 物种 ID 映射

- 规则：`id = toID(英文名)` —— 小写，去掉空格、句点、连字符、撇号等非字母数字字符。
- 示例：`Mr. Mime`→`mrmime`、`Flabébé`→`flabebe`、`Tapu Fini`→`tapufini`、`Nidoran♀`→`nidoranf`、
  `Meowth-Alola`→`meowthalola`、`Jangmo-o`→`jangmoo`、`Kommo-o`→`kommoo`。
- 协议里 `team[i].species` 必须传小写 Showdown ID；传中文名或大写名会被 `battle.create` 拒绝（`BAD_REQUEST`）。
- `abilities` 按 Dex 槽位顺序（0/1/H）保存 Showdown ID；`battle.create` 未给 `ability` 时取 `abilities[0]`（第一个特性）。
- 未收录的物种（如 `charizard` 不在这 82 个里）仍可被 Showdown 引擎接受——映射表只覆盖"验收用"的 82 个；
  以 `data.test.js` 校验的 82 个为准。

| # | 中文名 | English | Showdown ID | 属性 | HP | 特性（Showdown ID，槽位顺序） |
|---|---|---|---|---|---|---|
| 1 | 妙蛙种子 | Bulbasaur | `bulbasaur` | Grass / Poison | 45 | `overgrow`, `chlorophyll` |
| 2 | 妙蛙草 | Ivysaur | `ivysaur` | Grass / Poison | 60 | `overgrow`, `chlorophyll` |
| 3 | 妙蛙花 | Venusaur | `venusaur` | Grass / Poison | 80 | `overgrow`, `chlorophyll` |
| 4 | 小火龙 | Charmander | `charmander` | Fire | 39 | `blaze`, `solarpower` |
| 5 | 火恐龙 | Charmeleon | `charmeleon` | Fire | 58 | `blaze`, `solarpower` |
| 6 | 喷火龙 | Charizard | `charizard` | Fire / Flying | 78 | `blaze`, `solarpower` |
| 7 | 杰尼龟 | Squirtle | `squirtle` | Water | 44 | `torrent`, `raindish` |
| 8 | 卡咪龟 | Wartortle | `wartortle` | Water | 59 | `torrent`, `raindish` |
| 9 | 水箭龟 | Blastoise | `blastoise` | Water | 79 | `torrent`, `raindish` |
| 10 | 绿毛虫 | Caterpie | `caterpie` | Bug | 45 | `shielddust`, `runaway` |
| 11 | 铁甲蛹 | Metapod | `metapod` | Bug | 50 | `shedskin` |
| 12 | 巴大蝶 | Butterfree | `butterfree` | Bug / Flying | 60 | `compoundeyes`, `tintedlens` |
| 13 | 独角虫 | Weedle | `weedle` | Bug / Poison | 40 | `shielddust`, `runaway` |
| 14 | 铁壳蛹 | Kakuna | `kakuna` | Bug / Poison | 45 | `shedskin` |
| 15 | 大针蜂 | Beedrill | `beedrill` | Bug / Poison | 65 | `swarm`, `sniper` |
| 16 | 波波 | Pidgey | `pidgey` | Normal / Flying | 40 | `keeneye`, `tangledfeet`, `bigpecks` |
| 17 | 比比鸟 | Pidgeotto | `pidgeotto` | Normal / Flying | 63 | `keeneye`, `tangledfeet`, `bigpecks` |
| 18 | 大比鸟 | Pidgeot | `pidgeot` | Normal / Flying | 83 | `keeneye`, `tangledfeet`, `bigpecks` |
| 19 | 小拉达 | Rattata | `rattata` | Normal | 30 | `runaway`, `guts`, `hustle` |
| 19 | 阿罗拉小拉达 | Rattata-Alola | `rattataalola` | Dark / Normal | 30 | `gluttony`, `hustle`, `thickfat` |
| 20 | 拉达 | Raticate | `raticate` | Normal | 55 | `runaway`, `guts`, `hustle` |
| 20 | 阿罗拉拉达 | Raticate-Alola | `raticatealola` | Dark / Normal | 75 | `gluttony`, `hustle`, `thickfat` |
| 21 | 烈雀 | Spearow | `spearow` | Normal / Flying | 40 | `keeneye`, `sniper` |
| 22 | 大嘴雀 | Fearow | `fearow` | Normal / Flying | 65 | `keeneye`, `sniper` |
| 23 | 阿柏蛇 | Ekans | `ekans` | Poison | 35 | `intimidate`, `shedskin`, `unnerve` |
| 24 | 阿柏怪 | Arbok | `arbok` | Poison | 60 | `intimidate`, `shedskin`, `unnerve` |
| 25 | 皮卡丘 | Pikachu | `pikachu` | Electric | 35 | `static`, `lightningrod` |
| 26 | 雷丘 | Raichu | `raichu` | Electric | 60 | `static`, `lightningrod` |
| 26 | 阿罗拉雷丘 | Raichu-Alola | `raichualola` | Electric / Psychic | 60 | `surgesurfer` |
| 27 | 穿山鼠 | Sandshrew | `sandshrew` | Ground | 50 | `sandveil`, `sandrush` |
| 28 | 穿山王 | Sandslash | `sandslash` | Ground | 75 | `sandveil`, `sandrush` |
| 29 | 尼多兰 | Nidoran-F | `nidoranf` | Poison | 55 | `poisonpoint`, `rivalry`, `hustle` |
| 30 | 尼多娜 | Nidorina | `nidorina` | Poison | 70 | `poisonpoint`, `rivalry`, `hustle` |
| 31 | 尼多后 | Nidoqueen | `nidoqueen` | Poison / Ground | 90 | `poisonpoint`, `rivalry`, `sheerforce` |
| 32 | 尼多朗 | Nidoran-M | `nidoranm` | Poison | 46 | `poisonpoint`, `rivalry`, `hustle` |
| 33 | 尼多力诺 | Nidorino | `nidorino` | Poison | 61 | `poisonpoint`, `rivalry`, `hustle` |
| 34 | 尼多王 | Nidoking | `nidoking` | Poison / Ground | 81 | `poisonpoint`, `rivalry`, `sheerforce` |
| 37 | 阿罗拉六尾 | Vulpix-Alola | `vulpixalola` | Ice | 38 | `snowcloak`, `snowwarning` |
| 37 | 六尾 | Vulpix | `vulpix` | Fire | 38 | `flashfire`, `drought` |
| 38 | 阿罗拉九尾 | Ninetales-Alola | `ninetalesalola` | Ice / Fairy | 73 | `snowcloak`, `snowwarning` |
| 52 | 阿罗拉喵喵 | Meowth-Alola | `meowthalola` | Dark | 40 | `pickup`, `technician`, `rattled` |
| 52 | 喵喵 | Meowth | `meowth` | Normal | 40 | `pickup`, `technician`, `unnerve` |
| 88 | 臭泥 | Grimer | `grimer` | Poison | 80 | `stench`, `stickyhold`, `poisontouch` |
| 89 | 臭臭泥 | Muk | `muk` | Poison | 105 | `stench`, `stickyhold`, `poisontouch` |
| 129 | 鲤鱼王 | Magikarp | `magikarp` | Water | 20 | `swiftswim`, `rattled` |
| 130 | 暴鲤龙 | Gyarados | `gyarados` | Water / Flying | 95 | `intimidate`, `moxie` |
| 722 | 木木枭 | Rowlet | `rowlet` | Grass / Flying | 68 | `overgrow`, `longreach` |
| 723 | 投羽枭 | Dartrix | `dartrix` | Grass / Flying | 78 | `overgrow`, `longreach` |
| 724 | 狙射树枭 | Decidueye | `decidueye` | Grass / Ghost | 78 | `overgrow`, `longreach` |
| 725 | 火斑喵 | Litten | `litten` | Fire | 45 | `blaze`, `intimidate` |
| 726 | 炎热喵 | Torracat | `torracat` | Fire | 65 | `blaze`, `intimidate` |
| 727 | 炽焰咆哮虎 | Incineroar | `incineroar` | Fire / Dark | 95 | `blaze`, `intimidate` |
| 728 | 球球海狮 | Popplio | `popplio` | Water | 50 | `torrent`, `liquidvoice` |
| 729 | 花漾海狮 | Brionne | `brionne` | Water | 60 | `torrent`, `liquidvoice` |
| 730 | 西狮海壬 | Primarina | `primarina` | Water / Fairy | 80 | `torrent`, `liquidvoice` |
| 731 | 小笃儿 | Pikipek | `pikipek` | Normal / Flying | 35 | `keeneye`, `skilllink`, `pickup` |
| 732 | 喇叭啄鸟 | Trumbeak | `trumbeak` | Normal / Flying | 55 | `keeneye`, `skilllink`, `pickup` |
| 733 | 铳嘴大鸟 | Toucannon | `toucannon` | Normal / Flying | 80 | `keeneye`, `skilllink`, `sheerforce` |
| 734 | 猫鼬少 | Yungoos | `yungoos` | Normal | 48 | `stakeout`, `strongjaw`, `adaptability` |
| 735 | 猫鼬探长 | Gumshoos | `gumshoos` | Normal | 88 | `stakeout`, `strongjaw`, `adaptability` |
| 736 | 强颚鸡母虫 | Grubbin | `grubbin` | Bug | 47 | `swarm` |
| 737 | 虫电宝 | Charjabug | `charjabug` | Bug / Electric | 57 | `battery` |
| 738 | 锹农炮虫 | Vikavolt | `vikavolt` | Bug / Electric | 77 | `levitate` |
| 739 | 好胜蟹 | Crabrawler | `crabrawler` | Fighting | 47 | `hypercutter`, `ironfist`, `angerpoint` |
| 740 | 好胜毛蟹 | Crabominable | `crabominable` | Fighting / Ice | 97 | `hypercutter`, `ironfist`, `angerpoint` |
| 744 | 岩狗狗 | Rockruff | `rockruff` | Rock | 45 | `keeneye`, `vitalspirit`, `steadfast`, `owntempo` |
| 745 | 鬃岩狼人 | Lycanroc | `lycanroc` | Rock | 75 | `keeneye`, `sandrush`, `steadfast` |
| 757 | 夜盗火蜥 | Salandit | `salandit` | Poison / Fire | 48 | `corrosion`, `oblivious` |
| 758 | 焰后蜥 | Salazzle | `salazzle` | Poison / Fire | 68 | `corrosion`, `oblivious` |
| 765 | 智挥猩 | Oranguru | `oranguru` | Normal / Psychic | 90 | `innerfocus`, `telepathy`, `symbiosis` |
| 766 | 投掷猴 | Passimian | `passimian` | Fighting | 100 | `receiver`, `defiant` |
| 767 | 胆小虫 | Wimpod | `wimpod` | Bug / Water | 25 | `wimpout` |
| 768 | 具甲武者 | Golisopod | `golisopod` | Bug / Water | 75 | `emergencyexit` |
| 774 | 小陨星 | Minior | `minior` | Rock / Flying | 60 | `shieldsdown` |
| 775 | 树枕尾熊 | Komala | `komala` | Normal | 65 | `comatose` |
| 776 | 爆焰龟兽 | Turtonator | `turtonator` | Fire / Dragon | 60 | `shellarmor` |
| 777 | 托戈德玛尔 | Togedemaru | `togedemaru` | Electric / Steel | 65 | `ironbarbs`, `lightningrod`, `sturdy` |
| 778 | 谜拟丘 | Mimikyu | `mimikyu` | Ghost / Fairy | 55 | `disguise` |
| 780 | 老翁龙 | Drampa | `drampa` | Normal / Dragon | 78 | `berserk`, `sapsipper`, `cloudnine` |
| 782 | 心鳞宝 | Jangmo-o | `jangmoo` | Dragon | 45 | `bulletproof`, `soundproof`, `overcoat` |
| 783 | 鳞甲龙 | Hakamo-o | `hakamoo` | Dragon / Fighting | 55 | `bulletproof`, `soundproof`, `overcoat` |
| 784 | 杖尾鳞甲龙 | Kommo-o | `kommoo` | Dragon / Fighting | 75 | `bulletproof`, `soundproof`, `overcoat` |

共 **82** 条。


## 2. 招式 ID 映射

- 规则同上：`id = toID(英文名)`。示例：`Thunderbolt`→`thunderbolt`、`U-turn`→`uturn`、
  `Swords Dance`→`swordsdance`、`Freeze-Dry`→`freezedry`、`Hidden Power Ice`→`hiddenpowerice`、
  `Rock Slide`→`rockslide`、`Struggle`→`struggle`。
- `moves` 数组长度 1–4，不可重复；未知招式或重复招式均返回 `BAD_REQUEST`。
- 字段语义：`power` 取 Showdown 的 `basePower`（变化招式通常为 0）；`accuracy` 为 Dex 原值——数字是命中率，
  `true` 表示必中（如 `splash`、`sunnyday`、`raindance`、`protect`、`struggle`）；`target` 为 Showdown target 标识
  （如 `normal`、`allAdjacentFoes`）。

| # | 中文名 | English | Showdown ID | 属性 | 分类 | 威力 | 命中 | PP | 优先度 | 目标 |
|---|---|---|---|---|---|---|---|---|---|---|
| 33 | 撞击 | Tackle | `tackle` | Normal | Physical | 40 | 100 | 35 | 0 | normal |
| 45 | 叫声 | Growl | `growl` | Normal | Status | 0 | 100 | 40 | 0 | allAdjacentFoes |
| 39 | 摇尾巴 | Tail Whip | `tailwhip` | Normal | Status | 0 | 100 | 30 | 0 | allAdjacentFoes |
| 98 | 电光一闪 | Quick Attack | `quickattack` | Normal | Physical | 40 | 100 | 30 | 1 | normal |
| 10 | 抓 | Scratch | `scratch` | Normal | Physical | 40 | 100 | 35 | 0 | normal |
| 150 | 水溅跃 | Splash | `splash` | Normal | Status | 0 | true | 40 | 0 | self |
| 52 | 火花 | Ember | `ember` | Fire | Special | 40 | 100 | 25 | 0 | normal |
| 55 | 水枪 | Water Gun | `watergun` | Water | Special | 40 | 100 | 25 | 0 | normal |
| 145 | 泡沫 | Bubble | `bubble` | Water | Special | 40 | 100 | 30 | 0 | allAdjacentFoes |
| 22 | 藤鞭 | Vine Whip | `vinewhip` | Grass | Physical | 45 | 100 | 25 | 0 | normal |
| 84 | 电击 | Thunder Shock | `thundershock` | Electric | Special | 40 | 100 | 30 | 0 | normal |
| 85 | 十万伏特 | Thunderbolt | `thunderbolt` | Electric | Special | 90 | 100 | 15 | 0 | normal |
| 86 | 电磁波 | Thunder Wave | `thunderwave` | Electric | Status | 0 | 90 | 20 | 0 | normal |
| 609 | 蹭蹭脸颊 | Nuzzle | `nuzzle` | Electric | Physical | 20 | 100 | 20 | 0 | normal |
| 147 | 蘑菇孢子 | Spore | `spore` | Grass | Status | 0 | 100 | 15 | 0 | normal |
| 79 | 催眠粉 | Sleep Powder | `sleeppowder` | Grass | Status | 0 | 75 | 15 | 0 | normal |
| 95 | 催眠术 | Hypnosis | `hypnosis` | Psychic | Status | 0 | 60 | 20 | 0 | normal |
| 241 | 大晴天 | Sunny Day | `sunnyday` | Fire | Status | 0 | true | 5 | 0 | all |
| 240 | 求雨 | Rain Dance | `raindance` | Water | Status | 0 | true | 5 | 0 | all |
| 201 | 沙暴 | Sandstorm | `sandstorm` | Rock | Status | 0 | true | 10 | 0 | all |
| 258 | 冰雹 | Hail | `hail` | Ice | Status | 0 | true | 10 | 0 | all |
| 53 | 喷射火焰 | Flamethrower | `flamethrower` | Fire | Special | 90 | 100 | 15 | 0 | normal |
| 57 | 冲浪 | Surf | `surf` | Water | Special | 90 | 100 | 15 | 0 | allAdjacent |
| 89 | 地震 | Earthquake | `earthquake` | Ground | Physical | 100 | 100 | 10 | 0 | allAdjacent |
| 58 | 冰冻光束 | Ice Beam | `icebeam` | Ice | Special | 90 | 100 | 10 | 0 | normal |
| 94 | 精神强念 | Psychic | `psychic` | Psychic | Special | 90 | 100 | 10 | 0 | normal |
| 247 | 暗影球 | Shadow Ball | `shadowball` | Ghost | Special | 80 | 100 | 15 | 0 | normal |
| 412 | 能量球 | Energy Ball | `energyball` | Grass | Special | 90 | 100 | 10 | 0 | normal |
| 370 | 近身战 | Close Combat | `closecombat` | Fighting | Physical | 120 | 100 | 5 | 0 | normal |
| 710 | 水流裂破 | Liquidation | `liquidation` | Water | Physical | 85 | 100 | 10 | 0 | normal |
| 165 | 挣扎 | Struggle | `struggle` | Normal | Physical | 50 | true | 1 | 0 | randomNormal |
| 14 | 剑舞 | Swords Dance | `swordsdance` | Normal | Status | 0 | true | 20 | 0 | self |
| 349 | 龙之舞 | Dragon Dance | `dragondance` | Dragon | Status | 0 | true | 20 | 0 | self |
| 105 | 自我再生 | Recover | `recover` | Normal | Status | 0 | true | 10 | 0 | self |
| 156 | 睡觉 | Rest | `rest` | Psychic | Status | 0 | true | 10 | 0 | self |
| 182 | 守住 | Protect | `protect` | Normal | Status | 0 | true | 10 | 4 | self |
| 38 | 舍身冲撞 | Double-Edge | `doubleedge` | Normal | Physical | 120 | 100 | 15 | 0 | normal |
| 332 | 燕返 | Aerial Ace | `aerialace` | Flying | Physical | 60 | true | 20 | 0 | any |
| 157 | 岩崩 | Rock Slide | `rockslide` | Rock | Physical | 75 | 90 | 10 | 0 | allAdjacentFoes |
| 92 | 剧毒 | Toxic | `toxic` | Poison | Status | 0 | 90 | 10 | 0 | normal |
| 164 | 替身 | Substitute | `substitute` | Normal | Status | 0 | true | 10 | 0 | self |
| 214 | 梦话 | Sleep Talk | `sleeptalk` | Normal | Status | 0 | true | 10 | 0 | self |
| 287 | 焕然一新 | Refresh | `refresh` | Normal | Status | 0 | true | 20 | 0 | self |
| 215 | 治愈铃声 | Heal Bell | `healbell` | Normal | Status | 0 | true | 5 | 0 | allyTeam |
| 312 | 芳香治疗 | Aromatherapy | `aromatherapy` | Grass | Status | 0 | true | 5 | 0 | allyTeam |
| 244 | 自我暗示 | Psych Up | `psychup` | Normal | Status | 0 | true | 10 | 0 | normal |
| 347 | 冥想 | Calm Mind | `calmmind` | Psychic | Status | 0 | true | 20 | 0 | self |
| 261 | 鬼火 | Will-O-Wisp | `willowisp` | Fire | Status | 0 | 85 | 15 | 0 | normal |
| 453 | 水流喷射 | Aqua Jet | `aquajet` | Water | Physical | 40 | 100 | 20 | 1 | normal |
| 331 | 种子机关枪 | Bullet Seed | `bulletseed` | Grass | Physical | 25 | 100 | 30 | 0 | normal |
| 237 | 觉醒冰 | Hidden Power Ice | `hiddenpowerice` | Ice | Special | 60 | 100 | 15 | 0 | normal |
| 355 | 羽栖 | Roost | `roost` | Flying | Status | 0 | true | 10 | 0 | self |
| 432 | 清除浓雾 | Defog | `defog` | Flying | Status | 0 | true | 15 | 0 | normal |

共 **53** 条。


## 3. 队伍默认值（由 sidecar 补齐）

`battle.create` 的队伍只需 `species`、`level`、`moves`，其余由 `javascript/showdown-sidecar/src/team.js` 补全后
打包给 Showdown（`Teams.pack`）：

| 字段 | 默认 |
|---|---|
| `ability` | Dex 中该物种第一个特性 |
| `level` | 缺省 100；必须为 1–100 整数 |
| `ivs` | 全部 31（HP/Atk/Def/SpA/SpD/Spe） |
| `evs` | 全部 0（单项 0–252，总和 ≤ 510） |
| `nature` | `serious`（中性，不修正能力） |

等级会影响 HP：`maxHp(L) = floor((2*base + IV + floor(EV/4)) * L / 100) + L + 10`。
IV 31 / EV 0 时：L50 `maxHp = base + 75`；L20 如妙蛙种子 54、杰尼龟 53、皮卡丘 50、小拉达 48、暴鲤龙 170。
测试向量不写 `ability/ivs/evs/nature`，因此全部走默认值。

## 4. 覆盖范围与限制

- 物种表 82 条（≥ 30 条验收要求），包含关都初始/常见宝可梦与阿罗拉形态；涵盖全部测试向量引用的物种。
- 招式表 53 条，覆盖向量中出现的全部招式（`tackle/growl/splash/thunderbolt/watergun/scratch/nuzzle/quickattack/thunderwave/spore/sleeppowder/sunnyday/raindance` 等）。
- 未收录道具（协议不支持 `item`）；未收录 Mega/Z 招式；特性只保存 ID 与默认选择，不做特性表。
- 不复制官方文本：`name` 只用 Showdown 的英文名与数值字段，`nameZh` 为中文通用译名。

## 5. 校验与再生成

校验（数据与 Gen7 Dex 一致、中文名非空、向量引用全覆盖）：

```
cd javascript/showdown-sidecar
node --test test/data.test.js
```

再生成思路：用 `require('pokemon-showdown')` 取 `Dex.mod('gen7').species.get(id)` / `.moves.get(id)` 的
`num/name/types/baseStats/abilities` 与 `num/name/type/category/basePower/accuracy/pp/priority/target`，
保留现有的 `nameZh`，按 `id` 排序写回 JSON 并更新 `count`。`data.test.js` 会检查：`id` 合法且不重复、
物种标准且类型/种族值一致、`abilities[0]` 为默认特性、招式字段与 Dex 一致、中文名含汉字、向量引用的物种/招式都在表内。
