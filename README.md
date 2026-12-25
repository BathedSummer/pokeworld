# PokemonWorld V3.0 · USUM / 阿罗拉 2.5D 宝可梦（个人局域网项目）

> 当前阶段：**G3.5 完成（v3.4.0）：本地官方素材接入 + 3D 战斗舞台 · 下一阶段 G4 待规划**
> 唯一执行规划：[docs/project-plan-v3.md](docs/project-plan-v3.md)（V3.0，2026-12-25）
> 主方案：[docs/usum/implementation-plan-A.md](docs/usum/implementation-plan-A.md)

Godot 4.8 + GDScript 客户端 + Java 导入器/服务端 + Node.js Showdown Gen7 sidecar。
首版目标：**PC 单地图 2.5D 原型（G1）→ Android + 局域网联机（G2）→ 1v1 野生 PvE 战斗（G3）**。
内容源为 `究极之日`（USUM）本地 CCI，**仓库内不提交任何 ROM、keys 或官方提取素材**（见「禁止提交」）。

## 阶段与发布节奏

| 阶段 | 内容 | 发布版本 | 状态 |
|---|---|---|---|
| G0 / Phase 0 | 冻结旧工程、建立新结构、总纲与契约文档 | `v3.0.0` | ✅ 完成 |
| G1 / Phase 1 | PC 单地图 2.5D 原型（导入器核心 + BG 转换 + 2.5D 场景） | `v3.1.0` | ✅ 完成 |
| G2 / Phase 2 | Android SAF 导入 + Java 权威服务端 + Godot 局域网联机客户端 | `v3.2.0` | ✅ 完成 |
| G3 / Phase 3 | PvE 战斗闭环（Showdown Gen7） | `v3.3.0` | ✅ 完成 |
| G3.5 / Phase 3.5 | 本地官方素材接入正式工程 + 战斗 3D 可视化（素材不入库） | `v3.4.0` | ✅ 完成 |

发布规则：**每个大阶段结束时才推送一次**到 GitHub `BathedSummer/pokeworld`，并附带 `CHANGELOG.md` 大版本修改说明与 `v3.x.0` tag。阶段内只做本地提交，不推远程。

## 仓库结构（按编程语言分目录）

> 自 2026-12-25 起，**新代码按编程语言分目录**：GDScript → `gdscript/`，Java → `java/`，Python → `python/`，JavaScript/Node → `javascript/`。Godot 工程根仍是仓库根（`project.godot` 在根目录）。详见 [ADR-004](docs/usum/decisions/ADR-004-language-directories.md)。
> legacy 代码（`scripts/{common,stage2,world}`、旧 `tests/`、`tools/`）冻结原位保留，不参与新目录规则。

```text
D:\Code\pokeworld\                 ← 仓库根 = Godot 工程根（不迁 client/）
  project.godot                     Godot 4.8 主工程（保留 addons/godot_ai 与 M1 主场景）
  addons/                           godot_ai（Godot 4.8 AI-MCP 插件，不改）
  gdscript/                         GDScript 代码
    usum/                           [G1] USUM 地图加载、缓存读取、世界元数据
    net/                            [G2] WebSocket 客户端、消息编解码
    assets/                         [G3.5] 本地官方素材读取（不入库素材本体）
    battle/                         [G3/G3.5] 战斗状态机、UI、3D 舞台与事件队列
    ui/                             [G2/G3] 登录 / 导入 / 战斗 / HUD
    tests/                          [G1] 合成向量、Godot 冒烟、集成测试
  java/                             Java 代码
    importer/                       [G1/G2] 多模块导入器（usum-core / cli / android）
    server/                         [G2] 服务端（WebSocket + SQLite）
  javascript/                       JavaScript / Node.js 代码
    showdown-sidecar/               [G3] Showdown Gen7 规则适配
  python/                           Python 代码
    usum/                           探针、格式研究、一次性转换 spike
  scenes/                           Godot 场景资源（数据，非代码）
    usum/                           [G1] usum_test.tscn 及后续正式入口
    ui/                             [G2/G3]
    littleroot/, stage2/            legacy（冻结）
  data/usum/                        [G1] 映射表、内容表（不含 ROM 原始素材）
  shaders/usum/                     [G1] USUM 专用着色器（GDShader）
  protocol/                         [G0] 协议 v1 JSON Schema、样例、变更规则
  scripts/                          legacy GDScript（common/, stage2/, world/ 冻结）
  tests/                            legacy 测试（冻结）
  tools/                            legacy 工具（assets/, littleroot/, world/ 冻结）
  docs/
    usum/                           方案、ADR、环境、团队、QA 报告
    legacy/                         legacy 文档索引
  _legacy/                          旧文件隔离区
```

## 快速开始

引擎：`D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`（Godot 4.8.stable）。
**注意**：启动 Godot 一律通过本会话的 `godot_*` 工具（`godot_run_project` / `godot_run_headless`），不要从 shell 直接跑 `godot --headless`（会因用户目录写入被沙箱拦截而 signal 11 崩溃）。

```powershell
# 编辑器打开（项目根 D:\Code\pokeworld）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64.exe' --editor --path 'D:\Code\pokeworld'

# 编辑器/主场景直接运行（D3D12 / Mobile 渲染）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --path 'D:\Code\pokeworld'

# 无头冒烟：主场景 30 帧
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokeworld' --quit-after 30
```

`godot_run_headless` 等价调用示例：`project_path = D:\Code\pokeworld`，`scene = tests/m1_smoke.tscn`。

### legacy 回归测试（旧丰缘 M1，只用于回归）

| 套件 | 入口 | 结果（G0 基线） |
|---|---|---|
| 通用世界工具 | `res://tests/world_tools_smoke.tscn`（14 项） | PASS 14/14 |
| M1 基线 + 集成 | `res://tests/m1_smoke.tscn`（49 项） | 48/49，已知失败 1 项（见 QA 基线） |
| 未白镇物理探索 | `res://tests/littleroot_smoke.tscn`（35 项） | PASS 35/35 |

命令：`godot_run_headless(project_path="D:\\Code\\pokeworld", scene="tests/m1_smoke.tscn")`。

### G1 入口

- 导入器：`java/importer/`（`build.ps1 -Task build|test`，见 `java/importer/README.md`）
- 世界转换：`python/usum/wc_convert.py`（`uv run python python/usum/wc_convert.py ...`，见 `python/usum/README.md`）
- 场景：`res://scenes/usum/usum_test.tscn`（脚本 `res://gdscript/usum/usum_world.gd`）
- 冒烟：`res://gdscript/tests/usum_world_smoke.tscn`、`res://gdscript/tests/usum_transition_smoke.tscn`、`res://gdscript/tests/usum_cache_smoke.tscn`（真实缓存联调 + 60 s 行走，无缓存 SKIP）
- G1 验收汇总：`docs/usum/qa/g1-acceptance.md`
- 协议：`protocol/v1/schema.json`
- 缓存目录：`user://usum/maps/<mapId>/`（见 `gdscript/usum/usum_map_loader.gd`）

### G2 入口

- Android SAF 插件：`android/plugins/pokeworld-saf-import.aar` + `.gdap`；包装脚本 `gdscript/android/usum_saf_import.gd`；插件源码 `java/importer/android/`（说明见 `docs/usum/android-saf.md`）
- Java 服务端：`java/server/`（`build.ps1` / `test.ps1` / `run.ps1`，默认 `0.0.0.0:8765`，见 `java/server/README.md`）
- 联机客户端：`gdscript/net/`（`net_session.gd` / `net_controller.gd` / `net_ui.gd` 等）；世界挂接在 `gdscript/usum/usum_world.gd`
- 客户端冒烟：`res://gdscript/tests/net/test_net_logic.tscn`、`res://gdscript/tests/net/test_net_world.tscn`、`res://gdscript/tests/net/net_smoke.tscn`（真实服务端，需先启动 `java/server`）
- Android 包装自检：`res://gdscript/android/usum_saf_import_selftest.gd`
- G2 验收记录：`docs/usum/qa/g2-android.md`、`docs/usum/qa/g2-server.md`、`docs/usum/qa/g2-client.md`

### G3 入口

- Showdown sidecar：`javascript/showdown-sidecar/`（`npm install` 后 `npm test`；由服务端自动拉起）
- Java 战斗编排：`java/server/` 的 `BattleManager` / `BattleRules` / `SidecarProcess`；启动与测试同上
- Godot 战斗 UI/状态机：`gdscript/battle/`（`battle_state.gd` / `battle_controller.gd` / `battle_ui.gd`）；世界挂接在 `gdscript/usum/usum_world.gd`
- 客户端冒烟：`res://gdscript/tests/battle/test_battle_logic.gd`、`test_battle_ui.tscn`、`test_battle_world.tscn`、`test_battle_e2e.tscn`（真实服务端，可选）
- 战斗契约与 QA：`docs/usum/battle/`、`docs/usum/qa/g3-server.md`、`docs/usum/qa/g3-client.md`

### G3.5 入口（本地素材，不入库）

- 素材读取：`gdscript/assets/local_assets.gd`；约定与映射见 [`gdscript/assets/README.md`](gdscript/assets/README.md)
- 3D 战斗舞台：`gdscript/battle/battle_stage_3d.gd`；玩家外观替换：`gdscript/usum/usum_player.gd`
- 素材根默认 `D:/Pokemon.onl/usum-local`，可用环境变量 `POKEWORLD_LOCAL_ASSETS` 或 `user://usum/local-assets.json` 覆盖；缺素材时自动回退胶囊占位
- 本地验证：`res://gdscript/tests/battle/test_local_assets.tscn`；QA 记录 [`docs/usum/qa/g3-local-assets.md`](docs/usum/qa/g3-local-assets.md)
- 本机独立查看器（仓库外）：`D:\Pokemon.onl\usum-local\godot-viewer`；本地解析/转换产物均在 `D:\Pokemon.onl\usum-local`
- **硬规则不变**：ROM、keys、提取的模型/贴图/文本/音频、截图均不提交 git

## 文档索引

- [docs/project-plan-v3.md](docs/project-plan-v3.md) — V3.0 项目规划（唯一执行版）
- [docs/usum/README.md](docs/usum/README.md) — USUM 文档总索引
- [docs/usum/environment.md](docs/usum/environment.md) — 本机环境基线（已确认 / 缺口）
- [docs/usum/team.md](docs/usum/team.md) — 角色、所有权、G1 分工、工作规则
- [docs/usum/qa/g0-baseline.md](docs/usum/qa/g0-baseline.md) — G0 验收证据
- [docs/usum/android-saf.md](docs/usum/android-saf.md) — Android SAF 导入插件与无 Gradle 构建
- [docs/usum/qa/g2-server.md](docs/usum/qa/g2-server.md) · [docs/usum/qa/g2-client.md](docs/usum/qa/g2-client.md) · [docs/usum/qa/g2-android.md](docs/usum/qa/g2-android.md) — G2 分项 QA
- [docs/usum/qa/g3-server.md](docs/usum/qa/g3-server.md) · [docs/usum/qa/g3-client.md](docs/usum/qa/g3-client.md) — G3 分项 QA
- [docs/usum/qa/g3-local-assets.md](docs/usum/qa/g3-local-assets.md) — G3.5 本地素材解析与 Godot 验证
- [docs/usum/battle/sidecar-protocol.md](docs/usum/battle/sidecar-protocol.md) — 服务端 ↔ Showdown sidecar 协议与事件归一化约定
- `docs/usum/decisions/` — ADR-001 范围 / ADR-002 目录 / ADR-003 协议与缓存版本
- [protocol/README.md](protocol/README.md) — 协议 v1（信封、消息、版本规则、样例）
- legacy 文档：`docs/m1-*.md`、`docs/stage2-*.md`、`docs/world-tools.md`、`docs/littleroot-*.md`（索引见 [docs/legacy/README.md](docs/legacy/README.md)）
- 证据：`docs/usum/evidence/`（inventory）、`docs/evidence/`（legacy QA 日志）、`docs/screenshots/`（legacy 截图）

## 操作（legacy M1，保留）

WASD / 方向键移动，Shift 奔跑。主场景 `res://scenes/main.tscn` 加载未白镇。
详见 `docs/m1-architecture.md`。

## 禁止提交（硬规则）

`*.cci` `*.3ds` `*.cia` `*.xci` `*.nca` `*.nro` `*.nso` `*.gba` `*.nds` `*.rom` `*.sav`
`*.keys` `boot9.bin`，以及任何从 ROM 提取的模型 / 贴图 / 文本 / 音频（`*.bch` `*.bflim` `*.bclim` `*.ktx2` 等）。
提取缓存只存在于**用户本机** `user://usum/`（Android 为 App 私有存储）；缓存可删除重建。
提交前检查：`git status --short` 与 `git diff --cached --name-only`（对照 `.gitignore`）。

## 协作约定

- 角色与所有权：[docs/usum/team.md](docs/usum/team.md)（Lead / Client-World / Client-Net / Importer / World-Convert / Server / Battle / QA）
- 工作规则：文档先行、先契约后并行、小步合并、不跨所有权改文件、实现者不自批、证据优先、不污染仓库、不删旧成果。
- 共享文件（`project.godot`、`protocol/`、`docs/project-plan-v3.md`、依赖版本）由 Lead 合并。

## 旧工程说明

旧丰缘单机原型（M1 未白镇 / Stage 2）已冻结为 git 分支 `legacy/hoenn-v2.1` 与 tag `legacy-hoenn-v2.1`，基线提交 `2fac968`。
其文档与代码保持原位，不再演进；仅复用 `scripts/common/world/` 等已测模块。未白镇主场景 `main.tscn` 仍可运行，作为回归资产。
旧工作区 `D:\Code\pokemworld`（无 git）保留作归档；本仓库位于 `D:\Code\pokeworld`。
