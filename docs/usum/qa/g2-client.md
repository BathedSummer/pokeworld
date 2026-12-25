# G2-3 网络客户端（Godot）实现与验收记录

分支：`feature/g2-android-online`　范围：`godot/scripts/net/**`、`godot/tests/net/**`、`godot/scripts/usum/usum_world.gd` 最小挂接、本文件。

## 1. 实现结构

| 文件 | 行数 | 职责 |
|---|---|---|
| `godot/scripts/net/net_protocol.gd` | 304 | 信封/消息编解码与容错：`make_id()`（`c-...`，匹配 `^[cs]-[A-Za-z0-9_.-]+$`）、`make_envelope()`、`to_json()`、`parse_message()`（坏 JSON / 非字典 / 缺字段 / 版本不符 → 返回结构错误，不抛异常）、`is_valid_id()`、`is_valid_pos()`/`to_vec3()`、服务器/客户端消息字段校验辅助 |
| `godot/scripts/net/net_ws_transport.gd` | 82 | `WebSocketPeer` 薄封装（RefCounted，宿主是 NetSession 的 `_process` 轮询）：`connect_url(url)`、`poll()`（把 WebSocketPeer 事件归一化为 `{type:"open"|"message"|"closed", data}` 列表）、`send_text()`、`close()`、`is_open()`、`close_reason()`；不阻塞主线程，不创建节点 |
| `godot/scripts/net/net_session.gd` | 571 | 会话状态机：`DISCONNECTED / CONNECTING / CONNECTED / RECONNECTING`；`start(username,password)` → `auth.login` → `auth.ok` → `world.enter` → `world.snapshot`；`stop / retry_now / poll(now) / tick_move(pos,yaw,now) / send_chat / send_map_change`；指数退避 1,2,4,8,15s 封顶 15s；连接超时 8s、握手超时 10s；心跳 ping/pong（10s 间隔，45s 无 pong 判死）；10Hz 移动上报；聊天节流 |
| `godot/scripts/net/net_remote_players.gd` | 149 | 远程玩家 3D 层（Node3D 子节点）：每个 `characterId` 一个胶囊体（共享 CapsuleMesh + 共享材质）+ Label3D 中文名牌；`apply_snapshot(players, self_id)` 做差分（新增/更新/移除不在列表者），`apply_move(move)` 只改目标位置/yaw，`_process` 线性插值；`clear()` 在断线/切图时清空；每帧不创建节点/材质 |
| `godot/scripts/net/net_ui.gd` | 387 | 代码创建的 CanvasLayer：登录面板（服务器 URL、用户名、密码、连接/断开按钮、状态文字、在线/同图人数、当前角色/地图）、聊天面板（RichTextLabel 记录 + LineEdit 输入，Enter 发送）、横幅（重连倒计时/可重试、错误提示可关闭） |
| `godot/scripts/net/net_controller.gd` | 284 | 会话控制器（Node）：解析 `--server-url= / --net-user= / --net-pass=`；把 session 信号接到世界（`apply_net_self_snapshot` / `apply_net_map_changed`）与远程层/UI；每物理帧 `session.poll()` + `session.tick_move(world.get_player_feet(), world.get_player_yaw())`；按 `T` 聚焦聊天；UI 聚焦时让世界锁定玩家输入 |

### 会话细节

- **登录**：用户名/密码只存在于内存（UI LineEdit、session 字段），不落盘、不写日志；`token` 只存 session 内存。
- **进入世界**：`auth.ok` 后用 `character.mapId`（或本地当前地图）发 `world.enter {mapId}`。`world.snapshot` 时 `self` 应用到自己；`remote_players.apply_snapshot(players, self_id)` 只建其他玩家的节点（防御性跳过 `self` 的 id）。
- **移动上报**：`tick_move` 约 10Hz（0.1s）发送 `player.move {seq, pos:{x,y,z}, yaw}`；`seq` 从 0 递增；位置/朝向变化小于阈值（0.02 m / 0.03 rad）且距上次发送不足 0.5s 不发；`world.enter`/`world.snapshot`/`world.map_changed` 后 `reset_move_tracking()` 重新归零（服务端会在 enter 时把 `lastSeq` 置 -1）。**不会**用服务器 snapshot 的坐标每帧覆盖本地玩家：snapshot 只在首次进入 / 重连 / 切图（`world.map_changed` 的 spawn）时调用 `apply_net_self_snapshot` / `apply_net_map_changed` 设置一次位置。
- **重连**：传输关闭/连接超时/握手超时/心跳超时 → 清空远程层 → 状态 `RECONNECTING`，退避 1→2→4→8→15s（封顶 15s）自动重连并**重新** `auth.login` → `world.enter`；快照回来后远程层与本地位置恢复。`disconnect_from_ui()` 主动断开则不重连。重连期间本地玩家仍可离线移动。
- **聊天**：发送前本地节流（2 秒窗口最多 5 条，最小间隔 0.2s；超限直接 UI 提示，不发）；服务器广播 `chat.message` 会回到发送者本人，所以客户端**不做**本地回显，避免重复。
- **切图**：世界 `map_changed` 信号 → `net.on_local_map_changed(mapId, entranceId)` → 已连接则发 `world.map_change {toMapId, entranceId}`；收到 `world.map_changed` 后清远程层、按 `spawn` 设置本地位置/朝向、更新 session 的 mapId（此后服务端随后的 snapshot 会再次对齐），并显示"已进入地图：<map>"。
- **容错**：坏 JSON / 未知 type / 字段缺失只计入 `bad_message_count` / `unknown_type_count` 并记 `protocol_warning`，不断线不崩溃；`error` 帧显示为横幅（`网络错误 <code>：<message>`）。

### 与 `usum_world.gd` 的集成（+122 行，均为新增钩子）

- `_ready` → `_setup_net()`：创建 `Net`（NetController）子节点并 `setup(self, player)`；随后订阅 `map_changed`。
- 新增只读/受限钩子：`get_player_feet()`、`get_player_yaw()`、`get_map_id()`、`load_map(map_id, pos, reason)` 复用（`"net"` reason，避免触发本地传送动画）、`apply_net_self_snapshot(map_id, pos, yaw)`、`apply_net_map_changed(map_id, entrance_id, spawn, yaw)`、`_apply_net_pose(feet, yaw)` 直接设位置/朝向并清速度（不经过物理移动）。
- 输入：聊天输入框聚焦时 `_sync_net_input_lock()` 置 `player.input_locked`，避免打字触发 WASD；G1 的移动/交互/相机逻辑与占位地图玩法未改。
- 原有 G1 传送走 `map_changed` 信号（`_on_map_changed_for_net`）：非网络发起的换图时 `net.on_local_map_changed(...)` 上报，`_net_applying_map` 防止网络驱动的换图回环再发一次 `world.map_change`。

## 2. 启动方式

- 默认服务器 URL：`ws://127.0.0.1:8765`，登录面板上可直接改。
- 命令行（编辑器 / 真机调试 / CI 直接起 godot 时）：
  `godot --path godot -- --server-url=ws://127.0.0.1:8765 --net-user=<user> --net-pass=<pass>`
  （`--net-user` + `--net-pass` 同时给出时启动后自动连接；否则点登录面板"连接"）。
- 游戏内：`T` 聚焦聊天输入框，Enter 发送，Esc 释放焦点；F5 等其余输入不变。
- 不连接服务器时与 G1 完全一致：占位地图可移动/传送，只显示"离线"状态，不报错。

## 3. 测试命令与结果

全部用 Godot 4.8 headless（经 `godot_run_headless`），脚本自行 `quit(code)`。

| 测试 | 命令（tool 参数） | 结果 |
|---|---|---|
| 纯逻辑单测 | `scene=tests/net/test_net_logic.tscn` | **333 pass / 0 fail**（信封 id 合法性、JSON 构造/解析与坏消息容错、snapshot 应用（players 不含 self、远程节点差分增删改）、move 10Hz 限速/seq 递增、重连退避状态机（假时钟+假连接，1/2/4/8/15/15s）、聊天节流 5 条/2 秒、心跳超时等） |
| 世界集成测试 | `scene=tests/net/test_net_world.tscn` | **36 pass / 0 fail**（真实 `usum_test.tscn` 世界 + 假连接：snapshot 自身定位、map_changed 定位、离线不崩、输入锁、远程层挂接） |
| 真实服务端冒烟 | `scene=tests/net/net_smoke.tscn` | **41 pass / 0 fail**：lead 在真实 Java 服务端（8765）跑过一轮；本子智能体另起随机空闲端口 52852 的临时服务端 + 临时 DB 跑过一轮，结果 `NET SMOKE SUMMARY passed=41 failed=0`。覆盖：auth/world.enter 快照、self 应用、players 不含 self/自己不是远程节点、本地移动 seq 递增且无 BAD_MOVE、第二个真实客户端上线→快照广播→远程节点出现→移动中继、聊天双向（含发送者回显）、切图 `placeholder_a→b→a` 往返（服务端 spawn 应用、旧图玩家移除、回图后对方重新可见）、断开清空远程层并隐藏横幅、全程无 error 帧 |
| G1 回归 | `scene=tests/usum/usum_world_smoke.tscn`；`scene=tests/usum/usum_transition_smoke.tscn` | 均 exit 0：9/9 pass；`SUMMARY pass=54 fail=0`（只有一条预期的未知地图 WARNING） |

### 真实服务端冒烟怎么跑

1. 起服务端（任选其一）：
   - `pwsh -File java/server/run.ps1 -Port <空闲端口> -Db <临时 db>`（`-NoBuild` 可跳过构建；若 PowerShell 执行策略禁止脚本，改用 `powershell -NoProfile -ExecutionPolicy Bypass -File ...` 或直接 `java -cp "java\server\out;java\server\lib\*" pokeworld.server.Main --host 127.0.0.1 --port <端口> --db <临时 db>`）。
   - JDK 在 `D:\DevTool\Android\Android Studio\jbr\bin\java.exe`（`java` 不一定在 PATH）。
2. 运行冒烟（客户端会用 `smoke_<ticks>_a/_b` 两个一次性账号，服务端开发模式自动注册）：
   - 普通 godot CLI：`godot --headless --path godot tests/net/net_smoke.tscn -- --server-url=ws://127.0.0.1:<端口> --smoke-timeout=10`
   - 若运行器无法把 `--` 之后的参数传给场景（本会话的 `godot_run_headless` 的 `args` 未透传，实测 argv 无参数），写 `%TEMP%\pw_net_smoke.json`：
     `{"serverUrl":"ws://127.0.0.1:<端口>","timeout":10}`（可选 `"user"/"pass"/"user2"/"pass2"`；命令行参数优先于该文件）。
3. 退出码：0 全过，1 有失败，2 服务端不可达（打印 `NET SMOKE SKIPPED`）。跑完删掉临时 DB 与 `%TEMP%\pw_net_smoke.json`。

## 4. 与服务端协议的假设（实现以此为准，服务端行为已对照 `java/server` 源码核对）

1. **`world.snapshot.players` 不含自己**：`players` 只有同图其他玩家；客户端不再自己过滤但防御性跳过 `self` id（`self.characterId`）。`self` 才是本地角色的唯一权威初始化数据。
2. **`player.move` 不回显给发送者**：服务端只转发给同图其他成员；客户端收到 `characterId == self` 的 move 会忽略。
3. **snapshot 为全量替换广播**：服务端在进入/离开/切图时给同图所有成员各发一份新的 `world.snapshot`；客户端按"不在列表即移除"做差分，因此快照是远程层集合的权威。快照里**没有** `online` 字段（`online` 为 -1 时 UI 显示"同图人数"）；`same_map` 用 `players.size() + 1`。
4. **`seq` 严格递增**：服务端要求 `seq > lastSeq` 且 `seq >= 0`，`world.enter` 时服务端重置 `lastSeq = -1`；客户端在收到 snapshot / map_changed 后把 seq 归零。服务端按速度上限（15 m/s + 0.5m 宽限，单步 ≤20m）与地图边界（x,z ∈ [-20,20]）校验，违规回 `BAD_MOVE` 且不断线；客户端 10Hz 上报（走 4 m/s、跑 6 m/s），远低于限额。
5. **聊天广播包含发送者**：`chat.message` 发给同图所有成员（含发送者），客户端因此不本地回显；限速 5 条/2 秒（超限回 `RATE_LIMITED`），文本 1..200 字符。
6. **切图**：`world.map_change {toMapId, entranceId}` 两个字段必填（服务端要求 entranceId 非空，1..64 字符）；服务端先给发送者 `world.map_changed {mapId, entranceId, spawn}`，再向旧图成员广播 snapshot、向新图成员广播 snapshot（发送者在内）。客户端收到 `world.map_changed` 即应用 `spawn` 并清远程层，随后的 snapshot 会再次对齐（不会重复发 `world.enter`）。本地 G1 传送产生的 `map_changed` 上报时 entranceId 用 `"entrance"`（服务端认不出则用默认出生点，安全兜底）。
7. **`ping`/`pong`**：`{nonce?}` 原样带回；服务端未强制也可回。心跳只用于客户端判定死连接（45s 无 pong），不参与业务。
8. **`error`**：`{code, message, refId?}`；客户端只做展示（横幅），不因此断线。

## 5. 尚未覆盖 / 遗留

- **真实 Android 设备**：本子智能体未跑（Godot Android 导出与真机 WS 连接由 G2-1/G2-2 负责；`ws://` 在 Android 上需允许明文流量，未在本轮验证）。
- **真实编辑器/GUI 双人试玩**：只有 headless 冒烟（两个真实 `NetSession`）与 lead 的真实服务端 run；没有在图形编辑器里用两个窗口点登录面板验证鼠标/键盘交互与 `T` 键聚焦手感。
- **真实断线重连**：退避状态机用假时钟/假连接单测覆盖；真实服务端在连接中途被 kill 再恢复的重连-重新登录-快照恢复链路没有在冒烟里跑（冒烟只覆盖主动断开）。心跳失败判死（45s）同样只有假连接测试。
- **他人切图/上线的即时可见性**：冒烟验证了"对方上线→己方出现远程节点"和"己方切图离开→旧图对方从自己的远程层移除"；没有专门验证"对方切图离开→己方 snapshot 移除对方"与"对方在另一张图重新出现"的完整剧本（逻辑同一路径：snapshot 全量替换）。
- **聊天 `channel`**：目前只处理 `channel == "map"`；`system`/`world` 等其他频道未做专门展示。
- **离线/重连期间的聊天与切图队列**：未连接时发送直接提示"未连接，消息未发送"，不做待发队列。
- **WSS / TLS**：仅 `ws://`；服务端若无 TLS 终止则不支持 `wss://`。
- **网络延迟/丢包下插值手感**：只做了 `snapshot` 超时（8s 连接 / 10s 握手 / 45s 心跳）和远程层 12/s 的平滑插值，未在弱网/高延迟下调参。
