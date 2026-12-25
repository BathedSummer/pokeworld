# ADR-004 按编程语言分目录（代码目录规则）

- 状态：已接受（Accepted）
- 日期：2026-12-25
- 决策者：Lead / 架构（依据项目负责人指示："之后根据编程语言不同，代码分别保存到不同的子目录下"）

## 背景

- V3.0 初期骨架按"功能域"混排（`scripts/`、`server/`、`showdown-sidecar/`、`tools/usum/`、`importer-java/` 各自独立），同一语言的代码散落在多个顶层目录，不利于按语言组织、构建与分工。
- Godot 工程根 = 仓库根（`project.godot` 在根目录），GDScript 代码与场景、数据、legacy 代码混在同一层。
- legacy 代码（旧丰缘 M1 / Stage 2）已冻结，路径被历史文档与测试引用，不应搬迁。

## 决策

1. **自 2026-12-25 起，新代码按编程语言放入顶层语言目录**：

   | 语言 | 目录 | 内容 |
   |---|---|---|
   | GDScript | `gdscript/` | `usum/`（G1 世界）、`net/`（G2）、`battle/`（G3）、`ui/`（G2/G3）、`tests/`（Godot 冒烟/集成测试） |
   | Java | `java/` | `importer/`（G1/G2 导入器）、`server/`（G2 服务端） |
   | Python | `python/` | `usum/`（探针、格式研究、转换 spike） |
   | JavaScript / Node.js | `javascript/` | `showdown-sidecar/`（G3） |

2. **非代码资源不进语言目录**：`scenes/`（Godot 场景）、`shaders/`（GDShader）、`data/`、`assets/`、`protocol/`、`docs/`、`addons/` 保持独立顶层目录。`scenes/usum/usum_test.tscn` 仍在 `scenes/usum/`，其 `ext_resource` 指向 `res://gdscript/usum/...`。

3. **legacy 冻结不搬**：`scripts/{common,stage2,world}`、旧 `tests/`（根级测试文件）、`tools/{assets,littleroot,world}`、`scenes/{littleroot,stage2}`、`_legacy/` 原位保留；`scripts/`、`tests/`、`tools/` 顶层目录因此仍存在，但只属于 legacy。新代码不得再放入这些目录。

4. **`res://` 路径随搬迁更新**：`scripts/usum/` → `gdscript/usum/`、`tests/usum/` → `gdscript/tests/`；`.gd` 的 `preload("res://...")`、`.tscn` 的 `ext_resource path`、`.gitignore`（`python/usum/out/`、`gdscript/tests/out/`、`java/importer/**/build/`、`java/server/build/`）同步更新。

5. **技能/文档路径同步**：`docs/`、`README.md`、`CHANGELOG.md`、各目录 README 中的旧路径引用同步更新（历史文档 `docs/m1-*.md`、`docs/stage2-*.md` 等 legacy 文档中的 `res://scripts/...` 属于历史记录，不改）。

## 后果

- 新分工的写入范围（`docs/usum/team.md`）已改为：Client-World/Client-Net/QA → `gdscript/`；Importer/World-Convert/Server → `java/`、`python/`；Battle → `javascript/showdown-sidecar/`。
- Godot 工程根仍在仓库根，`project.godot` 不变；`main_scene` 仍是 legacy `res://scenes/main.tscn`（G1 稳定后再切）。
- 新增语言（如 TypeScript、Kotlin）按同一规则新建顶层语言目录，不混入已有语言目录。
- 旧提交中的路径引用为历史记录，不回溯修改。

## 修订记录

| 日期 | 变更 |
|---|---|
| 2026-12-25 | 初始版本；`importer-java/` → `java/importer/`、`server/` → `java/server/`、`tools/usum/` → `python/usum/`、`scripts/{usum,net,battle,ui}` → `gdscript/`、`tests/usum/` → `gdscript/tests/`、`showdown-sidecar/` → `javascript/showdown-sidecar/` |
