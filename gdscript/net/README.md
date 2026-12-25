# gdscript/net — WebSocket 客户端与消息编解码（G2，Client-Net）

已实现 G2 局域网联机客户端（G1 不实现网络）：

- `net_protocol.gd`：信封 `{v,id,type,payload}` 构造/解析与 JSON 容错。
- `net_ws_transport.gd`：`WebSocketPeer` 连接/轮询/发送/关闭封装。
- `net_session.gd`：认证、快照、10 Hz 移动上报、聊天节流、指数退避重连（1/2/4/8/15 s）、ping-pong 心跳与超时。
- `net_remote_players.gd`：远程玩家胶囊 + Label3D 中文名牌，差异更新与插值。
- `net_ui.gd`：代码创建的登录面板、聊天面板、重连/错误横幅。
- `net_controller.gd`：世界接入层、命令行参数解析、远程玩家/UI 接线、聊天输入时锁定移动。

世界挂接在 `gdscript/usum/usum_world.gd`：`_setup_net()`、`_sync_net_input_lock()`、`apply_net_self_snapshot()`、`apply_net_map_changed()`、`_apply_net_pose()`；G1 的移动/地图逻辑保持不变。

- 登录默认 `ws://127.0.0.1:8765`；`T` 聚焦聊天。
- 启动参数：`--server-url=ws://... --net-user=<user> --net-pass=<pass>`。
- 协议：`protocol/v1/schema.json`（`auth.login`/`auth.ok`、`world.enter`/`world.snapshot`、`player.move`、`world.map_change`/`world.map_changed`、`chat.send`/`chat.message`、`ping`/`pong`、`error`；`battle.action` 当前由服务端返回 `NOT_SUPPORTED`）。
- 测试：`res://gdscript/tests/net/test_net_logic.tscn`（333/0）、`test_net_world.tscn`（36/0）、`net_smoke.tscn`（真实服务端，41/0）。
- 详细记录：`docs/usum/qa/g2-client.md`，服务端：`java/server/README.md`。
