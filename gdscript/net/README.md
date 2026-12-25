# gdscript/net — WebSocket 客户端与消息编解码（G2，Client-Net 主写）

归属：Client-Net。G1 不实现网络。G2 交付：

- `WebSocketPeer` 连接/重连/心跳（`ping`/`pong`），连接状态与错误 UI 信号。
- 消息编解码：严格遵守 `protocol/v1/schema.json`；信封 `{v,id,type,payload}`；未知字段忽略、未知 `type` 记警告。
- 消息轮询：`auth.login` / `auth.ok`、`world.enter` / `world.snapshot`、`player.move`、`world.map_change` / `world.map_changed`、`chat.send` / `chat.message`、`battle.*`、`error`。
- 玩家位置上报（客户端权威移动意图 + 服务端速度/边界校验 + 广播，不做逐帧物理仿真）；他人位置插值。
- 本地只保存 token 与设置，不保存权威存档。

依赖：G2-2 服务端最小房间、协议 v1（`protocol/README.md`）。不改 USUM 世界加载脚本（`gdscript/usum/`），通过信号/接口交互。
