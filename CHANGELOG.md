# 更新记录（大版本修改说明）

> 规则：每个大阶段（G0 / G1 / G2 / G3）结束时才推送一次远程仓库，并在此文件追加该阶段的**大版本修改说明**。
> 阶段内只做本地提交；不推送。

## v3.3.0 — G3 / Phase 3：1v1 野生 PvE 战斗闭环（2026-12-26）

**主线**：Showdown Gen7 sidecar（Node stdio JSON 行）+ Java 服务端战斗接入（遇敌、`battle.start/action/event/end`、捕获/逃跑、写回与战斗日志、断线恢复）+ Godot 客户端战斗 UI（血条、招式、精灵球、逃跑、中文战报、1x/2x 加速）三方联调打通；**真实服务端 + 真实 sidecar + Godot 端到端 `usum_battle_live` 34/0**（第 1 场击败、第 2 场丢球失败后逃跑），固定种子规则向量全部符合预期。

### 新增

- **Showdown Gen7 sidecar（`javascript/showdown-sidecar/`）**：`src/main.js`（stdio JSON 行入口）、`service.js`（ping/dex/start/action/stop/shutdown 生命周期，单场并发生命周期管理）、`battle.js`（封装 pokemon-showdown `BattleStream`，`>start/>player p1/>player p2/>p1 team/>p2 team`、gen7customgame、固定种子、野生对手随机选招、隐藏第 5 招 filler、捕获/逃跑结算）、`normalize.js`（Showdown `|...|` 行 → 契约结构化事件，去重 `|split|`、丢弃未知行）、`dex.js`（默认招式按 Gen7 learnset 推导、名称/PP/速度查询）、`data.js`（读取 `data/usum/mapping/*.json`）、`rng.js`（由战斗种子派生的独立捕获 PRNG）、`showdown.js`、`errors.js`；依赖 `pokemon-showdown@0.11.11`（`node_modules/` 已忽略）；`package.json` 的 `npm test` 跑 9 个套件（69 项，全部经真实子进程 stdio）。
- **映射数据（`data/usum/mapping/`）**：`species.json` 96 条（84 条带 `alolaDex`）、`moves.json` 377、`abilities.json` 95、`items.json` 4（pokeball/greatball/ultraball/masterball），`schema: 1`；生成/补全工具在 `javascript/showdown-sidecar/tools/`（`gen-mapping.js`、`catalog.js`、`fetch-pokeapi.js`、`fill-cache-pokeapi.mjs`、`dump-test-vectors-doc.mjs`、`pokeapi-cache.json`）。
- **服务端战斗（`java/server/`）**：新增 `SidecarClient.java`（懒启动 Node sidecar 进程、一行 JSON 请求/响应、超时与崩溃检测、`SIDECAR_UNAVAILABLE`）、`BattleService.java`（遇敌步数计数、`battle.start`/`event`/`action`/`end` 编解码、捕获球扣减、party/battle_sessions/battle_log 写回、断线 `resume:true` 补发、重启标记放弃）；`ServerConfig`/`Main` 新参数 `--encounter-steps`（默认 8，0 关闭）、`--encounter-species`（rattata）、`--encounter-level`（3）、`--battle-seed`（20261226）、`--starter-species`（pikachu）、`--starter-level`（5）、`--node`、`--sidecar`（默认 `<repo>/javascript/showdown-sidecar/src/main.js`）；`Db` 新增 `battle_log(battle_id, seq, at, event, PRIMARY KEY(battle_id, seq))`，`battle_sessions` 记录开战/结束状态；`GameHub`/`ProtocolHandler` 接 `battle.action`，新错误码 `BATTLE_ACTIVE`、`BATTLE_ACTION_INVALID`、`BATTLE_NOT_FOUND`、`SIDECAR_UNAVAILABLE`；首次登录赠 `pokeball×10`，首次进图惰性建 starter（pikachu L5）到 party 槽 0；`BattleTestSuite.java` + `src/test/resources/mock-sidecar.js`（92 项 G3 用例，`build.ps1 -Clean -Test` 共 144 项）。
- **客户端战斗（`gdscript/battle/`、`gdscript/net/`）**：`usum_net_client.gd` 新增 `battle_started`/`battle_event`/`battle_ended` 信号、`send_battle_action(action, opts)`、`get_battle_id()/has_active_battle()/get_battle_last_seq()`；`usum_net_session.gd` 转发三信号、战斗镜像 `get_active_battle()/is_in_battle()/send_battle_action()`、统一输入锁 `_apply_battle_input_lock()`（不覆盖转场锁/聊天焦点锁）、动态装配 `NetSession/BattleUi`、战斗中不上报 `player.move`、resume 重建 UI、断线/错过恢复以 `result:"abandoned"` 关闭；新增 `usum_battle_data.gd`（`data/usum/mapping/*.json` 中文名，缺失回退）与 `usum_battle_ui.gd`（CanvasLayer 纯代码 UI：名字/HP 条/状态、招式与精灵球按钮（数量不足/无 PP 禁用）、逃跑、1x/2x 加速、节流中文战报队列、**不发送任何伤害数值**）。
- **测试**：`gdscript/tests/usum_battle_ui_smoke.*`（130 项）、`usum_battle_live_dryrun.*`（进程内 mock 服务端，34 项）、`usum_battle_live.*`（真实服务端 + 真实 sidecar 端到端，34 项，无服务端 SKIP）。
- **文档**：`docs/usum/battle/g3-contract.md`（Lead 定稿的三方契约）、`sidecar-protocol.md`、`event-normalization.md`、`data-mapping.md`、`test-vectors.md`（由真实 sidecar 生成）、`differences.md`（USUM ↔ Showdown 差异与范围）；`docs/usum/qa/g3-server.md`、`g3-client.md`、`g3-acceptance.md`（G3 验收汇总）；`javascript/showdown-sidecar/README.md`、`java/server/README.md` 更新。

### 变更

- 协议 v1 战斗消息沿用既有 `battle.start/action/event/end` 形状；线上实现追加字段（`battle.start.resume/lastSeq/balls/self.moves/self.status`、`battle.end.state` 取 sidecar 的 `end.state`），`battle.action` 只接受 `move|switch|item|run` 且服务端对 `switch` 等返回 `BATTLE_ACTION_INVALID`。
- `usum_net_session.gd` 不再于战斗期间上报 `player.move`；`usum_test.tscn` 不新增节点（BattleUi 由 session 动态装配）。
- 服务端 `run.ps1` 仍只透传 `-Port/-Database/-Maps`；G3 新增参数直接走 `java/server/README.md` 的 `Main` 命令行。

### 修复

- `gdscript/tests/usum_battle_live.gd`：触发遇敌循环改为每发一步等 4.0 s（直到收到 `battle.start` 或错误）——首次遇敌懒启动 sidecar 约 2 s，原 0.8 s 间隔会多发 `player.move` 被服务端正确以 `BATTLE_ACTIVE` 拒绝，脚本误判 FAIL。
- 临时 live 启动脚本：`$ErrorActionPreference='Stop'` + `2>&1` 把 sidecar 的 stderr 就绪日志（`[sidecar] ready`）当终止错误导致服务端被杀 → 改为 `Continue` 且不经管道（正式流程无此脚本）。
- `usum_net_session.gd`：服务器驱动的 `world.load_map` 期间禁止 `world.map_changed` 回环（`_loading_from_server` 守卫，G2 遗留防护，G3 沿用）。
- 客户端朝向插值沿用 G1 修复（归一化叉积轴的 `rotated()`，规避 Godot 4.8 slerp 报错）。

### 验证（2026-12-26，本机）

- **sidecar**：`cd javascript/showdown-sidecar && npm test` → tests 69 / suites 9 / **pass 69 / fail 0**；规则向量 22 例（effectiveness 5、par 4、slp 4、sunnyday 4、raindance 4）；完整战斗 5 条（win/lose/master 捕获/多球捕获失败后成功/run）；确定性两新进程同输入 stdout 逐字节一致。
- **服务端**：`powershell -NoProfile -ExecutionPolicy Bypass -File java/server/build.ps1 -Clean -Test` → `SUMMARY pass=144 fail=0`，`BUILD OK`（52 G2 + 92 G3，mock sidecar），`-Xlint:all` 无告警；真实 sidecar 冒烟通过（17 事件、win、turn 3、selfHp 14、oppHp 0）。
- **客户端**：`usum_battle_ui_smoke` **130/130**；`usum_battle_live_dryrun` **34/34**；7 个相关 `.gd` 脚本 `godot_validate_script` 全部 valid；`usum_test.tscn` headless 30 帧退出 0 无 stderr。
- **端到端 live**（真实服务端 `--port 7777 --db java/server/build/g3-live.db --maps area_3070,area_3080 --encounter-steps 1` + 真实 sidecar + `usum_battle_live.tscn`）→ exit 0、stderr 空、`LIVE RESULT pass=34 fail=0 skip=0`、`QUIT_OK`：battle#1 `b-c5160880` 17 事件 seq 0..16（`switch,switch,turn,move,damage,move,boost,turn,move,damage,move,damage,turn,move,damage,faint,end`）`result=win turns=3 selfHp=14 opponentHp=0`；战后移动不报 `BATTLE_ACTIVE` 并立刻触发 battle#2 `b-cb5d1128`（丢球 → 破 Ball 回合 → `run` → `result=run`，8 事件 seq 0..7）。
- **回归**：`usum_world_smoke` 54/54、`usum_cache_smoke` 17/17、`usum_net_client_smoke` 120/120。

### 已知限制 / 下一步

- 规则/范围差异见 [`docs/usum/battle/differences.md`](docs/usum/battle/differences.md)：只做 1v1 野生、无换人、无携带道具、无经验/升级、无 Mega/Z、无天气手/场地；PP 取 Showdown 强化值；捕获失败用 filler 招式；对手 AI 均匀随机。
- sidecar `end` 响应无 `winner`（`winner` 只在事件 `end`）；`capture`/`run` 无 `end` 事件；重复 `battleId` start → `BAD_REQUEST`。
- 服务端：`battle.action` 限速 10 s/20 次 → `RATE_LIMITED`；球先扣后调（sidecar 失败不退）；捕获入队需 `caught` 带数值 hp 且队伍 < 6；`battle.event` 原样透传。
- 断线重连仅服务端 mock sidecar 用例覆盖（`g3.reconnect.*`/`g3.restart.*`）与客户端 UI smoke 覆盖，未做「真实服务端 + 真实 sidecar 断线重连打完整场」端到端；live 未覆盖「捕获成功」真实链路（由服务端 mock + sidecar 单测覆盖）；战斗主线程卡顿未做帧时间采样。
- Android AAR/APK/真机验证仍是 G2 遗留（环境阻塞，见 `docs/usum/qa/g2-acceptance.md` §8）。
- 下一步：G4 / Phase 4（规划 §9.6：第二/三岛、更多宝可梦、训练家战等，需用户确认范围），同时补 Android 构建链与真机。

## v3.2.0 — G2 / Phase 2：局域网联机 + Android 导入插件层（2026-12-26）

**主线**：Java 局域网服务端（登录/角色/世界入口/切图/玩家同步/聊天/SQLite 存档）+ Godot 网络客户端（连接/自动重连/快照插值/远端占位/聊天 HUD）在 PC 上真实联调打通；Android 导入插件层（SAF 选 CCI、流式导入、缓存清理、GDScript 桥、导出插件模板）代码完成，离线编译检查与 JVM 单测通过；**AAR/APK 构建与真机验证因环境阻塞列为 G2 遗留**。

### 新增

- **服务端（`java/server/`，Java 17）**：`Main` / `ServerConfig` / `WsServer`（自研 RFC6455 WebSocket，零第三方依赖，除 SQLite JDBC）/ `Json` / `Db`（SQLite 持久化：accounts/characters/player_state/party/inventory/flags/battle_sessions）/ `GameHub`（世界入口、地图广播、移动校验、聊天限流、500 ms 节流持久化）/ `ProtocolHandler`（协议 v1 信封与消息分发）；`build.ps1 -Task build|test`（`--release 17`，`-Xlint:all` 无告警）、`run.ps1 -Port/-Database/-Maps`；启动 `ws://0.0.0.0:7777`；`libs/sqlite-jdbc-3.46.1.3.jar` 入库（根 `.gitignore` 加 `!java/server/libs/sqlite-jdbc-*.jar` 例外）。
- **网络客户端（`gdscript/net/`）**：`usum_net_client.gd`（信封 v1 编解码、连接状态机、请求-响应配对、自动重连 + 指数退避）、`usum_net_interpolator.gd`（两帧 100 ms 延迟插值）、`usum_net_peer_view.gd`（远端角色占位显示）、`usum_net_session.gd`（`scenes/usum/usum_test.tscn` 新增 `NetSession` 节点：登录/进图/移动上报/快照应用/重连恢复位置/聊天与状态 HUD）。
- **联机测试（`gdscript/tests/`）**：`usum_net_client_smoke.*`（mock 服务端，120 项）、`usum_net_mock_server.gd`、`usum_net_live.*`（真实服务端单客户端，20 项）、`usum_net_multiplayer_live.*`（同进程三客户端同图，15 项）、`usum_net_reconnect_live.*`（真实停服 6 s 后重连恢复位置，11 项）、`tools/pw_server_ctl.ps1` 与 `tools/reconnect_outage.ps1`（外部编排停服/重启）。
- **Android 导入插件层（`android/`、`gdscript/android/`）**：Gradle 工程（`settings.gradle.kts`、`build.gradle.kts`、`usum-importer/`：`UsumImporterPlugin.java`、`UsumImportJob.java`、`SafUriStreams.java`、`AndroidManifest.xml`、`compileStub/`、`src/test/`）；`compile-check.ps1`（javac 离线编译检查 + JVM 单测 10 项）；`plugin-addon/`（Godot v2 导出插件模板）；`gdscript/android/usum_android_bridge.gd` 与桌面自测 `usum_android_bridge_selftest.gd`（16 项）；`android/README.md` 构建/测试/阻塞说明。
- **文档**：`docs/usum/qa/g2-acceptance.md`（G2 验收汇总）、`g2-server.md`、`g2-client-net.md`、`g2-android.md`；`java/server/README.md`、`android/README.md`。

### 变更

- `.gitignore`：移除 `/android/`（Android 源码入库；`build/`、`.gradle/`、`local.properties` 仍忽略）；新增 `!java/server/libs/sqlite-jdbc-*.jar`。
- `scenes/usum/usum_test.tscn` 挂 `NetSession`（未配置服务器时 `auto_connect` 默认关闭，不影响 G1 场景行为）。
- 服务端运行参数 `run.ps1 -Database`（避免 `-Db` 与 PowerShell `-Debug` 别名冲突）；`build.ps1`/`run.ps1` 需 `-ExecutionPolicy Bypass`。

### 修复

- `usum_net_session.gd`：`pass` 为 GDScript 关键字，登录参数改名 `secret`；进图时加 `_loading_from_server` 防重入。
- 断线测试编排：Godot 内 `OS.execute` 启动服务端脚本会继承子进程管道导致阻塞 → 改为外部 PowerShell 编排（`reconnect_outage.ps1` 后台驱动，Godot 场景只连接与服务端交互）。

### 验证（2026-12-26，本机）

- 服务端：`build.ps1 -Clean -Test` → `SUMMARY pass=52 fail=0`，`BUILD OK`。
- 网络客户端：mock 冒烟 `120/120`；真实服务端单客户端 `20/20`；同图三人 `15/15`（互见、行走 3.20 m、远端占位跟随 3.211 vs 3.247、聊天回显、三客户端 peer_count=2/2/2）；断线重连 `11/11`（状态 `connected→authenticating→in_world→reconnecting→in_world`，位置恢复 delta=0.000 m）。
- Android：`compile-check.ps1` → `COMPILE-CHECK PASSED`、JVM 单测 `10/10`；桥桌面自测 `16/16`；GDScript 校验 `usum_android_bridge.gd` valid。
- G1 回归：`usum_world_smoke` 54/54、`usum_transition_smoke` 54/54、`usum_cache_smoke` 17/17。

### 已知限制 / 下一步

- **Android 未完成（G2 遗留）**：本机无 Gradle、`services.gradle.org` 不可达、无 Godot 4.8 导出模板（`godot-lib.aar`）、无设备/AVD → AAR 构建、APK 导出、SAF/真机联调、真机帧率/内存/导入耗时均未测（§2 第 3、4 条与任务 4）。解阻塞步骤见 `docs/usum/qa/g2-acceptance.md` §8。
- 服务端：明文 `ws://` 无 TLS；token 仅内存；反作弊仅速度/seq/坐标范围；party/inventory/flags/battle_sessions 仅建表未接协议；聊天不持久化；无 CI。联机仅本机回环实测，局域网跨机未测。
- 下一步：G3（Showdown Gen7 sidecar、1v1 野生 PvE、战斗断线重连）；同时补 Android 构建链与真机验证。

## v3.1.0 — G1 / Phase 1：PC 单地图 2.5D 原型（2026-12-25）

**主线**：CCI → Java 导入器 → World-Convert（GFModel → glTF）→ Godot 2.5D 世界（真实 `area_3070` 缓存加载 + 60 s 行走）首次贯通；双图预加载/短转场、占位 NPC/触发点/对话、相机遮挡与高度差冒烟全绿。

### 新增

- **导入器核心（Java，`java/importer/`）**：`usum-core` 纯 Java 零依赖实现 NCSD/NCCH/RomFS/GARC/LZ11/CCI 读取；`cli` 支持 `inventory` / `extract` / `cache` / `cache-info`；`build.ps1 -Task build|test|inventory|...`（JBR 25，`--release 17`）；合成字节单测 + `requires-local-rom` 真实 CCI 集成测试（未设 `POKEWORLD_USUM_CCI` 自动 SKIP）。
- **World-Convert（Python，`python/usum/`）**：`wc_garc.py` / `wc_parse.py`（BG/PC/CM 统一 GFModel、材质、mesh、ETC1/ETC1A4/RGBA8/L8 等贴图解码）/ `wc_convert.py`（手写 GLB：`scene.glb` + `textures/*.png` + `meta.json` + `walkable.json` + `conversion-report.json`，含 `timings.totalMs`）/ `wc_verify.py`（GLB 结构、accessor、贴图、报告一致性校验；缺失文件与失败信息中文可读、exit code 区分）。
- **Godot 2.5D 世界（`gdscript/usum/`、`scenes/usum/`）**：`usum_test.tscn` 测试入口；`usum_world.gd`（地图加载/切换、双图预加载状态机、短转场编排、对话/触发点、失败回退 warning）、`usum_camera.gd`（yaw 45°/pitch 40°/FOV 30° 固定俯视透视，FOV 24–40° 缩放，球形遮挡扫掠拉近）、`usum_player.gd`（胶囊占位，WASD/手柄八方向归一化，坡道/台阶/水域/越界阻挡，掉落复位）、`usum_map_loader.gd`（`user://usum/maps/<id>/` 缓存读取，缺失回退占位图，trimesh 碰撞 + 遮挡元数据）、`usum_placeholder_maps.gd`、`usum_transition.gd`（0.72 s 非黑屏转场，峰值 alpha 0.45）、`usum_occlusion.gd`（遮挡透明 alpha 0.25，碰撞保持启用）。
- **测试**：`gdscript/tests/usum_world_smoke.*`（54 项）、`usum_transition_smoke.*`（54 项）、`usum_cache_smoke.*`（17 项：真实缓存加载 + 60 s 行走/边界，无缓存 SKIP）。
- **文档**：`docs/usum/qa/g1-importer.md`、`g1-world-convert.md`、`g1-client-world.md`、`g1-acceptance.md`（G1 验收 6 项逐条证据、命令、性能读数、已知限制）；`docs/usum/decisions/ADR-004-language-directories.md`。

### 变更

- 代码按编程语言分目录（ADR-004）：`scripts/usum` → `gdscript/usum`、`tests/usum` → `gdscript/tests`、`scripts/{net,battle,ui}` → `gdscript/{net,battle,ui}`、`importer-java/` → `java/importer/`、`server/` → `java/server/`、`tools/usum/` → `python/usum/`、`showdown-sidecar/` → `javascript/showdown-sidecar/`；`.gd`/`.tscn` 的 `res://` 路径、`.gitignore`、README 与 QA 文档同步更新。legacy（`scripts/{common,stage2,world}`、旧 `tests/`、`tools/{assets,littleroot,world}`）原位冻结不搬。
- 玩家朝向插值由 `Vector3.slerp()` 改为归一化叉积轴的 `rotated()`（规避 Godot 4.8 slerp 传未归一化轴给 `Basis.set_axis_angle` 的报错刷屏）。
- `wc_convert` 报告新增 `timings.totalMs`；`wc_verify` 增加 `__main__` 友好错误（缺参/缺文件/校验失败，中文提示 + 不同 exit code）。
- README 当前阶段、G1 入口与验收索引更新。

### 修复

- `usum_map_loader.gd` trimesh 遮挡回退在节点未入树时调用 `mi.get_path()` 报错 → `is_inside_tree()` 判断兜底。
- 真实缓存加载后玩家可站地、行走 60 s 不穿地、不出界、无回落复位（`usum_cache_smoke`）。

### 验证（2026-12-25，本机）

- 导入器：无 ROM `74/74`；带 `POKEWORLD_USUM_CCI` `76/76`；`inventory` 747 文件 / 333 GARC / `CTR-P-A2AA`。
- `wc_convert`：`area_3070` → 412 面 / 437 顶点 / 2 mesh / 3 材质 / 4 贴图 / 范围 `[-31.453,0,-32.562]..[31.453,44.375,32.562]`；`timings.totalMs` 1284–1336 ms；两次运行产物 SHA-256 一致。
- `wc_verify`：`ok:true`；删缓存后重建流程 exit 0 且可读错误路径验证通过。
- Godot：`usum_world_smoke` 54/54；`usum_transition_smoke` 54/54（0.720 s / 44 帧，peak alpha 0.45）；`usum_cache_smoke` 17/17（含 60 s 行走：`min_y=2.500`、`resets=0`、`max_abs_x=26.57`、`max_abs_z=29.97`、`on_floor=true`）。

### 已知限制 / 下一步

- 真实图 `meta.json` 的 `neighbors/entrances/npc/trigger` 为空（区域表未解码）；真实双图切换、NPC、触发点目前只在占位图生效。
- 未做骨骼/蒙皮、材质颜色常量、UV 变换、贴图过滤寻址；`water/blocked` 矩形为空。
- 性能只有 headless 读数；**PC 1080p/60fps 未实测**，需带渲染会话补测（详见 `docs/usum/qa/g1-acceptance.md` §6）。
- 跨机可复现未实测。
- 下一步：G2（Android + 局域网联机）。

## v3.0.0 — G0 / Phase 0：地基冻结与 USUM 新规划落地（2026-12-25）

**范围切换**：项目由「丰缘单机 3D 原型（V2.1）」转为「USUM / 阿罗拉 2.5D 宝可梦网游（V3.0 方案 A）」。

### 新增
- 项目唯一执行规划 `docs/project-plan-v3.md`（V3.0）与主方案 `docs/usum/implementation-plan-A.md` 入库。
- USUM 资源基线证据 `docs/usum/evidence/usum-inventory.json` 与研究探针 `python/usum/usum_probe.py` 入库。
- V3.0 目录骨架（`gdscript/{usum,net,battle,ui,tests}`、`scenes/{usum,ui}`、`data/usum`、`shaders/usum`、`java/importer/`、`java/server/`、`javascript/showdown-sidecar/`、`python/usum/`、`protocol/`、`docs/usum/`、`docs/legacy/`）及各自 README。
- 协议 v1：`protocol/v1/schema.json`（信封 + 消息载荷）、`protocol/v1/examples.json`、变更规则。
- 文档：`docs/usum/environment.md`（本机环境基线）、`docs/usum/team.md`（角色/所有权/G1 分工）、`docs/usum/qa/g0-baseline.md`（G0 验收证据）。
- ADR-001（首版范围）、ADR-002（目录与 Godot 留根）、ADR-003（协议版本与缓存 manifest）。

### 变更
- 仓库迁移到 `D:\Code\pokeworld`（Godot 工程根 = 仓库根，`project.godot` 保留根目录；`config/name` 改为 `pokeworld`）。
- `.gitignore` 增加任务中心 `.agents/`；rom/keys/提取物禁提交规则保持。
- 根 `README.md` 重写为 V3.0 入口（当前阶段、结构、启动/测试命令、发布节奏）。

### 冻结 / 保留
- 旧丰缘工程冻结为基线提交 `2fac968`、分支 `legacy/hoenn-v2.1`、tag `legacy-hoenn-v2.1`；旧代码与文档原位保留，不再演进。
- legacy 回归：world_tools 14/14，littleroot 35/35，m1 48/49（1 项原有失败，见 G0 基线记录）。

### 已知缺口 / 下一步
- GitHub 仓库 `BathedSummer/pokeworld` 尚不存在且当前 token 无建仓权限 → 本阶段提交已备好，待建仓后推送。
- 工具链：无 JDK 17/21（仅 Android Studio JBR 25）、无 Gradle、`services.gradle.org` 不可达、Node 为 26.15.1（非 20 LTS）、无 Godot Android 导出模板、无 AVD/真机 → 见 `docs/usum/environment.md` 处置方案。
- G1 首战：Java 导入核心（NCSD/NCCH/RomFS/GARC/LZ11）→ BG/BCH 转换 spike → Godot 2.5D 场景。
