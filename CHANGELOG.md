# 更新记录（大版本修改说明）

> 规则：每个大阶段（G0 / G1 / G2 / G3 / G3.5）结束时才推送一次远程仓库，并在此文件追加该阶段的**大版本修改说明**。
> 阶段内只做本地提交；不推送。

## 未发布 — G3.7 好奥乐市 ↔ 1 号道路可玩闭环（2026-12-26）

- **新增 `gdscript/usum/usum_route_1.gd`**：内置 `route_1` 野外场景（起伏草原、4 块高草区、树木/岩石/路牌、东侧水域、城市入口），`WildTrigger_*` 触发区带 `battle=true` meta，城市/道路双向预加载与过图。
- **城市补全（`gdscript/usum/usum_heahea_city.gd`）**：新增北口 `to_route_1` 与 `route_1` 邻居；7 个可交互物（海风导游、宝可梦中心、好奥乐市场、海风民居、棕榈之家、北出口路牌、港口导览牌），`E` 触发；宝可梦中心治疗并计数。
- **客户端（`gdscript/usum/usum_world.gd` / `usum_placeholder_maps.gd`）**：草丛触发改为联网请求战斗（离线提示、不计数），设施 `heal`/对话交互接入；注册 `heahea_city`/`route_1` 并互指入口；提示文案更新。
- **服务端**：`Maps.java` 增加 `heahea_city`（边界 ±34）与 `route_1`（X ±20 / Z ±22）及入口出生点；`BattleRules.java` 增加 `route_1` 遭遇 `pikipek`（tackle/growl/quickattack）；旧占位地图行为不变。
- **测试**：`heahea_city_smoke` 15/0；新增 `route_1_smoke` 13/0；`java/server/test.ps1` 818/0；临时 Java 冒烟验证新地图出生/入口/遇敌；G1 回归 `usum_world_smoke` 54/0、`usum_transition_smoke` 54/0。
- **文档**：新增 `docs/usum/qa/g3.7-town-route.md`，更新根 README、`docs/usum/README.md`。
- **状态/边界**：仅提交到 `feature/g37-town-route`，不推送 release，等待用户下一步；场景仍为低精度程序化体，商店仅对话占位、NPC 不移动、高草遇敌需联网。

## 未发布 — G3.6 好奥乐市程序化 3D 街区（2026-12-26）

- **新增 `gdscript/usum/usum_heahea_city.gd`**：内置 `heahea_city` 地图，纯程序化网格，不读取 ROM/缓存。`height_at()` 提供带丘陵/海岸起伏的地形高度，广场与每栋房屋用平滑垫层压平；生成地形网格与 trimesh 碰撞、水面、主街/横街/港口路、广场喷泉、9 栋带屋顶/门窗/碰撞与名称牌的房屋、树木、路灯、码头与 Label3D。
- **地址街道布局**：`House_West_South`、`House_East_South`、`House_West_North`、`House_East_North`、`House_South_West`、`House_South_East`、`House_Hill`，以及 `Shop_Market`、`Pokemon_Center`；店铺/宝可梦中心位于广场西北与东北方向，民居沿主街与南侧排布。
- **地图接入**：`usum_placeholder_maps.gd` 的 `has/descriptor/build` 增加 `heahea_city` 分支；`scenes/usum/usum_test.tscn` 根节点设置 `start_map_id = "heahea_city"`；`project.godot` 的 `run/main_scene` 仍为 `res://scenes/usum/usum_test.tscn`（G3.5 已切换）。
- **验证**：`gdscript/tests/heahea_city_smoke.tscn` 无头通过 10/0（默认地图、地标节点、地形起伏、出生落地、短距离行走）；`godot_run_headless` 主场景 5 帧无错误；实际渲染截图确认房屋、道路、水面、树木和玩家可见、玩家可沿路移动。
- **已知边界**：建筑/植被为低精度占位几何，碰撞与相机遮挡较简化；`heahea_city` 当时未加入 Java 服务端地图表（G3.7 已接入并新增 `route_1`）；本次不涉及协议、服务端、战斗和素材本体。

## 未发布 — 移除丰缘 legacy、切换主场景、追加素材与动画约束（2026-12-26）

- **删除 Godot 工程中的旧丰缘内容**：`scenes/main.tscn`、`scenes/player.tscn`、`scenes/littleroot/`、`scripts/`、`assets/littleroot/`、`tests/`、`tools/`、`shaders/stage2/`、`data/world/`、`_legacy/` 及残留 `godot/`；历史文档与 git 历史保留。
- **主场景**：`project.godot` 的 `run/main_scene` 改为 `res://scenes/usum/usum_test.tscn`；旧 M1/Stage 2 回归入口随之移除。
- **规划手册（V3.0.1）**：三份规划副本同步新增 2.4 节硬约束——角色形象可自定义且不使用 USUM 主角形象；精灵图像/音效/UI 名称可使用其他世代贴图或 mod，不强制全部来自 USUM；人物/精灵的骨骼动画全部暂不做，后期用 2D 像素 + 8 方向动画。同步更新 ADR-001/002/004 与 README。
- **代码同步**：`usum_player.gd` 不再自动加载 USUM 训练家/主角模型；改由 `LocalAssets.load_player_model()` 读取 `POKEWORLD_PLAYER_MODEL`、`playerModel` 配置或 `user://usum/player-model.glb`，缺省保留胶囊占位。
- **不涉及**：协议、服务端、sidecar、战斗逻辑、素材本体（仍全部在仓库外）。

## v3.4.0 — G3.5 / Phase 3.5：本地官方素材接入 + 3D 战斗舞台（2026-12-26）

**主线**：把本地解析/转换的 USUM 官方模型、贴图、文本、音频接入正式 Godot 工程，战斗从纯 UI 升级为 3D 舞台 + 简化事件演出，并用本地训练家模型替换玩家胶囊外观。**所有 ROM/keys/提取素材均只留在仓库外**（默认 `D:/Pokemon.onl/usum-local`），缺素材时完整回退占位；协议、服务端、sidecar 不改。G3.5 提交到 `feature/g3-local-assets`。

### 新增

- **素材读取层（`gdscript/assets/`）**：`local_assets.gd` 按 `POKEWORLD_LOCAL_ASSETS` → `user://usum/local-assets.json` → 默认本机目录解析素材根；提供物种/训练家到模型目录的映射（10 个已核对物种 + trainer_2…trainer_12）、`load_model()`、`cry_path()`、`load_text()` 与失败回退；说明见 `gdscript/assets/README.md`。
- **3D 战斗舞台（`gdscript/battle/battle_stage_3d.gd`）**：独立 SubViewport + World3D、圆台、相机和灯光；用 GLB 包围盒按高度归一化（我方 1.15 m / 敌方 0.95 m）并居中落地；按 `event_queued` 顺序播放 `move` 冲刺 + 叫声、`damage` 抖动 + 飘字、`heal/status/switch/faint/end` 简化表现；无模型回退胶囊。
- **战斗 UI/控制器集成**：`battle_ui.gd` 左侧 60% 保留原中文面板、右侧 40% 为 `StageHost`；`battle_controller.gd` 创建舞台并把 `battle.start` / 事件 / 清空转发给舞台；结果面板收在左 60%，不遮挡模型。
- **玩家外观**：`usum_player.gd` 在 `_ready()` 用 `LocalAssets` 加载 `trainer`（trainer_2）GLB，按 1.62 m 归一化并底部对齐，失败时保留原胶囊；碰撞/移动逻辑不变。
- **测试**：新增 `gdscript/tests/battle/test_local_assets.tscn`（56 通过 / 0 失败：映射、真实 GLB 加载、文本、舞台事件、回退）；`test_battle_ui` 165/0、`test_battle_world` 58/0、`test_battle_logic` 207/0、真实服务端 E2E 15/0 保持通过。
- **文档/证据**：`docs/usum/qa/g3-local-assets.md` 记录本地解析方法、正确 USUM 模型槽位（Pikachu 334、Charizard 64、Rattata 235、Rowlet 9307、Decidueye 9325、Mimikyu 10198、Solgaleo 10351、Necrozma 10432 等）、文本/音频处理与验证结果；本地查看器与截图在仓库外 `D:\Pokemon.onl\usum-local`。

### 已知边界 / 下一步

- 转换器只处理静态网格，UV 变换/采样器未完全应用，无骨骼/蒙皮动画；舞台演出为简化位移/抖动/飘字。
- 模型映射只覆盖 10 个已核对物种与训练家槽位；其余物种回退占位。`species_zh.json` 的私用区字符尚未映射，战斗 UI 名称仍以 Showdown id 为主。
- 音频只验证 BGM/ME 与部分从 BCSAR 切出的 CWAV，音效编号未映射官方名称；Android 真机/APK 与 SAF 全链路仍未验证。
- 下一步：继续补全资源管线与素材映射，再进入 G4 规划；本机可运行独立查看器 `D:\Pokemon.onl\usum-local\godot-viewer` 查看 10 个模型与 Pikachu vs Rattata 战斗。

## v3.3.0 — G3 / Phase 3：1v1 野生 PvE 战斗闭环（Showdown Gen7）（2026-12-26）

**主线**：在 G2 联机底座上接入 Node.js `pokemon-showdown` Gen7 sidecar，打通 `battle.request → battle.start → battle.action → battle.event → battle.end`：服务端权威编排与 SQLite 持久化、客户端战斗 UI/状态机/输入锁、真实引擎 E2E 冒烟。G3 先提交到 `feature/g3-battle`，验收后合并 `release` 与 `main`。

### 新增

- **Showdown Gen7 sidecar（`javascript/showdown-sidecar/`）**：stdio JSON Lines 协议（`hello` / `battle.create` / `battle.action` / `battle.state` / `battle.forceEnd` / `battle.destroy`）；`src/sidecar.js` 入口、`normalizer.js`（Showdown 原始行 → `turn/move/damage/heal/status/...` 归一化事件）、`team.js`、`rng.js`；依赖 `pokemon-showdown@0.11.11`（`gen7customgame`，`noCatch`）。测试 `npm test` 40/40 通过（协议、战斗、数据映射、15 条测试向量、真实子进程 stdio 链路；`Math.random` 禁用检查）。
- **战斗数据（`data/usum/battle/`）**：`species.json` 82 个 Gen7 物种、`moves.json` 53 个招式、`test-vectors.json` 15 条（克制/麻痹/睡眠/天气）。
- **Java 服务端战斗编排（`java/server/`）**：`BattleManager`（每角色单活跃战斗、请求/动作校验、事件按 seq 转发、断线重连快照重发、run/capture 结算、DB 落库）、`BattleRules`（遇敌表、默认 pikachu L5、确定性捕获 `1 - hp/maxHp`）、`BattleSession`、`SidecarProcess`（进程生命周期、5 s 超时、崩溃隔离）。新增错误码 `BATTLE_NOT_FOUND`、`BATTLE_ACTION_INVALID`、`BATTLE_CAPTURE_MISSED`（捕获失败即时反馈、不推进回合）、`BATTLE_UNAVAILABLE`。新增 `battle_sessions` / `battle_results` 表；`battle.request`/`battle.action` 取代 G2 的 `NOT_SUPPORTED`。
- **Godot 战斗客户端（`gdscript/battle/`）**：`battle_state.gd`（纯状态机，按 battleId+seq 去重/乱序容错、HP/状态/回合/天气/日志）、`battle_controller.gd`（网络接线、动作锁定/回滚、8 s 看门狗、错误处理、结果关闭）、`battle_ui.gd`（运行时自建中文战斗 UI：双方 HP、等级、状态、招式、精灵球、逃跑、日志、结果面板）；`net_controller`/`net_session`/`net_protocol` 接线，`usum_world.gd` 战斗中锁定移动/交互。联网后按 **B** 请求野生战斗。
- **协议**：`battle.request`（C→S）与 `battleSide` 可选 `status`/`moves` 加入 `protocol/v1/schema.json`、`examples.json`、`protocol/README.md`、`CHANGELOG.md`；sidecar 契约与数据映射文档写入 `docs/usum/battle/`。
- **测试**：sidecar 40/40；Java `ServerTest` 814 断言 / 0 失败（新增 T25–T33：请求/事件 seq/run/capture/保留动作校验/重连快照/sidecar 崩溃/重启/多角色隔离）；Godot 战斗逻辑 207/207、UI 165/165、世界集成 58/58、真实服务端 E2E 15/15；网络回归 333/333、36/36；G1 回归 54/54、54/54、17/17；Android ImportCore 104/104。
- **文档**：`docs/usum/battle/{sidecar-protocol,event-normalization,data-mapping,test-vectors}.md`、`docs/usum/qa/g3-server.md`、`docs/usum/qa/g3-client.md`。

### 已知边界 / 下一步

- 战斗暂无逐条演出动画、PP/属性/威力展示与切换 UI；`switch` 首版无替补（服务端拒绝）；玩家队伍目前为固定 pikachu L5，`party` 表未接线；遇敌表只覆盖 `placeholder_a`/`placeholder_b` 两张占位地图。
- 真实 sidecar 的 live E2E 依赖 `node_modules`，为可选冒烟；重连恢复 E2E 尚未在真实服务端覆盖（假 transport 已覆盖）。
- 捕获失败现在由 `BATTLE_CAPTURE_MISSED` 立即解锁重试；捕获成功暂无捕捉演出。
- 下一步：G1/G2 遗留的资源管线（SAF → ImportCore → 全地图/角色转换 → `user://usum` manifest 自动写入）与真实设备/APK 导出验证，再进入 G4 规划。

## v3.2.0 — G2 / Phase 2：Android SAF 导入 + 局域网联机最小闭环（2026-12-26）

**主线**：在 G1 单机原型的按语言分目录基线上，补齐 Android SAF 只读文件描述符导入入口、Java 权威服务端与 Godot 同图联机客户端（认证、快照、移动、聊天、切图、SQLite 持久化）；G2 先提交到 `feature/g2-android-online`，验收后合并 `release` 与 `main`。

### 新增

- **Android SAF 导入（`java/importer/android/` + `gdscript/android/`）**：无 Gradle 插件 `PokeWorldSafImport`（`GodotPlugin`、`SafImportSession`、`SafByteSource`、`AppPrivatePaths`、`ImportCore`、`RangeSource`/`FileChannelRangeSource`）；`ACTION_OPEN_DOCUMENT` 只打开只读文件描述符，默认不复制 3.4 GiB CCI；清单无权限、无 Activity/Service/Receiver/Provider，minSdk 26。AAR 位于 `android/plugins/pokeworld-saf-import.aar`（69,649 字节，SHA-256 `fb8f2ebec4bf4f18fc82f0fe50eb41dd6515dfb86bd953f28434da6a99b071ea`）与 `.gdap`；桌面包装无插件时返回 `E_UNAVAILABLE`。
- **Java 权威服务端（`java/server/`）**：11 个源文件（`Main`、`GameServer`、`WsEndpoint`、`Protocol`、`ProtocolError`、`Database`、`PasswordHasher`、`Maps`、`GameMap`、`ClientSession`、`ServerConfig`），Java-WebSocket 1.6.1 + sqlite-jdbc 3.55.0.0 + Gson 2.13.2；实现 `auth.login`（首次自动注册、PBKDF2-SHA256 120000 次）、`auth.ok`、`world.enter`、`world.snapshot`（玩家列表不含自己）、`player.move`（10 Hz 转发、seq/速度/边界校验、不回显发送者）、`chat.send`/`chat.message`（同图广播含发送者，5 条/2 秒）、`world.map_change`/`world.map_changed`（`entranceId` 必填）、`ping`/`pong`、`error`。SQLite 持久化账号/角色/位置；`battle.action` 返回 `NOT_SUPPORTED`。运行脚本 `build.ps1`、`test.ps1`、`run.ps1`；默认 `0.0.0.0:8765`、`java/server/data/pokeworld.db`。
- **Godot 网络客户端（`gdscript/net/`）**：`net_protocol`（信封/JSON 容错）、`net_ws_transport`（`WebSocketPeer` 封装）、`net_session`（认证、10 Hz 移动、指数退避 1/2/4/8/15 s、心跳）、`net_remote_players`（胶囊 + Label3D 中文名牌、差异更新与插值）、`net_ui`（登录/聊天/错误横幅）、`net_controller`（世界接入、输入锁）；世界挂接位于 `gdscript/usum/usum_world.gd`（`_setup_net`、`_sync_net_input_lock`、`apply_net_self_snapshot`、`apply_net_map_changed`、`_apply_net_pose`）。登录默认 `ws://127.0.0.1:8765`；`T` 聚焦聊天。
- **测试**：网络逻辑 333 通过 / 0 失败；世界集成 36 / 0；真实服务端 `net_smoke` 41 / 0（认证/快照/双客户端互见与移动/聊天/切图往返）；G1 回归 `usum_world_smoke` 54 / 0、`usum_transition_smoke` 54 / 0、`usum_cache_smoke` 17 / 0；Android `ImportCoreTest` 104 / 0、Godot 包装自检 35 / 0；服务端 `ServerTest` 24 场景 / 352 断言 / 0 失败。
- **文档**：`docs/usum/android-saf.md`、`docs/usum/qa/g2-android.md`、`docs/usum/qa/g2-server.md`、`docs/usum/qa/g2-client.md`；更新根 `README.md` 与 `docs/usum/README.md`。

### 变更

- 将 release 分支的 G2 内容合入 main 的按语言分目录布局：`gdscript/net/`、`gdscript/tests/net/`、`gdscript/android/`、`android/plugins/`；移除重复的 `godot/` 工程副本，G2 的 `res://` 路径与测试命令同步更新。
- `.gitignore` 调整：不再忽略整个 `/android/`，改由 AAR 目录入库；追加服务端运行产物 `java/server/out-test/`、`java/server/data/`、`java/server/lib/` 与 `*.iml` 忽略规则。
- `run.ps1` 移除 `[CmdletBinding()]`，修复 `-Db` 与 PowerShell 内置 `-Debug` 别名冲突。

### 已知边界 / 下一步（G3）

- Android 真机 SAF 实际回调与 APK 打包未验证；当前无 WSS/TLS；服务端中途 kill 后的自动重连恢复链未在真实冒烟覆盖；跨机局域网/防火墙未验证。
- Godot 侧完整 SAF → ImportCore → 全部地图/角色资源转换 → `user://usum` 缓存与 manifest 自动写入仍待接；真实缓存目前只验证了单张 `area_3070` 地图。
- G3：接入 Showdown Gen7 sidecar，完成 1v1 野生 PvE 战斗闭环（服务端 `battle.action` 当前 `NOT_SUPPORTED`）。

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
