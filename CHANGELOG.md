# 更新记录（大版本修改说明）

> 规则：每个大阶段（G0 / G1 / G2 / G3）结束时才推送一次远程仓库，并在此文件追加该阶段的**大版本修改说明**。
> 两个大版本之间改动超过 1000 行时，阶段代码先提交到 `release` 的子分支 `feature/<阶段>`，验收后合并进 `release`。
> 阶段内只做本地提交；不推送。

## v3.2.0 — G2 / Phase 2：Android SAF 导入 + 局域网联机最小闭环（2026-12-26）

**目标**：在 G1 的单机原型上补齐 Android 侧 ROM 导入入口与同图联机最小闭环（认证、快照、移动、聊天、切图、持久化）。

### 新增：Android SAF 导入（`java/importer/android/` + `godot/scripts/android/`）
- 新增无 Gradle 构建的 Android 插件工程：`PokeWorldSafImport`（GodotPlugin）、`SafImportSession`、`SafByteSource`、`AppPrivatePaths`、`ImportCore`（64 KiB 缓冲、取消/进度、路径逃逸校验、回退复制）、`RangeSource`/`FileChannelRangeSource`。
- SAF `ACTION_OPEN_DOCUMENT` 只打开只读文件描述符（`openFileDescriptor("r")` + `FileChannel` 位置读），默认不复制 3.4 GiB CCI；`setCopySource(true)` 才走 app 私有目录回退复制。清单无任何 `uses-permission`，无 Activity/Service/Receiver/Provider；minSdk 26。
- 产物：`godot/android/plugins/pokeworld-saf-import.aar`（69,649 字节，SHA-256 `fb8f2ebec4bf4f18fc82f0fe50eb41dd6515dfb86bd953f28434da6a99b071ea`）与 `.gdap`；`java/importer/android/build/` 已忽略。
- `godot/scripts/android/usum_saf_import.gd` 桌面包装在无插件时返回 `E_UNAVAILABLE`，不崩溃。
- 验证：`ImportCoreTest` 104 通过 / 0 失败；Godot 无头包装自检 35 通过 / 0 失败；AAR 清单/类校验通过。
- 限制：无 Android 真机/AVD、无 Godot 4.8 Android 导出模板，SAF 真机回调与 APK 打包未验证；Godot 侧完整提取写入仍待接 G2 后续。

### 新增：Java 权威服务端（`java/server/`）
- 11 个源文件：`Main`、`GameServer`、`WsEndpoint`、`Protocol`、`ProtocolError`、`Database`、`PasswordHasher`、`Maps`、`GameMap`、`ClientSession`、`ServerConfig`；Java-WebSocket 1.6.1 + sqlite-jdbc 3.55.0.0 + Gson 2.13.2（依赖自动下载到 `java/server/lib/`，不入库）。
- 实现协议 v1 最小集：`auth.login`（首次自动注册，PBKDF2-SHA256 120,000 次迭代，不存明文）、`auth.ok`、`world.enter`、`world.snapshot`（`players` 不含自己）、`player.move`（10 Hz 转发、seq/速度/边界校验、不回显发送者）、`chat.send`/`chat.message`（同图广播含发送者，5 条/2 秒）、`world.map_change`/`world.map_changed`（`entranceId` 必填）、`ping`/`pong`、`error`。
- SQLite 落库账号/角色/位置，断线重连与同 DB 重启可恢复；`battle.action` 明确返回 `NOT_SUPPORTED`（G3 再接）。
- 运行脚本：`build.ps1`、`test.ps1`、`run.ps1`（修复 `-Db` 与 PowerShell `-Debug` 别名冲突）；默认 `0.0.0.0:8765`，默认 DB `java/server/data/pokeworld.db`。
- 验证：`ServerTest` 24 场景 / 352 通过 / 0 失败；CLI 启动与 `--help` 冒烟通过。

### 新增：Godot 网络客户端（`godot/scripts/net/`）
- 6 个脚本约 1,777 行：`net_protocol`（信封/JSON 容错）、`net_ws_transport`（`WebSocketPeer` 封装）、`net_session`（认证、10 Hz 上报、指数退避 1/2/4/8/15 s、心跳）、`net_remote_players`（胶囊 + Label3D 差异更新/插值）、`net_ui`（登录/聊天/错误横幅）、`net_controller`（世界接入与输入锁）。
- 世界挂接：`usum_world.gd` 仅新增 `_setup_net()`、`apply_net_self_snapshot()`、`apply_net_map_changed()`、`_apply_net_pose()`、`map_changed` 上报与回环保护；G1 移动/地图逻辑未改。
- 登录面板默认 `ws://127.0.0.1:8765`；`T` 聚焦聊天；聊天输入时锁定玩家移动；支持 `--server-url/--net-user/--net-pass`。
- 验证：纯逻辑 333 / 0；世界集成 36 / 0；真实服务端 `net_smoke` 41 / 0（认证/快照/双客户端互见与移动/聊天/切图往返）；G1 回归 `usum_world_smoke` 9/9、`usum_transition_smoke` 54/0。

### 联调与验收
- 本机同时运行 Java 服务端与 Godot 图形客户端，登录 `lead_visual` 后连接成功；第二个真实 `NetSession` 以 `lead_visual_b` 上线，同图可见、移动同步、聊天消息显示，完成双人联机最小闭环。
- 大版本间新增/修改超过 1000 行，整个 G2 先在 `feature/g2-android-online` 开发，验收后合并 `release` 并打 `v3.2.0`。

### 文档
- 新增 `docs/usum/android-saf.md`、`docs/usum/qa/g2-android.md`、`docs/usum/qa/g2-server.md`、`docs/usum/qa/g2-client.md`；更新根 `README.md` 与 `docs/usum/README.md`。
- `.gitignore` 追加 `java/server/out-test/`、`java/server/data/`、`java/server/lib/`。

### 已知边界 / 下一步（G3）
- Android 真机 SAF 实际操作与 APK 导出未验证；无 WSS/TLS；真实服务端被 kill 后的自动重连恢复链未在冒烟中覆盖；跨机局域网/防火墙未验证。
- G3：接入 Showdown Gen7 sidecar，完成 1v1 野生 PvE 战斗闭环（服务端 `battle.action` 当前 `NOT_SUPPORTED`）。

## v3.1.0 — G1 / Phase 1：PC 单地图 2.5D 原型（2026-12-25）

**目标**：读 USUM CCI → 转出一张阿罗拉地图 → 在 Godot 2.5D 里走起来。

### 仓库结构（按编程语言分目录）
- 仓库重组为按语言分目录：`godot/`（GDScript Godot 工程）、`java/importer/`、`java/server/`、`python/tools/usum/`、`javascript/showdown-sidecar/`、`protocol/`、`docs/`。
- Godot 工程根移到 `godot/`，`project.godot` 的 `run/main_scene` 改为 `res://scenes/usum/usum_test.tscn`，移除旧仓库的 MCP 编辑器插件 autoload；输入映射（WASD/方向键/Shift）保留。
- `.gitignore` 维持 ROM / keys / 提取物 / 构建产物禁提交规则。

### 新增：Java 导入器（`java/importer/`）
- `pokeworld.usum.core`：NCSD、NCCH、RomFS、GARC（CRAG/OTAF/BTAF）、LZ11、`UsumCci`、`Inventory`、`Manifest`、JSON 读写。
- `pokeworld.usum.cli.Main`：`inventory | extract | cache | cache-info | help | version`。
- 无 Gradle 构建：`build.ps1`（JBR JDK 25 `--release 17`，零第三方依赖），任务 `build/test/inventory/extract/cache/cache-info/clean`。
- 自研断言 runner + 合成字节单测（LZ11 / NCSD / NCCH / RomFS / GARC / 错误路径 / 合成 CCI 端到端）+ 真实 CCI 集成测试（`POKEWORLD_USUM_CCI`）。
- 实测：无 ROM 74 通过 / 0 失败；带 CCI 76 通过 / 0 失败。真实盘：747 文件 / 333 GARC / `CTR-P-A2AA` / `00040000001B5000`；`a/0/8/6` 1500 条目、852 带数据，entry 1 sub 0 LZ11 3584 → 14208 字节。

### 新增：世界转换 spike（`python/tools/usum/`）
- 纯标准库脚本 `wc_*.py`：GARC 读取、BG/PC/CM 模型解析、纹理索引、GLB 导出、校验与探针（`usum_probe.py`）。
- 实测样例：`a/0/8/2` 条目 3070 → `scene.glb` 31620 字节 / 412 三角形 / 出生点 (2100, -20, 2130.73)；`a/0/8/6[672]`；PC `a/0/9/4[1]` ↔ tex[2]；CM `a/2/0/0[2]`。
- 输出到 `user://usum/maps/<map_id>/`：`scene.glb`、纹理、`meta.json`、`collision` / `walkable.json`（当前为 AABB / 占位）。
- 已知限制：无蒙皮、材质颜色与 UV 变换未完整还原，碰撞/可行走尚未接入真实网格。

### 新增：Godot 2.5D 客户端（`godot/`）
- `scripts/usum/`：`usum_world`（连接点、地图切换、预加载）、`usum_map_loader`（读 `scene.glb` + meta，回退占位图）、`usum_placeholder_maps`、`usum_camera`（固定俯视 yaw 45° / pitch 40° / FOV 30°）、`usum_player`（胶囊体、走 4 / 跑 6、坡度 46°、台阶 0.3）、`usum_transition`（0.72s 淡入淡出 + FOV 轻推）、`usum_occlusion`。
- `scenes/usum/usum_test.tscn` 入口场景；`tests/usum/` 两套无头冒烟（`usum_world_smoke`、`usum_transition_smoke`）均 54/54 通过。
- 真实 `scene.glb` 尚未接入自动缓存映射，使用占位地图验证镜头/移动/转场链路。

### 文档
- 新增 G1 QA：`docs/usum/qa/g1-importer.md`、`g1-world-convert.md`、`g1-client-world.md`。
- 收录项目规划 V3.0（`docs/project-plan/`）；保留 ADR-001/002/003、环境基线、团队分工与 G0 基线。
- 根 `README.md` 重写：语言分目录结构、分支/发布规则、G1 跑法与文档索引。

### 已知缺口 / 下一步（G2）
- 真实网图（BG/BCH → glTF）与缓存写入端到端接线、碰撞/可行走真实数据。
- Android 构建链与 SAF、Java 服务端（WebSocket + SQLite）、协议 v1 联机最小闭环。
- 工具链环境：无 Gradle、JDK 仅 JBR 25（以 `--release 17` 锁定）、Node 26、无 Android 导出模板/真机。
