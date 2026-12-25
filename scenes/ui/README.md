# scenes/ui — 登录 / 导入 / 战斗 UI 场景（G2/G3，Client-Net 主写）

G2/G3 才使用。G1 允许存在空目录 + 本 README。计划场景（名称在 G2 开工前定稿，可增）：

- `login.tscn`：账号/密码、连接服务器、错误提示。
- `import_cache.tscn`：CCI 选择（PC 文件对话框 / Android SAF）、导入进度、清理缓存。
- `battle.tscn`：战斗占位 UI（血条、技能、精灵球、逃跑、事件日志）。
- `hud/`：聊天、玩家列表、连接状态。

不硬编码资源路径；不放入任何 ROM 提取素材。
