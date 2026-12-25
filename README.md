# PokemonWorld V3.0 · USUM / 阿罗拉 2.5D 宝可梦（个人局域网项目）

> 当前阶段：**G3.7 可玩闭环完成（未发布）：好奥乐市 ↔ 1 号道路、联网草丛遇敌、可交互设施；等待下一步指示**
> 唯一执行规划：[docs/project-plan-v3.md](docs/project-plan-v3.md)（V3.0.1，2026-12-26）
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
| G3.6 / Phase 3.6 | 好奥乐市程序化 3D 街区（地形起伏 / 道路 / 房屋 / 树木，默认主场景） | 未发布 | ✅ 完成（feature/g36-heahea-city） |
| G3.7 / Phase 3.7 | 好奥乐市 ↔ 1 号道路可玩闭环（野外草地、遇敌、设施交互、服务端地图） | 未发布 | ✅ 完成（feature/g37-town-route） |

发布规则：**每个大阶段结束时才推送一次**到 GitHub `BathedSummer/pokeworld`，并附带 `CHANGELOG.md` 大版本修改说明与 `v3.x.0` tag。阶段内只做本地提交，不推远程。

## 仓库结构（按编程语言分目录）

> 自 2026-12-25 起，**新代码按编程语言分目录**：GDScript → `gdscript/`，Java → `java/`，Python → `python/`，JavaScript/Node → `javascript/`。Godot 工程根仍是仓库根（`project.godot` 在根目录）。详见 [ADR-004](docs/usum/decisions/ADR-004-language-directories.md)。
> 2026-12-26：旧丰缘 legacy 的 Godot 代码、场景、素材、测试、工具与数据已删除；`project.godot` 的 `run/main_scene` 为 `res://scenes/usum/usum_test.tscn`。历史文档仅作记录，旧路径不再可运行。

```text
D:\Code\pokeworld-new\                 ← 仓库根 = Godot 工程根（不迁 client/）
  project.godot                     Godot 4.8 主工程（main_scene = usum_test.tscn）
  icon.svg                         项目图标
  addons/                           godot_ai（Godot 4.8 AI-MCP 插件，不改）
  android/plugins/                  G2 Android SAF 插件（AAR + .gdap）
  gdscript/                         GDScript 代码
    usum/                           [G1] USUM 地图加载、缓存读取、世界元数据
                                    [G3.6] usum_heahea_city.gd 程序化好奥乐市街区（地形/道路/房屋/植被）
                                    [G3.7] usum_route_1.gd 1 号道路原型（丘陵/高草/岩石/路牌/城市入口）
    net/                            [G2] WebSocket 客户端、消息编解码
    android/                        [G2] Android SAF 包装脚本
    assets/                         [G3.5] 本地素材读取（不入库素材本体）
    battle/                         [G3/G3.5] 战斗状态机、UI、3D 舞台与事件队列
    ui/                             [G2/G3] 登录 / 导入 / 战斗 / HUD
    tests/                          [G1/G2/G3] 冒烟、集成与战斗测试
  java/                             Java 代码
    importer/                       [G1/G2] 多模块导入器（usum-core / cli / android）
    server/                         [G2/G3] 服务端（WebSocket + SQLite + 战斗编排）
  javascript/                       JavaScript / Node.js 代码
    showdown-sidecar/               [G3] Showdown Gen7 规则适配
  python/                           Python 代码
    usum/                           探针、格式研究、一次性转换 spike
  scenes/                           Godot 场景资源（数据，非代码）
    usum/                           [G1] usum_test.tscn（当前主场景）
    ui/                             [G2/G3]
  data/usum/                        [G1/G3] 映射表、内容表（不含 ROM 原始素材）
  shaders/usum/                     [G1] USUM 专用着色器（GDShader）
  protocol/                         [G0] 协议 v1 JSON Schema、样例、变更规则
  docs/
    usum/                           方案、ADR、环境、团队、QA 报告
    legacy/                         legacy 文档索引（历史记录）
```

## 快速开始

引擎：`D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`（Godot 4.8.stable）。
**注意**：启动 Godot 一律通过本会话的 `godot_*` 工具（`godot_run_project` / `godot_run_headless`），不要从 shell 直接跑 `godot --headless`（会因用户目录写入被沙箱拦截而 signal 11 崩溃）。

```powershell
# 编辑器打开（项目根 D:\Code\pokeworld-new）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64.exe' --editor --path 'D:\Code\pokeworld-new'

# 编辑器/主场景直接运行（D3D12 / Mobile 渲染）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --path 'D:\Code\pokeworld-new'

# 无头冒烟：主场景 30 帧
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokeworld-new' --quit-after 30
```

`godot_run_headless` 等价调用示例：`project_path = D:\Code\pokeworld-new`，`scene = res://scenes/usum/usum_test.tscn`，`quit_after = 30`。

当前主场景就是 `res://scenes/usum/usum_test.tscn`（WASD/方向键移动，Shift 冲刺，滚轮缩放，E 交互，T 聊天；1 号道路高草联网后触发遇敌，B 键仍可直接请求战斗）。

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
- 3D 战斗舞台：`gdscript/battle/battle_stage_3d.gd`
- 玩家外观：只从 `POKEWORLD_PLAYER_MODEL` / `user://usum/local-assets.json` 的 `playerModel` / `user://usum/player-model.glb` 加载自定义 GLB；不自动使用 USUM 主角模型，缺省为胶囊占位（`gdscript/usum/usum_player.gd`）
- 素材根默认 `D:/Pokemon.onl/usum-local`，可用环境变量 `POKEWORLD_LOCAL_ASSETS` 或 `user://usum/local-assets.json` 覆盖；缺素材时自动回退胶囊占位
- 本地验证：`res://gdscript/tests/battle/test_local_assets.tscn`；QA 记录 [`docs/usum/qa/g3-local-assets.md`](docs/usum/qa/g3-local-assets.md)
- 本机独立查看器（仓库外）：`D:\Pokemon.onl\usum-local\godot-viewer`；本地解析/转换产物均在 `D:\Pokemon.onl\usum-local`
- **硬规则不变**：ROM、keys、提取的模型/贴图/文本/音频、截图均不提交 git

### G3.6 入口（好奥乐市街区原型）

- 程序化场景：`gdscript/usum/usum_heahea_city.gd`（内置 `heahea_city`，不依赖 ROM 或缓存；丘陵/海岸地形、主干道与支路、广场喷泉、9 栋民居/商店/宝可梦中心、树木与路灯、码头）
- 地图注册：`gdscript/usum/usum_placeholder_maps.gd` 将 `heahea_city` 与占位地图一起分发；`usum_world.gd` 的 `start_map_id` 选图
- 默认主场景：`res://scenes/usum/usum_test.tscn`（`project.godot` 的 `run/main_scene`），根节点 `start_map_id = "heahea_city"`，出生点位于广场南侧主街
- 简单冒烟：`res://gdscript/tests/heahea_city_smoke.tscn`（地图选择、地标节点、地形起伏、出生落地、短距离行走）
- 说明：当前为低精度程序化几何，房屋/树木/道路不做精细模型；城市已有导游、宝可梦中心（E 治疗）、商店、路牌与入口标记（G3.7 接入）

### G3.7 入口（好奥乐市 ↔ 1 号道路可玩闭环）

- 野外场景：`gdscript/usum/usum_route_1.gd`（内置 `route_1`，丘陵起伏、4 个高草区、树木/岩石/路牌、东侧水域、返回城市入口）
- 双向传送：城市北口 `to_route_1` ↔ 道路南口 `to_heahea_city`；`gdscript/usum/usum_placeholder_maps.gd` 统一注册，`usum_world.gd` 负责预加载与过图
- 城市设施：宝可梦中心（E 治疗并计数）、商店/导游/路牌（E 交互显示对话）；草丛触发请求战斗（离线提示连接服务器）
- 服务端：`Maps.java` 增加 `heahea_city` / `route_1` 与入口出生点；`BattleRules.java` 的 `route_1` 遇敌为 `pikipek`（tackle / growl / quickattack）
- 简单冒烟：`res://gdscript/tests/heahea_city_smoke.tscn`（15 项）、`res://gdscript/tests/route_1_smoke.tscn`（13 项）
- 实现说明与已知边界：[docs/usum/qa/g3.7-town-route.md](docs/usum/qa/g3.7-town-route.md)

## 文档索引

- [docs/project-plan-v3.md](docs/project-plan-v3.md) — V3.0.1 项目规划（唯一执行版）
- [docs/usum/README.md](docs/usum/README.md) — USUM 文档总索引
- [docs/usum/environment.md](docs/usum/environment.md) — 本机环境基线（已确认 / 缺口）
- [docs/usum/team.md](docs/usum/team.md) — 角色、所有权、G1 分工、工作规则
- [docs/usum/qa/g0-baseline.md](docs/usum/qa/g0-baseline.md) — G0 验收证据
- [docs/usum/android-saf.md](docs/usum/android-saf.md) — Android SAF 导入插件与无 Gradle 构建
- [docs/usum/qa/g2-server.md](docs/usum/qa/g2-server.md) · [docs/usum/qa/g2-client.md](docs/usum/qa/g2-client.md) · [docs/usum/qa/g2-android.md](docs/usum/qa/g2-android.md) — G2 分项 QA
- [docs/usum/qa/g3-server.md](docs/usum/qa/g3-server.md) · [docs/usum/qa/g3-client.md](docs/usum/qa/g3-client.md) — G3 分项 QA
- [docs/usum/qa/g3-local-assets.md](docs/usum/qa/g3-local-assets.md) — G3.5 本地素材解析与 Godot 验证
- [docs/usum/qa/g3.7-town-route.md](docs/usum/qa/g3.7-town-route.md) — G3.7 好奥乐市 ↔ 1 号道路可玩闭环
- [docs/usum/battle/sidecar-protocol.md](docs/usum/battle/sidecar-protocol.md) — 服务端 ↔ Showdown sidecar 协议与事件归一化约定
- `docs/usum/decisions/` — ADR-001 范围 / ADR-002 目录 / ADR-003 协议与缓存版本
- [protocol/README.md](protocol/README.md) — 协议 v1（信封、消息、版本规则、样例）
- legacy 文档（历史记录，旧路径不可运行）：`docs/m1-*.md`、`docs/stage2-*.md`、`docs/world-tools.md`、`docs/littleroot-*.md`（索引见 [docs/legacy/README.md](docs/legacy/README.md)）
- 证据：`docs/usum/evidence/`（inventory）、`docs/evidence/`（legacy QA 日志）、`docs/screenshots/`（legacy 截图）

## 角色、素材与动画约束（2026-12-26 追加）

- **角色形象**：角色外观可自定义；**不使用 USUM 主角形象**（不导入、不展示、不复刻官方主角外观）。
- **素材来源**：精灵图像、音效、UI 名称与文本可以使用其他世代的贴图、语音或 mod 资源，**不要求全部来自 USUM**；地图/场景仍以本机 USUM CCI 导入为默认来源。其他来源同样禁止把 ROM、官方提取物或 mod 原始素材提交进仓库。
- **动画限制**：人物、精灵等需要**骨骼动画**的表现（3D 绑定、蒙皮、骨骼、3D 角色动画）**全部暂时不做**；后期统一用 **2D 像素 + 8 方向动画**解决。当前 3D 静态模型仅用于本地验证/占位。

完整条款见 [docs/project-plan-v3.md](docs/project-plan-v3.md) 第 2.4 节。

## 禁止提交（硬规则）

`*.cci` `*.3ds` `*.cia` `*.xci` `*.nca` `*.nro` `*.nso` `*.gba` `*.nds` `*.rom` `*.sav`
`*.keys` `boot9.bin`，以及任何从 ROM 提取的模型 / 贴图 / 文本 / 音频（`*.bch` `*.bflim` `*.bclim` `*.ktx2` 等）。
提取缓存只存在于**用户本机** `user://usum/`（Android 为 App 私有存储）；缓存可删除重建。
提交前检查：`git status --short` 与 `git diff --cached --name-only`（对照 `.gitignore`）。

## 协作约定

- 角色与所有权：[docs/usum/team.md](docs/usum/team.md)（Lead / Client-World / Client-Net / Importer / World-Convert / Server / Battle / QA）
- 工作规则：文档先行、先契约后并行、小步合并、不跨所有权改文件、实现者不自批、证据优先、不污染仓库、不删旧成果（经负责人确认的 legacy 归档除外，历史保留在 git）。
- 共享文件（`project.godot`、`protocol/`、`docs/project-plan-v3.md`、依赖版本）由 Lead 合并。

## 旧工程说明

旧丰缘单机原型（M1 未白镇 / Stage 2）的 Godot 代码、场景、素材、测试、工具与数据已于 2026-12-26 从当前工程删除；只保留历史文档与 git 历史（分支 `legacy/hoenn-v2.1`、tag `legacy-hoenn-v2.1`、基线提交 `2fac968`）。旧路径在 README 与 `docs/` 中仅作历史记录，不能再从当前工程运行。旧工作区 `D:\Code\pokemworld`（无 git）保留作归档。
