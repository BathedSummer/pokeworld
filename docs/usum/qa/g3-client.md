# G3 客户端 QA 记录 — 战斗表现与状态机（1v1 野生战斗闭环）

- 分支：`feature/g3-battle`；仓库：`D:\Code\pokeworld-new`
- 运行环境：Windows；Godot **4.8.stable.official.6b1d9928d**（`D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`），全部通过 `godot_run_headless` 启动
- 写入范围：`gdscript/battle/**`、`gdscript/net/**`、`gdscript/usum/usum_world.gd`、`gdscript/tests/battle/**`、`gdscript/battle/README.md`、本文档（未改 `protocol/`、`java/`、`javascript/`、其他 docs）
- 结论：**通过**。状态机逻辑、UI/控制器、网络+世界集成（假 transport）均无服务端 headless 通过；真实服务端（`java/server` + `showdown-sidecar`）E2E 冒烟通过 15/15。

## 测试清单与原始结果

| # | 测试 | 方式 | 原始结果 |
| --- | --- | --- | --- |
| 1 | 状态机逻辑 `res://gdscript/tests/battle/test_battle_logic.gd` | `godot_run_headless(project_path="D:\\Code\\pokeworld-new", script="res://gdscript/tests/battle/test_battle_logic.gd", timeout_ms=60000)` | `SUMMARY test_battle_logic passed=207 failed=0`，exit 0，stderr 空 |
| 2 | UI/控制器冒烟 `res://gdscript/tests/battle/test_battle_ui.tscn` | `godot_run_headless(project_path="D:\\Code\\pokeworld-new", scene="res://gdscript/tests/battle/test_battle_ui.tscn", timeout_ms=60000)` | `SUMMARY test_battle_ui passed=165 failed=0`，exit 0，stderr 空 |
| 3 | 网络+世界集成（假 transport）`res://gdscript/tests/battle/test_battle_world.tscn` | `godot_run_headless(project_path="D:\\Code\\pokeworld-new", scene="res://gdscript/tests/battle/test_battle_world.tscn", timeout_ms=90000)` | `BATTLE WORLD TEST SUMMARY passed=58 failed=0`，exit 0，stderr 空 |
| 4 | 真实服务端 E2E `res://gdscript/tests/battle/test_battle_e2e.tscn` | 启动 `java/server`（含 node sidecar）后，`PW_E2E_URL=ws://127.0.0.1:8791` 或 `res://gdscript/tests/battle/e2e_url.txt`，`godot_run_headless(project_path="D:\\Code\\pokeworld-new", scene="res://gdscript/tests/battle/test_battle_e2e.tscn", timeout_ms=120000)` | `BATTLE E2E TEST SUMMARY passed=15 failed=0`，exit 0（无 URL 时：`E2E SKIP: PW_E2E_URL not set`，exit 0） |
| 5 | 网络回归（既有）`gdscript/tests/net/test_net_logic.tscn` | `godot_run_headless(scene="res://gdscript/tests/net/test_net_logic.tscn")` | `NET TEST SUMMARY passed=333 failed=0` |
| 6 | 网络回归（既有）`gdscript/tests/net/test_net_world.tscn` | `godot_run_headless(scene="res://gdscript/tests/net/test_net_world.tscn")` | `NET WORLD TEST SUMMARY passed=36 failed=0` |

说明：`test_battle_logic.gd` 是 `SceneTree` 脚本（`--script` 运行，末尾 `quit(1 if failed else 0)`）；`test_battle_ui.tscn` / `test_battle_world.tscn` / `test_battle_e2e.tscn` 是 Node 场景（`extends Node`，`_ready` 中 `await _run()` 后打印 SUMMARY 并 `get_tree().quit(code)`）。所有测试都可无真实服务端 headless 运行；`test_battle_e2e` 在无 URL 时自动跳过。

### 脚本失败时的注意点

若测试脚本有解析/编译错误，headless 会报错并以非零退出（不会打印 SUMMARY）；`--script` 模式下 Godot 会把部分错误打到 stderr。判定通过应以「stdout 出现 SUMMARY 且 `failed=0` 且 exit 0」为准。

## 新增 / 修改文件

新增：

- `gdscript/battle/battle_state.gd` — 纯逻辑状态机（`RefCounted`，不依赖场景）
- `gdscript/battle/battle_controller.gd` — `BattleState` + `BattleUi` 的连接层（`extends Node`，注入发送回调）
- `gdscript/battle/battle_ui.gd` — 运行时自建 UI（`CanvasLayer`，layer 40，不依赖 .tscn/美术资源）
- `gdscript/tests/battle/test_battle_logic.gd`
- `gdscript/tests/battle/test_battle_ui.gd` + `test_battle_ui.tscn`
- `gdscript/tests/battle/test_battle_world.gd` + `test_battle_world.tscn`
- `gdscript/tests/battle/test_battle_e2e.gd` + `test_battle_e2e.tscn`
- `docs/usum/qa/g3-client.md`（本文）

修改：

- `gdscript/net/net_protocol.gd` — 追加 G3 客户端侧 `battle.request` / `battle.action` 的构造与校验辅助（信封/负载校验）
- `gdscript/net/net_session.gd` — 新增 `battle_started` / `battle_event` / `battle_ended` 信号与分发；`send_battle_request()` / `send_battle_action()`；battle 消息不再落入未知类型
- `gdscript/net/net_controller.gd` — 创建并接线 `BattleController`；`request_battle()` / `get_battle()` / `is_battle_active()`；B 键触发遇敌；battle 消息转发；`_on_error` 交给 `battle.on_battle_error`；会话状态变化驱动 `on_transport_lost` / `on_reconnected` / `on_disconnected`；`battle.start` 到达时释放聊天焦点
- `gdscript/usum/usum_world.gd` — 战斗期间移动/交互锁（`_sync_net_input_lock` 增加 `net.is_battle_active()`；`_unhandled_input` 战斗进行中直接返回）；操作提示补 `B 遇敌战斗`
- `gdscript/battle/README.md` — 入口/按键/消息流/状态机细节/测试命令/已知限制

未改动 G1 的移动、地图、传送语义；未改动 `protocol/`、`java/`、`javascript/` 与其他 docs；未 commit / push。

## 入口、按键与 UI 行为

- 入口：世界场景启动时 `NetController` 创建 `BattleController`（`battle`）与 `BattleUi`（子节点 `BattleUI`，CanvasLayer layer 40）。
- **B 键**（`net_controller._unhandled_input`）：
  - 仅当 `session.is_connected_ready()`（联网角色已登录）、当前无战斗（`not is_battle_active()`）、聊天框未聚焦（`not is_ui_typing()`）时，发送 `battle.request`，payload `{"mapId": <当前地图>}`；
  - 未连接时给 UI 提示“尚未连接服务器，无法发起战斗”；已处于战斗时不发送；聊天输入聚焦时不触发；不占用 WASD / E / T。
  - 战斗中 `usum_world._unhandled_input` 直接返回，不处理 E 交互/T 聊天等世界输入；移动锁定通过 `player.input_locked`（`_sync_net_input_lock` 每物理帧刷新）。
- **重连恢复**：会话重新就绪后服务端会主动重发 `battle.start`，`net_controller` 直接调用 `battle_controller.handle_start()`，不按 B 即进入战斗界面。
- **战斗界面**（中文全屏覆盖层）：
  - 对手：名称、等级（`Lv.<n>`）、HP 条 + `hp/maxHp` 数值、状态（有异常时显示“状态：<异常名>”，无异常时为空）、当前 hp 边界在 `0..maxHp`；
  - 我方：同样内容 + 回合文本（`第 N 回合`）、天气文本（`天气：<名>`/`无`）；
  - 招式按钮：按 `battle.start.self.moves` 生成（保留服务端顺序；空/缺失时回退单个 `tackle` 按钮）；按下发送 `{"battleId", "action":"move", "moveId": <id>, "target": 0}`；
  - 精灵球按钮：发送 `{"battleId", "action":"item", "itemId":"pokeball"}`；
  - 逃跑按钮：发送 `{"battleId", "action":"run"}`；
  - 按钮仅在等待玩家输入时可用；发送后立即锁定，状态行显示“已发送，等待服务器结算……”；收到下一个 `turn`/事件（`state.waiting_for_input` 重新为真）或 `battle.end` 后再解锁/结束；
  - 发送失败（未连接）：回滚锁定，状态行“发送失败：未连接服务器”；服务端 `BATTLE_ACTION_INVALID` 等错误：解锁并显示“操作未被接受：<message>”；`BATTLE_CAPTURE_MISSED`：立即解锁并显示“野生的宝可梦挣脱了精灵球，请重新选择行动”（正常战斗反馈，不弹网络错误横幅，回合不推进）；
  - 战斗日志：事件队列文本按序追加（`get_log_text()`），可滚动；结果面板显示结果（`win`→“战斗胜利！”，`lose`→“战斗失败……”，`run`→“成功逃走了！”，`capture`→“捕捉成功！”，未知→“战斗结束”）与副标题（`胜者：我方/对手 · 原因：xxx`）；
  - 关闭结果面板：点“返回地图”按钮，或按 Enter / 小键盘 Enter / 空格（结果面板可见时）；关闭后 `battle_closed` 发出、状态清理、UI 隐藏、移动解锁。
- **断线/重连**：传输丢失 → UI 状态“连接中断，等待服务器恢复战斗……”，按钮禁用；会话恢复 → `battle.on_reconnected()` 解除 offline（若有未完成战斗，服务端随后重发 `battle.start` 重置该场状态）；主动断开/退出登录 → `on_disconnected()` 中止未完成战斗并关闭 UI。
- **动作看门狗**：动作发送成功后若 8 秒内服务器没有任何响应（服务端自身 5 秒超时会先回 `BATTLE_UNAVAILABLE`），自动解锁按钮并显示“未收到服务器结算，可重新选择行动”。用于兜底任何静默失败；精灵球未捕获由 `BATTLE_CAPTURE_MISSED` 即时解锁，不依赖看门狗。离线/已结束/事件已解锁时看门狗不动作。

## 消息流

```
[世界] 按 B → net_controller.request_battle() → net_session.send_battle_request(mapId)
      → 信封 {"v":1,"id":"cN","type":"battle.request","payload":{"mapId":"..."}}
服务端 → battle.start → net_session.battle_started → battle_controller.handle_start()
       → battle.event → net_session.battle_event   → battle_controller.handle_event()（按 seq 入队/应用/刷新 UI）
       → battle.end   → net_session.battle_ended   → battle_controller.handle_end()（结果面板）
[UI] 招式 → move_selected(moveId) → {"battleId","action":"move","moveId":<id>,"target":0}
     精灵球 → item_selected("pokeball") → {"battleId","action":"item","itemId":"pokeball"}
     逃跑   → run_selected → {"battleId","action":"run"}
```

- `battle.start` / `battle.event` / `battle.end` 在 `net_session._on_text` 的 match 中分发，不会被计入未知类型/坏信封（信封本身非法除外）。
- `send_battle_request` / `send_battle_action` 仅在会话 READY 时发送，返回 bool。
- 客户端不自行计算伤害、命中或胜败；完全按服务端事件应用。

## 状态机容错细节（battle_state.gd）

- 侧别键：`battle.start` 用 `self`/`opponent`；事件 target/side/winner 兼容 `self`/`opponent` 与 `p1`/`p2`。
- `seq`：从 1 起严格递增。重复/已应用 seq 忽略并计入 `duplicate_count`；`seq 0` 视为首事件；大于期望 seq 的事件进入 `_pending` 缓冲（上限 64，超出丢弃最旧），期望 seq 到达后按序冲刷；乱序计入 `out_of_order_count`；过期 battleId / 已结束后的迟到事件计入 `stale_count` 并拒绝。
- 事件类型：`turn` / `move` / `damage` / `heal` / `status` / `curestatus` / `boost` / `weather` / `faint` / `switch` / `end`；未知事件类型只计数（`unknown_event_count`），不崩溃。
- hp 边界：`damage` 使 hp 减 amount（缺失 hp 时按 amount 计算），`heal` 加 amount，均钳制到 `0..maxHp`；`maxHp` 变化时裁剪 hp；`switch` 事件刷新对应侧别（speciesId/level/hp/maxHp/status/moves）并替换活跃招式列表。
- `end` 事件：锁定行动并记录 reason/winner；`battle.end` 设置结果与 `end_state`；已结束后的重复/迟到消息拒绝；新 `battle.start`（同 battleId 重发或新 battleId）重置本场状态（保存最近结束结果 `last_finished` 供 UI 关闭后查询）。
- `set_offline(true)` 时 `can_act=false` 并保存/恢复 `waiting_for_input`；重连后恢复。
- 事件队列：`queue`（按序 record）供 UI 播放；`drain_queue()` / `get_snapshot()` 供消费与调试。

## E2E 记录（真实服务端 + sidecar）

- 服务端启动（后台进程，工作目录仓库根）：
  `java.exe -cp "java\server\out;java\server\lib\*" pokeworld.server.Main --host 127.0.0.1 --port 8791 --db "%TEMP%\pw-e2e-<时间>.db"`
  服务端日志确认：`battle engine ready: pokemon-showdown@0.11.11 (node=node, script=javascript/showdown-sidecar/src/sidecar.js)`。
- 测试流程（`test_battle_e2e.gd`）：`world.load_map("placeholder_a")`（世界默认的导入地图服务端不支持，会 `UNKNOWN_MAP`）→ UI 填 url/用户名/密码 → `connect_from_ui()` → 等待 `session.is_connected_ready()` → 断言未锁定 → 按 B → 等待战斗界面打开且可操作 → 反复点第一个招式直到出现结果 → 关闭 → 断言回到地图且输入解锁；再按 B，点逃跑，断言结果“成功逃走了！”→ 关闭。
- 最终一次运行（开启 `PW_E2E_TRACE=1`）原始 stdout 摘要：

```
E2E url=ws://127.0.0.1:8791 user=e2e_392662
E2E state -> 1 phase=idle ready=false
E2E state -> 2 phase=ready ready=true
E2E battle.start: pikachu LvLv.5 vs rattata LvLv.5 turn=第 1 回合 moves=["thunderbolt", "quickattack"]
E2E battle 1 result: 战斗胜利！ | 胜者：我方 · 原因：faint | actions=2
E2E battle 2 result: 成功逃走了！ | 
BATTLE E2E TEST SUMMARY passed=15 failed=0
```

（`actions=2` 随对手随机与伤害浮动：前一次成功运行是 `rattata LvLv.3`、`actions=1`。退出时 stderr 仅有 Godot 的 ObjectDB/资源泄漏提示，无脚本错误。）

- 调试中遇到的问题与修复：
  1. `UNKNOWN_MAP unknown map: area_3070`：世界默认地图不被服务端识别 → E2E 在连接前 `world.load_map("placeholder_a")`；
  2. headless 进程帧不按真实时间节流 → E2E 的等待改用真实时钟 `create_timer(0.03)` 轮询 + `physics_frame` 稳定帧；
  3. 关闭结果面板后立即断言 `player.input_locked == false` 失败（锁在 `_physics_process` 刷新）→ `await _settle()`（4 个物理帧）后再断言。
- 清理：E2E 后已停止服务端进程、删除临时 `e2e_url.txt` / `e2e_trace.txt`，确认 8791 端口无监听、无残留 sidecar node 进程。

## 已知限制 / 未做

1. 无 2D/3D 战斗演出动画：事件以日志文本 + HP/状态数值刷新方式播放，没有逐条打字延迟/加速按钮（事件队列已按序消费）。
2. 招式列表完全来自 `battle.start.self.moves`（真实服务端当前固定 `["thunderbolt","quickattack"]`），不显示 PP/属性/威力；`switch` 无 UI 按钮（仅事件刷新）。
3. 精灵球固定 `item pokeball`；未捕获时回合不推进，服务端回 `BATTLE_CAPTURE_MISSED`，客户端立即解锁并提示“野生的宝可梦挣脱了精灵球，请重新选择行动”；捕获成功没有单独的捕捉演出动画。
4. 真实服务端 E2E 依赖本机 node sidecar 与 showdown 依赖（`javascript/showdown-sidecar/node_modules`），是可选冒烟，不是唯一测试。
5. 战斗消息走 `net_session` 既有信封/校验；未知 event 类型只记日志不报错；服务端 `battle.start` 负载若缺少 `self`/`opponent` 会被拒绝并记录 `last_error`。
6. 收到 `battle.end` 后不会自动回到地图，需要玩家关闭结果面板（按钮 / Enter / 空格）；结果面板期间移动保持锁定。
7. 未做真实服务端下的重连恢复 E2E（重连后服务端主动 `battle.start` 的路径由 `test_battle_ui` 第 13 节与 `test_battle_world` 的假 transport 用例覆盖）。
