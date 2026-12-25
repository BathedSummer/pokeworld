# PokemonWorld V3 — USUM / 阿罗拉 2.5D 宝可梦（个人局域网项目）

> 当前阶段：**G1 / Phase 1 完成 · v3.1.0（PC 单地图 2.5D 原型）**
> 唯一执行规划：[docs/project-plan/PokeonWorld_项目规划.md](docs/project-plan/PokeonWorld_项目规划.md)（V3.0，2026-12-25）
> 主方案：[docs/usum/implementation-plan-A.md](docs/usum/implementation-plan-A.md)
> 发布记录：[CHANGELOG.md](CHANGELOG.md)

Godot 4.8 + GDScript 客户端 + Java 导入器/服务端 + Node.js Showdown Gen7 sidecar。

**仓库不提交任何 ROM、keys 或从 ROM 提取的官方素材**；缓存只存在于用户本机 `user://usum/`。

## 阶段与版本

| 阶段 | 内容 | 发布版本 | 状态 |
|---|---|---|---|
| G0 | 冻结旧工程、新结构、总纲与契约 | `v3.0.0` | ✅ 完成（旧仓库历史） |
| G1 | PC 单地图 2.5D 原型（导入器 + BG 转换 + 2.5D 场景/转场） | `v3.1.0` | ✅ 完成 |
| G2 | Android + 局域网联机 | `v3.2.0` | ⏳ 下一步 |
| G3 | 1v1 野生 PvE 战斗闭环（Showdown Gen7） | `v3.3.0` | 未开始 |

## 按编程语言分目录

```text
pokeworld/
├─ godot/                        # GDScript —— Godot 4.8 客户端工程根（用编辑器打开此目录）
│  ├─ project.godot
│  ├─ scripts/usum/              # 地图加载、相机、玩家、转场、遮挡、占位地图
│  ├─ scenes/usum/usum_test.tscn # G1 2.5D 入口场景
│  └─ tests/usum/                # 无头冒烟测试（54 项 × 2）
├─ java/
│  ├─ importer/                  # Java 17 导入器：NCSD/NCCH/RomFS/GARC/LZ11 + CLI + 测试
│  └─ server/                    # Java 服务端（G2 骨架）
├─ python/tools/usum/            # Python 世界转换工具（BG/PC/CM → GLB）、探针与校验
├─ javascript/showdown-sidecar/  # Node.js Showdown Gen7 规则适配（G3 骨架）
├─ protocol/                     # 协议 v1 JSON Schema / 样例 / 变更规则
├─ docs/
│  ├─ project-plan/              # 项目规划 V3.0
│  └─ usum/                      # 实施方案、ADR、环境、团队分工、QA 证据
└─ CHANGELOG.md                  # 大版本修改说明
```

历史旧代码（丰缘 legacy）留在原仓库 `D:\Code\pokeworld` 的 `legacy/hoenn-v2.1` 分支，本仓库不包含。

## 分支与发布规则

- `release`：只接收大阶段结束时的发布提交（每个大阶段一次），带 `CHANGELOG.md` 大版本说明与 `v3.x.0` tag。
- `feature/<阶段名>`：`release` 的子分支。**两个大版本之间改动超过 1000 行时**，阶段开发全部提交到 feature 分支，验收后再合并进 `release`。
- 阶段内只做本地提交，不推送；阶段结束才推送 `feature` 与合并后的 `release`。

## 快速开始

### Godot 客户端（GDScript）

```powershell
# 编辑器（项目根 = godot/）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64.exe' --editor --path 'D:\Code\pokeworld-new\godot'

# 主场景（G1 2.5D 原型，占位地图双图切换）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --path 'D:\Code\pokeworld-new\godot'

# 无头冒烟（或在本会话用 godot_run_headless）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokeworld-new\godot' tests/usum/usum_world_smoke.tscn
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokeworld-new\godot' tests/usum/usum_transition_smoke.tscn
```

操作：WASD / 方向键移动，Shift 奔跑；走到地图连接点触发邻图预加载 + 短转场（占位地图当前不接真实数据，见 `docs/usum/qa/g1-client-world.md`）。

### Java 导入器

```powershell
cd D:\Code\pokeworld-new\java\importer
.\build.ps1 -Task test                          # 合成字节单测（无 ROM 也可）
$env:POKEWORLD_USUM_CCI = 'D:\Pokemon.onl\精灵宝可梦：究极之日.cci'
.\build.ps1 -Task test                          # 追加真实 CCI 集成测试
.\build.ps1 -Task inventory -Cci $env:POKEWORLD_USUM_CCI -JsonOut out/inventory.json
.\build.ps1 -Task cache -Cci $env:POKEWORLD_USUM_CCI -OutDir "$env:TEMP\usum-cache-g1"
```

### Python 转换工具

```powershell
cd D:\Code\pokeworld-new\python\tools\usum
uv run --no-project python wc_scan.py --cci 'D:\Pokemon.onl\精灵宝可梦：究极之日.cci'
uv run --no-project python wc_convert.py --cci 'D:\Pokemon.onl\精灵宝可梦：究极之日.cci' --garc a/0/8/2 --entry 3070 --out "$env:APPDATA\Godot\app_userdata\pokeworld\usum\maps\map3070"
```

（各脚本具体参数见脚本 `--help` 与 `python/tools/usum/README.md`；输出默认写入 `user://usum/maps/<map_id>/`，绝不入库。）

## 文档索引

- [项目规划 V3.0](docs/project-plan/PokeonWorld_项目规划.md)
- [USUM 文档索引](docs/usum/README.md)（ADR / 环境 / 团队 / QA）
- [G0 基线证据](docs/usum/qa/g0-baseline.md)
- [G1 导入器 QA](docs/usum/qa/g1-importer.md) · [G1 世界转换 QA](docs/usum/qa/g1-world-convert.md) · [G1 客户端世界 QA](docs/usum/qa/g1-client-world.md)
- [协议 v1](protocol/README.md)
- [更新记录](CHANGELOG.md)

## 禁止提交

`*.cci` `*.3ds` `*.cia` `*.xci` `*.nca` `*.nro` `*.nso` `*.gba` `*.nds` `*.rom` `*.sav` `*.keys` `boot9.bin`，以及任何从 ROM 提取的模型 / 贴图 / 文本 / 音频（`*.bch` `*.bflim` `*.bclim` `*.ktx2` 等）与导入缓存。提取缓存只存在于本机 `user://usum/`。
