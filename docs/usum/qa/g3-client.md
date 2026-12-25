# G3 客户端战斗（Client-Battle）QA 证据

负责人：Client-Battle。依据：`docs/usum/battle/g3-contract.md`（Lead 定稿三方契约 §4、§7）。
写入范围：`gdscript/net/usum_net_client.gd`、`gdscript/net/usum_net_session.gd`、`gdscript/battle/**`、`gdscript/tests/**`、本文件。
未改动：`gdscript/usum/**`、`scenes/usum/usum_test.tscn`（战斗 UI 由 session 动态创建，见 §3.3）、`java/`、`javascript/`、`data/`、`protocol/`、`project.godot`、`CHANGELOG`、`README`、`addons`。

## 1. 结论摘要

- 无头 mock 测试（进程内 mock WebSocket 服务端，不依赖 Java / sidecar）：**`BATTLE_UI RESULT pass=130 fail=0`**，退出码 0。
- live 测试脚本在无服务端时的行为：`SKIP live.server_unreachable` → `LIVE RESULT pass=0 fail=0 skip=1` → `QUIT_OK`，退出码 0（沿用 `usum_net_live.tscn` 的约定）。
- live 测试脚本在进程内 mock 服务端上的完整干跑（`usum_battle_live_dryrun.tscn`，验证 live 脚本自身逻辑）：**`LIVE RESULT pass=34 fail=0 skip=0`**、`QUIT_OK`，退出码 0。
- 7 个改动/新增 `.gd` 全部 `godot_validate_script` 通过（`valid:true error_count:0`）；`scenes/usum/usum_test.tscn` 无头加载 30 帧退出码 0、无 stderr。
- 真实 Java 服务端 + sidecar 联调（`usum_battle_live.tscn`）：**待 Lead 在 server + sidecar 就绪后运行**（见 §4.4）。

## 2. 交付文件

| 文件 | 行数 | 职责 |
|---|---:|---|
| `gdscript/net/usum_net_client.gd` | 892 | 新增信号 `battle_started(payload)` / `battle_event(payload)` / `battle_ended(payload)`；`_handle_message` 分发 `battle.start` / `battle.event` / `battle.end`（`message_received` 照旧发）；`send_battle_action(action, opts) -> String`；`_battle_id` / `_battle_last_seq` 维护，`get_battle_id()` / `has_active_battle()` / `get_battle_last_seq()`。 |
| `gdscript/net/usum_net_session.gd` | 665 | 新增信号 `battle_started` / `battle_event` / `battle_ended`；转发 client 信号；`_battle` 状态镜像（battleId、state、balls、turn、lastSeq、resume）；`get_active_battle()` / `is_in_battle()` / `send_battle_action()`；输入锁 `_apply_battle_input_lock()`；战斗 UI 动态创建（`get_battle_ui()`）；重连恢复宽限 `_battle_resume_grace`；断线/停会话时放弃战斗。 |
| `gdscript/battle/usum_battle_data.gd` | 144 | `extends RefCounted`（`preload` 使用）。读 `res://data/usum/mapping/{species,moves,items,abilities}.json` 的 `nameZh` 索引；文件/条目缺失返回 `""`，不报错；显示名回退链（见 §3.5）。 |
| `gdscript/battle/usum_battle_ui.gd` | 1127 | `extends CanvasLayer`。纯代码构建 Control 节点（无头安全）；由 `battle.start` / `battle.event` / `battle.end` 驱动；不计算任何伤害/HP 数值。 |
| `gdscript/tests/usum_battle_ui_smoke.gd` (+ `.tscn`) | 699 | 无头 mock 测试：映射回退、UI 行为（FakeSession 注入）、真实 client + mock 服务端协议、真实 `usum_test.tscn` 的 session + UI 集成。 |
| `gdscript/tests/usum_battle_live.gd` (+ `.tscn`) | 595 | 真实服务端端到端脚本（由 Lead 运行）。 |
| `gdscript/tests/usum_battle_live_dryrun.gd` (+ `.tscn`) | 164 | 用进程内 mock 服务端干跑 `usum_battle_live.tscn` 的测试脚手架（不属于交付给 Lead 的 live 联调）。 |
| `docs/usum/qa/g3-client.md` | — | 本文件。 |

`scenes/usum/usum_test.tscn` **未改动**；`gdscript/battle/README.md` 为原有文件，未改动。

## 3. 设计说明

### 3.1 信号流

```
服务端 battle.start/event/end
  → UsumNetClient._handle_message → _on_battle_start/event/end
      → 更新 _battle_id / _battle_last_seq
      → emit battle_started / battle_event / battle_ended(payload)      （同时仍 emit message_received）
  → UsumNetSession._on_battle_started / _on_battle_event / _on_battle_ended
      → 镜像 _battle（state.self/state.opponent/balls/turn/lastSeq/resume）
      → _apply_battle_input_lock()
      → emit battle_started / battle_event / battle_ended(payload)
  → UsumBattleUi（在 session._setup 中以子节点 "BattleUi" 动态创建，setup(self) 连接 session 信号）
      → 重建 / 追加战报 / 显示结果并关闭
```

- `UsumBattleUi.setup(session)` 只要求对象有 `battle_started/battle_event/battle_ended` 信号与 `send_battle_action(action, opts)` 方法，因此 mock 测试可直接喂 payload（`feed_battle_started/event/ended`），也可注入假 session。
- `UsumNetSession.send_battle_action(action, opts)` 直通 `client.send_battle_action`；client 无进行中战斗（`_battle_id == ""`）或 action 非 `move/item/run` 时返回 `""` 且不发包。
- `battle.event` 的 `seq` 由 client 记到 `get_battle_last_seq()`；session 对 `battleId` 不匹配的事件直接忽略；`battle.end` 的 `battleId` 不匹配时 client 忽略（防止旧战斗迟到结束误清当前战斗）。

### 3.2 输入锁

- `battle.start`（含 `resume:true`）：session 置 `_world.player.input_locked = true`（复用既有字段，不重造）。
- `battle.end`：session 清 `_battle` 后调用 `_apply_battle_input_lock()`：仅在 **无进行中战斗**、聊天输入未聚焦、`world.is_transitioning()` 为假时解锁；不覆盖转场锁。
- session 原有转场锁/回城逻辑保持不变；战斗中 `_physics_process` 不发送 `player.move`（`is_in_battle()` 为真时直接返回）。
- 断线 / `stop_session` / 重连后错过 `resume:true` 宽限期（`BATTLE_RESUME_GRACE = 2.0s`，可被测试缩短）→ `_abandon_battle(reason)` 以 `result:"abandoned"` 关闭战斗并解锁。
- 战斗中使用聊天输入框后，焦点返回前保持锁定（mock 测试 `session.chat_focus_keeps_battle_lock` 覆盖）。
- `BATTLE_*` 错误经 `server_error` → session → `battle_ui.on_server_error(code)`：战报追加中文提示并重新启用按钮（例如 `BATTLE_ACTION_INVALID` 后不会卡在等待态）。

### 3.3 UI 节点结构（`usum_battle_ui.gd`）

全部用内置 Control 节点在代码中建（`_ensure_built()`，无头可运行），挂在 CanvasLayer 下：

```
BattleUi (CanvasLayer)
└─ Root (Control, full rect)
   ├─ Dim (ColorRect)
   ├─ OpponentPanel (PanelContainer) └─ OpponentBox: OpponentName / OpponentLevel / OpponentStatus / OpponentHpBar / OpponentHpText
   ├─ SelfPanel     (PanelContainer) └─ SelfBox:     SelfName / SelfLevel / SelfStatus / SelfHpBar / SelfHpText
   ├─ TurnLabel
   ├─ LogPanel (PanelContainer) └─ LogBox └─ BattleLog (RichTextLabel)
   ├─ ResultLabel (胜利 / 失败 / 逃走成功 / 捕获成功 / 战斗中断)
   └─ ActionPanel (PanelContainer) └─ ActionBox
      ├─ MovesBox  → MoveButton0..N（文本 = moves.json nameZh → 协议 name → move id；disabled 或 pp<=0 禁用）
      ├─ BallsBox  → BallButton_<itemId>（文本 = 中文名 + 数量；数量 0 禁用；顺序 pokeball/greatball/ultraball/masterball/safariball，其余按字典序）
      └─ BottomRow → RunButton（逃跑）/ SpeedButton（1x ↔ 2x）
```

- 面板显隐：`_root.visible` 由 `is_panel_visible()` 返回；关闭由 `battle.end` 触发（先显示结果 `_result_linger_sec = 1.2s`，再关面板并 `battle_closed(result, payload)`），测试里 `force_close()`/`get_result_label_text()` 可检查。
- 回合显示：`battle.start.turn` 或 `event.type == "turn"` 更新 `TurnLabel`（`回合 N`）。
- 战报：直接追加到 `BattleLog`；带轻量节流队列（`log_interval_1x = 0.22s` / `2x = 0.08s`，`_process` 逐行 flush），不 `await`、不阻塞主线程。速度按钮只影响战报节奏。
- 空/缺字段健壮：`state.self` / `opponent` / `moves` / `balls` 缺失或为空时用默认值（HP `0/0`、无按钮），不报错；`battleId == ""` 时所有行动按钮禁用（不发无主请求）。

### 3.4 事件 → 中文战报（`battle.event.event`）

| type | 战报行 |
|---|---|
| `move` | `X 使出了 Y！`（X 用 side 名字，Y 用 `moveName` → moves.json） |
| `damage` | `X 受到了 N 点伤害` |
| `heal` | `X 恢复了 N 点 HP` |
| `faint` | `X 倒下了` |
| `effectiveness` | `效果绝佳！` / `收效甚微……` / `没有效果……`（value ≥2 / ≤0.5 且 >0 / ==0） |
| `status` | `X 陷入了麻痹/中毒/灼伤/睡眠/冰冻`（`par/slp/brn/psn/tox/frz`；`tox` 显示为 剧毒） |
| `curestatus` | `X 的异常状态解除了` |
| `capture` | `野生的 X 被收服了！`（带等级） |
| `ball` | `扔出了 Y！` + 晃动 N 次 + `收服成功！` / `宝可梦挣脱了！` |
| `switch` | `X 上场了！` |
| `weather` | 天气开始/停止（`sunny/rain/sandstorm/hail` 中文名） |
| `boost` / `unboost` | 能力上升/下降（攻击/防御/特攻/特防/速度/命中/闪避） |
| `crit` | `击中了要害！` |
| `miss` | `但是没有命中……` |
| `cant` | `无法行动`（`par/slp/frz/flinch` 等中文原因） |
| `run` | `成功逃走了！` / `没能逃掉！` |
| `turn` | `—— 第 N 回合 ——`（同时更新 TurnLabel） |
| `end` | `战斗结束`（winner 归属） |
| 未知 type | `[事件] type ...` 兜底，不报错 |

同时按事件更新 HP 条/文本（使用事件里服务器给的 `hp` / `maxHp`，不做任何计算）、状态标签、球数（`ball` 事件时刷新对应球按钮数量并禁用 0 个）。

### 3.5 名称映射与回退（`usum_battle_data.gd`）

- `species.json` → `species_zh(id)`：UI 名字显示链 `species.json nameZh → side.speciesId → "宝可梦"`；对手缺 `speciesId` 时用 `"野生的宝可梦"`。`battle_data.species_display_name(id, fallback)` 为唯一入口。
- `moves.json` → `move_display_name(move_dict)`：`moves.json nameZh → 协议 name → move id`。
- `items.json` → `item_display_name(item_id)`：`items.json nameZh → item_id`。
- `abilities.json` → `ability_zh(id)`（备用）。
- 文件当前**可能尚不存在**（本机 `data/usum/mapping/species.json` 实测不存在）；读取函数用 `FileAccess.file_exists` + `JSON.parse_string`，缺失/坏 JSON 返回空索引，不 push_error；`reload()` 供测试/热更新后重读。测试 `mapping.species_lookup_matches_file` 在该文件存在时比对文件内容、不存在时断言空索引 + 回退链。

### 3.6 安全边界

- 客户端**绝不计算、绝不发送**伤害/HP/金币等数值：`send_battle_action` 只发 `{battleId, action, moveId|itemId}`；UI 的 `_submit()` 只透传 id。
- mock 测试 `client.action_move_no_numeric_fields` / `ui.move_payload_no_numeric_keys` 断言 payload 键集合里不含任何数值字段。
- 动画/节奏全在客户端本地（战报节流、结果停留 1.2s），不影响服务器权威状态。

### 3.7 接入方式（最小侵入）

- `scenes/usum/usum_test.tscn` 未改：`UsumNetSession._setup()` 里 `_build_battle_ui()` 动态 `BattleUiScript.new()`、`name = "BattleUi"`、`add_child`、`setup(self)`。因此 `usum_test.tscn` 的既有节点（`UsumTestWorld`、`NetSession`）与脚本保持原样，无头加载验证通过（§4.5）。
- 运行时可在 `NetSession.get_battle_ui()` 取得 UI 实例；`get_active_battle()` 返回 `{battleId, state:{self,opponent}, balls, turn, lastSeq, resume}`（无战斗时为 `{}`），`is_in_battle()` 判断。

## 4. 测试命令与真实输出

所有命令通过 `godot_run_headless` / `godot_validate_script` 工具运行（**未**在 pwsh 里直接跑 godot）：
`project_path="D:\\Code\\pokeworld"`，`godot_path="D:\\DevTool\\Godot_v4.8-stable_win64.exe\\Godot_v4.8-stable_win64_console.exe"`。

### 4.1 无头 mock 测试（真实运行）

场景 `gdscript/tests/usum_battle_ui_smoke.tscn`，`timeout_ms=120000`。退出码 **0**，stderr 空。输出（尾段）：

```
PASS mapping.species_lookup_matches_file
PASS mapping.unknown_ids_return_empty
PASS mapping.side_name_chain
...
PASS ui.start_move_buttons_count
PASS ui.start_ball_buttons_count
PASS ui.start_names
PASS ui.start_hp_texts
PASS ui.start_hp_bars
PASS ui.start_status_labels
PASS ui.start_turn_text
PASS ui.start_log_line
PASS ui.start_move_text
PASS ui.start_move_enable_flags
PASS ui.start_ball_counts
PASS ui.move_press_sent_one
PASS ui.move_payload_shape
PASS ui.move_payload_no_numeric_keys
PASS ui.awaiting_disables_buttons
PASS ui.awaiting_blocks_second_press
PASS ui.event_reenables_buttons
PASS ui.event_damage_hp_text
PASS ui.event_log_move_line
PASS ui.event_log_effectiveness
PASS ui.event_log_damage
PASS ui.event_log_status
PASS ui.ball_press_sent
PASS ui.ball_payload_shape
PASS ui.run_press_sent
PASS ui.run_payload_shape
PASS ui.end_closed
PASS ui.end_result_text
PASS ui.end_signal_emitted
PASS ui.resume_open
PASS ui.resume_log_reset
PASS ui.resume_move_buttons
PASS ui.resume_hp
PASS ui.resume_status
PASS ui.resume_end_win
PASS malformed.start_no_crash
PASS malformed.default_hp_text
PASS malformed.actions_blocked_without_battle_id
PASS malformed.events_no_crash
PASS malformed.end_closes
PASS mock.listen
PASS client.connected
PASS client.authenticated
PASS client.in_world
PASS client.no_battle_id_initially
PASS client.send_action_without_battle_empty
PASS client.no_battle_action_sent_without_battle
PASS client.battle_started_signal
PASS client.battle_start_sets_battle_id
PASS client.battle_start_message_received
PASS client.action_move_sent
PASS client.action_move_payload
PASS client.action_move_no_numeric_fields
PASS client.invalid_actions_rejected
PASS client.invalid_actions_not_sent
PASS client.battle_event_signal_count
PASS client.battle_event_seqs
PASS client.battle_event_payload_intact
PASS client.battle_last_seq_tracks
PASS client.action_item_payload
PASS client.action_run_payload
PASS client.battle_end_wrong_id_ignored
PASS client.battle_ended_signal
PASS client.battle_end_clears_battle_id
PASS client.send_action_after_end_empty
PASS client.resume_battle_started
PASS client.resume_sets_battle_id
PASS client.battle_types_not_unknown
PASS client.drop_disconnects
PASS client.drop_clears_battle
PASS session.present
PASS session.setup_and_player
PASS session.battle_ui_child
PASS session.ui_idle_closed
PASS session.idle_state
PASS session.player_unlocked_initially
PASS session.in_battle
PASS session.active_battle_fields
PASS session.input_locked_on_battle_start
PASS session.ui_open_on_start
PASS session.action_not_sent_without_socket
PASS session.ui_recovers_after_unsent
PASS session.ui_logs_unsent
PASS session.chat_focus_keeps_battle_lock
PASS session.event_mirrors_hp
PASS session.ui_event_hp
PASS session.event_status
PASS session.event_wrong_battle_ignored
PASS session.battle_error_forwarded_to_ui
PASS session.post_battle_idle
PASS session.unlocked_after_battle_end
PASS session.ui_closed_after_end
PASS session.world_map_unchanged
PASS session.battle_start_during_transition_locked
PASS session.transition_lock_preserved
PASS session.resume_battle_locks_and_opens
PASS session.snapshot_starts_resume_grace
PASS session.resume_grace_expiry_abandons
PASS session.battle3_open
PASS session.disconnect_abandons_battle
PASS session.stop_session_closes_battle
BATTLE_UI RESULT pass=130 fail=0
```

覆盖要点：

- 映射回退：species/moves/items 的 `nameZh` 查询、未知 id 返回空、三级回退链。
- UI：按钮生成（招式数、球按钮数 = `balls` 键数且数量文本正确、0 个禁用、被 disabled 的招式禁用）、名字/HP/状态/回合显示、点招式/球/逃跑的 payload 形状、事件战报关键词、节流队列、速度 1x/2x、`battle.end` 后关闭 + 结果文本 + 信号 + 按钮禁用、`resume:true` 重建（战报清空、按钮/HP/状态恢复）、缺字段健壮。
- client 协议：无战斗不发包、`battle.start` 设 `_battle_id`、`battle.event` 透传与 `seq` 跟踪、`battle.end` 错误 id 忽略、正确 id 清空、断线清空战斗、`send_battle_action` 非法 action 拒绝、payload 无数字字段。
- session 集成（真实 `usum_test.tscn` 的 `NetSession` + `BattleUi`）：输入锁/解锁、转场锁不被覆盖、聊天焦点保持锁、事件镜像 hp/status、错误转发到 UI、重连 `resume` 宽限与过期放弃、断线/停会话放弃战斗、世界地图不被改变。

### 4.2 live 脚本干跑（进程内 mock 服务端）

场景 `gdscript/tests/usum_battle_live_dryrun.tscn`，`timeout_ms=120000`。它起一个临时端口的 `usum_net_mock_server.gd`，通过 `PW_BATTLE_URL` 指向 `usum_battle_live.tscn`，并扮演脚本化战斗服（`player.move` 首次触发 `battle.start` + 2 个 `switch` 事件；`battle.action move` 必须选 `thundershock` → `turn/move/effectiveness/damage`，两招后 `faint/end/battle.end result=win`；第二次 `player.move` 触发第二场，`item pokeball` → `ball/capture/end/battle.end result=capture`；战斗进行中收到 `player.move` 回 `BATTLE_ACTIVE`）。退出码 **0**，关键输出：

```
INFO dryrun mock port = 52665
INFO battle live url = ws://127.0.0.1:52665
PASS connect.connected
PASS auth_ok.received
PASS world_snapshot.received
PASS state.in_world
PASS encounter.trigger_move_sent
PASS encounter.battle_start_received
INFO encounter triggered after 1 move(s)
PASS battle#1.start_battle_id
PASS battle#1.start_self_moves
PASS battle#1.start_turn_1
PASS battle#1.start_resume_false
PASS battle#1.start_last_seq_minus1
PASS battle#1.start_self_side
PASS battle#1.start_opponent_side
PASS battle#1.start_balls
PASS battle#1.client_battle_id_set
PASS battle#1.end_received
PASS battle#1.events_received
PASS battle#1.seq_continuous_from_0
PASS battle#1.has_move_event
PASS battle#1.has_damage_event
PASS battle#1.end_result_valid
PASS battle#1.end_state_shape
PASS battle#1.client_battle_id_cleared
INFO battle#1 result=win actions=2 events=12 types=["switch", "switch", "turn", "move", "effectiveness", "damage", "turn", "move", "effectiveness", "damage", "faint", "end"] state.turns=3.0 selfHp=20.0 opponentHp=0.0
PASS post_end.move_sent
PASS post_end.move_not_rejected_battle_active
PASS battle#2.new_battle_id
PASS battle#2.end_received
PASS battle#2.seq_continuous_from_0
PASS battle#2.ball_event
PASS battle#2.end_result_valid
PASS battle#2.capture_event
PASS battle#2.client_battle_id_cleared
INFO battle#2 result=capture events=5 types=["switch", "switch", "ball", "capture", "end"] used_run=false
INFO state -> disconnected
INFO disconnected: manual_disconnect
LIVE RESULT pass=34 fail=0 skip=0
SUMMARY pass=34 fail=0 skip=0
QUIT_OK
```

### 4.3 live 脚本无服务端行为

场景 `gdscript/tests/usum_battle_live.tscn`，默认 `ws://127.0.0.1:7777` 无服务端时：退出码 0，输出

```
INFO state -> failed
SKIP live.server_unreachable - state=failed reason=connect_timeout url=ws://127.0.0.1:7777
LIVE RESULT pass=0 fail=0 skip=1
SUMMARY pass=0 fail=0 skip=1
QUIT_OK
```

### 4.4 真实服务端联调（待 Lead 运行）

前置：Java 服务端已实现 sidecar 遇敌与 `battle.*` 协议并以 `--encounter-steps 1` 启动（默认端口 7777），sidecar 可用。

运行方式（二选一）：

- Godot 工具：`godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/usum_battle_live.tscn", timeout_ms=180000, godot_path="D:\\DevTool\\Godot_v4.8-stable_win64.exe\\Godot_v4.8-stable_win64_console.exe")`
- 命令行（不经 shell 的 godot_* 工具；如直接在终端跑请自行确认启动方式）：`godot --headless --path D:\Code\pokeworld gdscript/tests/usum_battle_live.tscn`

配置：URL 取 `PW_BATTLE_URL` → `PW_SERVER_URL` → 用户参数里的 `ws://...`/`--url ...` → 默认 `ws://127.0.0.1:7777`；账号取 `PW_BATTLE_USER` / `PW_BATTLE_PASS`，未设置时随机注册风格账号 `live_user_<随机8位>` / `live-pass-123`（与 `usum_net_live.gd` 的 `live_user_%d`/"password" 风格一致，账号注册由服务端 `auth.login` 自动完成）。

脚本断言（每个等待最多 `WAIT_STEP = 8s`，事件流静默判定 `450ms`，全局看门狗 `HARD_TIMEOUT_S = 150s` 打印 `FAIL live.hard_timeout` + `QUIT_FAIL` + `quit(1)`）：

1. connect → `auth.login` → `auth.ok` → `enter_world("area_3070","")` → `world.snapshot`。
2. 循环发 `player.move`（每次 `self.pos + (0.1,0,0)`，最多 16 步、间隔 0.8s，最多再等 12s）直到 `battle.start`；断言 `battleId` 非空且以 `b-` 开头、`self.moves` 非空、`turn == 1`、`resume == false`、`lastSeq == -1`、`self`/`opponent`/`balls` 字段存在、client `get_battle_id()` 已设置。
3. 每回合从 `self.moves` 选第一招可用且为伤害招（优先 `category != "status"` 且 `power > 0`；全是变化招时退回第一招可用招），发 `battle.action {battleId, action:"move", moveId}`；收集 `battle.event` 的 `seq`，断言 `seq` 从 0 连续递增、有 `move` 与 `damage` 事件；循环直到 `battle.end`（最多 40 招）。
4. 断言 `battle.end.result` ∈ `win/lose/run/capture`、`state.turn` / `state.turns` / `state.self` / `state.opponent` 形状正确、`hp >= 0`、client `_battle_id` 已清空；等 0.3s 后再发 `player.move` 断言发出且之后无 `BATTLE_ACTIVE` 错误。
5. 若第二场在 `--encounter-steps 1` 下被触发（预期会）：`battle.start` 的 `battleId` 与第一场不同；优先用 `pokeball`（否则库存中第一个 >0 的球）发 `item`；断言 `ball` 事件、`seq` 从 0 连续、`result` ∈ `capture/run`，`capture` 时有 `capture` 事件，否则可能再发 `run` 并有 `run` 事件；client 战斗已清空。未触发第二场则 `SKIP battle#2.second_encounter_not_triggered`（不算失败）。
6. 结果行：`LIVE RESULT pass=N fail=M skip=K` / `SUMMARY pass=N fail=M skip=K`，失败 `QUIT_FAIL` + `quit(1)`，成功 `QUIT_OK` + `quit(0)`。

### 4.5 脚本校验与场景加载

`godot_validate_script`（全部 `valid:true error_count:0`）：`gdscript/net/usum_net_client.gd`、`gdscript/net/usum_net_session.gd`、`gdscript/battle/usum_battle_data.gd`、`gdscript/battle/usum_battle_ui.gd`、`gdscript/tests/usum_battle_ui_smoke.gd`、`gdscript/tests/usum_battle_live.gd`、`gdscript/tests/usum_battle_live_dryrun.gd`。

场景 smoke：`godot_run_headless(project_path="D:\\Code\\pokeworld", scene="scenes/usum/usum_test.tscn", quit_after=30, timeout_ms=40000)` → 退出码 **0**，stdout 仅 Godot 版本行与 game_helper 注册行，stderr 空（战斗 UI 由 session 动态创建，加载无报错）。

## 5. 未测项 / 已知限制

- 真实 Java 服务端 + Showdown sidecar 的端到端联调尚未运行（待 Lead，见 §4.4）；`battle.start` 的 `bags/balls` 数量、`resume` 补发事件、sidecar 实际事件类型由 server 子代理与 sidecar 定义，live 脚本按契约 §4 编写。
- 真实 `data/usum/mapping/*.json` 在本机尚不存在（sidecar 子代理并行写入）；映射读取只在"缺失回退"路径上实测，文件存在时的 `nameZh` 命中由测试中的 `mapping.species_lookup_matches_file`（存在才比对）覆盖，未针对真实文件内容逐条比对。
- UI 为纯代码 Control 的最简面板（非 3D 场景、非像素风美术）；未在真机/触屏、浏览器（Web 导出）、不同分辨率/DPI 下验证布局与触控。
- 战报节流与结果停留时间为本地观感参数（`log_interval_1x/2x`、`result_linger_sec`），无头测试中用较短值；真实运行时的手感未人工试玩。
- 多场连续战斗（一场结束后立即再触发）在无头集成测试里通过 `battle3` 场景覆盖了 session 端，未在真实服务器上连续触发两次以上。
- 断线重连后的 `battle.start(resume:true)` 在真实服务器上的实际补发行为未联调（脚本层已按契约实现 resume 重建与 2s 宽限放弃）。
