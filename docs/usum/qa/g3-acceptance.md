# G3 / Phase 3 验收汇总 — 1v1 野生 PvE 战斗闭环（v3.3.0）

> 依据：规划 [`docs/project-plan-v3.md`](../../project-plan-v3.md) §9.5（G3 任务/验收）、§6.2–6.5（首版战斗范围）；内部契约 [`docs/usum/battle/g3-contract.md`](../battle/g3-contract.md)。
> 分项 QA：[g3-server.md](g3-server.md) · [g3-client.md](g3-client.md) · [`javascript/showdown-sidecar` README](../../../javascript/showdown-sidecar/README.md) · 文档 [`sidecar-protocol.md`](../battle/sidecar-protocol.md) · [`event-normalization.md`](../battle/event-normalization.md) · [`data-mapping.md`](../battle/data-mapping.md) · [`test-vectors.md`](../battle/test-vectors.md) · [`differences.md`](../battle/differences.md)

## 1. 结论

**G3 首版目标达成（PC 侧）**：真实 Showdown Gen7 sidecar + Java 服务端 + Godot 客户端三件套跑通「遇敌 → 选招 → 回合推进 → 击败 / 捕获 / 逃跑 → 回地图 → 存档写回」，固定种子的规则向量全部符合预期。

| 层 | 结果 | 证据 |
|---|---|---|
| Showdown Gen7 sidecar（Node） | ✅ | `npm test` **69/69**（9 suites，全部经真实子进程 stdio）；规则向量 22 例：effectiveness 5、par 4、slp 4、sunnyday 4、raindance 4 |
| Java 服务端战斗接入 | ✅ | `build.ps1 -Clean -Test` **144/144**（52 G2 + 92 G3，mock sidecar）；真实 sidecar 冒烟通过；`-Xlint:all` 无告警 |
| Godot 客户端战斗 UI + 网络信号 | ✅ | `usum_battle_ui_smoke` **130/130**；`usum_battle_live_dryrun` **34/34**；Godot 脚本校验 7/7 valid |
| 三方端到端（真实服务端 + 真实 sidecar + Godot） | ✅ | `usum_battle_live` **34/0**：2 场战斗（第 1 场击败、第 2 场丢球失败后逃跑） |
| G1 / G2 回归 | ✅ | `usum_world_smoke` 54/54、`usum_cache_smoke` 17/17、`usum_net_client_smoke` 120/120 |

遗留：Android AAR/APK/真机验证（G2 遗留，环境阻塞，见 [g2-acceptance.md](g2-acceptance.md) §8）；G3 已知限制见 §6。

## 2. 对照规划 §9.5 验收标准

| # | 验收标准（§9.5） | 结果 | 证据 |
|---|---|---|---|
| 1 | 固定种子 + 固定队伍，属性克制 / 麻痹 / 睡眠 / 天气各 3 例符合预期 | ✅ | `javascript/showdown-sidecar/tests/vectors.test.js` 22 例：effectiveness 5（2× / 0.5× / 0×）、par 4、slp 4、sunnyday 4（含 Drought）、raindance 4（含 Drizzle），全部固定 seed + 固定队伍 + 固定指令序列；结果表见 [`test-vectors.md`](../battle/test-vectors.md) |
| 2 | 完整闭环：遇敌 → 选技能 → 回合推进 → 击败 / 捕获 / 逃跑 → 回地图 → 存档可读 | ✅ | live 第 1 场：遇敌 → 3 次 `battle.action(move)` → `result=win`（3 回合）；`battle.end` 后立刻 `player.move` 不报 `BATTLE_ACTIVE`，再走一步触发第 2 场。live 第 2 场：丢 `pokeball` → 破 Ball 回合 → `run` → `result=run`。捕获成功由 sidecar 完整战斗用例（master 捕获、多球失败后成功）与服务端 `g3.capture.*` / `g3.capture2.*` / `g3.pokeball_success.*`（mock sidecar）覆盖。存档写回（party.hp / 捕获入队 / 球扣减 / `battle_sessions` / `battle_log`）由服务端测试断言或 live 运行验证 |
| 3 | 客户端只发 `battle.action`；服务端不接受客户端伤害数值 | ✅ | 服务端 `g3.extras.client_damage_999_hp_1_ignored`：客户端在 `battle.action` 里额外塞 `damage=999` / `hp=1`，服务端输出的事件与不带 extras 时逐字节相同；`g3.action.*`（错误 battleId、非法 action、未知招式、无 moveId、非球道具、未持球、缺字段）全部拒绝且不产生事件、不扣球 |
| 4 | 断线重连恢复当前回合，不重复伤害 / 结算 | ✅（服务端 mock + 客户端模拟） | 服务端 `g3.reconnect.*`（mock sidecar）：断线不结算；重连 `auth.ok` 后先 `world.snapshot` 再 `battle.start(resume:true, lastSeq)`；不重放旧事件、不重复扣球 / 写回；`battle.action` 从 seq 8 续到 12；收尾 seq 13–16 `win`；`battle_log` 17 行连续；party hp 写回 16。服务端重启 `g3.restart.*`：遗留 session 标 `ended_at`、无 resume、`BATTLE_NOT_FOUND`。客户端 resume UI 重建 / 断线 abandoned 关闭由 `usum_battle_ui_smoke` 覆盖 |
| 5 | 战斗期间主线程不卡；事件播放可跳过 / 加速（可选） | ⚠️ 部分 | 加速：UI 1x/2x 切换（`ui.speed_toggle_2x` / `ui.speed_toggle_back_1x`）+ 节流战报队列；无头 live 34 项在一次 190 s 超时窗口内完成。**未做**专门的帧时间/卡顿采样，故仅标「加速完成、主线程未专门测量」 |

## 3. 任务项对照（§9.5）

| 任务 | 交付 | 证据 |
|---|---|---|
| 1. 服务端接入 Showdown Gen7 sidecar，start/action/event/end 编解码 | `javascript/showdown-sidecar/`（`src/main.js` stdio JSON 行、`service/battle/normalize/dex/data/rng/showdown/errors`）；`java/server/.../SidecarClient.java`、`BattleService.java` | sidecar `npm test` 69/69；服务端 92 项 G3 用例（`g3.battle_start.*`、`g3.move.*`、`g3.defeat.*` 等）|
| 2. 战斗状态机、断线恢复、战斗日志（服务端） | `BattleService` + `GameHub` + `Db`（`battle_log` 表、`battle_sessions` 更新、`party` 写回） | `g3.reconnect.*`、`g3.restart.*`、`g3.capture.*`（`battle_log` 行数/内容断言） |
| 3. 客户端战斗 UI（血条、技能按钮、精灵球、逃跑、事件播放） | `gdscript/battle/usum_battle_ui.gd`（CanvasLayer 纯代码 UI）、`usum_battle_data.gd`（中文名映射）、`usum_net_client.gd` 三信号 + `send_battle_action`、`usum_net_session.gd` 战斗镜像 / 输入锁 / UI 装配 | `usum_battle_ui_smoke` 130/130、`usum_battle_live_dryrun` 34/34、`usum_battle_live` 34/0 |
| 4. 数据映射（物种/招式/特性/道具，≥30 只验证集） | `data/usum/mapping/{species,moves,abilities,items}.json`（96 / 377 / 95 / 4） | sidecar `tests/dex.test.js` 9 项 + `data-mapping.md` 覆盖清单 |
| 5. 规则测试向量与差异记录 | `tests/vectors*.js`、`docs/usum/battle/test-vectors.md`（脚本生成）、`differences.md`、`event-normalization.md`、`sidecar-protocol.md` | `npm test` 69/69；`differences.md` §1–6 |

## 4. 验证命令与结果

| 套件 | 命令 | 结果 |
|---|---|---|
| sidecar 规则引擎 | `cd javascript/showdown-sidecar && npm test` | tests 69 / suites 9 / pass 69 / fail 0 |
| 服务端（含 G2 回归 + G3，mock sidecar） | `powershell -NoProfile -ExecutionPolicy Bypass -File java/server/build.ps1 -Clean -Test` | `SUMMARY pass=144 fail=0`，`TEST EXIT CODE: 0` |
| 客户端 UI（mock） | `godot_run_headless(scene="gdscript/tests/usum_battle_ui_smoke.tscn")` | `BATTLE_UI RESULT pass=130 fail=0` |
| 客户端直播脚本干跑（进程内 mock 服务端） | `godot_run_headless(scene="gdscript/tests/usum_battle_live_dryrun.tscn")` | `LIVE RESULT pass=34 fail=0 skip=0` |
| 三方端到端（真实服务端 + 真实 sidecar） | 见 §5 | `LIVE RESULT pass=34 fail=0 skip=0`，`QUIT_OK` |
| G1 回归 | `usum_world_smoke.tscn`、`usum_cache_smoke.tscn` | 54/54、17/17 |
| G2 回归 | `usum_net_client_smoke.tscn` | 120/120 |

## 5. 端到端 live 实录（2026-12-26）

启动：真实 Java 服务端（`--port 7777 --db java/server/build/g3-live.db --maps area_3070,area_3080 --encounter-steps 1`），首次遇敌时懒启动 sidecar（约 2 s）。
客户端：`godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/usum_battle_live.tscn", timeout_ms=190000)` → **exit 0，stderr 空**，`LIVE RESULT pass=34 fail=0 skip=0`，`QUIT_OK`。

- 遇敌：`encounter triggered after 1 move(s)`（`--encounter-steps 1`）。
- **battle#1 `b-c5160880`**：17 事件 seq 0..16，类型 `switch,switch,turn,move,damage,move,boost,turn,move,damage,move,damage,turn,move,damage,faint,end`；3 次 `battle.action(move)` 后 `battle.end result=win`，`turns=3`，`selfHp=14`，`opponentHp=0`。战后 `player.move` 不被 `BATTLE_ACTIVE` 拒绝，并立刻触发第 2 场。
- **battle#2 `b-cb5d1128`**：丢 `pokeball` → `ball` + 破 Ball 回合 → `run` → `battle.end result=run`；8 事件 seq 0..7。
- 联调中修的两处（均已提交）：
  1. `gdscript/tests/usum_battle_live.gd` 触发遇敌循环原来每发一步只等 0.8 s；首次遇敌懒启动 sidecar 约 2 s，期间多发的 `player.move` 被服务端正确地以 `BATTLE_ACTIVE` 拒绝，导致脚本误判 FAIL。改为每发一步等 4.0 s 直到收到 `battle.start` 或错误再发下一步。
  2. 临时启动脚本里 `$ErrorActionPreference='Stop'` + `2>&1` 把 sidecar 的 stderr 就绪日志当作终止错误，导致服务端被提前结束；改为 `Continue` 并去掉管道（脚本已删，正式参数走 `java/server/README.md`）。
- 清理：临时 DB `java/server/build/g3-live.db` 与临时启动脚本已删；服务端进程已停，7777 无残留监听；无残留 sidecar node 进程。

## 6. 已知限制与偏差

- 规则/范围差异见 [`differences.md`](../battle/differences.md)：只做 1v1 野生、无换人、无携带道具、无经验、无 Mega/Z、无天气手/场地；PP 取 Showdown 强化值；捕获失败用 filler 招式；对手 AI 均匀随机。
- sidecar 的 `end` 响应无 `winner` 字段（胜负看 `result`，`winner` 只在事件 `end` 里）；`capture`/`run` 无 `end` 事件；重复 `battleId` start → `BAD_REQUEST`。
- 服务端：capture 入队需 `caught` 带数值 hp 且队伍 < 6，缺 level 按 1；球先扣后调（sidecar 失败不退）；`battle.action` 限速 10 s/20 次 → `RATE_LIMITED`；`BATTLE_ACTIVE` 检查在认证后、seq/速度校验前；`battle.event` 原样透传。
- 断线重连仅在服务端 mock sidecar 用例中覆盖，**未做**「真实服务端 + 真实 sidecar 断线重连打完整场」的端到端；Android 真机未测。
- 客户端：`usum_battle_live` 未覆盖「捕获成功」的真实链路（由服务端 mock + sidecar 单测覆盖）；原因仅因随机种子下丢球未捕获。
- 战斗期间主线程卡顿未做帧时间采样（§2 第 5 条）。

## 7. 交付物清单

- **sidecar（`javascript/showdown-sidecar/`）**：`package.json`（`pokemon-showdown@0.11.11`）、`.gitignore`、`src/{main,service,battle,normalize,dex,data,rng,showdown,errors}.js`、`tests/`（9 个套件）、`tools/`（映射生成与向量导出工具、`pokeapi-cache.json`）。
- **映射数据（`data/usum/mapping/`）**：`species.json` 96、`moves.json` 377、`abilities.json` 95、`items.json` 4。
- **服务端（`java/server/`）**：新增 `SidecarClient.java`、`BattleService.java`、`src/test/java/pokeworld/server/BattleTestSuite.java`、`src/test/resources/mock-sidecar.js`；改 `ServerConfig.java`、`Main.java`、`Db.java`、`GameHub.java`、`ProtocolHandler.java`、`ServerTestMain.java`、`README.md`。
- **客户端（`gdscript/`）**：改 `net/usum_net_client.gd`、`net/usum_net_session.gd`；新增 `battle/usum_battle_data.gd`、`battle/usum_battle_ui.gd`、`tests/usum_battle_ui_smoke.{gd,tscn}`、`tests/usum_battle_live.{gd,tscn}`、`tests/usum_battle_live_dryrun.{gd,tscn}`（及对应 `.uid`）。
- **文档（`docs/usum/`）**：`battle/g3-contract.md`、`battle/sidecar-protocol.md`、`battle/event-normalization.md`、`battle/data-mapping.md`、`battle/test-vectors.md`、`battle/differences.md`、`qa/g3-server.md`、`qa/g3-client.md`、`qa/g3-acceptance.md`；`team.md`（G3 分工与执行记录）、`README.md` 索引更新。
- **根文档**：`CHANGELOG.md`（v3.3.0）、`README.md`（当前阶段 G3、G3 入口）。

## 8. 禁止提交检查

- `git status` 中无 ROM / keys / 官方素材缓存；`javascript/showdown-sidecar/node_modules/` 已在 `.gitignore` 忽略。
- `data/usum/mapping/*.json` 为自建映射表（中文名来自 PokeAPI），不含官方文本全文。
- `java/server/build/`（含临时 DB）与 `android/build/` 已忽略。

## 9. 下一步

- 规划 §9.6（G4 / Phase 4）：第二/三岛、更多宝可梦、训练家战、Z 招式、Mega、天气、双打、PvP、公网等；需用户确认范围。
- 同时可补 G2 遗留：Android 构建链（Gradle + godot-lib.aar/导出模板）与真机验证。
