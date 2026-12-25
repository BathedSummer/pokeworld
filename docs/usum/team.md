# 团队 pokemonworld-v2 · 角色、所有权与 G1 分工

依据 `docs/project-plan-v3.md` §8。可一人多职；文件冲突以所有权为准。共享文件（`project.godot`、`protocol/`、规划、依赖版本）由 **Lead / 架构**合并。

**代码目录规则（ADR-004）**：自 2026-12-25 起新代码按编程语言分目录——GDScript 在 `gdscript/`、Java 在 `java/`、Python 在 `python/`、JavaScript/Node 在 `javascript/`。非代码资源（`scenes/`、`shaders/`、`data/`、`protocol/`、`docs/`）不进语言目录。legacy 的 `scripts/`、`tests/`、`tools/` 原位冻结，新代码不得写入。

## 角色与独占/主写路径

| 角色 | 主要职责 | 独占/主写路径 |
|---|---|---|
| **Lead / 架构** | 范围控制、协议与 ADR、集成、最终验收、阶段发布 | `docs/usum/`、`protocol/`、`docs/project-plan-v3.md`、根 `README.md`、`CHANGELOG.md`、`project.godot`、`.gitignore` |
| **Client-World** | Godot 2.5D 相机、地图加载、碰撞/行走、遮挡、视觉 | `gdscript/usum/`、`scenes/usum/`、`shaders/usum/` |
| **Client-Net** | WebSocket 客户端、登录、HUD、战斗 UI、事件播放 | `gdscript/net/`、`gdscript/battle/`、`gdscript/ui/`、`scenes/ui/` |
| **Importer** | Java `usum-core`、CLI、Android AAR、SAF、缓存 | `java/importer/`、`python/usum/` |
| **World-Convert** | BG/BCH/PC → glTF、贴图、碰撞/walkable、地图 meta | `java/importer/` 转换子模块、`python/usum/`（与 Importer 共用需协调） |
| **Server** | Java 服务端、SQLite、房间/同步/存档、sidecar 进程管理 | `java/server/` |
| **Battle** | Showdown Gen7 sidecar、事件归一化、数据映射、战斗测试向量 | `javascript/showdown-sidecar/`、`docs/usum/battle/` |
| **QA / Integration** | 回归、验收证据、性能记录、构建复现 | `gdscript/tests/`、`docs/usum/qa/` |

## G1 分工（当前）

| 任务 | Owner | 交付 | 写入范围（无重叠） | 依赖 |
|---|---|---|---|---|
| **G1-1 导入器核心** | Importer | Java 读取 NCSD/NCCH/RomFS/GARC/LZ11；CLI 可统计/按路径解出条目；合成字节单测；真实 CCI 集成测试（标记 `requires-local-rom`，可跳过） | `java/importer/`（`usum-core`、`cli`、`build.ps1`、README） | G0-4 |
| **G1-2 BG/BCH → glTF spike** | World-Convert | 用 G1-1 解出 1 张 `a/0/8/6` 候选地图条目（BG），输出 `scene.glb` + 贴图 + `conversion-report.json`；记录工具/版本/命令/失败项；探索 BCH 模型转换 | `python/usum/`（研究脚本）、`java/importer/src/.../convert/`（转换子模块，需与 Importer 协调文件边界） | G1-1 |
| **G1-3 Godot 2.5D 场景** | Client-World | `scenes/usum/usum_test.tscn`：固定俯视透视相机（yaw 45°/pitch 40°/FOV 30°、缩放 24–40° 或距离缩放）、胶囊占位玩家、WASD/手柄行走、坡度/台阶、水域阻挡、遮挡/透明或 cutaway、1 NPC 占位 + 1 触发点/占位对话；`gdscript/tests/` 冒烟 | `gdscript/usum/`、`scenes/usum/`、`shaders/usum/`、`gdscript/tests/usum_*.gd`（与 QA 协调） | 可先用占位 glTF 开工；glTF 接入依赖 G1-2 |
| **G1-4 双图预加载/转场** | Client-World | 同图内部不切场景；两张地图缓存存在时后台预加载，进连接点 0.5–1s 淡入/镜头推移，不黑屏；跨图后出生点正确（可先用同一地图两个入口验证机制） | 同上（`gdscript/usum/`、`scenes/usum/`） | G1-3 |
| **G1-5 G1 验收/QA** | QA | 验收报告、命令、日志、性能读数（1080p/60fps 目标 vs 实测偏差）、禁止提交检查 | `gdscript/tests/`（新增）、`docs/usum/qa/` | 以上全部 |

### 并行策略

- G1-1 与 G1-3 可**立即并行**（互不依赖），G1-2 先做格式调研与解析原型、在 G1-1 可解出条目后接真实数据；G1-4 接 G1-3。
- 文件边界：`java/importer/` 由 Importer 主写；World-Convert 若需要 Java 转换包，放 `java/importer/usum-core/src/main/java/.../convert/` 并在组内先约定目录，避免与 Importer 在同一文件上冲突。
- Godot 侧 `project.godot` 的 main_scene 改动由 Lead 执行；`gdscript/tests/` 归 QA，但 G1-3 冒烟测试可先由 Client-World 写 `gdscript/tests/usum_world_smoke.gd`，QA 只读引用。

## 工作规则（全阶段）

1. **文档先行**：接口、协议、缓存格式、地图 meta 先在 `docs/usum/` / `protocol/` 写清，再写实现；变更走 ADR 或协议变更记录。
2. **先契约后并行**：跨模块工作先确认输入/输出/验收命令；无验收标准不分派。
3. **小步合并**：分支 `feat/<area>-<topic>`、`fix/...`、`spike/...`；每个 PR 只做一件事，附测试命令与结果。
4. **不跨所有权改文件**：需要改别人路径先通知 owner；共享文件由 Lead 合并。
5. **代码评审**：实现者不能自批（关键路径：ROM 解析、协议、战斗、存档至少一名其他成员 review；本轮由 Lead 复核）。
6. **证据优先**：结论附命令、日志、截图、转换报告；不写「应该能跑」。
7. **时间盒**：BG/BCH 转换或 Showdown 接入连续 3 个工作日无进展 → 升级给 Lead 讨论替代方案。
8. **不污染仓库**：提交前 `git status`；ROM/keys/提取物出现立即移除。
9. **不删旧成果**：legacy 只归档不改历史；删大文件前确认无引用。

## 任务卡模板

- **目标**：一句话可验收的结果。
- **输入/前置**：依赖的文档、ROM 条目、接口。
- **交付物**：文件/命令/报告。
- **验收标准**：可检查条目（3–6 条）。
- **验证命令**：实际可执行命令及预期结果。
- **范围外**：明确不做什么。
- **风险/未知**：需 Lead 决策的事项。

## Definition of Done

- 代码可构建，既有测试仍通过；新增/修改行为有测试或可复现检查。
- 对应文档、ADR、协议 schema 已更新。
- 无 ROM/keys/官方素材进入仓库或构建产物。
- 运行/性能/已知限制写进报告；未完成项有明确后续任务。

## 本轮执行记录（G0 → G2）

- G0：Lead 完成（冻结/迁移/骨架/文档/协议/基线）。
- G1：由 Lead 拆分并委派独立子代理（Importer、World-Convert、Client-World），结果由 Lead 集成、复测、提交；G1 结束做一次阶段推送（若仓库可用）。
- G1 完成（2026-12-25，v3.1.0）：导入器 76/76（带 CCI）/74/74（无 ROM）；`area_3070` 转换 + `wc_verify` ok；Godot `usum_world_smoke` 54/54、`usum_transition_smoke` 54/54、`usum_cache_smoke` 17/17（真实缓存 + 60 s 行走）；验收证据见 `qa/g1-acceptance.md`。下一步 G2。
- G2（2026-12-26，v3.2.0）：由 Lead 拆分委派：Server（`java/server/`，`build.ps1 -Clean -Test` 52/52）、Client-Net（`gdscript/net/`，mock 冒烟 120/120、真实服务端联调 20/20）、Android-AAR（`android/` + `gdscript/android/`，离线编译检查 10/10、桥自测 16/16；Gradle/AAR/APK/真机因环境阻塞）；Lead 新增 `usum_net_session.gd` + `NetSession` 节点、同图三人联机实测 15/15、断线重连实测 11/11（外部停服编排），G1 回归 54/54/17 全绿；验收证据见 `qa/g2-acceptance.md`（含 Android 遗留与解阻塞步骤）。下一步 G3。
