# Showdown sidecar 本地协议（G3）

状态：G3 起步契约（2026-12-26）。Java 服务端与 `javascript/showdown-sidecar/` 按本文实现；只使用
`127.0.0.1` 的 stdio，不监听外网端口。

## 传输

- 服务端启动：`node javascript/showdown-sidecar/src/sidecar.js`（工作目录为仓库根；Node 20+）。
- stdin/stdout：每行一个 UTF-8 JSON 对象（JSON Lines）。stdout **只写协议行**；日志写 stderr。
- 每个请求带唯一 `id`（字符串）；响应带回同一个 `id`。请求可并发，事件用 `battleId` 区分。
- 请求失败：`{"id":"...","ok":false,"op":"error","error":{"code":"BAD_REQUEST|NOT_FOUND|INTERNAL","message":"..."}}`。

## 请求 / 响应

### `hello`

请求：`{"v":1,"id":"1","op":"hello"}`  
响应：`{"id":"1","ok":true,"op":"hello.ok","v":1,"engine":"pokemon-showdown@<version>"}`。

### `battle.create`

请求：

```json
{
  "v": 1, "id": "2", "op": "battle.create", "battleId": "b-1",
  "seed": [1, 2, 3, 4],
  "p1": {"name": "Ash", "team": [{"species": "pikachu", "level": 5, "moves": ["thunderbolt", "quickattack"], "ability": "static"}]},
  "p2": {"name": "Wild Rattata", "team": [{"species": "rattata", "level": 3, "moves": ["tackle", "tailwhip"], "ability": "runaway"}]}
}
```

- 队伍是 Showdown 自定义单打队伍；`species` 用 Showdown 小写 ID（`pikachu`），`moves` 同理。
  未给 `ability` 时 sidecar 从 Dex 取该物种第一个特性；未给 `ivs/evs/nature` 时使用 IV 31 / EV 0 / 中性。
- 规则固定为 Gen7 单打自定义游戏（`gen7customgame`），1v1、无 Mega/Z/训练家。
- 响应：`{"id":"2","ok":true,"op":"battle.create.ok","battleId":"b-1"}`。
- 创建后 sidecar 从 `seq=1` 推送事件；开局事件包含 `turn`。

### `battle.action`

请求：

```json
{"v":1,"id":"3","op":"battle.action","battleId":"b-1","side":"p1","choice":"move 1","autoOpponent":true}
```

- `side`：`p1`（玩家）或 `p2`；`choice` 是 Showdown choice 字符串（`move 1` / `move thunderbolt` / `switch 2`）。
- `autoOpponent:true` 时，若对手尚未选择，sidecar 用确定性随机（由 seed 派生）选一个合法招式。
- 响应只表示已接受：`{"id":"3","ok":true,"op":"battle.action.ok"}`；结果通过事件流返回。
- 服务端只接受玩家侧选择；不得接受客户端传入的伤害/血量。`run` 与捕获由服务端直接 `battle.forceEnd`，
  不发送给 Showdown。

### `battle.state`

请求：`{"v":1,"id":"4","op":"battle.state","battleId":"b-1"}`  
响应：

```json
{"id":"4","ok":true,"op":"battle.state.ok","battleId":"b-1","turn":2,"finished":false,"winner":null,
 "waitingFor":["p1"],
 "p1":{"speciesId":"pikachu","level":5,"hp":19,"maxHp":19,"status":null},
 "p2":{"speciesId":"rattata","level":3,"hp":8,"maxHp":13,"status":"par"}}
```

`waitingFor` 是仍在等待选择的侧数组（空表示已完成）；`winner` 为 `"p1"`/`"p2"`/`"tie"`/`null`。

### `battle.forceEnd`

请求：`{"v":1,"id":"5","op":"battle.forceEnd","battleId":"b-1","result":"run"}`（`run` 或 `capture`）。  
响应：`{"id":"5","ok":true,"op":"battle.forceEnd.ok"}`，随后发出一次终局事件；不再接受该战斗 action。

### `battle.destroy`

请求：`{"v":1,"id":"6","op":"battle.destroy","battleId":"b-1"}` → 响应 `battle.destroy.ok`；之后该 id 可复用。

## 服务端 → 客户端 `battle.start` 补充约定

服务端在协议 v1 的 `battle.start.payload` 中给 `self` / `opponent` 附带可选字段：
`moves`（招式小写 ID 数组）与 `status`（异常状态或省略），供客户端渲染技能按钮与初始血条/状态。
已有 `speciesId/level/hp/maxHp` 必填字段不变；客户端必须容忍 `moves` 缺失（回退为单个 `tackle` 按钮）。

## 事件流（sidecar → 服务端）

统一形状：

```json
{"op":"battle.event","battleId":"b-1","seq":1,"event":{"type":"turn","turn":1}}
```

`seq` 每场战斗从 1 递增，不跳号；同一 `battleId` 严格有序。终局事件 `type:"end"` 之后发送：

```json
{"op":"battle.end","battleId":"b-1","result":"p1","winner":"p1","reason":"faint"}
```

`result` 为 `p1` / `p2` / `tie`；服务端按己方视角映射为客户端 `battle.end.result`：
`win`（p1 胜）、`lose`（p2 胜）、`run`、`capture`。

### 归一化事件类型

| type | 字段 | 说明 |
|---|---|---|
| `turn` | `turn` | 回合开始（开局与每回合） |
| `move` | `side`, `move`, `name?` | 某侧使用招式；`move` 为小写 ID |
| `damage` | `target`, `amount`, `hp`, `maxHp` | 伤害后的权威血量 |
| `heal` | `target`, `amount`, `hp`, `maxHp` | 回复后的权威血量 |
| `status` | `target`, `status`, `hp`, `maxHp` | 异常状态：`par/slp/psn/brn/frz` |
| `curestatus` | `target`, `status` | 异常解除 |
| `boost` | `target`, `stat`, `amount` | 能力变化；`stat` 用 Showdown 缩写（`atk/def/spa/spd/spe/accuracy/evasion`） |
| `weather` | `weather` | `sunnyday` / `raindance` / `none` |
| `faint` | `target` | 倒下 |
| `switch` | `side`, `speciesId`, `level`, `hp`, `maxHp`, `status` | 入场/替换 |
| `message` | `text` | 可选提示文本（不含 HTML，客户端只作文本显示） |
| `end` | `winner`, `reason` | 终局（随后必有 `battle.end`）；`winner` 为 `p1`/`p2`/`tie` |

`target`/`side` 只使用 `p1`/`p2`。sidecar 不得输出官方文本大段内容；`message` 仅用于调试，客户端可不显示。

## 确定性

同一 `seed`、同一队伍、同一 action 序列必须产生相同的事件与结果。seed 为 4 个 32 位整数（可取自 PRNG）。
服务端负责保存 seed、p1/p2 队伍和 action 记录，用于恢复/审计。
