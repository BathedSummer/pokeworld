# gdscript/ui — 登录 / 导入 / 战斗 / HUD（G2/G3，Client-Net 主写）

归属：Client-Net。G2/G3 交付：

- 登录界面与凭据输入（`auth.login` / `auth.ok`，`error` 可展示消息）。
- 本地缓存状态/导入进度与「清理缓存」入口（Android SAF 导入由 `java/importer/android` 提供；PC 文件对话框）。
- 地图 HUD、聊天输入与消息列表（`chat.send` / `chat.message`）、其他玩家名条。
- 战斗 UI 占位版（G3）。
- 错误提示：协议错误码（`BAD_MESSAGE`、`RATE_LIMITED`、服务器不可用/重连中）映射为可读中文提示，不崩溃。

约束：不做 HTML 渲染（事件/聊天文本按纯文本显示）；USUM 2.5D 世界脚本在 `gdscript/usum/`（Client-World），本目录不与世界加载混写。
