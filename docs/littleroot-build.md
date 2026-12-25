# 未白镇 M1 可探索场景构建记录（t3 / world-core）

> 引擎：Godot 4.8 stable（Mobile / Jolt Physics）；目标平台：Windows D3D12。
> 入口：`res://scenes/main.tscn`。运行主场景即进入未白镇，由 t1 的 `PokemonWorldMain`、`PlayerController`、`IsometricCameraRig` 驱动移动、镜头与掉落保护；本次未替换这些基线控制器。
> M1.1 重构说明：屋顶瓦片着色器已迁到 `scripts/common/world/shaders/roof_tiles.gdshader`，树、花丛、小屋和地板改由 `scripts/common/world/` 通用模块构建；本文保留 t3 原始构建与验收记录，重构边界及新增测试见 §9 与 [world-tools.md](world-tools.md)。

## 1. 交付摘要

未白镇已从灰盒落成一个可玩的 3D 斜俯视小镇：

- **布局有据**：严格沿用 t2 参考地图的 20×20 元格拓扑——两栋橙瓦住宅在北侧（自己家在西、邻居家在东），灰绿大屋顶的小田卷研究所在西南，北侧中央的林隙通往 101 号道路，树篱围合镇域，参考花圃保留在对应街角；游戏内坐标由元格换算，不另起炉灶。
- **真实 3D，而非平面贴图**：三栋可辨认的建筑、327 棵程序化低模树、18 处花圃、拱门、信箱、告示牌、石灯、旗幡、池塘、岩石、荷叶与芦苇都由网格构成；屋顶瓦片和池水是自写着色器。
- **完整的地面与探索闭环**：手绘暖色石板路与中央石质徽章覆盖 32 m×32 m 地图，并向镇外用草坪裙边、四层深林背景延展，探索时不露灰盒；真实角色碰撞覆盖三栋建筑、参考树干、池塘、门柱、信箱/告示牌和四向镇界。
- **可读的界面**：开场显示未白镇铭牌、中文操作提示与目标引导；靠近自己家、邻居家、小田卷研究所、池塘、101 号道路或地标信箱时，底部上下文提示自动切换。
- **验证完成**：Jolt 无头实走测试 **35/35 通过**；D3D12 实际运行 1152×648 抓取 5 张实机截图，无脚本/资源错误。

![未白镇开场实机画面](screenshots/t3-littleroot-start.png)

## 2. 参考资产 -> 游戏世界的映射

t2 的 `assets/littleroot/` 视为**只读上游素材**，本次未改动其中任何文件。参考布局是 20×20 个 16 px 元格（320×320 px）；每个元格的 word 编码含 metatile id、collision 与 elevation。该地图实际使用 63 种 metatile，其中树篱/树冠与建筑占位等在 t2 中以静态图块呈现，`border.bin` 的四个值（`0x01d4/0x01d5/0x01dc/0x01dd`）也是边界树图块。

游戏采用 **1 元格 = 1.6 m**（`CELL_SIZE = 1.6`），因此 20×20 地图为 32 m×32 m。坐标映射：

```text
地图左上角像素 (0,0)  ->  世界 (x=-16, z=-16)
列 col 的中心          ->  x = -16 + (col + 0.5) * 1.6
行 row 的中心          ->  z = -16 + (row + 0.5) * 1.6
地面顶面               ->  y = 0.04 m
```

`world_to_cell()` / `cell_to_world_center()` 提供可逆换算，自动化测试检查了 20×20 个元格。屏幕坐标：`+X` 右、`+Z` 朝向镜头（屏幕下）、`-Z` 北/屏幕远。

**地标表（参考元格 -> 游戏世界）**

| 地标 | 参考位置 | 世界位置（地面中心） | 说明 |
| --- | --- | --- | --- |
| 自己的家 PlayerHome | 北侧偏西住宅 | (-8.8, -4.9) | 橙瓦、木格门、玻璃窗、窗台花箱；红/橙门垫与红邮箱 |
| 邻居家 RivalHome | 北侧偏东住宅 | (8.8, -4.9) | 与自家同规制但镜像布置；蓝色点缀，体现参考图中的双子住宅 |
| 小田卷研究所 BirchLab | 西南大型建筑 | (-5.6, 7.2) | 灰绿大屋顶、圆柱形屋顶通风机、三联实验窗、绿色双开玻璃门 |
| 101 号道路拱门 Route101Gate | 北缘中央林隙 | (1.6, -13.05) | 木构拱门与路牌，是出口的方向表现；目前不切场景 |
| 参考告示牌 Notice | 东侧草地 | (8.8, 5.6) | 保留参考坐标，作为“小池塘”说明牌 |
| 小镇池塘 Pond | 东南草地 | (7.45, 7.45) | **M1 原创景观扩展**，见 §4.4 的范围声明 |
| 中央石质广场 | 主干道交汇处 | (0.15, 2.15) | 交通枢纽与出生点附近的引导中心 |
| 开场出生点 PlayerSpawn | 广场东北缘 | (0.75, 1.15) | 由 t1 接口/主场景 Marker 设置，避开研究所屋顶对玩家的遮挡 |

**没有编造与参考冲突的建筑布局**：两屋、研究所、环镇树篱、北出口中心线、参考花圃和告示牌的位置遵循 t2 地图；池塘是参考地图没有的景观补充，特意安排在没有参考树篱/建筑的东部草坪，并明确标为 M1 景观扩展。

## 3. 新增与修改的文件

### 3.1 本次归属文件（全部在工程根 `D:\Code\pokemworld`）

| 路径 | 作用 |
| --- | --- |
| `scenes/littleroot/littleroot.tscn` | 可复用城镇场景入口：根 `Node3D` 挂 `littleroot.gd`，实例化为 `Main/WorldRoot/LittlerootTown` |
| `scenes/littleroot/scripts/littleroot.gd` | 地图数据/坐标轴、确定性装配、出生点、池塘、边界、交互点、HUD 与对 t1 的适配；对外 API |
| `scenes/littleroot/scripts/littleroot_kit.gd` | 低模造型工具：材质缓存、盒/柱/球/胶囊网格、轮廓、Label3D、静态碰撞创建 |
| `scenes/littleroot/scripts/littleroot_buildings.gd` | 两栋住宅、研究所、信箱、告示牌、101 道路拱门、石灯/旗幡等 |
| `scenes/littleroot/scripts/littleroot_nature.gd` | 低模树、参考花圃、石滩岸线、岩石、睡莲、荷、芦苇、池底与水面 |
| `scripts/common/world/shaders/roof_tiles.gdshader` | 屋顶程序化瓦片/金属板分缝、色差与受光变化（M1.1 从 `scenes/littleroot/shaders/` 迁入通用目录，旧副本已删除） |
| `scenes/littleroot/shaders/pond_water.gdshader` | 池水青色渐变、波纹高光、时间动画 |
| `scenes/littleroot/art/littleroot_ground.png`（及 `.import`） | 自绘 1280×1280 地面图集：草地点纹、暖色小径、广场与徽章、实验室门廊光斑；由下方脚本从 t2 草地配色派生 |
| `scenes/littleroot/art/littleroot_grass_tile.png`（及 `.import`） | 镇外草坪裙边用的单格草纹 |
| `tools/littleroot/build_ground_art.py` | 可复现地生成上述两张地面图（不依赖 Godot 运行时）；使用 t2 资源作输入 |
| `tests/littleroot_smoke.gd` / `.tscn` | 无头真实输入物理探索验收，35 项 |
| `docs/screenshots/t3-littleroot-*.png` | 5 张实机运行截图 |
| `docs/littleroot-build.md` | 本文档 |

### 3.2 主场景最小接入改动

只改了 `scenes/main.tscn`；`scripts/main.gd`、`scripts/player_controller.gd`、`scripts/isometric_camera_rig.gd`、`project.godot`、`addons/godot_ai` 与 t2 资产均保持原样。

| 项目 | t1 基线 | t3 接入后 | 原因 |
| --- | --- | --- | --- |
| `WorldRoot` | 空挂载点 | 子节点 `LittlerootTown`（`littleroot.tscn` 实例） | 使用 t1 明确提供的挂载点，直接进入主场景即见镇子 |
| `PlayerSpawn` / `Player` | (0, 0.05, 0) | (0.75, 0.10, 1.15) | 落在中央广场东北缘；玩家不再被西南研究所屋顶遮挡 |
| `WorldEnvironment` 环境光 | 0.55，冷灰 | 源颜色 (1, 0.97, 0.92)，能量 0.82 | 提亮草地/屋顶并偏暖，保持参考的晴朗薄荷绿氛围 |
| `DirectionalLight3D` | 强度 1.15 | 暖白 (1, 0.96, 0.90)，强度 1.30 | 与高环境光配合得到明亮柔和的低模卡通光照 |
| `CameraRig.ortho_size` / `Camera3D.size` | 26 | 27 | 略放宽取景以容纳镇子、两侧树林和 HUD；机位偏移 (0,22,22)、45° 俯角、平滑跟随不变 |
| `HUD/HelpLabel` | 英文占位文本 | 场景运行时由未白镇适配层更新为 `WASD / 方向键：移动     Shift：奔跑`，改用暖白字+深绿描边 | 与镇内中文 UI 统一；不改 t1 脚本 |

t1 灰盒节点（`Ground`、`PlayBounds`、`GrayboxMarkers`）仍在主场景中保留给 `t4` 清理；它们被城镇地面、建筑与镇界覆盖/隔离，不参与城镇可见画面与探索碰撞。t3 不越权删除这些基线节点。

## 4. 场景构成与实现要点

### 4.1 运行时装配

`littleroot.tscn` 很薄，所有内容在 `_ensure_built()` 中以固定顺序确定性生成（幂等，测试或截图可直接调用 API）：

```text
LittlerootTown (Node3D, littleroot.gd)
├── Landmarks
│   ├── PlayerHome / RivalHome / BirchLab   三栋建筑及碰撞
│   ├── ScenicPond                        塘岸/岩石/芦苇/睡莲/水面、PondWaterBlocker
│   ├── Signs                             拱门、池塘告示、信箱、石灯、旗幡等
│   └── ...                               各节点带语义名称与 meta
├── Trees                                承重参考树 + 外圈装饰树 + 深林背景，合计 327 棵
├── Flowers                              18 处参考花圃
├── TownGround (StaticBody3D)
│   └── GroundCollision                  120×1×120 Box，中心 y=-0.46 -> 顶面 0.04
├── TerrainVisuals
│   ├── GrassApron                       120×120 平面 @ y=0.032，平铺细草纹
│   └── GroundAtlas                      32×32 平面 @ y=0.04，1280² 地面图集
├── TownBounds (StaticBody3D)             四向实体镇界
└── TownHUD (CanvasLayer)                 未白镇铭牌 / 底部上下文提示
```

几何使用低面数 Box/Cylinder/Sphere/Capsule 等内建网格 + 共享材质缓存；不依赖外部模型导入器或未安装插件。节点创建全部在 GDScript 内完成，便于后续以数据/参数调校。所有场景的 `Network` 需求为零，纯本地。

### 4.2 三栋建筑

- **住宅**：墙体基座、暖白灰泥、木构骨柱与腰线、手作木格门、蓝天/反光玻璃窗、窗台花箱、橙色陶瓦四坡屋面和屋脊；每栋由数百个低模网格零件组合，金属门把、红/蓝信箱、门垫、壁灯等近景细节在 D3D12 截图可辨。屋顶 `roof_tiles.gdshader` 用世界/UV 坐标重复出叠瓦与明暗色差，屋脊另有陶瓦色带。
- **小田卷研究所**：约 11.2 m×8 m 的灰绿/橄榄色大屋面，斑驳板瓦由着色器生成，中央凸起屋脊、粗壮圆形通风机（深浅金属环+叶轮罩+投影）、三扇实验室玻璃窗（窗内仪器/烧杯剪影）、绿色玻璃双开门与黄色符号、门铃、门牌、暖色窗灯；水泥台基、女儿墙压顶赋予它参考图那种公共研究设施识别度。
- **标牌字**：`Label3D` 字体由系统字体回退构造，开启 MSDF，使其在固定正交相机下仍清晰。屋顶/门楣短牌为“自己的家”“邻居家”“小田卷研究所”；场景立体标牌为“101号道路”“小池塘”。

### 4.3 植被、花圃与光照

- 参考地图中的树篱/边角树由**低模树干+多球团簇树冠**重新诠释：每棵 4 段树干/枝干与 8 个高低错落、大小不同的绿色球冠，带明暗变化，形成层次丰富的圆润树形；参考树位置处沿行道设置实体树干碰撞。
- 为消除镇外大平面空洞，`_build_vegetation()` 在 32 m 参考域外追加错落的外围树与南/北/东/西深林层；深林与远处装饰树无碰撞，只负责在斜俯视边缘形成连续森林穹窿。总数 **327**。当前这是桌面/M1 目标下的可接受密度；后续可改 MultiMesh 优化绘制调用数。
- 18 处花圃来自参考地图的花图块聚类（包括住宅边、研究所前花坛、池塘与路边），每丛由多朵粉红/珊瑚色小花、黄心、叶簇与花茎组成，在树影与阳光下有小幅高低变化。
- 暖白方向光开启阴影（最远 100 m），环境光充分，材质以卡通漫反射为主；池塘、石灯等自发光小面板作为画面亮点，不额外引入高成本后处理。

### 4.4 小池塘：M1 原创景观扩展与声明

t2 资产包明确说明其交付是 GBA 室外静态布局单帧，**不包含可玩水面/岸边**；参考 `opaque.png`/预览的可见构图内没有湖面。为满足 M1“水面/岸边可辨、不可入水、场景不空”的探索与表现要求，本次在东部开阔草坪（参考元格约 col14.7,row14.8；世界中心 (7.45,7.45)）新增一处小型景观池，并以石灯与告示牌引导。它不与参考建筑、树篱或出口布局冲突，且文档、测试、HUD 提示均如实标为“M1 景观扩展”，不冒充 ROM 原始水面。

池塘由椭圆岸线叠层组成：

- 最外圈沙色/湿泥色护岸、内侧浅水青绿、泡沫边缘高光；池底低于水面，水面网格位于岸顶以下（实测局部 y=0.078 m）。
- `pond_water.gdshader` 实时生成缓慢流动的青色渐变和波纹高光，不依赖外部法线贴图；水面在 D3D12 截图中为明亮浅青色，区别于参考草地。
- 岸边布置圆滑岩石、细长成簇的深绿芦苇、浮在水面的四组荷叶与粉白荷花；石灯与告示牌位于北岸外侧。
- 碰撞是保守的胶囊并集代理（见 §5.2），不可跳入/穿入池塘；池塘仅为景观，不含钓鱼或互动玩法。

### 4.5 地面道路与广场图集

`tools/littleroot/build_ground_art.py` 使用 t2 `littleroot_opaque.png`/草地配色作为调色参考，在 1280×1280 RGBA 画布（4 倍超采样后缩回）上自绘：

- 薄荷绿草地底、点状草纹与明暗绿斑点，与 3D 树木色系统一；
- 贯穿南北的暖沙色主路（从广场蜿蜒至北侧林隙），通往自家/邻居家/研究所正门与池塘西岸的四条支路；每条路有深色描边、浅色中心与散点小石；
- 中央石广场：多圈手铺石环、放射状石缝、嵌有叶脉/罗盘星纹章的中央石徽；视觉上把玩家视线从出生点引向三条探索分支。
- 地面图集使用最近/线性 mip 链和适当各向异性，固定斜俯视下草坪点纹清晰且不过度闪烁。外围 120 m 草坪裙边以平铺草格与深林衔接，避免镜头移动到镇缘时看到灰盒或空白。

## 5. 碰撞、区域与交互

### 5.1 碰撞体一览

所有静态碰撞均使用 Godot 内建形状与 Jolt Physics，无自定义物理求解、无脚本传送穿越：

| 物体/区域 | 碰撞形状 | 位置/尺寸（摘要） | 作用 |
| --- | --- | --- | --- |
| 地面 `TownGround/GroundCollision` | Box | 120×1×120，中心 y=-0.46，顶面 0.04 | 整镇可行走，含镇外裙边 |
| 住宅（两栋） | StaticBody3D + Box | 局部 `(width+0.24, 3.25, depth+0.24)`，中心 y=1.625 | 墙面阻挡；门目前只是可趋近的外立面 |
| 研究所 | StaticBody3D + Box | 11.20×3.45×7.98，中心 y=1.725 | 大屋顶/外墙不可穿越，只能沿外围绕行至正门 |
| 参考树 `TrunkCanopyBlocker` | StaticBody3D + Cylinder | 高度 2.5，半径按树型 1.02 m 等 | 阻挡玩家中心到树轴 r+0.4 m；装饰深林树无碰撞 |
| 池塘 `PondWaterBlocker` | StaticBody3D：Box + 两枚竖直圆柱 | 局部 Box 3.2×2×3.0；两圆柱 r=1.5，中心 x=±0.65 | 保守椭圆代理，保证玩家胶囊全程不进入水面；圆柱高 2 m 防卡缘 |
| 三处信箱/告示牌 | StaticBody3D + Box | 如信箱 0.82×1.62×0.62；池塘告示牌 0.95×1.9×0.55 | 小地标也有实体，可被挡；不可穿过 |
| 101 号道路拱门 | StaticBody3D：两根 Box 门柱 | 各 0.36×3.0×0.36，局部 x=±1.78，y=1.5 | 立柱阻挡，中央净宽约 3.2 m 可通行 |
| 镇界 `TownBounds` | StaticBody3D：四面 Box | 南北各 64×6×2 @ z=∓17；东西各 2×6×64 @ x=∓17；内表面 x/z=±16 | 玩家胶囊中心停于 ±15.6 m 内侧；防止走出地面；镇北林缘在视觉上继续延伸 |

### 5.2 池塘禁入的几何论证

水面是中心 (7.45, 7.45)、半轴 rx=2.12、rz=1.76 的椭圆。碰撞代理在池塘局部为中心矩形 x∈[-1.6,1.6], z∈[-1.5,1.5] 加上两个半径 1.5 的圆（圆心 x=-0.65/+0.65）。胶囊半径 0.4 m 时，沿西方向主路靠近的玩家中心停在约 x=4.900，即距池心 2.55 m；从椭圆西南方向逼近也停在归一化水面半径 ≈1.159（大于 1 表示仍在干岸）。自动化测试不仅检查“撞住”，还断言任意移动步后玩家中心始终位于水面椭圆之外，防止低速滑入或擦边穿透。

### 5.3 上下文交互点（纯位置触发，无对话树）

`get_interaction_spots()` 返回数据供 M1/后续任务使用；**运行态实际字段为 `pos: Vector2`（x,z 平面坐标）、`radius: float`、`text: String`**，没有 `id/center/title/prompt/accent` 字段。下表第一列是文档为便于引用而起的描述性键，不是字典内的 `id`；HUD 采样玩家位置进入半径后直接用 `text` 更新底部提示，离开后淡出。开场 5.2 秒内或未命中热点时显示欢迎引导。

| id | 中心 (x,z) / 半径 | 标题/提示要点 |
| --- | --- | --- |
| `player_home` | (-7.15, -1.15) / 1.55 | 自己的家 · 橙瓦屋檐下是温暖的门廊（室内后续开放） |
| `rival_home` | (7.15, -1.15) / 1.55 | 邻居家 · 门口鲜花刚浇水（后续开放室内） |
| `birch_lab` | (-3.90, 11.72) / 1.70 | 小田卷研究所 · 灰绿大屋顶下是宝可梦研究的大门（后续开放室内） |
| `pond` | (7.45, 7.45) / 3.05 | 小镇池塘 · 荷叶与芦苇在微风中摇曳（M1 景观扩展） |
| `pond_notice` | (8.8, 6.15) / 1.35 | 池塘说明牌 |
| `route_101` | (1.60, -14.15) / 2.15 | 101 号道路 · 北侧出口（后续旅程开放） |
| `player_mailbox` / `rival_mailbox` | (∓4.0, -2.4) / 1.15 | 信箱旁的短提示 |
| `lab_mailbox` | (-5.6, 12.0) / 1.15 | 研究所门铃/信箱提示 |

HUD 由未白镇场景自建，不改 `project.godot` 或输入映射。操作仍为 t1 的 WASD/方向键移动、Shift 奔跑；镜头固定 45° 斜俯视跟随。顶部右侧为深绿釉面铭牌（金色细边+四角菱形钉子）：“未白镇 / LITTLEROOT TOWN · 丰缘地区 · M1”；底部上下文提示为同风格半透明深绿面板配暖白字；左上操作提示由场景在运行时设置字体与文案。

## 6. 对外接口与后续复用

`littleroot.gd`（`class_name` 未强制全局注册，场景根脚本可直接类型断言/调用）主要公开方法：

| 方法 | 返回/用途 |
| --- | --- |
| `get_spawn_point() -> Vector3` | 镇中心出生世界坐标 (0.75, 0.10, 1.15) |
| `get_landmark_nodes() -> Dictionary` | `player_home` / `rival_home` / `birch_lab` / `pond` / `route_101_gate` 的 Node3D 引用 |
| `get_pond_center() -> Vector3` | 池塘中心（世界坐标，y=GROUND_Y） |
| `get_tree_count() -> int` / `get_flower_patch_count() -> int` | 植被计数（327 / 18） |
| `get_interaction_spots() -> Array[Dictionary]` | 上下文交互点数组；每项 `{ "pos": Vector2, "radius": float, "text": String }` |
| `world_to_cell(world_xz) -> Vector2i` / `cell_to_world_center(cell) -> Vector3` | 元格坐标映射 |

与 t1 接口的关系：主场景通过 `WorldRoot` 挂载本场景；玩家本体、出生 Marker、相机仍由 `PokemonWorldMain` 装配。城镇脚本只读取 `../../HUD/HelpLabel` 并覆写其外观/文案，不写回玩家或相机状态。地标节点带语义名与 meta（如 `display_name_zh`），后续室内切换/任务系统可在 `get_landmark_nodes()` 与交互点上扩展。

## 7. 验证记录

### 7.1 真实输入/物理无头测试（最终版本复跑，35/35）

实际命令（经 Godot 4.8 CLI / `godot_run_headless`，Jolt Physics，真实 `Input.action_press/release` 驱动 t1 `PlayerController`，非直接改坐标伪造到达）：

```powershell
D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe `
  --headless --path D:/Code/pokemworld tests/littleroot_smoke.tscn
```

结果：`exit_code=0`，`stderr` 为空；

```text
----- Littleroot smoke summary: 35 passed, 0 failed -----
LITTLEROOT_SMOKE_RESULT: PASS (35/35 checks passed)
```

关键实测证据（最终一次运行）：

| 项目 | 实测结果 |
| --- | --- |
| 挂载/基线 | `WorldRoot children=1`；玩家仍为 t1 `PlayerController`；出生 (0.75, 0.040625, 1.15)，`on_floor=true` |
| 场景内容量 | `MeshInstance3D=4775`；`trees=327 flower_patches=18`；地面/裙边/图集/三栋建筑/池塘/碰撞节点齐全 |
| 地标拓扑 | home=(-8.8,0.05,-4.9)、rival=(8.8,0.05,-4.9)、lab=(-5.6,0.05,7.2)、gate=(1.6,0.05,-13.05) |
| 可达①自己家 | 从出生点真实行走/冲刺，81 帧，峰值 9.60 m/s，终点距热点中心 0.184 m；提示切为“自己的家” |
| 可达②邻居家 | 71 帧，峰值 9.60 m/s，终点 miss 0.356 m；提示切为“邻居家” |
| 可达③研究所正门 | 沿东侧小径绕行三段：(0.993,12.599)→(-3.736,12.842)→(-3.963,11.882)，最终 miss 0.174 m、峰值 6.0 m/s 步行；全程未进入建筑碰撞体 |
| 可达④池塘西岸 | 69 帧冲刺，终点 (4.485,7.178)，miss 0.304 m；触发池塘提示 |
| 碰撞①住宅 | 正面墙外停于 z=-1.480（x=-7.000 / x=7.000），与理论墙面+胶囊半径一致 |
| 碰撞②研究所东墙 | 停于 x=0.402，不能横穿大建筑到西侧 |
| 碰撞③参考树干 | 停于 x=12.969（树心 14.40 - 碰撞半径 1.02 - 胶囊 0.40 ≈ 12.98） |
| 碰撞④池塘 | 西岸按住右+冲刺停在 (4.900,7.450)，归一化水面半径 1.159>1；水面 y=0.078 低于岸顶、高于地面 |
| 边界四向 | 北 (1.6,-15.599)，南 (0,15.599)，西 (-15.598,0)，东 (15.598,0)；均被截停不掉落 |
| 北门立柱 | 撞柱停于 (-0.180,-12.469)，理论 ≈-12.470；门中可通往林缘 |
| 全程防坠 | 最低脚底 y=0.0402 m，无穿地/坠落；地面 y=0.04 m |

### 7.2 直接启动与 D3D12 实际运行

- 无头启动冒烟：`godot_run_headless(project_path="D:/Code/pokemworld", quit_after=5)` 返回 `success=true, exit_code=0, stderr=""`。
- 实际交互渲染：Godot AI MCP 对工程 editor session 执行 `project_run(mode="main")`，返回 `helper_live=true, status=live, current_run_errors=[]`；以 `editor_screenshot(source="game", max_resolution=0)` 抓取真实游戏帧：1152×648，D3D12 / Mobile，无 stale frame；实机采样约 **240 fps、2331 draw calls**（桌面级 M1 开发机，仅作记录，不代表低端目标硬件性能保证）。无脚本解析/运行错误、无缺失资源报错。
- 开场截图来自新启动的主场景默认画面；另外四张（家/研究所/池塘/101号道路）是在**同一次真实运行**中通过 MCP `game_eval` 将玩家放到各热点附近并由实际物理落位、相机平滑跟随到位后截取，用于近景检查每处地标；它们证明渲染/碰撞/提示在真实进程中工作，**可达性/边界/禁水等路径约束由 §7.1 的真实按键物理测试独立证明**。

### 7.3 实机截图

| 截图（`docs/screenshots/`） | 实机内容 |
| --- | --- |
| `t3-littleroot-start.png` | 主场景直接启动：中央广场、自己的家、邻居家、小田卷研究所、池塘、北侧 101 号拱门、铭牌与欢迎提示 |
| `t3-littleroot-home.png` | 自己家近景：门廊/屋顶标牌可读，底部上下文提示“自己的家” |
| `t3-littleroot-lab.png` | 小田卷研究所正门：三联窗、玻璃门、通风机、门楣标牌与提示 |
| `t3-littleroot-pond.png` | 小池塘西岸：青蓝水面、沙岸、岩石、荷叶荷花、芦苇与“小池塘”提示 |
| `t3-littleroot-route101.png` | 北侧林隙与“101号道路”拱门，展示北出口和外围森林层次 |

![自己的家近景](screenshots/t3-littleroot-home.png)
![小田卷研究所近景](screenshots/t3-littleroot-lab.png)
![小池塘近景](screenshots/t3-littleroot-pond.png)
![101号道路北侧出口](screenshots/t3-littleroot-route101.png)

### 7.4 产物清单

- 新增：`scenes/littleroot/`（场景/脚本/着色器/生成图及 Godot `.import`、`.uid`）、`tools/littleroot/build_ground_art.py`、`tests/littleroot_smoke.gd/.tscn`、`docs/littleroot-build.md`、`docs/screenshots/t3-littleroot-*.png` 五张。
- 修改：`scenes/main.tscn`（仅 §3.2 所列接入与表现参数）。
- 未改：`scripts/main.gd`、`scripts/player_controller.gd`、`scripts/isometric_camera_rig.gd`、`project.godot`、`assets/littleroot/`、`addons/godot_ai`、`.agent-teams`；未执行 git commit/push。

## 8. 已知限制、风险与后续建议

1. **仅室外可探索**：M1 不包含住宅/研究所室内、门内切换、NPC、对战、宝可梦、道具、任务或存档逻辑。三扇门是可到达、可辨认的建筑正门外观；上下文提示如实写明“室内后续阶段开放”。北侧 101 号道路是出口方向/拱门表现，镇界会在林缘截停玩家，不加载新地图。
2. **池塘为原创扩展**：不属于 t2 参考地图/ROM 内容，未声称是还原水面；参考布局中静态水面/岸边资产不在本次交付范围内。
3. **上游资产许可**：t2 说明参考美术/提取工具的授权边界与本地参考包绑定；本场景运行时渲染均为自建低模/程序化着色器/自绘地面图，未把 ROM 或 t2 预览放大的 `preview` 用作游戏贴图；对外再分发前仍应按 t2 文档核对参考派生素材（草地调色/单格草纹）的授权。
4. **灰盒清理属 t4**：t1 灰盒节点与 `tests/m1_smoke.*` 的旧基线断言（WorldRoot 为空、正交 size=26、纯灰盒地面）在主场景接入城镇后不再代表当前布局；t1 文档已把灰盒清理/集成留给 t4。t3 未改 t1 测试，也不宣称旧 m1_smoke 在集成后仍通过。t4 应按本文件 §5、§6 的新节点/参数更新架构文档、清理灰盒并重跑集成验收。
5. **性能/可维护性**：327 棵树与大量独立低模网格偏重绘制调用，移动端低端机可考虑把装饰树改 MultiMesh 或分层可见性；池塘碰撞是保守胶囊并集而非精确椭圆，岸边会有少量不可踩的“视觉干岸”，换取不可入水的稳妥保证；整体美术为低模像素风再诠释，非逐像素复刻。
6. **字体环境**：标牌/HUD 系统字体回退依赖 Windows 中文字体；在无中文字体的其他平台需随包提供正式中文字体资源。当前 D3D12 实机 MSDF 文本清晰，无缺字方框。

## 9. M1.1 通用工具抽取后的实现映射

为让后续城镇复用，本次只抽离“通用构造能力”，不把未白镇玩法或布局做成公共依赖：

| 构造内容 | 通用实现 | 未白镇侧接法 |
| --- | --- | --- |
| 地面碰撞、草坪裙边、喷绘地面 | `scripts/common/world/ground_builder.gd`（`GroundBuilder`） | `littleroot.gd::_build_terrain()` 传入 32 m 图集、120 m 裙边与地表高度 |
| 树与配套碰撞 | `scripts/common/world/tree_builder.gd`（`TreeBuilder`），配色来自 `nature_palette.gd` | `littleroot.gd::_add_tree()` 继续使用原索引、树型、缩放、碰撞半径与色差；327 棵数量与坐标不变 |
| 花圃 | `scripts/common/world/flower_patch_builder.gd`（`FlowerPatchBuilder`） | `littleroot.gd::_build_flowers()` 传入聚类中心、风格与数量，额外小花簇保留在城镇侧 |
| 陶瓦小屋 | `scripts/common/world/cottage_builder.gd`（`CottageBuilder`） | `_build_residential_house()` 直接调用；自己的家/邻居家仅传名称、中心与红蓝门垫等差异 |
| 通用原语与材质缓存 | `scripts/common/world/world_kit.gd`（`WorldKit`） | 旧 `littleroot_kit.gd` 只是继承别名；研究所、信箱、告示牌、北门、石灯、池塘仍为本地专用代码 |
| 屋顶瓦片着色器 | `scripts/common/world/shaders/roof_tiles.gdshader` | `CottageBuilder` 默认使用，`littleroot_buildings.gd` 的兼容常量指向同一路径；旧 `scenes/littleroot/shaders/roof_tiles.gdshader(.uid)` 已删除 |

兼容边界：`scenes/littleroot/scripts/littleroot_kit.gd`、`littleroot_buildings.gd`、`littleroot_nature.gd` 保留原脚本路径与旧函数签名，内部委托给通用模块（`littleroot_nature.gd` 仍保留未白镇池塘实现），因此既有调用方和 `littleroot_smoke` 无需改接口。新增共享模块不读取 `scenes/littleroot` 下任何文件；`scripts/common/world/` 目前仅额外依赖自身的 `shaders/roof_tiles.gdshader`。

重构后验证（Godot 4.8 headless）：

- `tests/world_tools_smoke.tscn`：**14/14 PASS**，独立自建节点树验证地板/碰撞/重复与喷绘贴图、树的布局/碰撞/调色板覆盖、花圃数量、小屋默认与自定义尺寸、共享屋顶着色器、旧脚本兼容包装。
- `tests/m1_smoke.tscn`：**49/49 PASS**；`tests/littleroot_smoke.tscn`：**35/35 PASS**。证明抽取后原主场景、物理探索、碰撞、遮挡与 HUD 回归未破。
- 新增与配置项明细见 [world-tools.md](world-tools.md)；本节替代 §7.4 中“屋顶 shader 位于 `scenes/littleroot/shaders/`”的文件位置描述，历史验证记录本身保持原样。
