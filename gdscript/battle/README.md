# gdscript/battle — 战斗表现与事件队列（G3，Client-Net 主写）

归属：Client-Net（与 Battle 协作）。G3 交付：

- `battle.start` / `battle.event` / `battle.end` 的客户端状态机与事件队列播放。
- 战斗 UI（血条、技能按钮、精灵球、逃跑）可先用占位 UI（规划默认：接受占位战斗 UI 再替换 3D 场景）。
- 断线重连后的战斗状态恢复（依赖服务端 `battle_sessions`）。
- 规则/伤害由服务端 + Showdown sidecar 计算，客户端不计算结果。

`battle.event` 的 `event` 负载由 G3 的 `javascript/showdown-sidecar/` + `docs/usum/battle/` 定义并回写 `protocol/v1/schema.json`（只增字段，不破 v1）。
