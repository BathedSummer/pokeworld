# G1-2 World-Convert QA：USUM 模型容器 → glTF 转换 spike

角色：World-Convert（子代理 world-convert）　日期：2026-12-25
目标：验证“任取一张阿罗拉地图（BG 容器）→ `scene.glb` + PNG 贴图 + `conversion-report.json` + `meta.json`”的可行管线，并调研 PC（宝可梦）/CM（NPC）模型能否复用。

## 1. 结论

- **可行**。USUM 的场景/宝可梦/NPC 模型是同一套 **GFModel**（magic `0x15122117`，段内 `gfmodel/material/mesh`），分别装在三种容器里：
  - `BG`（`a/0/8/2` 区域包、`a/0/8/6` 环境包、`a/0/8/1` 战斗背景）—— 场景：GFModel + 贴图容器 `0x15041213` + shader；
  - `PC`（`a/0/9/4` 宝可梦）—— 模型槽（偶数槽 1,3,5…）与贴图槽（槽 N+1）分离；
  - `CM`（`a/2/0/0` NPC）—— part0 是 **ModelPack**（u32 0x10000 + 5 类计数 + 指针表），内含 GFModel 与贴图/shader，其余 part 是骨架/动作数据。
  - 三种容器共用同一表头：`BG/PC/CM` + u16 count + (count+1) 个 u32 偏移（offs[0]=0x80）。
- **“BCH” 在 USUM 里不是实际格式**：解出来的模型全部是 GFModel；对 `a/2/0/2`（27 条，stored）、`a/0/8/1`（168 条 BG）全量解码以及 `a/0/9/4/a/2/0/0/a/0/8/2/a/0/8/6/a/0/8/7` 抽查，没有一条以 `BCH` 开头（命中数 0）。USUM-Studio 参考实现也只有 GFModel/GFTexture 编解码器。所以 PC/CM **直接复用同一管线**（已实测转换成功，见 §4）。
- 贴图解码支持 ETC1 / ETC1A4 / RGBA8 / RGB8 / RGB565 / RGBA4 / RGB5A1 / L8 / LA8 / A8 等；本次实际用到了 ETC1、ETC1A4、RGBA8、L8，肉眼检查（`read_image`）画面正常。
- 产物未进仓库：全部写到 Godot `user://` 缓存或 `%TEMP%\pokeworld-wc\`；`python/usum/wc_*.py` 只含代码，不含任何 ROM 数据。

## 2. 主要产物

### 2.1 地图（G1 验收对象）

| 项 | 值 |
|---|---|
| 来源 RomFS | `a/0/8/2`，GARC v6，条目号 **3070**（1500 槽之外 3696 槽位，3070 非空） |
| 容器 | `BG`（8 个 part：贴图包 BG×4 → 4 张贴图；shader 包；模型 `Map00_defaultGRE` 等 3 个 GFModel） |
| 条目原始/解压 | 13,279 B（LZ11）/ 44,160 B |
| 输出目录 | `C:\Users\1\AppData\Roaming\Godot\app_userdata\pokeworld\usum\maps\area_3070\` |

文件（字节）：
`scene.glb` 31,628；`textures/all_world_rmlight.png` 104（32×32）、`textures/dummy.png` 154（64×64）、`textures/all_world_rmbg.png` 424（128×128）、`textures/f0701ph0201_ev01.png` 4,287（128×128）；**不写 `collision.json`**（loader 走 trimesh 回退）；`meta.json` 1,027；`walkable.json` 1,083；`conversion-report.json` 5,252。

数字：三角面 **412**、顶点 437、mesh 2（`f0701ph0201_ev01` 379 面 + `all_world_rmlight` 33 面；`all_world_rmbg` 48 面默认跳过，背景壳）、材质 3、贴图 4、展示空间（米）坐标范围 min `[-31.453, 0.0, -32.562]` max `[31.453, 44.375, 32.562]`、源空间范围 min `[1848.377, -20.0, 1870.233]` max `[2351.623, 335.0, 2391.220]`、spawn `(0.0471, 2.55, -0.0617)`（几何采样自由地面：0.5 m XZ 网格、每列最低表面为地面、地面高度中位数 2.5 ±1 m、地面以上 1.8 m 净空、离归一化原点最近、抬高 0.05 m；`spawnSource` 写明方法）、`failures=[]`。

验证：
- `wc_verify.py` → `{"ok": true, "glbBytes": 31628, "triangles": 412, "vertices": 437, "meshes": 2, "materials": 3, "textures": 4, "imageDims": [[64,64],[128,128],[128,128],[32,32]], "jsonChunk": "valid", "accessorBounds": "ok", "reportConsistency": "ok", "units": "meters", "loaderCompat": "ok", "spawn": [0.0471, 2.55, -0.0617], "collisionBoxes": 0, "collisionMode": "trimesh"}`。
- Godot 4.8（`D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`）headless：`GLTFDocument.append_from_file` 载入该 glb → `append err=0`、`meshes=2 tris=412`、2 个 mesh 的材质都取到 albedo 贴图（`texturedMats=2`），退出码 0。（测试工程放在 `%TEMP%\pokeworld-wc\godotcheck`，不在仓库。）

### 2.2 a/0/8/6 条目（环境包，无贴图）

`a/0/8/6` 1500 槽位 / 852 非空 / 77,505,016 B；选条目 **672**（与 `a/0/8/6` 中其它条目一样是 `BG` 容器，内含多个 GFModel，带 `Map00_defaultGRE` 等材质引用，但**本身不含贴图/贴图容器**——贴图引用的是 `a/0/8/2` 区域包里的名字）。
输出在 `%TEMP%\pokeworld-wc\out_a086_672\`（不入缓存）：`scene.glb` 1,658,644 B，三角面 **21,688**、顶点 31,481、mesh 20、材质 17、贴图 0、raw 543,072 B / 解压 1,333,504 B（LZ11），坐标 min `[131.246, -61.439, 692.974]` max `[4068.76, 700.83, 3442.24]`，failures=[]（缺贴图记在 `missingTextures`，因为模型引用的名字不在本容器里）。
→ 说明：**单用 a/0/8/6 的条目拿不到贴图**，场景要完整贴图需用 a/0/8/2 的对应槽位，或把 a/0/8/2 的贴图池按名合并进来（下一步）。

### 2.3 PC（宝可梦）与 CM（NPC）实测（同一管线）

| 来源 | 容器 | 模型槽 | 贴图槽 | GLB(B) | 面 | 顶点 | mesh | 材质 | 贴图 | 坐标范围 | failures |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `a/0/9/4` 宝可梦 0001 | PC | 1（2 个 GFModel） | 2（11 张 RGBA8：`pm0001_00_BodyA1/A2/BodyANor/BodyB1/BodyB2/BodyBNor/Eye1/Eye2/EyeNor/Iris1/Iris2.tga`） | 590,932 | 5,912 | 4,160 | 15 | 6（BodyA/BodyB/Eye/LIris/RIris/PressShadowMaterial_PressShadow） | 11 | x±28, y[-0.39,148.86], z[-37.3,47.9] | 0 |
| `a/2/0/0` NPC `tr0001` | CM | 2（part0 ModelPack：GFModel `tr0001_00_fi` + 贴图/shader） | 同一 ModelPack | 129,252 | 2,456 | 2,076 | 6 | 5（BodyC/BodyB/Eye/Mouth/BodyA） | 5（ETC1/ETC1A4/L8：`tr0001_00_BodyB/A/Eye`、`Chara_Rim_1_fi`、`Chara_Rim_Black_fi`） | x±68.1, y[0,160.37], z[-35.7,21.6] | 0 |

- 输出在 `%TEMP%\pokeworld-wc\out_pc_pm0001\`、`%TEMP%\pokeworld-wc\out_cm_tr0001\`（研究用，不入缓存）。
- `wc_verify.py`：PC `ok:true, glbBytes 590932, triangles 5912, meshes 15, materials 6, textures 11`；CM `ok:true, glbBytes 129252, triangles 2456, meshes 6, materials 5, textures 5`。
- 贴图目检：`pm0001_00_BodyA1.png`（256×256 RGBA8，绿色带深绿斑块+粉色芽）与 `tr0001_00_BodyA1`（256×128 ETC1A4 服装/布料图集）像素内容连贯，无错位/翻转异常。
- PC 细节：槽 1 的 PC 有 5 个 part：GFModel×2、`PS` 4096 B、嵌套 PC（`dow`/`dowGRE` 两个伪贴图容器，宽高=0，已被 `is_texture_container` 拒绝并归为 shader 类）、`LIri…` 128 B；另有 2 个带 `0x15041213` magic 的 shader 容器（`unknownLeaves`/`shaderLeaves` 里列出）。CM 细节：6 个 part，part1 115,328 B 是骨架数据（骨名 `RThigh/LThigh/Spine2/Spine3/RShoulder/...`），part2~5 是动作/杂项；CM 解析出的 `unknownLeaves` 为 6 个。

## 3. 命令（可复现）

```powershell
cd D:\Code\pokeworld; $env:PYTHONUTF8='1'
# 纯标准库，不需要 pyctr / pillow（uv 0.14.0，Python 3.14.11）
uv run python python/usum/wc_convert.py --garc a/0/8/2 --slot 3070 --map-id area_3070 `
  --display-name "Area 3070 (f0701ph0201_ev01)"          # 默认输出到 user:// 缓存 maps/area_3070
uv run python python/usum/wc_verify.py "C:\Users\1\AppData\Roaming\Godot\app_userdata\pokeworld\usum\maps\area_3070"

# 研究：a/0/8/6 条目 672（无贴图）、PC 宝可梦、CM NPC
uv run python python/usum/wc_convert.py --garc a/0/8/6 --slot 672 --map-id area_086_672 --out "$env:TEMP\pokeworld-wc\out_a086_672"
uv run python python/usum/wc_convert.py --garc a/0/9/4 --slot 1 --tex-slot 2 --map-id pm0001 --out "$env:TEMP\pokeworld-wc\out_pc_pm0001"
uv run python python/usum/wc_convert.py --garc a/2/0/0 --slot 2 --map-id npc_tr0001 --out "$env:TEMP\pokeworld-wc\out_cm_tr0001"
```

## 4. 新增脚本（`python/usum/`，无数据）

| 文件 | 作用 |
|---|---|
| `wc_garc.py`（前序） | CCI→RomFS→GARC 解析/条目解压（LZ11/stored），`Cci().read(romfs路径[, offset, size])` |
| `wc_parse.py` | 纯 Python：BG 展开、GFModel（gfmodel/material/mesh 段）、材质解码（贴图单元+变换+渲染状态）、mesh/顶点/索引解码、贴图容器解码（ETC1/ETC1A4/RGBA8/L8…） |
| `wc_convert.py` | 单位展开（BG/PC/CM/ModelPack 统一 `collect_unit`）、glTF 2.0 二进制（手写 GLB，PNG 内嵌、材质/贴图/采样器）、`scene.glb` + `textures/*.png` + `meta.json`（schemaVersion 1）+ `conversion-report.json` + `walkable.json`；spawn 由几何采样（`pick_spawn`）；不写 `collision.json`（loader trimesh 回退）；`TOOL_VERSION 0.1.0` |
| `wc_verify.py` | 独立校验 GLB 结构/accessor 范围/索引/贴图 PNG/报告一致性；`collision.json` 可缺省（缺省时报告须声明 `collision.mode="trimesh"`） |
| `wc_inspect.py` `wc_texindex.py` `wc_arch.py` `wc_scan.py` `wc_peek.py`（前序） | 条目/贴图索引/容器/魔数探查脚本 |

格式依据（字节验证过，非猜测）：USUM-Studio 源码 `src_formats_model.cpp`（GFModel / ModelPack）、`model_decoder.h`（材质）、`skinning.cpp`（mesh/顶点属性）、`src_formats_texture_codec.cpp`（贴图解码）；均对照真实字节核对（`a/0/8/2[3070]`、`a/0/9/4[1][2]`、`a/2/0/0[2]`）。

## 5. 未完成项 / 已知限制（诚实）

1. **没有做骨骼/蒙皮**：`a/0/9/4`/`a/2/0/0` 的模型带骨骼（CM part1 有骨名表），当前只导出静态网格（顶点位置已烘焙到建模姿态）；角色模型不能动。
2. **材质颜色常量未解码**：材质 metadata 的 ambient/diffuse/emission 已读出数值，但 USUM-Studio 里 `material_color(u32)` 的打包解码未实现，所以 glTF 材质只用贴图+固定 metallic 0/roughness 1+doubleSided，没有 tint/自发光/透明混合模式（带 alpha 的 ETC1A4/RGBA8 贴图会原样带 alpha）。
3. **贴图过滤/寻址未写入 glTF**：采样器用固定 LINEAR/REPEAT，未按材质里的 wrap/mag/min 生成（数值都在 report 的 `materials[].units` 里）。
4. **UV 变换未应用**（`sx/sy/rot/tx/ty` 目前全是单位变换，所以暂时无影响）；**法线**：模型没有法线属性时用面法线平滑累计计算（`normals="computed"`），有法线的模型直接用源数据。
5. **a/0/8/6 / a/0/9/4 的贴图引用是名字字符串**，单槽转换时如果贴图不在同一容器就进 `missingTextures`（a/0/8/6[672] 即如此）。要做完整地图/模型集，需要按名合并 `a/0/8/2` 贴图池或整包索引。
6. **`meta.json` 仍是占位**：`neighbors/entrances/bgm/encounterTable` 为空；`spawn` 是几何采样出的自由地面点（不是区域表里的真实出生点，`spawnSource` 已注明方法）；区域表/刷怪表还没解。
7. **collision/walkable 是粗略占位**：不写 `collision.json`，由 loader 对每个 `MeshInstance3D` 建 trimesh（area_3070 仅 412 三角面，远低于 `TRIMESH_TRIANGLE_LIMIT=60000`）；该图面绕序不一致（175 竖直 / 117 朝上 / 120 朝下），trimesh 碰撞的实际手感需由 Client-World 跑场景验证。walkable = 几何 XZ 包围矩形占位（`water/blocked` 为空）。
8. **Godot 导入只验证了 headless GLTFDocument 载入 + 贴图计数/面数**，没有在编辑器视口里看渲染效果；未测试 2.5D 相机实际游玩视角。
9. **a/0/8/6 全量 / 多地图没有跑**：只验证了 a/0/8/2[3070]（完整）、a/0/8/6[672]（无贴图）、a/0/9/4[1] + [2]、a/2/0/0[2]。
10. 贴图宽高只接受 8 的倍数（实测都是 2 的幂次，OK）；shader 只做透传记录，未解析指令；SPA/skin 的 palette 权重未用。

## 6. 下一步建议

- 把 `a/0/8/2`（或全量 `a/0/8/*`）按 `(GARC 路径, 槽位)` 建一个贴图名 → 贴图容器索引，转换时按名补全（解决 6/5）；对 `a/0/9/4` 把模型槽与 N+1 贴图槽写进索引表。
- 解 material 的 `material_color(u32)` 与 alpha 混合模式，给 glTF 补 baseColorFactor / alphaMode / emissive，并写采样器 wrap/filter。
- 骨骼：读 GFModel 的 skeleton 段与 mesh 的 bone 索引属性 → glTF skins（CM 的 part1 另行解析）。
- 地图元数据：从 `a/0/8/7`/区域表或社区数据找 mapId↔槽位、邻居、入口、BGM、刷怪表，替换 meta.json 占位。
- walkable 用顶点/三角形投影（2D 导航网格）替代 AABB 矩形，collision 用 submesh 拆分/凸包。
