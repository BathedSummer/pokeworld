# G2 / Phase 2 验收汇总（Android + 局域网联机）

> 日期：2026-12-25 / 2026-12-26 · 版本：**v3.2.0** · 依据：`docs/project-plan-v3.md` §9.4
> 分项 QA：[g2-server.md](g2-server.md) · [g2-client-net.md](g2-client-net.md) · [g2-android.md](g2-android.md)

## 1. 结论（先看这里）

- **PC / 局域网联机闭环：完成并实测通过。** Java 服务端（登录/角色/世界入口/地图切换/玩家同步/聊天/SQLite 存档）+ Godot 网络客户端（连接/自动重连/快照/插值/远端占位显示/聊天输入）+ 真实服务端联调全部跑通：
  单客户端联调 20/20、同进程三客户端同图 15/15、服务端停机 6 s 后重连恢复位置 11/11。
- **Android 侧：导入插件层代码完成（编译检查 + JVM 单测 + 桥桌面自测通过），但 AAR/APK 构建与真机验证未完成。**
  本机无 Gradle、`services.gradle.org` 不可达、无 Godot 4.8 导出模板（`godot-lib.aar`）、无设备/模拟器 → 规划 §9.4 验收项 3、4 与任务 4 **列为 G2 遗留**（见 §8）。

## 2. 规划 §9.4 验收对照

| # | 验收项 | 状态 | 证据 |
|---|---|---|---|
| 1 | 两台客户端（Android+Android 或 Android+PC）同图互见、移动、聊天；第三台加入能看到前两者 | ✅ **PC 实测**（Android 真机未测） | `gdscript/tests/usum_net_multiplayer_live.tscn` 15/15：真实服务端 `ws://127.0.0.1:7777`，2 个 `usum_test.tscn` 实例（带 NetSession）+ 第 3 个加入；互见、行走 3.20 m、远端 peer 节点跟随（3.211 vs 3.247，容差 1.0 m）、聊天送达/回显、三客户端 peer_count=2/2/2。单客户端联调 `usum_net_live.tscn` 20/20。 |
| 2 | 一台全部关闭并重启服务端后，客户端给出"服务器不可用/重连中"，不崩溃；重连后恢复位置/存档 | ✅ **PC 实测** | `gdscript/tests/usum_net_reconnect_live.tscn` 11/11：状态 `connected→authenticating→in_world→reconnecting→in_world`；停机 1.5 s 内世界继续运行；重启后角色位置恢复 **delta = 0.000 m**、snapshot 重下发、重连后可聊天。服务端侧 `restart.*` / `reconnect.*` 用例含在 52 项内；客户端重连状态机/退避在 mock 冒烟 120 项内。 |
| 3 | APK 内无 keys、无 ROM；安装包体积不因官方素材暴涨；缓存可在设置中清理 | ⚠️ **部分**：源码/JVM 层满足；APK 未构建、体积未测 | 仓库 `.gitignore` 禁 `*.cci`/`*.3ds`/`*.keys` 等；`UsumImportJob` 遇加密 CCI 直接返回 `ENCRYPTED_CCI`（无任何密钥逻辑）；缓存目录 `user://usum/` 可清理由 `UsumAndroidBridge.clear_cache()/cache_usage()` 暴露（JVM 单测 10/10 覆盖 range/清理）；桥桌面自测 16/16。**APK 体积、打包后内容未验证**（无构建链）。 |
| 4 | 记录安卓目标设备上的帧率/内存/导入耗时 | ❌ **未测** | 无 APK、无设备/模拟器。待环境就绪后在真机补测并回写本节。 |

## 3. 规划 §9.4 任务项对照

| 任务 | 状态 | 交付 |
|---|---|---|
| 1. `importer-android` AAR（SAF 选 CCI、进度、缓存、错误处理、流式读取） | ⚠️ 代码完成；Gradle/AAR 构建阻塞 | `android/`（Gradle 工程 + 插件/调度/SAF 流）+ `gdscript/android/usum_android_bridge.gd`；`compile-check.ps1` exit 0，JVM 单测 10/10 |
| 2. 服务端最小闭环（登录/角色/入口/切图/同步/聊天/SQLite） | ✅ 完成 | `java/server/`，`build.ps1 -Clean -Test` → 52/52 |
| 3. Godot 网络客户端（连接/重连/快照/插值/错误 UI） | ✅ 完成 | `gdscript/net/{usum_net_client,usum_net_interpolator,usum_net_peer_view,usum_net_session}.gd`；`scenes/usum/usum_test.tscn` 挂 `NetSession`（状态/聊天 HUD） |
| 4. Android 设备/模拟器真机验证 | ❌ 阻塞 | 见 §8 |

## 4. 验证命令与结果（2026-12-26 本机）

| 套件 | 命令 / 入口 | 结果 |
|---|---|---|
| 服务端 52 项 | `powershell -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\java\server\build.ps1 -Clean -Test` | `SUMMARY pass=52 fail=0`，`BUILD OK`（`--release 17`，`-Xlint:all` 无告警） |
| 服务端启动 | `... -File D:\Code\pokeworld\java\server\run.ps1 -Port 7777` | `POKEWORLD SERVER listening on ws://0.0.0.0:7777 db=…\build\data\pokeworld.db` |
| 网络客户端冒烟（mock） | `godot_run_headless(scene="gdscript/tests/usum_net_client_smoke.tscn")` | `SUMMARY pass=120 fail=0`（stderr 仅 2 条预期 warning） |
| 单客户端真实联调 | 服务端起在 7777 → `godot_run_headless(scene="gdscript/tests/usum_net_live.tscn")` | `LIVE RESULT: pass=20 fail=0 skip=0`，stderr 空 |
| 同图三人联机 | 服务端起在 7777 → `godot_run_headless(scene="gdscript/tests/usum_net_multiplayer_live.tscn")` | `SUMMARY pass=15 fail=0 skip=0`，stderr 空 |
| 断线重连恢复 | 见下 | `SUMMARY pass=11 fail=0 skip=0`，stderr 空 |
| Android 编译检查 + JVM 单测 | `powershell -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\android\compile-check.ps1` | `[test] RESULT passed=10 failed=0`，`COMPILE-CHECK PASSED`，exit 0 |
| Android 桥桌面自测 | `godot_run_headless(script="gdscript/android/usum_android_bridge_selftest.gd")` | 16 PASS / 0 fail，stderr 空 |
| G1 回归 | `usum_world_smoke.tscn` / `usum_transition_smoke.tscn` / `usum_cache_smoke.tscn` | 54/54 · 54/54 · 17/17 |

断线重连测试编排（服务端停机由独立进程驱动，不在 Godot 里 `OS.execute`——分离的子进程会继承管道让阻塞调用永不返回）：

```powershell
# 1) 服务端先起在 7777（run.ps1 -Port 7777，默认 DB）
# 2) 后台起停机编排：12 s 后停服、停 6 s、原端口原 DB 重启
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\gdscript\tests\tools\reconnect_outage.ps1 -Port 7777 -DownAfterSeconds 12 -DownSeconds 6
# 3) 立刻跑 Godot 测试
godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/usum_net_reconnect_live.tscn", timeout_ms=110000)
```

实测输出要点：

```
INFO state -> connected / authenticating / in_world
INFO feet_before=(3.2971, 2.6796, -0.0617) (walked to (3.2471, 2.6796, -0.0617))
PASS client.detects_server_down        (states=[..., "reconnecting"])
PASS world.alive_while_down
PASS client.reconnected_in_world       (states=[..., "reconnecting", "in_world"])
INFO feet_after=(3.2971, 2.6796, -0.0617) feet_before=(3.2971, 2.6796, -0.0617) delta=0.000
PASS position.restored_after_reconnect
PASS world_snapshot_reapplied
PASS client_usable_after_reconnect
SUMMARY pass=11 fail=0 skip=0
```

同图三人联机实测要点：

```
INFO world maps: w1=placeholder_a w2=placeholder_a        (占位图回退，服务器地图 id area_3070)
PASS both.in_world / teleport.to_server_spawn / peers.each_see_one
INFO world1 walked 3.20 m ((0.0471, 2.55, -0.0617) -> (3.2471, 2.6796, -0.0617))
PASS peer.follows_moved_player  (peer node 3.211 vs target 3.247)
PASS chat.send_ok / chat.received_by_peer / chat.echo_to_sender
INFO peer counts: p1=2 p2=2 p3=2
PASS third.in_world / third.all_see_two_peers
SUMMARY pass=15 fail=0 skip=0
```

## 5. 交付物清单（本阶段）

- **服务端（`java/server/`）**：`src/main/java/pokeworld/server/{Main,ServerConfig,WsServer,Json,Db,GameHub,ProtocolHandler}.java`、`src/test/java/pokeworld/server/ServerTestMain.java`、`build.ps1`、`run.ps1`、`.gitignore`、`libs/sqlite-jdbc-3.46.1.3.jar`（根 `.gitignore` 加 `!java/server/libs/sqlite-jdbc-*.jar` 例外入库）、`README.md`、`docs/usum/qa/g2-server.md`。
- **网络客户端（`gdscript/net/`）**：`usum_net_client.gd`（信封 v1 编解码、状态机、请求-响应配对、自动重连+指数退避）、`usum_net_interpolator.gd`（两帧插值 100 ms 延迟）、`usum_net_peer_view.gd`（远端占位显示）、`usum_net_session.gd`（挂到 `scenes/usum/usum_test.tscn` 的 `NetSession`：登录/进图/移动上报/快照/重连恢复/聊天 HUD）。
- **测试（`gdscript/tests/`）**：`usum_net_client_smoke.*`（120）、`usum_net_live.*`（20）、`usum_net_multiplayer_live.*`（15）、`usum_net_reconnect_live.*`（11）、`usum_net_mock_server.gd`、`tools/{pw_server_ctl,reconnect_outage}.ps1`。
- **Android（`android/`、`gdscript/android/`）**：`settings.gradle.kts`、`build.gradle.kts`、`gradle.properties`、`usum-importer/`（`build.gradle.kts`、`AndroidManifest.xml`、`UsumImporterPlugin.java`、`UsumImportJob.java`、`SafUriStreams.java`、`compileStub/`、`src/test/`）、`compile-check.ps1`、`plugin-addon/`（`plugin.cfg`、`export_plugin.gd`）、`gdscript/android/{usum_android_bridge.gd,usum_android_bridge_selftest.gd}`、`README.md`、`docs/usum/qa/g2-android.md`。
- **文档**：本文件、`docs/usum/qa/g2-{server,client-net,android}.md`、`CHANGELOG.md` v3.2.0、根 `README.md` 阶段表/G2 入口、`docs/usum/team.md` 记录。
- **`.gitignore` 变更**：移除 `/android/`（Android 源码入库；`build/`、`.gradle/`、`local.properties` 等规则仍在）；新增 `!java/server/libs/sqlite-jdbc-*.jar`。

## 6. 已知限制

- 服务端：明文 `ws://` 无 TLS；token 仅内存（重启失效、无 refresh）；反作弊仅速度/seq/坐标范围，无碰撞/可行走区校验；`party/inventory/flags/battle_sessions` 仅建表未接协议；聊天不持久化；`entranceId` 仅回显、统一用地图默认出生点；无 CI。
- 客户端：网络测试在同进程内跑 3 个 world 实例（真实 WebSocket，非进程间）；占位图 `placeholder_a` 与服务器地图 id `area_3070` 不一致时会回退占位图并 teleport 到服务器出生点；远端角色是 CapsuleMesh 占位；无登录/设置界面（`auto_connect` 默认 false，靠 `start_session` / 环境变量 / `--pw-net*` 参数）。
- 联调实测仅本机回环 `127.0.0.1`；局域网另一台机器未实测（防火墙/局域网发现未做）。

## 7. 与规划的偏差 / 需要知道的事

- 服务端常量按要求未明说的部分已补（写入了 `g2-server.md` §4）：token ~24 h、聊天 10 s/5 条、速度 12 m/s + 1.0 m slack + min dt 0.05 s、坐标 ±5000、DB 默认 `<serverDir>/build/data/pokeworld.db`。
- `run.ps1` 参数名用 `-Database`（`-Db` 与 PowerShell 的 `-Debug` 别名冲突）；`build.ps1`/`run.ps1` 需 `-ExecutionPolicy Bypass`。
- Android 新增 `plugin-addon/`（未写入 `addons/`，README 给了复制步骤），桥对插件方法按 Godot 4 Java 原名（`plugin.call("pickCci")`）调用。
- `src/compileStub/` 仅用于 javac 编译检查，不参与 Gradle 构建。

## 8. Android 阻塞项与解阻塞步骤（G2 遗留）

| 阻塞项 | 现状 |
|---|---|
| Gradle 构建 / AAR | 本机无 gradle；`services.gradle.org` 不可达；无 `godot-lib.aar`（无 Godot 4.8 导出模板） |
| APK 导出 | 无导出模板；`export_presets.cfg` 未建 |
| 真机/模拟器验证 | 无设备、无 AVD |
| 目标设备帧率/内存/导入耗时 | 未测（§2 第 4 项） |
| 真实 `GodotPlugin` 签名核对 | 未做（按文档 + stub 实现，首次对真 `godot-lib` 编译可能微调） |

解阻塞后按此顺序执行（详见 `android/README.md` §3）：

1. 安装 Gradle 8.13+ 与 JDK 17–21，把 Godot 4.8 的 `godot-lib.aar` 放到 `android/usum-importer/libs/`，`gradle :usum-importer:assembleRelease`。
2. 把 `android/plugin-addon/*` 复制到 `addons/usum_importer/` 并启用插件，Android 导出预设里挂上 AAR。
3. 装 Godot 4.8 导出模板 → 导出 APK（确认包内无 ROM/keys）→ 真机/模拟器安装，验证启动、SAF 选 CCI、导入进度、登录、同图互见、聊天、缓存清理。
4. 在真机记录帧率/内存/导入耗时，回写本文件 §2 第 4 项并把 G2 标记为全部完成。

## 9. 下一步

- **G2 遗留**：Android 构建链与真机验证（§8）；局域网跨机联调；登录/设置 UI。
- **G3 启动条件**（规划 §9.5）：G2 出口门（至少 PC 联机闭环 + 服务端/客户端冒烟全绿）已满足，可在补 Android 验证的同时启动 G3（Showdown Gen7 sidecar、1v1 野生 PvE、战斗断线重连）。
