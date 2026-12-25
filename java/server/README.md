# server — Java G2 局域网服务端（协议 v1）

`ws://` 明文 WebSocket + 文本 JSON 信封（`protocol/v1/schema.json`），JDK 自带 HTTP/WebSocket 之外零框架依赖，仅 SQLite JDBC 一个 jar。
不读取、不接收、不转发 ROM / 官方素材；客户端不保存权威存档，权威状态在本服务端 SQLite 中。

## 构建

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1          # 只编译
powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Clean   # 清 build/ 后编译
powershell -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Test    # 编译 + 跑 ServerTestMain
```

- JDK 查找顺序：`%JAVA_HOME%\bin` → `D:\DevTool\Android\Android Studio\jbr\bin` → PATH 上的 `javac/java`（当前机器为 OpenJDK 25，源码级 `--release 17`，无模块、无 gradle）。
- 产物：`build\classes`（主代码）、`build\test-classes`（测试）、`build\classpath.txt`、`build\test-classpath.txt`。
- 依赖：`libs\sqlite-jdbc-3.46.1.3.jar`（Maven Central，唯一第三方 jar）。注意仓库根 `.gitignore` 的 `*.jar` 规则会忽略它，提交时需 `git add -f java/server/libs/sqlite-jdbc-3.46.1.3.jar`（本目录 `.gitignore` 只忽略 `build/` 与 `data/`）。

## 运行

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File run.ps1 -Port 7777 -Database build\data\pokeworld.db -Maps area_3070,area_3080
```

`run.ps1` 参数：`-Port`（默认 7777）、`-Database`（注意：不能写 `-Db`，与 powershell.exe 的 `-Debug` 别名冲突）（默认 `build\data\pokeworld.db`，相对 server 目录）、`-Maps`（默认 `area_3070`，逗号分隔，第一个为默认地图）。`build\classes` 不存在时脚本会先自动编译一次，然后以 `-Dpw.server.dir=<server 目录>` 启动 `pokeworld.server.Main`。

`Main` 直接参数：`--port <n>`、`--db <path>`、`--maps <a,b>`、`--help`。
DB 路径解析：绝对路径原样使用；相对路径相对 `serverDir`（`-Dpw.server.dir` → 环境变量 `PW_SERVER_DIR` → 当前工作目录，依次回退）。
启动成功打印：`POKEWORLD SERVER listening on ws://0.0.0.0:<port> db=<绝对路径>`；Ctrl+C 触发 shutdown hook（关闭监听与 DB）。
参数错误（端口越界、未知参数、未知地图）打印到 stderr 并退出码 2。

## 参数与限制（常量见 `ServerConfig.java`）

| 项 | 值 |
|---|---|
| 默认端口 | 7777 |
| 默认地图 / 出生点 | `area_3070` → x=0.0471, y=2.55, z=-0.0617, yaw=0（未知地图出生点回退 0,0,0,0） |
| 单条 WebSocket 消息上限 | 16 KiB（超出关闭 1009） |
| 登录 | username 1..32 字符、password 1..128 字符；PBKDF2-HMAC-SHA256，16 字节随机盐，120000 轮，32 字节哈希，常量时间比较；库里不存明文 |
| 令牌 | 64 位十六进制随机串，仅内存，重启失效（重连需重新 `auth.login`） |
| `player.move` 速度校验 | 单步位移 ≤ 12.0 m/s × max(dt, 0.05 s) + 1.0 m（相对上次被接受的位置与服务端时间），超出 → `MOVE_REJECTED`，不更新不广播 |
| 坐标范围 | 有限数，\|x\|,\|y\|,\|z\| ≤ 5000 |
| seq | 必须 ≥ 已接受的最大 seq，否则 `STALE_SEQ` |
| 存档写节流 | 最多每角色每 500 ms 写一次 `player_state`；断线、切图、停服时强制落盘 |
| 聊天 | trim 后 1..200 字符；每连接 10 s 窗口内最多 5 条，第 6 条 → `RATE_LIMITED` |

错误码：`AUTH_FAILED`、`BAD_REQUEST`、`BAD_ENVELOPE`、`BAD_JSON`、`NOT_AUTHENTICATED`、`UNKNOWN_MAP`、`STALE_SEQ`、`MOVE_REJECTED`、`RATE_LIMITED`、`UNKNOWN_TYPE`。

## 测试

`build.ps1 -Test` 会编译并运行 `pokeworld.server.ServerTestMain`（进程内起真实服务端 + 临时 SQLite 文件 + JDK `HttpClient` WebSocket 客户端，随机端口）。输出逐条 `PASS <name>`，结尾 `SUMMARY pass=N fail=M`；全部通过退出码 0，否则 1。当前：**52 项全部通过**（详见 `docs/usum/qa/g2-server.md`）。临时数据库位于 `%TEMP%\pokeworld-g2-test-*.db`，测试结束自动删除。

## 源码结构

| 文件 | 职责 |
|---|---|
| `Main.java` | 参数解析、启动/关闭、`startServer(port, dbPath, maps)` 供测试进程内调用；`Server` 提供 `port()` / `close()` |
| `ServerConfig.java` | 地图注册表、默认出生点、限速/帧长/速度常量 |
| `WsServer.java` | `ServerSocket` + RFC6455 握手、掩码解帧/组帧、分片、ping/pong/close、16 KiB 上限、每连接一线程、按连接的发送队列、广播助手 |
| `Json.java` | 最小 JSON 解析/序列化（对象保持插入顺序，数字为 long/double，拒绝畸形 JSON，null 值与缺失键区分，`writeString` 输出 `\u0000`–`\u001f` 转义） |
| `Db.java` | SQLite 建表/升级兜底；账号注册登录、角色、`player_state`、`party`/`inventory`/`flags`/`battle_sessions` 表创建与查询辅助；synchronized |
| `GameHub.java` | 在线会话表、地图房间、登录/进入/移动/切图/聊天/断线逻辑、快照广播、限速窗口、节流落盘 |
| `ProtocolHandler.java` | 单连接读循环：解析信封与分发、校验字段、错误回复（始终带 `s-` 开头 id）、`refId` 回显 |
| `src/test/java/pokeworld/server/ServerTestMain.java` | 52 项端到端测试 |

## 尚未做 / 已知限制

明文 `ws://`（无 TLS、无 wss）；token 不持久化；除速度/seq/坐标范围外无更强反作弊；无 PvE/对战（`battle_sessions` 仅建表）；无好友/组队/交易；聊天无历史与持久化；party/inventory/flags 仅建表未接入协议（留待 G3+）。安卓真机与局域网两台设备联调未测。
