# G3.5 本地素材解析与 Godot 验证记录

> 目的：用本机 USUM（`精灵宝可梦：究极之日`，CTR-P-A2AA）官方素材做本地测试，并验证正式 Godot 工程能加载/展示/战斗。
> 约束：**所有 ROM、keys、模型、贴图、文本、音频均不进入仓库**；本文件只记录方法、路径约定与验证结果。
> 执行日期：2026-12-26；工作区 `D:\Code\pokeworld-new`，本地素材目录 `D:\Pokemon.onl\usum-local`。

## 1. 输入与环境

- ROM：`D:\Pokemon.onl\精灵宝可梦：究极之日.cci`，3,695,591,424 字节，NoCrypto（`CTR-P-A2AA`，Title ID `00040000001B5000`）。
- 本机未找到 `aes_keys.txt` / `boot9.bin` / `secret_sector.bin`；该 CCI 为 NoCrypto，因此本地提取不需要 keys。
- 工具：Python 使用 bundled runtime（`C:\Users\1\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe`）；Node v26.15.1；Godot 4.8 stable。
- 外部工具：vgmstream r2168（音频解码）、sarkit v2.0.0（BCSAR 尝试，最终未使用）；均只放在 `D:\Pokemon.onl\usum-local\tools`。

## 2. 素材盘点

- 现有 inventory：`docs/usum/evidence/usum-inventory.json`，747 个文件 / 333 个 GARC。
- 音频：271 个 `data/sound/*`（270 个 `.bcstm` + 1 个 `niji_sound.bcsar`，共 540,930,440 字节），无 sound GARC。
- 模型：PC 在 `a/0/9/4`（1.33 GB），CM 在 `a/2/0/0`（74.5 MB）；地图 BG 在 `a/0/8/2`（483 MB）。
- 文本：主文本 `a/0/3/0..9`（zh-hans = `a/0/3/8`，en = `a/0/3/2`）；剧情 `a/0/4/0..9`（zh-hans = `a/0/4/8`，en = `a/0/4/2`）。
- 音频/叫声来源：`data/sound/niji_sound.bcsar`（35,048,904 字节，含 `CSAR` 头）。

## 3. 文本解析

脚本：`D:\Pokemon.onl\usum-local\scripts\usum_text.py`（导入仓库 `python/tools/usum/wc_garc.py` 的 `Cci/parse_garc/garc_extract`）。

Gen6/7 文本 bank 格式与解码结果：

- 头部：`u16[0] == 1`，`u16[2] = line count`，`u32[0x0C] = section offset`，`u32[8] == 0`。
- 行表：`section + 4 + i * 8` → `offset u32`（相对 section）、`length u16`（16-bit units）、`flags u16`。
- 每个 unit 与 key 异或；首行 key `0x7C89`，每行 `key += 0x2983`，每读一个 unit 后 `key = rol8(key, 3)`。
- `0x0000` 结束；`0x0010` 为变量（count、id、args）；`0xBE00/0xBE01` 为换行/清框；PUA `E08E/E08F` → ♂/♀。

产物（`D:\Pokemon.onl\usum-local\text\`）：

| 文件 | 行数 | 说明 |
| --- | ---: | --- |
| `species_en.json` | 808 | 首行 Egg、第二行 Bulbasaur；英文物种名可读 |
| `moves_en.json` | 729 | 英文招式名 |
| `move_desc_en.json` | 730 | 英文招式描述 |
| `abilities_en.json` | 234 | 英文特性 |
| `species_zh.json` | 808 | 中文已提取，但为 PUA 编码（`\ue801…`），尚未映射为标准 Unicode |
| `story_zh_bank0.json` | 132 | 剧情中文，正常可读 |
| `story_en_bank0.json` | 132 | 剧情英文，正常可读 |
| `summary.json` | — | 来源 GARC、bank、行数汇总 |

## 4. 音频解析

- `data/sound/*.bcstm` 用 vgmstream 解码为 WAV（`D:\Pokemon.onl\usum-local\audio\wav`）：
  - `bgm_mj_e01.dspadpcm.wav` — 22,012,820 字节，约 1:22.360，32728 Hz stereo DSP ADPCM，循环 BGM；
  - `bgm_mj_vs01.dspadpcm.wav` — 19,214,524 字节，约 1:18.681，战斗 BGM；
  - `me_xy_hyouka01.dspadpcm.wav` — 440,948 字节；
  - `c_0000.wav` … `c_0007.wav` — 从 BCSAR 切出的 CWAV 示例叫声/音效。
- BCSAR：vgmstream 不识别，sarkit 报 `block[0]: blocks are not back to back at offset 0xffffffff`；改用扫描 `CWAV\xff\xfe\x40\x00` 魔数 + `u32@+12` 长度切出 2,522 个 CWAV（`audio/raw/cwav/c_0000.bcwav` … `c_2521.bcwav`，索引 `index.json`），再用 vgmstream 解码。编号与官方文件名暂无映射。

## 5. 模型映射与转换

PC 每个物种占 9 个槽，但槽号不能由全国图鉴号直接推导（形态/性别/特典槽会插队）。以下为核对后的 USUM 模型槽位：

| 物种 | 目录 | 模型槽 | 贴图槽 | 报告中的模型名 |
| --- | --- | ---: | ---: | --- |
| 皮卡丘 | `pikachu` | 334 | 335 | `pm0025` |
| 小拉达 | `rattata` | 235 | 236 | `pm0019` |
| 木木枭 | `rowlet` | 9307 | 9308 | `pm0841` |
| 狙射树枭 | `decidueye` | 9325 | 9326 | `pm0843` |
| 喷火龙 | `charizard` | 64 | 65 | `pm0006` |
| 炽焰咆哮虎 | `incineroar` | 9352 | 9353 | — |
| 西狮海壬 | `primarina` | 9379 | 9380 | — |
| 谜拟丘 | `mimikyu` | 10198 | 10199 | `pm0819` |
| 索尔迦雷欧 | `solgaleo` | 10351 | 10352 | `pm0873` |
| 奈克洛兹玛 | `necrozma` | 10432 | 10433 | `pm0865` |

转换命令模板（在仓库根执行）：

```powershell
& 'C:\Users\1\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe' `
  python/tools/usum/wc_convert.py `
  --garc a/0/9/4 --slot <模型槽> --tex-slot <贴图槽> `
  --map-id <目录名> --display-name <中文名> `
  --out 'D:\Pokemon.onl\usum-local\models\<目录名>' `
  --cci 'D:\Pokemon.onl\精灵宝可梦：究极之日.cci'
```

训练家：`a/2/0/0` 槽位 2/4/6/8/10/12 → `trainer_2` … `trainer_12`，仅作为可选素材；**玩家不使用 USUM 主角/训练家模型**。玩家外观改由自定义 GLB（`POKEWORLD_PLAYER_MODEL` / `playerModel` / `user://usum/player-model.glb`）提供，缺省为胶囊。

转换产物：`models/<dir>/scene.glb` + `textures/` + `meta.json` + `conversion-report.json`；均为静态 GLB，无骨骼/蒙皮。转换器的 `scale=0.125` 固定比例会让模型整体尺寸偏大（例如 Pikachu 原始 AABB 高约 17.9 m），因此客户端必须按包围盒高度归一化后再展示。

已知报告（不视为转换失败）：`non-identity UV transform ... not applied` 大量出现；转换器尚未应用 UV 变换/采样器/材质色细节。`rowlet` 旧错误槽位曾与 `decidueye` 产出相同统计；纠正槽位后 Rowlet 为 10,406 tris / 高 3.76，Decidueye 为 13,747 tris / 高 21.74。

## 6. 独立 Godot 查看器（本地，不入库）

路径：`D:\Pokemon.onl\usum-local\godot-viewer`。展示 10 个模型（两排 4 个），支持旋转/重载与战斗演示；BGM 用 `AudioStreamWAV.load_from_file` 循环播放，战斗使用 `bgm_mj_vs01.dspadpcm.wav` 与 `c_0000.wav` 叫声。截图在 `D:\Pokemon.onl\usum-local\screenshots\`。

验证结果（Godot 4.8 实跑）：

- 启动日志 `BGM loaded 146.77s rate=32728`、`VIEWER READY loaded=8`。
- 10 个模型全部正确加载并显示真实贴图；Pikachu、Rowlet、Decidueye、Charizard、Incineroar、Mimikyu、Solgaleo、Necrozma 等标签可读。
- 战斗演示：Pikachu vs Rattata，使用 `十万伏特` 后 HP 80→71 / 60→22→0，日志与倒下表现正确；结果面板显示“战斗胜利！小拉达倒下了。”。

## 7. 正式工程接入（G3.5）

- 新增 `gdscript/assets/local_assets.gd`（根目录解析、映射、GLB/文本/叫声读取、失败回退）与 `gdscript/battle/battle_stage_3d.gd`（SubViewport 3D 舞台、模型归一化、事件演出）。
- `gdscript/battle/battle_ui.gd` 增加右侧 `StageHost`（左侧 60% 为原面板）；`battle_controller.gd` 创建舞台、传递 `battle.start` 与 `event_queued`；`usum_player.gd` 只加载自定义玩家 GLB（不使用 USUM 主角/训练家模型，缺省保留胶囊）。
- 代码不写入任何素材；没有素材时测试仍可运行。

实际回归（本机素材存在时；无素材回退由单元测试覆盖）：

| 套件 | 结果 |
| --- | --- |
| `test_local_assets.tscn` | 56 passed / 0 failed |
| `test_battle_ui.tscn` | 165 passed / 0 failed |
| `test_battle_world.tscn` | 58 passed / 0 failed |
| `test_battle_logic.gd` | 207 passed / 0 failed（G3 既有回归） |
| 真实服务端 `test_battle_e2e.tscn` | 15 passed / 0 failed（Pikachu Lv.5 vs Rattata Lv.4，胜利/逃跑） |

视觉验证（`screenshots/g35-*.png`，本地忽略）：

- `g35-world.png`：真实缓存地图 area_3070 + 训练家模型外观（G3.5 旧行为截图；2026-12-26 起玩家外观改为自定义 GLB，缺省为胶囊，截图仅作历史记录）。
- `g35-battle.png`：右侧 3D 舞台显示 Pikachu vs Rattata，双方 HP 条与日志在左侧。
- `g35-battle-event.png`：伤害事件后 HP/飘字/日志同步。
- `g35-battle-end.png`：敌方倒下，左侧结果面板不遮挡 3D 舞台。

## 8. 已知差异 / 限制 / 后续

1. 转换器只处理静态网格，UV 变换与采样器未应用；没有骨骼/蒙皮动画。G3.5 使用简化位移/抖动/飘字作为战斗演出。
2. `species_zh.json` 私用区字符未映射；界面目前仍以 Showdown id（如 `pikachu`）为主，3D 标签使用中文表。
3. 音频只验证了 BGM/ME 与部分 CWAV；BCSAR 编号未映射到官方音效名。
4. 模型映射仅覆盖 10 个已核对物种 + 训练家槽位（训练家模型仅可选，不用于玩家）；其余物种回退胶囊占位。
5. 真实 Android 设备/APK 导出、SAF 全链路仍未验证（环境没有真机/AVD 与 Godot Android 导出模板）。
6. 这些本地素材只用于本机验证；提交前必须 `git status` 确认未混入 ROM、GLB、WAV、JSON 或截图。
