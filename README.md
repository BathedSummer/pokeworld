# PokemonWorld V3 — USUM / 阿罗拉 2.5D 宝可梦（个人局域网项目）

> 当前阶段：**G2 / Phase 2 完成 · v3.2.0（Android SAF 导入 + 局域网联机最小闭环）**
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
| G2 | Android SAF 导入 + 局域网联机（权威服务端 + Godot 网络客户端） | `v3.2.0` | ✅ 完成（真机/APK 未验证） |
| G3 | 1v1 野生 PvE 战斗闭环（Showdown Gen7） | `v3.3.0` | ⏳ 下一步 |

## 按编程语言分目录

```text
pokeworld/
├─ godot/                        # GDScript —— Godot 4.8 客户端工程根（用编辑器打开此目录）
│  ├─ project.godot
│  ├─ scripts/usum/              # 地图加载、相机、玩家、转场、遮挡、占位地图
│  ├─ scripts/net/               # G2 网络客户端：协议、会话、重连、远程玩家、登录/聊天 UI
│  ├─ scripts/android/           # G2 Android SAF 导入的 GDScript 包装与桌面自检
│  ├─ android/plugins/           # G2 预编译 SAF 插件（pokeworld-saf-import.aar/.gdap）
│  ├─ scenes/usum/usum_test.tscn # 2.5D 入口场景
│  ├─ tests/usum/                # G1 无头冒烟测试（54 项 × 2）
│  └─ tests/net/                 # G2 网络逻辑/世界集成/真实服务端冒烟
├─ java/
│  ├─ importer/                  # Java 17 导入器：NCSD/NCCH/RomFS/GARC/LZ11 + CLI + 测试
│  │  └─ android/                # G2 Android SAF AAR 构建（javac + jar，无 Gradle）
│  └─ server/                    # G2 Java 权威服务端（WebSocket + SQLite + 测试）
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

操作：WASD / 方向键移动，Shift 奔跑；走到地图连接点触发邻图预加载 + 短转场（占位地图当前不接真实数据，见 `docs/usum/qa/g1-client-world.md`）。联网时右上角登录面板默认 `ws://127.0.0.1:8765`，`T` 聚焦聊天，Enter 发送，Esc 退出输入。

```powershell
# G2 网络逻辑 / 世界集成（无需服务端）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokeworld-new\godot' tests/net/test_net_logic.tscn
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokeworld-new\godot' tests/net/test_net_world.tscn
# 真实服务端冒烟：先启动 Java 服务端，再跑 net_smoke.tscn
# （本会话的 godot_run_headless 不透传 args 时，用 %TEMP%\pw_net_smoke.json 配置 serverUrl）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokeworld-new\godot' tests/net/net_smoke.tscn -- --server-url=ws://127.0.0.1:8765
```

### Java 权威服务端（G2）

```powershell
cd D:\Code\pokeworld-new\java\server
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\test.ps1       # 352 通过 / 0 失败
powershell -NoProfile -ExecutionPolicy Bypass -File .\run.ps1 -Port 8765
```

默认监听 `0.0.0.0:8765`，数据写入 `java/server/data/pokeworld.db`；首次登录的用户名会自动注册。依赖自动下载到 `java/server/lib/`（已忽略，不入库）；无 Gradle 时用 JBR JDK 的 `--release 17` 编译。详见 `java/server/README.md`。

### Android SAF 导入（G2-1）

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File java\importer\android\build.ps1 -Task all
```

产出 `godot/android/plugins/pokeworld-saf-import.aar`（69,649 字节）与 `.gdap`；仅用 SAF 只读文件描述符，不复制整个 CCI、不申请宽权限。JVM 测试 104/0、Godot 包装自检 35/0；**无真机/AVD 与 Godot Android 导出模板，APK 未验证**。详见 `docs/usum/android-saf.md` 与 `docs/usum/qa/g2-android.md`。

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
- [G2 Android SAF 设计与 QA](docs/usum/android-saf.md) · [G2 Android QA](docs/usum/qa/g2-android.md) · [G2 服务端 QA](docs/usum/qa/g2-server.md) · [G2 客户端 QA](docs/usum/qa/g2-client.md)
- [协议 v1](protocol/README.md)
- [更新记录](CHANGELOG.md)

## G2 当前边界

已打通：同一地图内双客户端经 Java 服务端互相看见、移动中继、地图聊天、切图往返；认证与角色/位置落 SQLite，重启可恢复；Android SAF AAR 已完成编译与 JVM 级验证。

尚未验证 / 尚未实现：Android 真机与 APK 导出（无设备、无 4.8 导出模板）、WSS/TLS、真实服务端中断后的重连恢复链路、跨机防火墙环境、G3 战斗（`battle.action` 返回 `NOT_SUPPORTED`）。详细清单见各 G2 QA 文档。

## 禁止提交

`*.cci` `*.3ds` `*.cia` `*.xci` `*.nca` `*.nro` `*.nso` `*.gba` `*.nds` `*.rom` `*.sav` `*.keys` `boot9.bin`，以及任何从 ROM 提取的模型 / 贴图 / 文本 / 音频（`*.bch` `*.bflim` `*.bclim` `*.ktx2` 等）与导入缓存。提取缓存只存在于本机 `user://usum/`。
