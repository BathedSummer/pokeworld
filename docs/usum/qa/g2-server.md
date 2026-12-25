# G2-2 Java 服务端（最小权威服务端）QA 记录

- 日期：2026-12-25 ~ 2026-12-26（Asia/Shanghai）
- 分支：`feature/g2-android-online`
- 范围：`java/server/**`（新建/修改）与本文件；未改 `protocol/`、`godot/`、`java/importer/`、`.gitignore`
- 环境：Windows；Windows PowerShell 5.1（无 `pwsh`）；JBR `D:\DevTool\Android\Android Studio\jbr`（JDK 25，`javac --release 17`）；Maven Central 直连可达（未用代理）；**无 Gradle**（`services.gradle.org` 不可达）
- 依赖（自动下载到 `java/server/lib/`，不入库）：Java-WebSocket 1.6.1、sqlite-jdbc 3.55.0.0、gson 2.13.2、error_prone_annotations 2.41.0（Gson 2.13.2 必需依赖）、slf4j-api 2.0.17、slf4j-nop 2.0.17；均从 `https://repo.maven.apache.org/maven2` 下载成功

## 结论

| 检查项 | 结果 |
| --- | --- |
| `build.ps1`（下载依赖 + `javac --release 17`） | **通过**，exit 0；输出 `javac (11 files) -> ...\out`、`build ok: ...\out` |
| `test.ps1`（编译 + `pokeworld.server.ServerTest`） | **通过**，exit 0，`PASSED=352 FAILED=0`；全程 ≈15.7 s（含构建）；临时 DB + 随机端口 |
| 测试场景 | T01–T24 共 24 个场景全部通过（含 T17b） |
| CLI 冒烟（`Main` 带 `--host/--port/--db`） | **通过**：随机端口 18765 启动，TCP 可连，进程存活，嵌套 DB 目录自动创建，`--help` 正常 |
| 协议 schema | 未修改 `protocol/v1/schema.json`；未新增非 schema 字段（`refId`/`protocolCode` 为 schema 已有字段） |
| Godot 客户端端到端联调 | **未做**（属 lead/客户端侧联调；服务端只由 Java 测试客户端验证） |
| 真实 8765 / 局域网 / 防火墙环境 | **未验证**（测试用随机空闲端口；冒烟用 18765） |

## 实测命令与结果

### 1) 构建

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File java\server\build.ps1
# 输出：
#   javac (11 files) -> D:\Code\pokeworld-new\java\server\out
#   build ok: D:\Code\pokeworld-new\java\server\out
# EXIT=0
```

过程记录（真实踩坑）：

- 首次直接 `& build.ps1` 被 PowerShell 执行策略拦截（`PSSecurityException ... 禁止运行脚本`，策略为 `Restricted`）→ 脚本统一用 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File ...` 调用。
- 首次编译失败 3 类问题，均已修复：
  1. `com.google.gson.stream.Strictness` → 实际包是 `com.google.gson.Strictness`；
  2. Gson 2.13.2 在 `-Xlint:all` 下缺少 `com.google.errorprone.annotations.InlineMe`（Gson POM 声明的必需依赖）→ 依赖清单加入 `error_prone_annotations-2.41.0.jar`；
  3. Java-WebSocket 1.6.1 没有 `setMaxTextMessageSize/setMaxBinaryMessageSize`（javap 确认）→ 帧上限改为 `new Draft_6455(List.of(), 64*1024)` 构造；应用层 16 KB UTF-8 限制在 `onText` 自查，超限回 `BAD_MESSAGE` 后 `close(1009)`。
- `test.ps1` 编译测试源时报 javac `无效的标记: :`：`$TestSources = Get-ChildItem ... | ForEach-Object { $_.FullName }` 在只有 1 个文件时是标量字符串，`@TestSources` splat 会把字符串按字符拆参 → 改为 `@(... | ForEach-Object ...)`（`build.ps1` 同步加固）。

### 2) 测试

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File java\server\test.ps1
#   javac (11 files) -> ...\out
#   build ok: ...\out
#   javac test sources (1 files)
#   running pokeworld.server.ServerTest
#   ... T01 .. T24 ...
#   PASSED=352 FAILED=0
#   test exit code: 0
# EXIT=0   elapsed≈15.7s
```

- 测试服务端日志示例：`server started on 127.0.0.1:<随机端口> db=C:\Users\1\AppData\Local\Temp\pokeworld-g2-test-<随机>\data\pokeworld.db`；结束后临时目录删除（`--keep-db` 保留）。
- 完整日志留存于 `%TEMP%\g2-test-final.log`（仓库外，不提交）。
- 首轮全量测试曾 `PASSED=123 FAILED=139`，根因是测试客户端生成的请求 id 为 `a-000001`/`p-000001` 等，不符合 schema 的 `^[cs]-[A-Za-z0-9_.-]+$`（客户端必须 `c-*`），服务端按 schema 全部回 `INVALID_ENVELOPE`。改为 `c-<tag>-NNNNNN` 后复跑 `PASSED=338 FAILED=11`。
- 剩余 11 项失败为测试脚本自身与语义/自身状态不一致，**未改服务端行为**，只修测试：
  1. T17b 原断言让"仍在 placeholder_a 的 A"接收 C 在 placeholder_b 的移动，与"跨图不广播"自相矛盾 → 改为 A、B 都 `silent`（收不到），C 不回显；
  2. T20 中 C 在 T17b 已用 seq 0/1，而 seq 只在 `world.enter`/`world.map_change` 时重置，故 T20 的两步移动改为 seq 2/3（服务端按规则拒绝了 seq 0 的重复值）；
  3. T04 中期望特定错误码的原始报文，其 id 改为合规的 `c-*`；违规 id 专门保留 `x-1` 作负例。
  修正后 `PASSED=352 FAILED=0`（2026-12-25 23:59 与 2026-12-26 00:05 两次一致）。
- 运行 JDK 25 时 sqlite-jdbc 会打印 `WARNING: A restricted method in java.lang.System has been called ... native access`，不影响功能；`--enable-native-access=ALL-UNNAMED` 可消除。

### 3) CLI 冒烟（`Main`）

```powershell
java -cp "java\server\out;java\server\lib\*" pokeworld.server.Main --host 127.0.0.1 --port 18765 --db <TEMP>\pw-smoke-xxxx\nested\pokeworld.db
# [pokeworld] server ready: ws://127.0.0.1:18765  db=...\pw-smoke-xxxx\nested\pokeworld.db
# ... [pokeworld] listening on 127.0.0.1:18765 (protocol v1, db=...)
# TCP connect: OK / process alive: True / db created: True（嵌套目录自动创建）

java -cp "java\server\out;java\server\lib\*" pokeworld.server.Main --help
# Usage: java -cp "out;lib/*" pokeworld.server.Main [options]
#   --host <addr> (default 0.0.0.0) / --port <port> (default 8765) / --db <path> (default java/server/data/pokeworld.db) / --help
```

冒烟用 `Start-Process` 启动后按 PID `Stop-Process` 结束（仅自己启动的进程；未触碰任何已有实例）。默认 8765 端口本次未实际监听（避免与 lead/客户端联调冲突），默认值由 `ServerConfig` 与 `--help` 确认。

### 4) 关键行为验证（对应测试场景）

| 要求 | 场景 | 实际观察 |
| --- | --- | --- |
| 登录/自动注册/密码非明文 | T05 T06 T08 | 新用户名首次 `auth.login` 自动建号建角（`character.name=username`，初始 `mapId=placeholder_a`）；DB `password_hash` 形如 `pbkdf2_sha256$120000$<salt>$<hash>`（4 段），不含明文；`PBKDF2 verify(plain)=true`、`verify(wrong)=false`；用户名 33 字符 / 密码 129 字符 / 空用户名 / 空密码 → `BAD_MESSAGE`；错误密码 → `AUTH_FAILED`；再登录同一账号 → 同一 character id、新 token、账号数仍为 1；30 字符用户名 → 角色名 24 字符 |
| A/B 同图 `players` 不含 self 且互见 | T09–T12 | A 进入 `placeholder_a`：snapshot `self=A`、`players=[]`；B 进入：B 的 `players=[A]`，A 收到更新后 `players=[B]`；C 进入：C 的 `players=[A,B]`（按 characterId 升序，不含 C），A/B 各自 snapshot 的 `players` 含 C 不含自己 |
| 移动广播不回显 | T13 | A 发 `player.move(seq=0)` → B、C 各收到 `player.move{characterId,name,pos,yaw,serverTime}`；A 在等待窗口内无任何消息；`seq=1` 同理。 |
| 无效移动被拒、不推进状态 | T14 | 越界 x=25、瞬移 28 m、重复 seq、负 seq、`1e400`、缺失 pos → `BAD_MOVE`（带 `MOVE_REJECTED`）或 `BAD_MESSAGE`；B/C 均无广播；随后 `seq=2` 的合法移动被接受并广播（被拒请求未推进 seq/位置） |
| 聊天同图广播（含发送者）/跨图隔离/限速 | T15 T17 T18 | `chat.message{channel:"map", from{characterId,name}, text, serverTime}` 同图 A/B/C 均收到且 `from` 正确；map b 的聊天 A/B 收不到，map a 的聊天 C 收不到；连发 5 条按序收到回显，第 6 条回 `RATE_LIMITED`（refId 正确）且 B 未收到、A 无回显；窗口过后再发成功 |
| `world.map_change` | T16 T19 | C 切到 `placeholder_b`：回 `world.map_changed{mapId:"placeholder_b", entranceId:"to_placeholder_b", spawn(-9,0,0,0)}`；新图 snapshot `self=C`、`players=[]`；旧图 A/B 收到 snapshot 且 `players` 不含 C；DB `player_state` 立即更新为 `placeholder_b(-9,0,0)`；未知 toMapId → `UNKNOWN_MAP`/`MAP_NOT_FOUND` 且连接仍可用；A 随后切图到 b 同样正确（`spawn(-9,0,0,0)`，B 收到旧图快照） |
| 断线重连恢复位置 | T20 T21 | C 的移动广播给 A；C 关闭连接后 A 收到新 snapshot（`players=[]`）；DB 中 C 为 `(0.8,0,0.5)`、yaw 0.32；同账号重连 `auth.login` 返回 `character.mapId=placeholder_b`，`world.enter` 后 snapshot `self.pos=(0.8,0,0.5)`、yaw=0.32，A 的 `players` 重新包含 C |
| 重启服务端（同 DB）恢复 | T23 T24 | 停服后重启（同 DB、新随机端口）：A2 登录 `mapId=placeholder_b`，`world.enter` 恢复 `(1.0,0,1.0)`、yaw 0.5；C3 恢复 `(0.8,0,0.5)`、yaw 0.32；B2 仍在 `placeholder_a`，`world.enter` 用默认出生点 `(2,0,7)`；T24 中在线角色的移动 `(1.1,0,1.0)` 在停服时也已落库 |
| ping/pong | T01 | `ping{nonce:"abc123"}` → `pong{nonce:"abc123"}`，服务端 id 为 `s-*` 且不同于请求 id；不带 nonce → `pong` 无 nonce 字段 |
| 未知 type / 未认证 / 坏 JSON 且服务不崩 | T02 T03 T04 | 未知 type → `UNKNOWN_TYPE` + `UNKNOWN_MESSAGE_TYPE`，之后 ping 正常；未认证发 `world.enter/chat.send/player.move/world.map_change/battle.action` → `AUTH_REQUIRED`，之后 ping 正常；坏 JSON → `BAD_MESSAGE`；`[]`/缺 type/`v=2`/顶层多余字段/非法 id `x-1`/payload 为 `[]` 或 `null`/`type:42` → `INVALID_ENVELOPE` 或 `PROTOCOL_VERSION_UNSUPPORTED` 或 `BAD_MESSAGE`（可解析时带 refId），全部错误后连接仍可 ping |
| 战斗未实现 | T11 等 | `battle.action` 已认证会话 → `NOT_SUPPORTED`（未认证时先 `AUTH_REQUIRED`） |

## 未解决项 / 未验证

1. **Godot 客户端端到端**：未与 `godot/scripts/net/` 客户端联调；服务端语义（`players` 不含 self、move 不回显、snapshot 广播、`map_change` 要求 `entranceId` 必填）需 lead 在客户端侧对齐后实测。若客户端 `world.map_change` 不带 `entranceId` 会收到 `BAD_MESSAGE`（按 schema 该字段必填）。
2. **真实 8765 端口 / 局域网 / 防火墙**：未实际监听默认端口；未验证跨机连接与 Windows 防火墙放行。跨机联调需允许 TCP 8765。
3. **超大帧关闭路径未自动化覆盖**：16 KB 文本限制（`BAD_MESSAGE` + close 1009）与 64 KB 帧上限由库直接 1009 的两条路径没有写成测试断言，只做了代码审阅。
4. **并发与稳定性**：并发只测 3 个客户端；未做长时间运行、心跳超时（30 s）、大量玩家广播压力测试。
5. **token 未参与鉴权**：v1 无 token 认证消息，`token`/`expiresAt` 只签发不校验；重连必须 `auth.login`。无改密/删号/找回密码；无登录失败限速。
6. **无 TLS、无战斗、无 Origin/连接数限制**：开发模式明文 `ws://`，`party`/`inventory`/`flags`/`battle_sessions` 仅建表未使用。
7. **代理下载分支未实测**：本次 Maven Central 直连成功，`HTTPS_PROXY` 回退分支未触发验证。
8. **地图配置**：内置两张图写死在 `Maps.java`，未做外部配置。
