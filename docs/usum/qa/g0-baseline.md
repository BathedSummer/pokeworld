# G0 / Phase 0 验收基线（2026-12-25）

- 验收人：Lead（G0 阶段由 Lead 完成）
- 依据：`docs/project-plan-v3.md` §9.2、§7.3、§7.4
- 工作目录：`D:\Code\pokeworld`

## 1. Git 基线

| 项 | 值 |
|---|---|
| 仓库根 | `D:\Code\pokeworld` |
| 旧工程冻结提交 | `2fac968 chore(legacy): freeze Hoenn single-player prototype v2.1 baseline`（508 文件） |
| 冻结分支 | `legacy/hoenn-v2.1` |
| 冻结 tag | `legacy-hoenn-v2.1`（附注） |
| 主线分支 | `main` |
| G0 提交 | 待本节写入（`feat(g0): ...`）与 tag `v3.0.0` |
| 远程 | `origin` 待 `BathedSummer/pokeworld` 创建后添加；当前远程不可用（404 / token 403） |

验证：`git log --oneline -3`、`git branch -a`、`git tag -l`、`git status --short`。

## 2. 旧 M1 回归（G0 验收要求：旧测试绿或记录原有失败项）

通过 `godot_run_headless`（project_path=`D:\Code\pokeworld`）执行：

| 套件 | 命令（scene） | 结果 | 备注 |
|---|---|---|---|
| 通用世界工具 | `tests/world_tools_smoke.tscn` | **PASS 14/14** | 首次运行（无 `.godot` 缓存） |
| 未白镇探索 | `tests/littleroot_smoke.tscn` | **PASS 35/35** | 同次运行；stderr 有 `.godot/imported/*.ctex` 未找到的报错（首次运行无导入缓存） |
| M1 基线 + 集成 | `tests/m1_smoke.tscn` | **48/49（FAIL 1）** | 唯一失败项见下；stderr 同为贴图导入缓存报错 |

**已知失败 1 项（原有，非 G0 引入）**：
`t1 临时灰盒已清理：无 Ground/PlayBounds/GrayboxMarkers 节点、m1_graybox 组为空、ground_grid 资源与引用已移除 | graybox_nodes=0 graybox_group=0`

**环境性 stderr（非断言失败）**：
`ERROR: Unable to open file: res://.godot/imported/littleroot_grass_tile.png-bce243e29e71c31799026f8661e55c85.ctex.`（及 `littleroot_ground.png` 等同类）——因迁移时未复制 `.godot/` 导入缓存。G0 已从 `D:\Code\pokemworld\.godot` 复制缓存到本工程 `.godot/`（gitignored），下次复跑用于确认是否消除该报错及是否影响 M1 失败项。

**结论**：旧 M1 核心功能（14/14、35/35）绿；1 项「t1 灰盒清理」失败按规划 §9.2 记录为**原有失败项**，不阻塞 G0，归入 legacy 遗留，不影响 V3.0 新路径。

## 3. 目录骨架（7.4）

已建立且各带 `README.md`：

```
scripts/{usum,net,battle,ui}/
scenes/{usum,ui}/
data/usum/
shaders/usum/
importer-java/
server/
showdown-sidecar/
protocol/            (README.md + CHANGELOG.md + v1/{schema.json,examples.json})
tools/usum/          (usum_probe.py + README.md)
tests/usum/
docs/usum/           (README.md, implementation-plan-A.md, evidence/, decisions/, qa/, environment.md, team.md)
docs/legacy/         (legacy 文档索引)
```

legacy 原位保留：`scripts/{common,stage2,world}`、`scenes/{littleroot,stage2}`、旧 `tests/*`、旧 `docs/*.md`。

验证：`Get-ChildItem D:\Code\pokeworld -Directory -Recurse -Depth 2`（排除 `.git`、`.godot`、`addons`、`pokeworld-godot`）。

## 4. 文档与契约

- `README.md`（V3.0 根入口，含启动/测试命令、当前阶段入口、发布节奏、禁止提交）
- `CHANGELOG.md`（v3.0.0 大版本说明）
- `docs/usum/README.md`、`environment.md`、`team.md`
- `docs/usum/decisions/ADR-001-scope.md`、`ADR-002-repo-layout.md`、`ADR-003-protocol-and-cache-version.md`
- `protocol/README.md`、`protocol/CHANGELOG.md`、`protocol/v1/schema.json`、`protocol/v1/examples.json`
- `docs/project-plan-v3.md`、`docs/usum/implementation-plan-A.md`、`docs/usum/evidence/usum-inventory.json`、`tools/usum/usum_probe.py`

协议样例校验（Node，Node 26.15.1）：16 个样例均匹配 schema 中对应 `type`/必填 payload 字段（ALL EXAMPLES MATCH）；两个 JSON 文件 `JSON.parse` 通过。

## 5. 禁止提交检查

- 运行 `git status --short` / `git ls-files` 确认无 `*.cci`、`*.3ds`、`*.cia`、`*.xci`、`*.keys`、`boot9.bin`、`*.bch`、`*.bflim`、`*.ktx2` 等进入版本库（`.gitignore` 覆盖）。
- 本地 ROM 仅位于 `D:\Pokemon.onl\`（仓库外，只读）；inventory 为统计 JSON，不含素材。
- 待办：G0 提交后执行一次 `git ls-files | Select-String -Pattern '\.(cci|3ds|cia|xci|keys|bch|bflim|ktx2)$'` 应为空。

## 6. 环境确认（G0-3）

见 [../environment.md](../environment.md)。关键缺口：无 JDK 17/21（用 JBR 25 + `--release 17`）、无 Gradle 且 `services.gradle.org` 不可达（G1 用 javac 脚本构建）、Node 26、无导出模板/AVD、GitHub 仓库不存在。

## 7. 遗留与下一步

- G0 提交 + tag `v3.0.0`；推送被 GitHub 建仓阻塞，已备好本地提交，建仓后执行 `git push -u origin main` 与 `git push origin legacy/hoenn-v2.1 --tags`。
- 旧编辑器窗口（`D:/Code/pokeworld/pokeworld-godot`）需关闭，改开 `D:\Code\pokeworld`；随后删除重复脚手架 `pokeworld-godot/`（已 `.git/info/exclude`）。
- G1 任务卡见 [../team.md](../team.md)。
