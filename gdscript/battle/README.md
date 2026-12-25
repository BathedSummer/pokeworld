# gdscript/battle — 战斗表现、状态机与 UI（G3）

归属：Client-Net（与 Battle 协作）。真实服务端（`java/server` + `javascript/showdown-sidecar`）计算并结算规则，
客户端只消费 `battle.start` / `battle.event` / `battle.end`，**不自行计算伤害/命中/胜败**。

## 文件

| 文件 | 职责 |
| --- | --- |
| `battle_state.gd` | 纯逻辑状态机（RefCounted，无场景依赖）：解析 `battle.start` / `battle.event` / `battle.end`；按 battleId + seq 去重/容错；维护双方 hp/maxHp/status、回合、天气、活跃招式、事件队列与文本日志；不计算伤害/胜败。 |
| `battle_controller.gd` | 连接层：持有 `BattleState` + `BattleUi`；接收 `battle.start` / `battle.event` / `battle.end`；把按钮动作编码成 `battle.action` 载荷通过回调发送；处理断线/重连/错误/关闭。 |
| `battle_ui.gd` | 运行时自建 UI（CanvasLayer layer 40）：中文全屏覆盖层，左侧 60% 为双方名称/等级/HP 条与数值/状态、回合、天气、招式按钮（按 `self.moves` 生成，缺失回退 `tackle`）、精灵球、逃跑、战斗日志、连接中/结算中状态行、结果面板；右侧 40% 通过 `get_stage_host()` 暴露给 3D 舞台。不依赖 .tscn 或美术资源。 |
| `battle_stage_3d.gd` | G3.5 本地素材 3D 舞台（SubViewportContainer）：独立 SubViewport/World3D、圆台、相机、灯光；用 `LocalAssets` 加载真实 GLB，按高度归一化并排入场；`play_event()` 消费 `event_queued` 事件记录，播放冲刺/受击/飘字/倒下等表现；缺素材时回退胶囊占位。 |

## 入口与按键

- 世界场景（`gdscript/usum/usum_world.gd` → `gdscript/net/net_controller.gd`）在启动时创建 `NetController`，后者创建 `BattleController` 与 `BattleUi`。
- **B 键**：发起 `battle.request`（payload `{ "mapId": <当前地图> }`）。仅在会话已就绪（`session.is_connected_ready()`）且当前无战斗时发送；
  未连接时局域网/UI 给出提示；**聊天输入聚焦时禁用**；战斗进行中禁用。不占用 WASD / E / T。
- 重连恢复：会话重新就绪（`world.snapshot` 之后）服务端会主动重发 `battle.start`，`net_controller` 直接交给 `battle_controller.handle_start()`
  进入战斗界面（无需按 B）。`battle.start` 到达时会释放聊天输入焦点。
- 战斗期间玩家移动输入被锁定（`usum_world._sync_net_input_lock()`：`net.is_battle_active()` 或聊天聚焦时 `player.input_locked = true`），
  且 `usum_world._unhandled_input` 在战斗进行中直接返回（不处理地图交互）；聊天仍可工作（未被强制禁用）。
- 战斗结束后显示结果面板（`胜利/失败/逃走/捕捉`），按“关闭/继续”、Enter 或空格关闭；关闭后解锁移动回到地图。

## 消息流

```
[世界] 按 B ──► net_controller.request_battle() ──► net_session.send_battle_request(mapId)
        ──► 信封 {"v":1,"id":"cN","type":"battle.request","payload":{"mapId": "..."}}
服务端 ──► battle.start  ──► net_session.battle_started ──► battle_controller.handle_start()
        ──► battle.event  ──► net_session.battle_event   ──► battle_controller.handle_event()（按 seq 入队/播放/刷新 UI）
        ──► battle.end    ──► net_session.battle_ended   ──► battle_controller.handle_end()（结果面板）
[UI] 点招式 ──► move_selected(moveId) ──► battle.action {"battleId","action":"move","moveId","target":0}
     点精灵球 ──► item_selected("pokeball") ──► {"battleId","action":"item","itemId":"pokeball"}
     点逃跑   ──► run_selected ──► {"battleId","action":"run"}
```

- `net_session` 的 `battle_started` / `battle_event` / `battle_ended` 信号已接入；`battle.start` / `battle.event` / `battle.end`
  在 `_on_text` 的 match 中分发，**不会被计入 unknown type 或 bad message**（除非负载本身非法信封/JSON）。
- `send_battle_request` / `send_battle_action` 只在会话 READY 时发送，返回 bool；失败不抛错。
- 发送按钮后 UI 立即锁定：`battle.action` 发送成功则状态显示“已发送，等待服务器结算……”，等待后续 `battle.event`（`turn`）或
  `battle.end` 解锁/结束；发送失败（未连接）则显示“发送失败：未连接服务器”并保持/恢复可操作（或按离线状态处理）。
- 动作看门狗（`battle_controller.poll_action_timeout`，`_process` 每秒轮询）：发送成功后若 8 秒内服务器没有任何响应
  （服务端自身动作超时是 5 秒，会先回 `BATTLE_UNAVAILABLE` 解锁），自动恢复按钮并显示“未收到服务器结算，可重新选择行动”。
  离线期间、已结束或事件已解锁时看门狗不会动作。
- 精灵球未捕获时服务端回 `error {code:"BATTLE_CAPTURE_MISSED"}`；`BattleController.on_battle_error` 立即解锁并显示
  “野生的宝可梦挣脱了精灵球，请重新选择行动”，`net_controller` 不把它当网络错误弹横幅（回合不推进）。

## 状态机细节（battle_state.gd）

- 侧别键：兼容 `self`/`opponent`（start payload）与 `p1`/`p2` 及 `self`/`opponent`（事件 target/side/winner）。
- `seq`：从 1 起严格递增；重复 seq 忽略并计数（`duplicates_ignored`）；大于期望 seq 的事件进入待处理缓冲（`pending_seq`），
  每当期望事件到达后按序冲刷；乱序缓冲上限 64，超出时丢弃最早等待项。`battle.start` 重置该场状态（重连快照重发安全）。
- 事件类型：`turn` / `move` / `damage` / `heal` / `status` / `curestatus` / `boost` / `weather` / `faint` / `switch` / `end`。
  伤害/治疗应用 hp 边界 `0..maxHp`；缺失 hp 时按 amount 增减；`maxHp` 变化时裁剪 hp。
- `end` 事件后锁定行动（`can_act=false`），`battle.end` 设置结果文本（`win` → “战斗胜利！”，`lose` → “战斗失败……”，
  `run` → “成功逃走了！”，`capture` → “捕捉成功！”）；未知结果回退“战斗结束”。不重放/不处理已结束或过期 battleId 的事件。
- `set_offline(true)`（断线）时 `can_act=false` 且状态文本为“连接中断，等待服务器恢复战斗……”；重连后恢复等待/可操作。

## 3D 舞台与本地素材（G3.5）

- `BattleController` 在 UI 建好后创建 `battle_stage_3d.gd`，挂到 `BattleUi.get_stage_host()`（右侧 40%）。
- `battle.start` 到达时调用 `stage.start_battle(state)`：按 `state.self_side.speciesId` / `state.opponent_side.speciesId` 调用 `LocalAssets.load_model()`；模型按包围盒高度归一化（我方 1.15 m、敌方 0.95 m）并居中落地；无模型时保留胶囊占位和 Label3D 名称。
- 每条通过状态机校验的 `battle.event` 都会发出 `event_queued` 记录；舞台按顺序播放：`move` 冲刺 + 叫声、`damage` 抖动 + 飘字、`heal` 绿色恢复、`status` 提示、`switch` 换模型、`faint` 倒地、`end` 结算倒地（`run`/`capture` 不倒地）。`battle.end` 后舞台保持显示，结果面板关闭/清空时调用 `clear_stage()`。
- 玩家模型：`gdscript/usum/usum_player.gd` 的 `_try_attach_local_model()` 只调用 `LocalAssets.load_player_model()` 加载自定义 GLB（`POKEWORLD_PLAYER_MODEL` / `playerModel` / `user://usum/player-model.glb`，1.62 m 归一化、底部对齐）；不自动使用 USUM 主角/训练家模型，失败或未配置时保留胶囊；碰撞和移动逻辑不变。
- 素材根、模型槽位和限制见 [`gdscript/assets/README.md`](../assets/README.md)。

## 测试（全部在无服务端 headless 下可跑；E2E 需本地服务端）

| 测试 | 运行命令 | 最近结果（Godot 4.8.stable） |
| --- | --- | --- |
| 状态机逻辑 | `godot_run_headless(project_path="D:\\Code\\pokeworld-new", script="res://gdscript/tests/battle/test_battle_logic.gd", timeout_ms=60000)` | `SUMMARY test_battle_logic passed=207 failed=0` |
| 本地素材 + 3D 舞台 | `godot_run_headless(project_path="D:\\Code\\pokeworld-new", scene="res://gdscript/tests/battle/test_local_assets.tscn", timeout_ms=60000)` | `SUMMARY test_local_assets passed=56 failed=0` |
| UI/场景冒烟 | `godot_run_headless(project_path="D:\\Code\\pokeworld-new", scene="res://gdscript/tests/battle/test_battle_ui.tscn", timeout_ms=60000)` | `SUMMARY test_battle_ui passed=165 failed=0` |
| 网络+世界集成（假 transport） | `godot_run_headless(project_path="D:\\Code\\pokeworld-new", scene="res://gdscript/tests/battle/test_battle_world.tscn", timeout_ms=90000)` | `BATTLE WORLD TEST SUMMARY passed=58 failed=0` |
| 真实服务端 E2E（可选） | 先启动 `java/server`（含 node sidecar），设 `$env:PW_E2E_URL='ws://127.0.0.1:8791'`（或把 `ws://…` 写进 `res://gdscript/tests/battle/e2e_url.txt`，用后删除），再 `godot_run_headless(project_path="D:\\Code\\pokeworld-new", scene="res://gdscript/tests/battle/test_battle_e2e.tscn", timeout_ms=120000)`；`$env:PW_E2E_TRACE='1'`（或 `e2e_trace.txt`）打印会话状态/错误 | `BATTLE E2E TEST SUMMARY passed=15 failed=0`（未设 URL 时打印 `E2E SKIP: PW_E2E_URL not set` 并退出 0） |

- 无服务端测试用 `gdscript/tests/net/fake_transport.gd` + 合成信封（`{"v":1,"id":"s-1","type":"battle.*","payload":{...}}`）。
  回归：`gdscript/tests/net/test_net_logic.tscn` → `NET TEST SUMMARY passed=333 failed=0`；`test_net_world.tscn` → `NET WORLD TEST SUMMARY passed=36 failed=0`。
- 每个测试脚本自行调用 `get_tree().quit(<fail?1:0>)`，失败项以 `FAIL <name>` 打印并以非零退出。
- 详细记录见 `docs/usum/qa/g3-client.md`。

## 已知限制

1. G3.5 已有简化 3D 舞台表现（冲刺、抖动、飘字、倒地、叫声），但仍无逐帧完整技能动画、无逐条打字延迟/加速按钮；模型为静态 GLB，无骨骼/蒙皮动画。没有本地素材时回退胶囊占位。
2. 招式列表完全来自 `battle.start.self.moves`（服务端当前固定给 `[thunderbolt, quickattack]`），不显示 PP/属性/威力；`switch` 无 UI 按钮。
3. 精灵球按钮固定发送 `item pokeball`；未捕获时回合不推进，服务端回 `BATTLE_CAPTURE_MISSED` 后客户端立即解锁并提示
   “野生的宝可梦挣脱了精灵球，请重新选择行动”（不再依赖 8 秒看门狗）。
4. 真实服务端 E2E 依赖本机 node sidecar 与 showdown 依赖（`javascript/showdown-sidecar/node_modules`），属于可选冒烟，不是唯一测试。
5. 战斗消息走 `net_session` 既有信封/校验；客户端不校验 sidecar 的规则细节，任何未知 event 类型只记日志文本、不报错。
