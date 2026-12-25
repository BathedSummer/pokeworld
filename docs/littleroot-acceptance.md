# PokemonWorld M1 / 第一阶段 QA 验收报告（t5）

- 任务：`t5 [phase1-qa] — M1 第一阶段 QA 验收`
- 执行成员：`godot-senior`
- attempt_id：`b3389eed-9ccb-4fb3-8319-c4055153b5a1`
- 验收日期：2026-12-25（Asia/Shanghai）
- 验收对象：`D:\Code\pokemworld` 的 M1 可运行基线：工程配置与插件保留、主场景与未白镇挂载、玩家控制与碰撞、固定斜俯视平滑跟随相机、HUD/交互提示、前景遮挡处理、文档与资产可追溯性。
- 最终结论：**PASS（通过）**。自动化 140/140 通过（4 套无头测试，全部 EXIT 0、stderr 0 字节），真实窗口（D3D12/Mobile，Godot AI MCP，`run_token=3`）启动与巡览、真实输入均正常，仅有 **1 项低优先级文档字段不一致（D-01，不阻塞 M1 验收）**。

## 1. 独立性与范围声明

- 本人此前承担过 `t1`（M1 基线）与 `t4`（未白镇集成）的实现；本次 `t5` 是**在独立 attempt 中从清空日志、重新启动进程开始的只读复测/验收**，不复用 t1/t4 的结论，全部数字来自本次重新运行。
- 由于执行者与部分实现者是同一成员，本次属于**自检式复测 + 验收证据采集**，不等同于第三方独立评审；建议最终验收人/队长同时参考本报告证据并做抽检。
- t5 的变更范围仅限 QA 专属文件：`tests/m1_acceptance.gd/.tscn`（及 Godot 自动生成的 `.uid`）、`docs/evidence/m1-qa/*`、`docs/screenshots/qa-m1-*.png`、本报告。**未修改**任何产品脚本、场景、着色器、资源、`project.godot`、`addons/godot_ai`、`_mcp_game_helper`，未直接写 `.agent-teams/`，未做 git commit/push（目录本就不是 git 仓库）。

## 2. 验收环境与源码快照

| 项 | 值 |
| --- | --- |
| Godot | `D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`，`4.8.stable.official.6b1d9928d` |
| 工程 | `D:\Code\pokemworld`（`project.godot`） |
| 配置 | `config/features=["4.8","Mobile"]`；3D 物理 `Jolt Physics`；渲染配置 `mobile` + `d3d12`，运行态 `RenderingServer` 回报一致 |
| 既有内容 | `_mcp_game_helper` autoload（`res://addons/godot_ai/runtime/game_helper.gd`）、`godot_ai` 编辑器插件（`res://addons/godot_ai/plugin.cfg`）保留且启用 |
| 旧场景隔离 | 根目录原 `test.tscn` 已不存在；`_legacy/test.tscn.bak` 存在，不在资源扫描路径 |
| 主场景 | `application/run/main_scene = "res://scenes/main.tscn"` |

产品文件在所有测试运行（09:46–09:47）之前已落盘（mtime ≤ 08:42:42），QA 期间未改动；验收结束 09:49 的 SHA256 快照如下（供后续变更比对）：

| 文件 | SHA256 |
| --- | --- |
| `project.godot` | `7C6A6CEC1C0C9CDA570F8E0C1CF61462B00E37407935B7D02493CDAD783B2C32` |
| `scripts/main.gd` | `0FF724BC28EBF331AFB5F047EB5FD8F2F9BAB56529EFBDECB1564F74A8BA1561` |
| `scripts/player_controller.gd` | `4FD6019969EE84FDA853770620252A690680E08A869200AEA1CBA995EFB97102` |
| `scripts/isometric_camera_rig.gd` | `33528CB9F51E51705893A8D921C5FC8E4A58675B8415839B35C067A236933DE7` |
| `scenes/main.tscn` | `619916819F30FE9D98AA08FCE13EB52F3D8E361B11BDA6DF2D5BC9C5886A827F` |
| `scenes/littleroot/scripts/littleroot.gd` | `D4157916760FF04F661B53603FA608EC5BBE6802AA8BC1499FD1089C19B4B23D` |
| `scenes/littleroot/scripts/littleroot_occluders.gd` | `4E99155E1028FF3C44DA1CF7AB34CB0427BE158B5684689FAFEB8ACFD3226014` |
| `tests/m1_smoke.gd` | `BB500C0DC40684E089A87F5D502590D394BB1D2F78790B5EAEAE22B12C8C414B` |
| `tests/littleroot_smoke.gd` | `FE9EC267EE69101C51A0D201096DC3063B7B2D64BC278A416DDB686DF8B1B6E1` |
| `tests/world_tools_smoke.gd` | `0401916A763CAE52C8529C9F2E0B410B59F1DDBF65D750A6F38DB6CCC938B0BB` |
| `assets/littleroot/manifest.json` | `0E9E00DEBAE1597276967F76B0DB106EC7B44A951851F132EE59FD4C97B90EC0` |
| `_legacy/test.tscn.bak` | `F1CC1DDEA2EDBBEEEED23E826C53E683E5EF0DDC879B53B5CCDA5AC0CB9A36A4` |

## 3. 验收检查项与结果

| # | 验收点 | 结果 | 关键证据 |
| --- | --- | --- | --- |
| 1 | 既有工程配置/插件/自动加载保留，主场景可启动且日志无缺失引用或解析错误 | **通过** | 探针 P01–P07（配置、main_scene、autoload、插件、`_legacy` 备份）；无头启动 30 帧 EXIT 0；真实窗口 `recent_errors=[]`、game 日志仅 1 行 helper 注册、editor 日志 0 行 |
| 2 | 主场景结构清晰，`WorldRoot` 挂载可复用未白镇，灰盒清理完毕，玩家出生点/挂载点接口可用 | **通过** | 探针 A00–A01、S01–S13；运行态 `WorldRoot` 仅 1 个 `LittlerootTown` 实例、`m1_graybox=0`、无 `Ground/PlayBounds/GrayboxMarkers`、旧 `ground_grid` 着色器不存在；MeshInstance3D 4775（无空网格/无未赋材质表面）、StaticBody3D 26、CollisionShape3D 32、Label3D 5；最新实机截图无灰盒 |
| 3 | 玩家可见、可移动；WASD+方向键归一化八方向；Shift 加速可配置；重力/地面/边界碰撞稳定不穿透 | **通过** | 探针 C05、K01–K06、Z01：真实 `InputEventKey` 注入 8 个方向键 + Shift；单轴 3.1 m/速度 6.0、四组斜向 \|v\|=6.0、Shift→9.6、`sprint_multiplier=2.0→12.0` 并恢复 1.6；全程最低 y=0.04082 m（地面顶 0.04 m）、无穿地/坠落；东侧边界实测 x≈15.598 截停；北门立柱碰撞阻挡；真实窗口按住 D 行进中 `speed=6.0`、`on_floor=true`、`Visual.yaw=1.571`、本体不转 |
| 4 | 固定斜俯视正交相机：size≈26、偏移约 (0,22,22)、平滑跟随、不随玩家旋转、参数集中可配置 | **通过** | 探针 C01–C04、C07–C10：`projection=ORTHOGONAL`、`current=true`、`size=27.0`（t3 取景微调，属“约 26”）、`ortho_size=27.0` 与 rig 同步；`follow_offset=(0,22,22)`、`follow_smoothing=7.0`、`focus_height=1.00`；`basis.z·UP=0.707107`；静止误差 0.0106 m；行进中滞后 0.708 m（玩家 1.90 m / 相机 1.19 m），朝向变化 0.000000 rad；释放后 37 物理帧收敛到 0.0176 m；旋转 `Visual` 不改变机位；真实窗口行进中投影偏移约 21 px、rig 位置滞后 0.709 m、基座不变，释放后 X 方向完全收敛 |
| 5 | 未白镇可游玩呈现：地标/森林/花丛/池塘/交互点/HUD 正常、中文可读、无空壳占位 | **通过** | 探针 S04–S13：trees=327、flowers=18、pond=(7.45,7.45)、spots=9；实机截图见 `qa-m1-start/home/rival/lab/pond/route101.png`，五处提示文案均正确显示；HUD 铭牌“未白镇 / LITTLEROOT TOWN · 丰缘地区 · M1”、帮助与提示可读；S12 核验参考资产 manifest 9/9 产物 SHA256 一致 |
| 6 | 前景遮挡处理与全图行走体验（城镇集成后的关键回归） | **通过** | `m1_smoke` 49/49：Shift 冲刺 6×1.6=9.6 m/s；三栋建筑在玩家走到屋后时自动收起且碰撞体仍启用（不穿模）；101 门楼只收招牌/顶梁、立柱/提示/碰撞保留；南侧镇界前景树自动收起；回出生点后全部恢复、无常态隐藏。真实窗口：自宅门口前景研究所收起、自宅后方自宅屋顶收起、北出口门楣/招牌收起留立柱，玩家胶囊均完整可见；自宅/邻居/研究所/池塘 4 处门口提示正确；按住 D 可从镇中心横穿并稳定停于东侧边界 |
| 7 | 文档与实现/交付物一致、资产可追溯、Godot 实际命令记录 | **通过（附 D-01 低优先级文档缺陷）** | `docs/m1-architecture.md` 与 `docs/littleroot-build.md` 描述了架构、场景树、接口、按键、启动命令和 t3/t4 资产；无头命令行均实测可复跑；D-01：`docs/littleroot-build.md:166` 所述 spots 字典字段与运行态 `get_interaction_spots()` 字段不一致，不影响运行与验收，但需后续修订文档或接口说明 |
| 8 | 范围控制：不实现整座更大世界/战斗/联网/Android 导出等 | **通过** | 最终主场景仅未白镇 + 玩家 + 相机 + HUD + 已登记的遮挡处理；未新增战斗/联网/Android 导出；无 git 仓库、无提交/推送。备注：工作区 `scripts/world/` 下存在 chunk 规划/流式加载等通用工具脚本，属其他任务产出的可复用工具，M1 主场景未启用它们，本报告不对其做功能验收 |

## 4. 实际运行的命令与结果

### 4.1 无头测试（Godot 4.8 console，工作目录 `D:\Code\pokemworld`）

统一通过 PowerShell `Start-Process -FilePath <Godot console> -ArgumentList ... -Wait -PassThru -RedirectStandardOutput <log> -RedirectStandardError <log.stderr> -NoNewWindow` 执行，以取得真实退出码；日志保存在 `docs/evidence/m1-qa/`。

| # | 命令（等价直接调用形式） | 结果 | 日志 |
| --- | --- | --- | --- |
| 1 | `& $godot --headless --path D:\Code\pokemworld res://tests/m1_smoke.tscn` | **PASS 49/49**，`M1_SMOKE_RESULT: PASS (49/49 checks passed)`，EXIT 0，stderr 0 B | `m1-smoke.log`（6278 B） |
| 2 | `& $godot --headless --path D:\Code\pokemworld res://tests/littleroot_smoke.tscn` | **PASS 35/35**，`LITTLEROOT_SMOKE_RESULT: PASS (35/35 checks passed)`，EXIT 0，stderr 0 B | `littleroot-smoke.log`（5211 B） |
| 3 | `& $godot --headless --path D:\Code\pokemworld res://tests/world_tools_smoke.tscn` | **PASS 14/14**，`WORLD_TOOLS_SMOKE_RESULT: PASS (14/14 checks passed)`，EXIT 0，stderr 0 B | `world-tools-smoke.log`（2314 B） |
| 4 | `& $godot --headless --path D:\Code\pokemworld res://tests/m1_acceptance.tscn` | **PASS 42/42**，`M1_QA_RESULT: PASS (42/42 checks passed)`，EXIT 0，stderr 0 B | `qa-acceptance-headless.log`（8876 B） |
| 5 | `& $godot --headless --path D:\Code\pokemworld --quit-after 30` | EXIT 0，只有引擎 banner 与 helper 注册行，无缺失引用/错误 | `startup-main-headless.log`（157 B） |

合计 **140 项自动化断言全部通过**；四套 stderr 日志均为 0 字节；无头测试进程均已自行退出；真实窗口进程在截图与输入验证后已由 `project_manage(op="stop")` 成功停止（返回 `stopped=true`），无残留运行中的 Godot 游戏进程（验收前已存在的 Godot 编辑器 GUI 与 `godot-ai` MCP 宿主进程保留未动）。

`qa-acceptance-headless.log` 分组覆盖（探针 `tests/m1_acceptance.gd`，只读实例化 `res://scenes/main.tscn`）：

- P01–P07 配置与既有内容保留（7 项）
- A00–A01 主场景/主控接口（2 项）
- I01–I02 InputMap 与真实键盘事件驱动（2 项）
- S01–S13 城镇挂载、灰盒清理、内容规模、材质/碰撞、坐标 API、manifest 9/9 哈希、美术尺寸（13 项）
- C01–C11 相机正交/固定斜俯视/朝向/平滑跟随与收敛、玩家可见转向（11 项）
- K01–K06 八方向行走、斜向归一化、冲刺、配置加速、本体不转、贴地（6 项）
- Z01 所有注入按键释放（1 项）

其中关键实测摘录：

- K01：8 个方向键（W/S/A/D + Up/Down/Left/Right）按住 31 物理帧均沿向 3.100 m、侧偏 0.0000 m、速度 6.000 m/s、`on_floor=true`、最低 y=0.0408 m。
- K02：W+D `(4.2426,-4.2426)`、W+A `(-4.2426,-4.2426)`、S+D `(4.2426,4.2426)`、S+A `(-4.2426,4.2426)`，全部 \|v\|=6.0000。
- K03：Shift+D 冲刺 `(9.60,0)`，`is_sprinting=true`，松开 Shift 回落 `(6.00,0)`；同时 `Visual.yaw=1.569`、本体 `rotation=(0,0,0)`。
- C08：按住 D 时玩家前移 1.90 m、相机同向移动 1.19 m，移动中滞后 0.708 m（最大 0.807 m）。
- C10：松开按键后第 37 物理帧滞后 0.0176 m（<0.02 m 阈值）。

### 4.2 真实窗口运行（D3D12/Mobile，Godot AI MCP）

详细记录见 [`docs/evidence/m1-qa/live-run-notes.md`](evidence/m1-qa/live-run-notes.md)。摘要：

- `editor_state` 当前场景为 `res://scenes/main.tscn`；`project_manage(op="stop")` 停旧运行、`logs_clear` 清理 29 条后，`project_run(mode="main", autosave=false)` 启动成功：`run_token=3`、`run_id=r3895587-3`、`status=live`、`helper_live=true`、`recent_errors=[]`、`current_run_errors=[]`、D3D12/Mobile、1152×648。
- 运行约 110 秒后复查：`logs_read(game)` 仍仅 1 行 helper 注册（debugger active=true, logger=true），无 error/warning，dropped=0；`logs_read(editor)` 0 行。
- 逐张用 `editor_screenshot(source="game", max_resolution=0)` 采集并目视确认 8 张真实截图（保存在 `docs/screenshots/qa-m1-*.png`）：初始全景、自宅门口、邻居门口、研究所门口、池塘岸边、101 号出口、自宅后方遮挡处理、按住 D 行进中跟随。
- 真实输入 `game_manage(op="input_action")`：按住 D 从西侧 `(-12.0,1.15)` 行进中采样到 `player_pos=(3.800007,0.040039,1.15)`、`velocity=(6,0,0)`、`on_floor=true`、`Visual.yaw=1.571`、`rig_pos=(2.917998,23.04007,23.15)`、`basis.z=(0,0.707107,0.707107)` 不变、屏幕投影 `(597.17,325.70)` 向右滞后约 21 px（rig 相对玩家水平滞后 0.709 m）；释放并等待 60 物理帧后 `move_right_state=false`、玩家停在东边界 x=15.59993、相机 X 滞后归零（水平距离 22.0 = 固定 offset.z），提示面板 `modulate.a=0.0`。

## 5. 缺陷与观察项

### D-01（Low，非阻塞，文档一致性）

- 位置：`docs/littleroot-build.md:166`（§5.3）与 `:191`。
- 问题：文档写 `get_interaction_spots()` 每项含 `id / center / radius / title / prompt / accent`；运行态该 API 实际返回每项键为 `["pos","radius","text"]`（见 `qa-acceptance-headless.log:25-26` 与 `docs/evidence/m1-qa/live-run-notes.md` 中所有 spot 读取）。
- 影响：仅影响依据文档编写工具/扩展的开发者，不影响 M1 运行、HUD 文案或验收结果。
- 建议修复：由 t3/文档负责人在 `docs/littleroot-build.md` 更正字段说明（或在接口中补齐字段并保持兼容），并在后续集成时同步 `M1` 中引用该接口的说明。
- 其余验收点未发现功能缺陷；本报告不将 D-01 升级为阻塞项。

### 非缺陷观察 / 限制（均已核实，不要求本轮修复）

1. **相机 size 为 27.0 而非 26.0**：`IsometricCameraRig.ortho_size` 默认被 t3 调为 27.0 以取景完整城镇，任务要求为“约 26”，可接受；如验收人要求严格 26 可改常量但会裁边。
2. **提示面板文案保留旧值但视觉淡出**：`littleroot.gd:589-613` 在离开 spot 后令 `desired=""`、`modulate.a` 衰减到 0；`PromptLabel.text` 不主动清空只在有新文案时更新。截图中不可见旧文案，非缺陷。
3. **斜坡稳定性未测**：M1 未白镇为水平地面（BoxShape3D size=(120,1,120)，无旋转），无可站立斜坡；探针显式记录 N/A，未伪造数据。
4. **无头视口为 Dummy 1152×1152**：仅用于逻辑/物理/视锥断言，不替代真实窗口 1152×648 截图的渲染结论。
5. **工作区非 git 仓库**：无法给出 git diff/commit 证据；源码快照以本报告 §2 的 SHA256 与 mtime 为准。`scripts/world/` 存在 chunk 规划类通用工具脚本，M1 主场景未启用，不纳入本次验收结论。

## 6. 交付物与复现

### QA 新增文件（本任务 changedPaths）

- `tests/m1_acceptance.gd`、`tests/m1_acceptance.tscn`（Godot 自动生成 `tests/m1_acceptance.gd.uid`）— 42 项 M1 验收探针。
- `docs/evidence/m1-qa/m1-smoke.log`、`littleroot-smoke.log`、`world-tools-smoke.log`、`qa-acceptance-headless.log`、`startup-main-headless.log` 及各自 `.stderr.log`（均 0 B）。
- `docs/evidence/m1-qa/live-run-notes.md` — 真实窗口运行与输入数值记录。
- `docs/screenshots/qa-m1-start.png`、`qa-m1-home.png`、`qa-m1-rival.png`、`qa-m1-lab.png`、`qa-m1-pond.png`、`qa-m1-route101.png`、`qa-m1-occluder.png`、`qa-m1-walk-live.png`。
- `docs/littleroot-acceptance.md` — 本报告。

### 复现命令

```powershell
$godot = 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe'
$project = 'D:\Code\pokemworld'
& $godot --headless --path $project res://tests/m1_smoke.tscn
& $godot --headless --path $project res://tests/littleroot_smoke.tscn
& $godot --headless --path $project res://tests/world_tools_smoke.tscn
& $godot --headless --path $project res://tests/m1_acceptance.tscn
& $godot --headless --path $project --quit-after 30
# 真实窗口：编辑器中“运行项目”（F5），或用已启用的 godot_ai 会话执行 project_run(mode="main", autosave=false)
```

完整玩法操作：`W/A/S/D` 或方向键八方向移动（默认 6.0 m/s），按住 `Shift` 冲刺（×1.6 = 9.6 m/s，可在 `IsometricCameraRig`/`PlayerController` 的导出参数与 `project.godot` 输入映射中配置），松开按键即减速停止；城镇内五处地标触发底部提示；离开触发区提示淡出；林带/屋顶/门楼在遮挡玩家时自动收起。

## 7. 结论

**M1 第一阶段验收通过（PASS）**。工程基线、未白镇可复用场景、玩家控制、固定斜俯视相机、HUD/提示、前景遮挡与资产/文档交付均达到 `t1`、`t3`、`t4` 的既定验收标准，自动化测试 140/140 通过，真实 D3D12 窗口实机画面与运行日志干净。唯一发现为低优先级文档字段不一致 `D-01`，不阻塞验收；建议作为小型后续修订关闭。鉴于本次由同一位成员在执行实现任务后承担 QA，建议队长在最终验收汇总中注明该独立性限制并结合本报告证据复核。
