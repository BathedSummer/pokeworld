# G2 客户端网络层（Client-Net）QA 证据

负责人：Client-Net。范围：`gdscript/net/**`、`gdscript/tests/usum_net_*`、本文件。
未改动 `gdscript/usum/**`、`project.godot`、`scenes/**`、`java/server/**`、`android/**`。

## 1. 结论摘要

- 自包含冒烟测试（进程内 mock WebSocket 服务端，不依赖 Java 服务端）：**SUMMARY pass=120 fail=0**，退出码 0。
- 真实 Java 服务端联调测试（`usum_net_live.tscn`）：**已运行通过** —— `SUMMARY pass=20 fail=0 skip=0`，退出码 0（见 §8）。
- 无脚本错误；冒烟测试 stderr 仅有两条预期 warning（见 §7.3）。

## 2. 交付文件

| 文件 | 行数 | 职责 |
|---|---:|---|
| `gdscript/net/usum_net_client.gd` | 804 | `class_name UsumNetClient extends Node`。v1 信封编解码、连接/鉴权/世界状态机、请求-响应配对、自动重连与退避、错误处理。 |
| `gdscript/net/usum_net_interpolator.gd` | 156 | `extends RefCounted`（无 `class_name`，`preload` 使用）。按 characterId 维护每角色最近两帧状态，按时间戳插值；确定性、可用伪造时间戳单测。 |
| `gdscript/net/usum_net_peer_view.gd` | 265 | `extends Node3D`（无 `class_name`）。远端角色占位体（CapsuleMesh + 名称 Label3D），由插值器驱动 `_process`；不依赖 `usum_world`。 |
| `gdscript/tests/usum_net_mock_server.gd` | 230 | 进程内 mock 服务端：`TCPServer`（127.0.0.1:0 临时端口）+ 服务端 `WebSocketPeer.accept_stream(tcp)`；脚本化收发、可拒收、可 abrupt drop。 |
| `gdscript/tests/usum_net_client_smoke.gd` (+ `.tscn`) | 620 | 自包含冒烟测试：插值器单测 + 客户端全流程 + PeerView 检查。打印 `PASS/FAIL`、`SUMMARY pass=N fail=M`，失败退出码 1。 |
| `gdscript/tests/usum_net_live.gd` (+ `.tscn`) | 254 | 真实服务端联调脚本（默认 `ws://127.0.0.1:7777`，`PW_SERVER_URL` 可覆盖）。服务端不可达时 `SKIP` 并退出 0。 |
| `gdscript/net/README.md` | — | 原有目录说明（未改动）。 |

## 3. 协议实现范围（`protocol/v1/schema.json`）

- 信封：`{ "v": 1, "id": "c-000001", "type": "...", "payload": {...} }`，出站 id 为 `c-%06d` 自增；入站 id 原样保留（`s-...`）。
- 出站 API：
  - `connect_to_server(url := "")`（默认 `ws://127.0.0.1:7777`）
  - `disconnect_from_server()`
  - `login(username, password)` → `auth.login{username,password}`
  - `enter_world(mapId, entranceId := "")` → `world.enter{mapId,entranceId?}`
  - `send_move(pos: Vector3, yaw: float)` → `player.move{seq,pos{x,y,z},yaw}`（`seq` 自增）
  - `send_map_change(toMapId, entranceId)` → `world.map_change{toMapId,entranceId}`
  - `send_chat(text)` → `chat.send{text}`
  - `send_ping(nonce := "")` → `ping{nonce?}`
  - 通用：`send_message(type, payload)`、`poll(delta)`、各类 `get_*()` 诊断 getter
- 入站处理：
  - `auth.ok` → `auth_ok(character)`；`world.snapshot` → `world_snapshot(snapshot)`；
  - `player.move`(s2c) → `player_moved(state)`；`world.map_changed` → `map_changed(payload)`；
  - `chat.message` → `chat_message(payload)`；`pong` → `pong(payload)`（额外信号）；
  - `ping`（服务端发起心跳）→ 自动回 `pong{nonce?}`（以 `send_message` 发出）；
  - `error{code,message,refId?}` → `server_error(code, message, refId)`；
  - `battle.start` / `battle.event` / `battle.end` → 仅经 `message_received(type,payload)` 透传（G3 用，不在此层解析）；
  - 其它未知 `type` → 计入 `unknown_type_count` 并 `push_warning`，不崩溃。
- 请求-响应配对（`response(request_id, msg_type, payload)` 信号）：精确 id 命中 → `s-X` 与 `c-X` 后缀配对 → 同请求类型最旧 pending。`error` 用 `payload.refId` 配对。pending 表上限 256、60s 过期清理。
- 携带未知字段：按 schema 的"忽略未知字段"处理（只读已知键）。

## 4. 客户端状态机

`connection_state_changed(state)`，状态集合：`disconnected` / `connecting` / `connected` / `authenticating` / `in_world` / `reconnecting` / `failed`。

```
disconnected  --connect_to_server()--> connecting
connecting    --WS open------------>  connected            （emit connected）
connected     --login()------------>  authenticating      （auth.login 已发）
authenticating--auth.ok，未请求世界-->  connected
authenticating--auth.ok + 已 enter_world，收到 world.snapshot--> in_world
connected     --world.snapshot----->  in_world
connected / authenticating / in_world --异常断开（auto_reconnect 且持有凭据或请求过世界）--> reconnecting（emit disconnected 一次）
reconnecting  --world.snapshot----->  in_world（attempts 归零）
reconnecting  --auth.ok 且无世界请求-->  connected
reconnecting  --尝试次数用尽-------->  failed（reason "reconnect_failed"，emit disconnected）
connecting    --握手超时/失败------>  failed（"connect_timeout" / "connect_failed"）
任意状态      --disconnect_from_server()--> disconnected（清凭据/token/待配对，emit disconnected("manual_disconnect")）
reconnecting  --stop_reconnect()---->  disconnected（emit 无，仅状态切换；reason "reconnect_stopped"）
```

- `_set_state` 去重：相同状态不重复 emit；状态历史保留最近 64 条（`get_state_history()`）。
- `disconnect_from_server()` 清空内存凭据（`_username/_password/_token`）且不再自动重连。
- `stop_reconnect()` 中止重连循环但保留凭据（不自动再连，需显式 `connect_to_server`/`login`）。

## 5. 重连与退避参数（均为可写属性）

| 属性 | 默认值 | 说明 |
|---|---:|---|
| `max_reconnect_attempts` | 6 | 单次断线重连最多尝试次数；用尽 → `failed` + `disconnected("reconnect_failed")` |
| `reconnect_backoff_base` | 0.5 s | 第 1 次尝试前等待 |
| `reconnect_backoff_max` | 8.0 s | 单次退避上限 |
| `connect_timeout` | 5.0 s | 单次 TCP/WS 握手上限（超时视为 connect_timeout） |
| `auto_reconnect` | true | 意外断开后是否自动重连 |
| `close_state_timeout` | 2.0 s | 停在 CLOSING 的最长时间，超过按已关闭处理 |
| `pending_timeout` | 60.0 s | 未应答请求在 pending 表保留时长 |
| `server_url` | `ws://127.0.0.1:7777` | `@export`，可在检查器改 |

- 退避公式：`delay(attempt) = min(base * 2^(attempt-1), max)`，即默认 `0.5, 1, 2, 4, 8, 8` s。`reconnect_delay_for_attempt(n)` 可直接查询。
- 重连成功（WS 重新 open）后：自动重发 `auth.login`（内存中的 username/password）→ 收到 `auth.ok` 后自动重发 `world.enter{current mapId, current entranceId}` → 收到 `world.snapshot` 后回到 `in_world`、attempts 归零；期间 `connected` / `auth_ok` 按响应到达再次 emit（状态在重连过程中保持 `reconnecting`，直到 `world.snapshot` 才变 `in_world`）。
- 服务端无 token 恢复：一律用内存中保存的 username/password 重新登录。
- 总尝试次数 `get_total_reconnect_attempts()` 只增不清（诊断用）；单次尝试计数 `get_reconnect_attempts()` 成功后归零。

## 6. 错误处理

- 非法 JSON / 非对象 JSON：捕获并 emit `server_error("BAD_JSON", ..., "")`，计入 `bad_frame_count`；不打印引擎 ERROR（用 `JSON.new().parse()`）。
- 缺 `v/type/payload` 或 `v != 1`：emit `server_error("BAD_MESSAGE", ..., id)`，计入 `bad_frame_count`。
- 未知 `type`：`push_warning` + `unknown_type_count`，不 emit error。
- 二进制帧：`binary_frame_count` 计数后忽略。
- 发送前 `is_socket_open()`（`is_instance_valid(_peer)` 且 `STATE_OPEN`）；socket 未开时 `send_message` 返回 `""` 且不发送。
- 每次 `poll` 前后都检查 `is_instance_valid(_peer)`；`get_packet()` 先取包再读 `was_string_packet()`（该标志描述"刚取的包"）。
- 单次 poll 最多读 512 个包，防止饥饿。

## 7. 冒烟测试

### 7.1 命令

```
godot_run_headless(project_path="D:\\Code\\pokeworld",
                   scene="gdscript/tests/usum_net_client_smoke.tscn",
                   timeout_ms=180000)
```

（等价 CLI：`Godot --headless --path D:\Code\pokeworld gdscript/tests/usum_net_client_smoke.tscn`；不可从 shell 启动。）

### 7.2 结果（最终一次运行）

- `exit_code = 0`，`success = true`；输出末行：**`SUMMARY pass=120 fail=0`**。
- 覆盖点（PASS 分组）：
  - `interp.*` 19 项：插值器（中点位置/朝向、两端钳制、过期时间戳忽略、`clock - delay`、最短弧 yaw、`clock` 回退重同步、prune/remove/clear、key 规范化、等时间戳接受）。
  - `mock.*`/`connect.*`/`login.*`/`auth_*`：mock 端口、连接、信封四键与 `v=1`、id 正则、鉴权状态；
  - `world_enter.*` / `world_snapshot.*` / `player_move.*` / `chat_message.*` / `server_error.*` / `bad_*` / `unknown_type.*` / `ping.*` / `map_change.*` 等：全部入站/出站消息、请求配对、错误与畸形帧健壮性；
  - `backoff.*`：退避序列（测试值 base=0.1/max=0.4 → 0.1/0.2/0.4/0.4）与默认值（0.5..8.0）；
  - `reconnect.*` 15 项：abrupt drop → `reconnecting`（期间保持 reconnecting，直到 snapshot）→ 重发 `auth.login`（校验信封与 payload）→ `auth.ok` → 自动重发 `world.enter` → snapshot → 回到 `in_world`、attempts 归零；
  - `stop_reconnect.*`：停止重连回到 `disconnected` 且不再尝试；
  - `manual.*`：手动断开（reason `manual_disconnect`、清凭据、不重连）；
  - `fail.*`：`max_reconnect_attempts=1` + 短退避 → `failed` + `disconnected("reconnect_failed")`，不再重试；
  - `dead.*`：连接已关闭端口 → 干净失败（`connect_failed` 或 `connect_timeout`，Windows 上实测为 `connect_timeout`）；
  - `view.*` 9 项：PeerView 仅生成远端角色（排除自己）、CapsuleMesh + Label3D、初始位置、跟随插值器、新 peer、prune、remove、重新生成、`on_map_changed` 清空。

### 7.3 stderr 说明

仅两条 expected warning，无脚本错误、无引擎 ERROR：

1. `WARNING: UsumNetClient: ignoring unknown server message type 'mystery.message'`（测试故意发送未知 type 时的 `push_warning`，符合"未知 type 记警告"设计）。
2. `WARNING: 2 ObjectDB instances were leaked at exit`（Godot 退出清理提示，发生在测试已全部 PASS、`SUMMARY` 打印之后，不影响退出码）。已确认不是客户端/PeerView 的显式节点未释放：逐段单独运行（插值器、PeerView、单个客户端场景）均不触发，仅全流程组合时出现；属 Godot 退出期提示，留作已知低优先项。

## 8. 真实服务端联调（live）

状态：**已由 Lead 在真实 Java 服务端上运行通过**（2026-12-26）：服务端 `java\server\run.ps1 -Port 7777`（默认 DB，启动行 `POKEWORLD SERVER listening on ws://0.0.0.0:7777`），随后 `godot_run_headless` 跑 `gdscript/tests/usum_net_live.tscn`，`exit_code=0`，20 项全 PASS（auth.login → auth.ok → world.enter → world.snapshot → move → chat 回显 → ping/pong nonce → map_change 应答），stderr 为空。

```
godot_run_headless(project_path="D:\\Code\\pokeworld",
                   scene="gdscript/tests/usum_net_live.tscn",
                   timeout_ms=120000)
```

- 默认 `ws://127.0.0.1:7777`；可用环境变量 `PW_SERVER_URL` 覆盖。
- 流程：`auth.login live_user_<randi()%1e8>/password` → `auth.ok` → `world.enter area_3070` → `world.snapshot`（校验 self 存在）→ `send_move` 小步 +0.1 不报错 → `send_chat "hello from godot"` 等回显 → `ping`/`pong` → `world.map_change` 到 `area_3070`（同图），`world.map_changed` 或 `server_error` 都接受并打印 `INFO map_change result: ...`。
- 服务端未启动时的行为（已实测）：`INFO state -> connecting` → `failed` → `disconnected: connect_timeout` → `SKIP live.server_unreachable`，**`SUMMARY pass=0 fail=0 skip=1`**，退出码 0，约 3–4 秒结束（`connect_timeout=3.0`、`auto_reconnect=false`）。

LIVE RESULT: pass=20 fail=0 skip=0（2026-12-26，真实 Java 服务端 7777 端口，exit_code=0，stderr 空）

## 9. 插值器与 PeerView 语义

- `usum_net_interpolator.gd`（`extends RefCounted`）：
  - `upsert(character_id, pos, yaw, server_time_ms)`：每角色只保留"倒数第二帧 + 最后一帧"两帧；`server_time < 最新时间戳` 视为过期并忽略（返回 false）；时间戳相等则覆盖最新帧；若回退超过 `clock_reset_backwards_ms`（默认 5000）则视为服务端时钟重置，直接接受并重同步时钟。
  - `sample(character_id, at_ms := -1.0)`：`at_ms < 0` 时用 `clock_ms - interpolation_delay_ms`（默认延迟 100 ms，用于平滑抖动）；两帧之间线性插值位置、按最短弧插值 yaw；早于第一帧/晚于最后一帧分别钳制到端点。返回 `{found, pos, yaw, alpha}`。
  - `prune(existing_ids)`：删除不在集合内的角色，返回删除数量；另有 `clear/remove/count/has/get_ids/sample_latest`。
  - `clock_ms` 由使用方推进（PeerView 每帧 `+= delta*1000`，收到 snapshot 时以 `serverTime` 同步）。
  - 完全确定性：给定相同 `(states, clock_ms, delay)` 输出相同 → 单测用伪造时间戳验证。
- `usum_net_peer_view.gd`（`extends Node3D`）：
  - 属性：`local_character_id`（-1 表示不过滤自己）、`interpolation_delay_ms`、`interp_mode`（`INTERPOLATE` / `LATEST`）、胶囊与标签尺寸、`peer_colors`。
  - 方法：`on_snapshot(snapshot)`、`on_player_moved(state)`、`on_map_changed(payload)`、`upsert_peer(...)`、`remove_peer(id)`、`clear_peers()`、`get_peer_ids()`、`get_peer_node(id)`、`get_interpolator()`。
  - 每个远端角色一个 `Peer_<id>`：`Body`（CapsuleMesh）+ `NameLabel`（Label3D，billboard、无深度测试、描边）。

## 10. 已知限制

- s2c `player.move` 的 `serverTime` 缺失时回退到插值器本地时钟。
- 无客户端预测/回滚（服务器位置权威；本地移动直接上报）。
- 无 TLS（`ws://`，局域网/本地开发用）。
- 凭据与 token 仅保存在进程内存（不落盘、不写日志）；重连用内存凭据重登。
- 远端角色仅为占位胶囊 + 名称，无动画/朝向模型/碰撞。
- 尚未接入 `gdscript/usum/`（G1 世界脚本未改动），由 Lead/集成时按 §11 接线。
- `server_error` 的处理（如 UNKNOWN_MAP）仅透传信号，不自动重试。
- 退出期 Godot 打印的 `2 ObjectDB instances were leaked at exit` 见 §7.3。

## 11. 后续接入世界（建议接线方式）

```gdscript
var net := UsumNetClient.new()
add_child(net)
var peers := UsumNetPeerView.new()
peers.local_character_id = 0      # auth.ok 后设为 character.id
add_child(peers)

net.connected.connect(func(): net.login(username, password))
net.auth_ok.connect(func(ch): peers.local_character_id = int(ch.get("id", -1)); net.enter_world("area_3070", ""))
net.world_snapshot.connect(peers.on_snapshot)       # 世界用 snapshot.self 定位本地玩家
net.player_moved.connect(peers.on_player_moved)     # 远端玩家插值显示
net.map_changed.connect(peers.on_map_changed)       # 再调 usum_map_loader 加载新图
net.server_error.connect(func(code, msg, ref): push_warning("%s: %s" % [code, msg]))
net.connect_to_server("ws://127.0.0.1:7777")
```

- 本地移动：`usum_player` 位置变化时调用 `net.send_move(pos, yaw)`（按固定间隔限频）。
- 地图切换：交互触发 `net.send_map_change(toMapId, entranceId)`，收到 `map_changed` 再加载地图并等待新 snapshot。
- 聊天：UI 调 `net.send_chat(text)`，`chat_message` 追加到聊天框。

## 12. 偏离与说明

- `WebSocketPeer.accept_stream(tcp)` 在 Godot 4.8 上可用（mock 内部 `accept_stream(tcp)` 后对该 `WebSocketPeer` 调 `poll()`、`get_available_packet_count()`、`get_packet()`、`send_text()`），无需手写 RFC6455。
- `get_packet()` 先于 `was_string_packet()` 调用（首轮测试发现顺序反了导致收不到文本帧，已修正并加注释）。
- 连接被拒端口在 Windows 上以 `connect_timeout` 被观测到（非 `connect_failed`），测试对两种原因均接受。
- `.gitignore` 无冲突：`gdscript/net/**` 与 `gdscript/tests/usum_net_*` 的 `.gd`/`.tscn` 均未被忽略；Godot 尚未为本批 `.gd` 生成 `.uid` 文件（编辑器首次导入时会自动生成，未手工创建）。
