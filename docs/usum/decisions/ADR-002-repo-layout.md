# ADR-002 仓库目录布局与 Godot 工程留根

- 状态：已接受（Accepted）
- 日期：2026-12-25
- 决策者：Lead / 架构（依据规划 V3.0 §7.4、§12-6）

## 背景

- Godot 工程当前位于仓库根（`project.godot` + `scenes/` + `scripts/` + `addons/godot_ai`），旧脚本与场景大量使用 `res://` 根路径。
- 曾出现一个与工程重复的 Godot 脚手架 `D:\Code\pokeworld\pokeworld-godot`（由 Godot 项目管理器在仓库内创建，内容仅 `project.godot` + `addons/godot_ai`，与主工程 `addons` 逐文件一致）。其编辑器会话仍在运行。
- 需要确定仓库根、Godot 工程根与 legacy 目录的关系。

## 决策

1. **仓库根 = `D:\Code\pokeworld` = Godot 工程根**。`project.godot` 保留在根目录，不迁到 `client/`（Phase 2 稳定后再评估）。
2. **新代码路径**（V3.0 骨架，各带 README；2026-12-25 起按语言分目录，见 ADR-004）：
   `gdscript/{usum,net,battle,ui,tests}`、`scenes/{usum,ui}`、`data/usum`、`shaders/usum`、`java/importer/`、`java/server/`、`javascript/showdown-sidecar/`、`protocol/`、`python/usum/`、`docs/usum/`、`docs/legacy/`。
3. **legacy 已于 2026-12-26 移除**：`scripts/{common,stage2,world}`、`scenes/{littleroot,stage2}`、旧 `tests/`、旧 `tools/`、`assets/littleroot`、`data/world`、`_legacy/` 已删除；旧文档保留作历史记录，`docs/legacy/README.md` 仅作索引。
4. **`java/importer/`、`java/server/` 各自独立 Gradle wrapper**，互不共享构建，避免 Android 与后端 JDK/插件版本冲突。
5. **`addons/godot_ai` 保留不动**（Godot 4.8 AI-MCP 插件，版本 4.6.2，与脚手架中版本逐文件一致）。
6. **重复脚手架 `pokeworld-godot/`**：不再使用，已临时写入 `.git/info/exclude`（不提交）。待编辑器会话关闭后删除，避免嵌套工程干扰 Godot 扫描。主工程为 `D:\Code\pokeworld`。
7. **禁止提交清单**由根 `.gitignore` 承担（ROM 扩展名、keys、提取缓存 `user/` `cache/` `python/usum/out/`、`*.ktx2` `*.bch` 等）。

## 后果

- 旧文档中的 `D:\Code\pokemworld` 路径为历史记录，实际仓库已迁至 `D:\Code\pokeworld`（旧目录保留作归档）。
- 需要 `project.godot` 变更（主场景、输入、插件、依赖）时由 Lead 合并，避免多人冲突。
- G2 若需 Android 插件，`addons/` 下新增目录，不改 `godot_ai`。

## 修订记录

| 日期 | 变更 |
|---|---|
| 2026-12-25 | 初始版本（G0）；记录仓库从 `D:\Code\pokemworld` 与旧工作区迁至 `D:\Code\pokeworld`，`config/name` 改为 `pokeworld` |
| 2026-12-25 | 按 ADR-004 调整：新代码迁入语言目录（`gdscript/`、`java/`、`python/`、`javascript/`），legacy 不动 |
| 2026-12-26 | 按负责人指示删除 Godot 中的丰缘 legacy 代码/场景/素材/测试/工具/数据；`run/main_scene` 改为 `res://scenes/usum/usum_test.tscn` |
