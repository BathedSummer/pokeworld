# PokemonWorld M1 — 未白镇（室外）资源盘点、提取与 Godot 资产说明

> 任务：`t2 [chunk-streaming] 未白镇参考资源盘点、按需提取与 Godot 可用资产清单`  
> 负责成员：`asset-pipeline`  
> 结论：**已完成**。从只读参考包中的绿宝石 GBA 镜像，直接、可复现地提取了未白镇室外静态地图；产出 6 张 PNG、2 个原始布局二进制、1 个地图语义 JSON 和 1 个校验清单。Godot 4.8 已实际导入并加载全部 6 张纹理。

![未白镇室外静态重建（4× 最近邻放大，仅供预览）](../assets/littleroot/littleroot_preview.png)

图中是源 ROM 的室外静态画面：青绿草地、两栋橙瓦民居、一栋带大型灰绿屋顶的建筑、树木、花丛和门前信箱/告示牌。预览图不是运行时贴图；运行时请使用 320×320 的 `littleroot_opaque.png` 或分层/图集。

## 1. 交付范围和边界

- 原始参考目录 `D:\Pokemon.onl` **只读**；仅打开其文件/归档读取，未改名、移动或写回任何原件。
- 原始 ROM 仅在内存中读取；工程内没有 `.gba`/`.nds`/`.z64`/`.zip`/`.exe`/`.dll`，也没有解压目录副本。派生 PNG/JSON/BIN 最大 61 KB。
- 只实现未白镇**室外静态图层**。没有改 `project.godot`、`scenes/`、`scripts/`、`shaders/`、`addons/` 或 `.agent-teams/`，没有创建或推进 t3 场景，也没有 `git commit/push`。
- 没有重新分发任何第三方源码或解包成品。**代码/格式语义许可与游戏地图/美术版权是两件事**，见第 8 节。

## 2. 参考包只读盘点

先按外层条目/目录和少量说明做有界盘点，再选择了最小、可验证的 ROM 路线；没有整包解压 1.2 GB 资源包。

| 参考项（`D:\Pokemon.onl` 下） | 只读盘点结论 | M1 处置 |
| --- | --- | --- |
| `绿宝石.gba`，7,282,268 B | 实际是 ZIP 容器（扩展名伪装）；单一 32 MiB 绿宝石 ROM，内部标题 `POKEMON EMER`/`BPEE` | **唯一采用的游戏数据源**，内存读取 |
| `Pokem.onl所需全资源包，解压到自己创的文件夹内.zip`，约 1.23 GB | 外层 13 个条目，是根目录大包/ROM/执行文件的镜像式汇总；外层名称未命中未白镇/地图/图块关键词 | 不整包展开、不复制、不依赖 |
| `Pokemoyu.onl最新浏览器资源包.zip`，约 589 MB | 外层为自有 `.onl` 数据、更新日志、说明；是网页端资源容器候选，格式/授权/内容未做深入确认 | 已有更小且逐像素验证的 ROM 路径，不采用 |
| `巡护员.zip`、`竞技场1.zip`、`竞技场2.zip`、`迷宫.zip` | 外层为 Ranger/Stadium 等 N64/NDS 镜像，非本镇主来源 | 不采用 |
| 斗兽场.zip、心金/珍珠/白2/白金/钻石/魂银/黑2 等 NDS ROM | 非本镇室外图块路线；`斗兽场.zip` 不是标准 ZIP，未处理 | 不采用 |
| `插件\Pokem.onl互动地图\` | 77.9 MB 单文件离线图鉴/地图 HTML、README、压缩包；未确认有可抽取的未白镇图块授权 | 不运行、不嵌入、不当作开源资产 |
| `插件\pokemonl助手-v1.3.80\` | 浏览器悬浮助手 JS/图鉴数据/声音/图标 | 与本镇地图无关，不采用 |
| `插件\pokemonl插件桌面版-v1.3.80\` | Electron 桌面壳、DLL/PAK、app.asar | 不运行可执行文件、不提取、不复制 |

## 3. 采用的输入与来源映射

### 3.1 参考 ROM（只读输入）

| 字段 | 值 |
| --- | --- |
| 外层包 | `D:\Pokemon.onl\绿宝石.gba`（ZIP-disguised） |
| 外层大小 / SHA-256 | 7,282,268 B / `88cbe026221d6350d7c095819f8560cdd1261cbca34e938f2c43750347a6b867` |
| ZIP 条目（纠正 GBK/UTF-8 名称后） | `精灵宝可梦+绿宝石.gba`，CRC32 `a4bb8693`，压缩大小 7,280,776 B |
| 解压后大小 | 33,554,432 B（32 MiB） |
| 内层 SHA-256 | `1dfac09e1e6cbc9c269f84344d77f4c17a2fb7f3977aef4b61e551abd2769e2d` |
| 内层 SHA-1 / MD5 | `1f083cf5f0f4b40cd6f50d876b862ee70d4cf3c5` / `e17d3b8ee49627158627c040abc7ca45` |
| GBA header | 标题 `POKEMON EMER`，游戏码 `BPEE`，厂商码 `01`，软件版本 0 |

说明：本地镜像的 SHA-1 与 pret 反编译常见的官方摘要 `f3ae088181bf583e55daf962a92bb46f4f1d07b7` 不同；本工具没有把它宣称为官方原版，而是**固定到用户提供的这份参考镜像**。已交叉核对：所选 layout、800 B map blockdata、border、metatiles、attributes 与固定提交的 pokeemerald 中该地图一致。换 ROM 会触发摘要失败，这是有意防止静默错位。

### 3.2 从 ROM 到输出的逻辑映射

- `LAYOUT_LITTLEROOT_TOWN`：MapLayouts 表 ROM 偏移 `4,726,228`，索引 `#9`，结构地址 `0x083ea284`。
- layout 字段：`20 × 20` 个 16 px 元图块（metatile）单元 → `320 × 320` px。
- map blockdata：ROM 指针 `0x083e9f64`，`800 B` = 400 个 little-endian `u16`。每单元：`metatile_id = word & 0x03ff`、`collision = (word >> 10) & 0x03`、`elevation = (word >> 12) & 0x0f`。
- border：ROM 指针 `0x083e9f5c`，`8 B` = 4 个 `u16`；仅保留为原始布局证据，没有用它平铺扩展画面。
- 图块集：
  - 主图块集 `gTileset_General`，header `0x083df704`：LZ10 tiles 解压为 16,384 B = **512 个真实 4bpp 图块**；512 个 metatile（ID 0–511）。
  - 副图块集 `gTileset_Petalburg`（小镇共用图块集），header `0x083df71c`：解压为 5,088 B = **159 个真实图块**；144 个 metatile（全局 ID 512–655）。
- 每个 metatile 有 8 个 `u16` 引用：底层 4 个（左上、右上、左下、右下）和顶层 4 个；含 tile ID、水平/垂直翻转、4-bit palette 索引。实际地图使用 63 种不同 metatile。
- 调色板：GBA 全局 bank **0–5 取 General[0:6]，6–15 取 Petalburg[6:16]**；BGR555 按硬件位复制 `(v<<3)|(v>>2)` 扩展到 8-bit。索引 0 透明；输出 PNG 为直通 alpha。合并总 bank 656 个 metatile 写入图集，未引用条目也保留。

### 3.3 色彩/图块一致性的两个关键决定

1. **副图块集 palette bank 必须从副图块集自身取。** 本镇用到的副图块 palette bank 含 6、8、9、10、14 等，不能把 General 的高 bank 拼到 Petalburg 位置。工具 1.1.0 已改为 `General[0:6] + Petalburg[6:16]`。
2. **Petalburg 的 8 个越界引用保留为原始数据，静态渲染画透明。** 原始 metatiles 表中 metatile 586/587 的底层 4 个 tile 引用分别为 800/801/816/817 和 802/803/818/819，而副图块 VRAM 有效范围只到全局 ID `512+159-1 = 670`。它们只出现于源地图 `row=13, col=4/5`（0 起算，左上为原点）中各一个单元的底层。`poryeasy` 参考渲染器 `pattern_at` 对越界局部索引返回全零图案，等价于 palette index 0 透明；本工具采用同一静态规则，并把 8 个条目、槽位、原始像素位置全部记录在 `littleroot_map.json.unresolved_tile_references`。没有伪造图块字节，也没有删除原表。最终 `littleroot_full.png` 在顶层覆盖后 102,400/102,400 像素均不透明，与金标准一致。这一项不影响 M1 画面，但不能据此推断源游戏所有动态 VRAM 状态。

## 4. 产物清单

全部派生产物位于 `D:\Code\pokemworld\assets\littleroot\`；格式/角色/大小/完整 SHA-256 以 `manifest.json` 为机读权威。PNG 由 Pillow 12.3.0 编码，`--verify` 不依赖 ROM。

| 文件（相对 `assets/littleroot/`） | 格式/尺寸 | 角色与消费建议 |
| --- | --- | --- |
| `littleroot_opaque.png` | RGB PNG，320×320，13,515 B | **M1 首选单张地面贴图**：完整静态合成，已铺 GBA backdrop `(24,41,82)`；当前结果 100% 不透明。可直接用于 `Texture2D`/PlaneMesh/QuadMesh 的 albedo |
| `littleroot_full.png` | RGBA PNG，320×320，15,214 B | 同一静态成品的 alpha 版（直通 alpha；本次恰好无透明像素）；适合需要 RGBA 的材质/2D Sprite |
| `littleroot_bottom.png` | RGBA PNG，320×320，12,004 B | 底层透明叠加层；101,888 个不透明像素，8 个越界槽位对应 512 个透明像素 |
| `littleroot_top.png` | RGBA PNG，320×320，5,830 B | 顶层覆盖（树冠/屋顶边界/花草前后关系等），13,827 个不透明像素；与 bottom 用普通 alpha-over 合成得到 full |
| `littleroot_preview.png` | RGB PNG，1280×1280，34,278 B | **仅供文档预览**，320×320 的 4× 最近邻放大；不要当运行时原图，尺寸/比例不同 |
| `littleroot_tileset.png` | RGBA PNG，128×1312，61,114 B | 组合 metatile 图集：8 列×82 行，每格 16×16，共 656 格；`x=(id%8)*16, y=(id//8)*16`。供自定义 2D 图块渲染或进一步转换；不是引擎原生 TileSet 资源 |
| `littleroot_map.json` | JSON，21,449 B | 20×20 `metatile_ids`/`collision`/`elevation`、图集坐标、图块/调色板规则、异常引用明细分项、world mapping 契约 |
| `littleroot_map.bin` | binary，800 B | 源 ROM layout 的原始 400×u16 blockdata，供取证/重新渲染 |
| `littleroot_border.bin` | binary，8 B | 源 ROM layout 的原始 4×u16 border，仅供取证 |
| `manifest.json` | JSON，7,675 B | 9 项派生产物的字节数/SHA-256/角色/尺寸、输入摘要、工具版本、验证数字、开源参考 pin/许可/实际用途 |

另外，`*.png.import` 是 Godot 导入器在本工程生成的 sidecar（已在工程内），不是提取器产物，也不计入 manifest 的 9 项哈希。`.godot/imported/littleroot_*` 是可丢弃导入缓存，按现有 `.gitignore` 忽略。Godot 导入返回 `CompressedTexture2D`，6 张 PNG 均加载成功。

### 可复现工具（`tools/assets/`）

| 文件 | 用途 |
| --- | --- |
| `extract_littleroot.py` | 独立 Python 3.10+ / Pillow 提取器（当前 v1.1.0），纯标准库 ZIP/LZ10/4bpp 解析，不装 GBA 模拟器，不运行 ROM；默认读只读 ROM、默认写 `assets/littleroot/` |
| `test_littleroot_assets.py` | 6 项自包含回归测试：摘要/尺寸、PNG 解码、层合成、原始 word 网格、越界条目透明与可追溯、工程内无原始归档/可执行文件 |
| `probe_littleroot.gd` | Godot 只读加载探针，检查 6 张图均以 `Texture2D` 导入且尺寸正确 |
| `THIRD_PARTY_NOTICES.md` | hypercutter MIT 通知、poryeasy 验证归属、porymap/pret 仅调研声明 |

## 5. Godot / world-core 使用说明

以下为资源接口，不声称已实现或验收 t3 场景。角色/摄像机/碰撞/场景所有权仍属 `world-core` 与 `t4`。

1. **直接使用纹理。** 已验证 `ResourceLoader.load("res://assets/littleroot/littleroot_opaque.png", "Texture2D")` 返回 `CompressedTexture2D`，尺寸 320×320。对静态地面，可用它构建一个 `StandardMaterial3D`，例如：

   ```gdscript
   var ground_tex: Texture2D = load("res://assets/littleroot/littleroot_opaque.png")
   var ground_mat := StandardMaterial3D.new()
   ground_mat.albedo_texture = ground_tex
   ground_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
   ground_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
   ```

   像素画默认建议最近邻过滤，避免斜俯视采样把细节糊掉；3D 透视/斜视下的采样闪烁、mipmap、实际世界尺度可由 t3 调参。若要分层叠加或做棋盘格瓦片，再使用 `bottom.png` + `top.png`/`full.png`。
2. **纹理像素 ↔ 世界方向。** `littleroot_map.json.world_mapping` 给出的接口约定：`x_px=col*16, y_px=row*16`；`+col`（东/右）对应世界 `+X`，`row 0` 是北/上对应世界 `-Z`，`row` 增加对应 `+Z`；PNG 的 `y` 不是 Godot 的向上 `Y`。贴到朝向正确的水平面时需处理 UV/平面旋转，避免南北镜像。
3. **推荐 M1 路径。** 先用 `littleroot_opaque.png` 作为整张 20×20 单元的静态地表（一个 mesh/材质），再按视觉需要由 t3 用灰盒/简化体块做建筑立面、树木、围栏和碰撞；这样资源层的小镇一眼可辨，同时不把 2D 像素图误当作已完成 3D 建模。整张纹理对应 320×320 源像素，每个单元 16×16；世界单位换算（例如 16 px 对应多少米）由 t3 统一。
4. **不要直接使用原始碰撞位。** JSON 中 `collision` 只是 ROM 原始 2-bit 代码（本图统计：0 有 268 格、1 有 132 格），`elevation` 也是原始字段（0:129、3:269、15:2）。资源工具没有把它们解释为“可走/阻挡/触发”或转成 Godot physics layer；请在场景/玩法层自行定义碰撞、边界、建筑体块和出生点安全区域。

## 6. 覆盖范围与 M1 占位建议

| 已有（可直接消费） | 缺口（未提取/未实现） | M1 可行占位或后续 |
| --- | --- | --- |
| 未白镇室外静态 20×20 布局、完整 320×320 合成图、底层/顶层、全组合图集、原始 map/border、JSON 统计与来源 | 室内民居/实验室布局、门内传送、家具 | M1 只做室外可探索；门可做不可进入的立面/标识，室内另立任务 |
| 室外全部静态源图块（含未在本图使用的同图块集 metatile） | 水流/花等 GBA 动态 tile 帧与逐帧动画 | 当前为单帧静态图；如需动画另提取帧并做状态机，不能把本静态图宣称为动画完整版 |
| 图上可见建筑、树木、花、信箱等视觉 | 独立物件图、碰撞体、3D 建筑 mesh、可交互对象 | t3 用简化 3D 盒体/树冠/灯光/碰撞近似；不要假称 1:1 三维模型 |
| 原始 ROM 室外背景 | NPC/玩家/宝可梦动画精灵、头像、对话、事件脚本、商店/任务/触发逻辑 | 可用 Godot 原生几何体着色块占位；这些不在 t2 的资源包内 |
| 像素配色相对参考的静态还原 | 音乐、音效、环境声 | 无音频派生产物；保持静音或另用原创/明确授权的音效 |
| 可读 PNG 和机器可读 JSON | 引擎原生 `.tres` TileSet、专门场景/导航网格 | 当前交付不越权创建 t3 场景；world-core 可按 JSON/单图/TileSet 自行消费 |

缺口不是 M1 室外原型的阻塞：若验收聚焦室外地图可运行和探索，现有贴图+布局足够起步。需要进屋、完整 NPC 对话或音频时，应由 captain 按规划另拆工作，不要默认为本清单已包含。

## 7. 开源方案调研与实际采用

调研均为 GitHub 仓库/归档读取，真实 pin 与许可同步记录于 `manifest.json.references`；没有把星标/搜索结果当作“已采用”。

| 仓库 | pin | 许可 | 适用性、实际使用与本地改动 |
| --- | --- | --- | --- |
| [cuebitt/hypercutter](https://github.com/cuebitt/hypercutter) | `e8c4e137950ae0a071634472af3d97c743cf1b1a` | `MIT OR Apache-2.0`，本地选 MIT | Rust GBA ROM 解析/渲染参考。采用其 Emerald 符号表中小镇 layout 表/图块集 header 常量，以及 LZ10/4bpp/翻转/palette 规则；没有引入 Rust 构建或依赖，只将所需极小逻辑独立移植为 Python。增加严格 ROM/指针校验、双图块集组合图集、越界可追溯策略、摘要/清单/测试。MIT 通知已附。 |
| [eonlynx/poryeasy](https://github.com/eonlynx/poryeasy) | `21f57e120a81b2bdc301a7f059c2d9763c3e0b9a` | MIT | 成熟 Python decomp 地图导出器，依赖 Pillow；已实际作为**独立金标准**在临时目录导出 `LittlerootTown` 的 bottom/top/preview 与调色板。工程生成器不调用它、不需要 decomp 树；没有复制其源码/导出成品进工程。它帮助定位两处问题（全局 palette bank 归属、越界 tile 透明语义）并对最终图像逐像素验真。 |
| [huderlem/porymap](https://github.com/huderlem/porymap) | `26b919d7ff4b54152de010abd5bf344af2ebe116` | LGPL-3.0 | 成熟地图编辑器；本次只读检查其 tile ID/palette/翻转和越界引用处理语义，确认不能把 ROM 中短图块集当满 256 个；未复制或链接代码，不作为依赖。 |
| [pret/pokeemerald](https://github.com/pret/pokeemerald) | `d2e25d26edb99e4341377c8c42af1c41e452a635` | 仓库未声明 SPDX 许可；仅临时研究，不复制源码/素材 | 反编译数据/工具作为语义参照：对照 layout 次序、地图/图块元数据，并临时导出 poryeasy 金标准。生成器不读取该仓库；交付物完全从本地 ROM 直接提取。 |

为什么最终没有直接偷懒调用 poryeasy：它要先获得完整 decomp 工程及 PNG 素材，体积/来源面更大；用户提供的参考 ROM 已可直接读，最小 Python 脚本仅标准库+Pillow即可稳定重现。poryeasy 保留用于独立验证，避免“自己写解析器再自己证明自己对”。上述开源代码许可不覆盖任天堂/Game Freak 原美术，详见第 8 节。

## 8. 许可与分发风险

- hypercutter 采用 MIT 分支并要求保留版权/许可通知，通知在 `tools/assets/THIRD_PARTY_NOTICES.md`；poryeasy 的 MIT 归属仅用于验证；porymap LGPL 源码未进入交付物；pret 源码/图形未复制。
- 从用户私有参考 ROM 派生的地图布局、像素美术来源于游戏本身，**不因提取工具是 MIT 就变成可自由再分发素材**。内部原型/用户自用与公开分发是不同场景；发布前应确认使用权，或把派生产物替换为原创/明确授权美术并保持同样的资源接口。
- 输入是本地改版摘要 ROM 而非官方摘要；版本绑定是显式安全设计。若换 ROM，不应简单删除校验，应先重新定位符号并核对地图/图块数据。

## 9. 实际验证记录

本机使用工程外只读参考包与 bundled Python/Pillow；以下为最终脚本和产物的实测结果（非计划/模拟）。

### 9.1 提取与摘要

```powershell
$py = 'C:\Users\1\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\python\python.exe'
& $py -X utf8 'D:\Code\pokemworld\tools\assets\extract_littleroot.py'
& $py -X utf8 'D:\Code\pokemworld\tools\assets\extract_littleroot.py' --verify
```

- 提取退出码 `0`：ROM verified `POKEMON EMER BPEE`；layout #9 `0x083ea284` 20×20；General 512 tiles/512 metatiles；Petalburg 159 tiles/144 metatiles；渲染 320×320，63 个使用中 metatile；不透明像素 `102400/102400 (100.00%)`；越界引用 bank 8 条、地图覆盖 8 条。
- `--verify` 退出码 `0`：`VERIFY OK: 9 artifacts match manifest.json`，逐项字节数与 SHA-256 一致。
- **确定性/可复现重跑**：重新输出到两个全新、空的临时目录，与工程内最终 10 项（9 产物+manifest）逐文件 SHA-256 比较，`REPRO_DIFF_COUNT=0`；临时目录用后清除。参考包只读，未留下解压副本。

### 9.2 PNG/地图回归测试

```powershell
& $py -X utf8 -m unittest discover -s 'D:\Code\pokemworld\tools\assets' -p 'test_*.py' -v
```

结果：`Ran 6 tests in 0.101s — OK`，退出码 `0`。覆盖：9 项摘要；6 张 PNG 的 Pillow 解码/尺寸/模式；bottom+top→full 与 preview/opaque 的关系；800 B 原始 word 对 20×20 JSON 网格/collision/elevation；8 个越界槽位对应底层 8×8 像素区 alpha=0 且记录完整；派生资产目录无原始归档/可执行文件且每文件 <100 KB。

### 9.3 独立 poryeasy 金标准像素对照

在系统临时目录用固定提交的 `poryeasy` 导出参考图后，与我们脚本最终派生图逐像素比对（仅研究验证，临时文件不属于交付）：

| 图层 | 尺寸/alpha | 逐通道最大绝对差 | 差>1 的像素 | 说明 |
| --- | --- | --- | --- | --- |
| 最终 `full` vs 参考 `preview` | 均 320×320，alpha 极值均 (255,255) | 1（0 差异 4,472 像素，差 1 有 97,928 像素） | 0 | 所有像素及 alpha 对齐 |
| `bottom` | alpha 极值一致；alpha 不匹配 0 | 1 | 0 | 透明空洞位置与形状一致 |
| `top` | alpha 不匹配 0 | 1 | 0 | 顶层覆盖、透明区域一致 |

差 1 来源于参考器直接使用 `.pal` 的 8-bit JASC 值，例如 `(115,197,164)`；本工具按 GBA BGR555 硬件位复制得到 `(115,198,165)`，每通道最多差 1 属正常量化差。没有用降低标准/强制改色来“凑哈希”；画面结构和透明度逐像素一致，色彩仅为该扩展约定差 1。

### 9.4 Godot 4.8 实际导入与加载

```powershell
$godot = 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64.exe'
& $godot --headless --path 'D:\Code\pokemworld' --import --quit
& $godot --headless --path 'D:\Code\pokemworld' --script 'res://tools/assets/probe_littleroot.gd'
```

- 最终 `--import --quit` 退出码 `0`；首次实际导入 6 张 PNG，为每张生成 `.import`/`.ctex`。已有 Godot 编辑器进程仍响应；未遭锁/Sandbox 阻塞。
- 探针退出码 `0`，逐项输出：
  - `littleroot_bottom.png`、`littleroot_top.png`、`littleroot_full.png`、`littleroot_opaque.png`：320×320，`CompressedTexture2D`；
  - `littleroot_preview.png`：1280×1280；`littleroot_tileset.png`：128×1312；均为 `CompressedTexture2D`；
  - `LITTLEROOT_GODOT_LOAD_OK: 6 imported textures`。
- 验证范围仅到引擎导入/资源加载，未声称已做 3D 场景摆放、斜俯视构图或游戏运行验收（由 t3/t4/t5 负责）。

## 10. 风险、阻塞与交接

- **阻塞：无。** t2 验收所需最小室外资源已实际落盘、可重现并经 Godot 导入验证；t3 的依赖可解锁。
- **资源风险**：原美术版权边界（第 8 节）；本地 ROM 非官方摘要、脚本只支持此固定镜像；当前仅静态单帧，不覆盖动态 tile 与室内/音频/NPC。
- **集成提醒**：世界缩放、朝向/UV、防模糊、碰撞和建筑体块是 t3 责任；首选 `littleroot_opaque.png` 与 `littleroot_map.json`，不要误用放大预览图。若 t3 需要额外语义标注（独立建筑 UV、碰撞建议），请作为后续接口细化，不要据此认定 t2 未交付。
- **来源速查**：运行数据 `assets/littleroot/`；生成/测试/加载探针 `tools/assets/`；人类文档 `docs/assets-littleroot.md`；源 ROM 仍在 `D:\Pokemon.onl\绿宝石.gba` 只读原位。
