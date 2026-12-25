# javascript/showdown-sidecar — Showdown Gen7 1v1 野生战斗 sidecar（G3）

Java 服务端的本地对局引擎：用 Pokémon Showdown 的 Gen7 规则跑 1v1 野生战斗，通过 **stdin/stdout JSON Lines**
与 `java/server` 通信。唯一契约是 `docs/usum/battle/sidecar-protocol.md`；事件归一化与限制见
`docs/usum/battle/event-normalization.md`，数据映射见 `docs/usum/battle/data-mapping.md`，验收向量见
`docs/usum/battle/test-vectors.md`。

## 环境与安装

- Node：**v26.15.1**（G3 实测通过）；`engines` 声明 `>=20`。
- 引擎：`pokemon-showdown@0.11.11`（npm 官方包，Gen7 `BattleStream` / `Dex` / `Teams`），唯一运行依赖。
- 安装必须显式指定官方 registry（默认镜像是 npmmirror，找不到 `pokemon-showdown`）：

```
cd javascript/showdown-sidecar
npm install --registry=https://registry.npmjs.org
```

实测输出（2026-12-26）：`up to date, audited 59 packages in 14s`，Node `v26.15.1`，`pokemon-showdown 0.11.11`，
`Dex.mod('gen7')` 可用。`node_modules/` 已被根 `.gitignore` 忽略，不要提交；`package-lock.json` 已生成。

> 引擎选择：首选 `pokemon-showdown@0.11.11` 在 Node 26 下可直接使用（`BattleStream`、`getPlayerStreams`、
> `Dex.mod('gen7')`、`Teams.pack` 全部正常），因此**没有**改用 `@pkmn/sim` 的回退路径。与 `@pkmn/sim` 相比，
> 差别只在包形态（`@pkmn/sim` 是 Showdown 模拟器的 TypeScript 重打包，API 同名）；本项目未使用任何 `@pkmn/*` 包。

## 启动

```
# cwd = javascript/showdown-sidecar
node src/sidecar.js

# 或从仓库根启动（模块解析相对脚本位置，同样可用）
node javascript/showdown-sidecar/src/sidecar.js
```

- 传输：stdin 每行一个 UTF-8 JSON 请求；stdout **只写协议行**；日志写 stderr。
- 请求可并发，响应带请求 `id`；异步事件用 `battleId` 区分。
- 入口另提供 `npm start`（= `node src/sidecar.js`）。

## 目录

```
src/sidecar.js     入口：stdin 行循环、BattleStream 会话、协议分发、自动对手、forceEnd
src/team.js        队伍校验与默认值（ability/level/ivs/evs/nature）→ Teams.pack
src/normalizer.js  Showdown 原始行 → 契约归一化事件（HP/状态/能力等级/天气跟踪）
src/rng.js         seed 派生的 mulberry32（绝不使用 Math.random）
test/helpers.js    子进程 stdio 客户端（真实 JSON Lines 链路）
test/*.test.js     node:test 测试（见下）
```

## 协议摘要（v1）

| 请求 | 行为 / 响应 |
|---|---|
| `hello` | `{"id","ok":true,"op":"hello.ok","v":1,"engine":"pokemon-showdown@0.11.11"}` |
| `battle.create` | 校验 `battleId`、4 个 32 位整数 `seed`、双方各 1 只；先回 `battle.create.ok`，随后从 `seq=1` 推送 `switch p1`、`switch p2`、`turn 1` |
| `battle.action` | `side`=`p1`/`p2`，`choice` 形如 `move 1` / `move thunderbolt` / `switch 2`；先回 `battle.action.ok`，结果走 `battle.event`。`autoOpponent:true` 时用 seed 派生随机为对手选合法招式 |
| `battle.state` | `battle.state.ok`：`turn`、`finished`、`winner`、`waitingFor`、`p1`/`p2`（`speciesId/level/hp/maxHp/status`） |
| `battle.forceEnd` | `result`=`run`/`capture`；**先回 `battle.forceEnd.ok`，再发终局 `end` 事件与 `battle.end`**；不送 Showdown |
| `battle.destroy` | `battle.destroy.ok`，释放会话，`battleId` 可复用 |

- 事件信封：`{"op":"battle.event","battleId":"...","seq":<从1连续递增>,"event":{...}}`（无 `id`）；
  引擎自然结束或强制结束都先发 `end` 事件，再发
  `{"op":"battle.end","battleId":"...","result":"p1|p2|tie"（或 run/capture）,"winner":"...","reason":"faint|tie|run|capture"}`。
- 错误：`{"id":"...","ok":false,"op":"error","error":{"code":"BAD_REQUEST|NOT_FOUND|INTERNAL","message":"..."}}`；
  非法 JSON/缺 `id` 的行返回 `id:null` 的 `BAD_REQUEST`。
- 归一化事件：`turn` / `move` / `damage` / `heal` / `status` / `curestatus` / `boost` / `weather` / `faint` / `switch` / `message` / `end`。
  Showdown 的 `-damage`/`-heal` 用已跟踪 HP 计算 `amount`，`hp/maxHp/amount` 均为整数且不越界。

## 规则、默认值与确定性

- 格式：`gen7customgame`，单打 1v1（每方恰好 1 只），无 Mega/Z/训练家；`species`、`moves` 必须是小写 Showdown ID
  （`pikachu`、`thunderbolt`），传中文名或大写名会以 `BAD_REQUEST` 拒绝。
- 未给 `ability`：取 Gen7 Dex 中该物种的第一个特性；未给 `ivs/evs/nature`：IV 31 / EV 0 / `serious`；`level` 缺省 100（1–100）。
- HP：Showdown 公式，L50 / IV31 / EV0 时 `maxHp = 种族值HP + 75`（皮卡丘 50、妙蛙种子 120、暴鲤龙 170）。
- 确定性：同一 `seed` + 同队伍 + 同 action 序列 ⇒ 事件、`battle.end`、`battle.state` 完全一致。
  `src/rng.js` 由 seed 派生 mulberry32；测试以 `--require test/no-math-random.cjs` 把 `Math.random` 钉成常量后重放，结果不变。
- 服务端只接受玩家侧选择，拒绝客户端传入伤害/血量；`run`/`capture` 由服务端直接 `battle.forceEnd`，不发送给 Showdown。

## 测试

```
cd javascript/showdown-sidecar
npm test            # = node --test test/
```

覆盖（全部通过子进程走真实 stdio JSON Lines 端点）：

| 文件 | 用例数 | 覆盖 |
|---|---|---|
| `test/protocol.test.js` | 12 | 契约请求/响应、`hello`、生命周期（create→state→destroy 并复用 id）、`battle.action` ack 先于事件、畸形行/缺 id/错误版本/未知 op、create/action 校验错误、未知战斗 `NOT_FOUND`、`forceEnd` 顺序与 capture、stdout 只含协议行 |
| `test/battle.test.js` | 9 | 初始 `switch/switch/turn` 与 seq、完整战斗到 `end`+`battle.end`、确定性重放（含 `Math.random` 被钉住）、rng 独立于 Math.random、HP 不越界、麻痹/睡眠状态事件、晴天/雨天天气事件、30 个物种可创建 |
| `test/vectors.test.js` | 16 | 15 条验收向量（属性克制 4、麻痹 4、睡眠 3、天气 4）+ 元数据覆盖 |
| `test/data.test.js` | 3 | `species.json` ≥30 条且与 Gen7 Dex 一致、中文名非空、`moves.json` 一致、向量引用全覆盖 |
| **合计** | **40** | **pass 40 / fail 0** |

完整运行摘要（2026-12-26，Node v26.15.1，`pokemon-showdown@0.11.11`；多次运行均 40 通过，`duration_ms` 随负载浮动，约 0.59–0.63 s）：

```
$ npm install --registry=https://registry.npmjs.org
up to date, audited 59 packages in 14s
$ npm test
> pokeworld-showdown-sidecar@0.1.0 test
> node --test test/
...
ℹ tests 40
ℹ suites 0
ℹ pass 40
ℹ fail 0
ℹ cancelled 0
ℹ skipped 0
ℹ todo 0
ℹ duration_ms 593.4324
```

（完整用例名见 `docs/usum/battle/test-vectors.md` 第 6 节与测试文件本身。）

## 已知限制

1. **Node 26 / Showdown 兼容性**：`pokemon-showdown@0.11.11` 在 Node v26.15.1 下实测可用，无需 `@pkmn/sim` 回退。
   安装时 npm 会提示传递依赖 `esbuild@0.25.12` 的 postinstall 未被 `allowScripts` 覆盖，以及上游依赖的
   `npm audit` 公告（12 项）；二者不影响本 sidecar 运行（未使用 esbuild 的构建流程）。
2. **事件映射不完整（有意）**：`-crit`、`-supereffective`、`-resisted`、`-immune`、`-nothing`、`-fail`、`-miss`、
   `|cant|`、`-ability`、`-item/-enditem`、`-start/-end`、`-activate`、`-hitcount`、`-anim`、`-formechange` 等不入事件流。
   于是免疫表现为"没有 damage 事件"、整回合麻痹/睡着表现为"没有该侧 move 事件"、暴击与克制倍率只能从 `damage.amount` 推断。
3. **天气到期顺序**：`weather:none` 在 `turn:6` **之前**发出（回合 5 结束 upkeep），且天气只在变化时发事件。
4. **强制结束语义**：`forceEnd` 的 `battle.end.result` 为 `run`/`capture`、`winner` 固定 `p1`；引擎自然结束才是 `p1`/`p2`/`tie`。
   服务端在 `forceEnd` 流程中凭 ack 先结算，不能把 `run`/`capture` 当作引擎胜负结果；`tie` 由服务端结算为负（服务端逻辑）。
5. **`-damage`/`-heal` 依赖跟踪状态**：首次见某槽位就收到 `-damage`（没有前置 `switch`）时 `amount=0`；1v1 流程下不会发生。
6. **`boost.amount` 为原始步长**：内部等级夹在 [-6,6]，事件里的 `amount` 不夹紧；`-setboost` 发差值，差值为 0 不发。
7. **`move` 的 `move` 字段**：由显示名 `toID` 得到（`U-turn`→`uturn`）；`switch.level` 缺省 100。
8. **不支持道具与 Mega/Z**：协议没有 item 字段；`gen7customgame` 下 Mega/Z 也不启用。
9. **映射数据范围**：`data/usum/battle/` 82 物种 / 53 招式只覆盖验收用例；引擎本身认识更多 Gen7 物种与招式，
   `battle.create` 不限于这 82 个（但 `test/data.test.js` 只校验表内条目）。
10. **`message` 文本**：去 HTML/解实体/截断 300 字符 + `…`，不做本地化。
11. **协议版本**：只实现 `v:1`；`v` 不等于 1 的请求返回 `BAD_REQUEST`。

## 相关文档

- 契约：`docs/usum/battle/sidecar-protocol.md`
- 事件归一化：`docs/usum/battle/event-normalization.md`
- 数据映射：`docs/usum/battle/data-mapping.md`
- 测试向量：`docs/usum/battle/test-vectors.md`
