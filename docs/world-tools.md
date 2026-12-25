# 通用世界构造工具

位置：`res://scripts/common/world/`。这些模块由 M1 未白镇的模型与场景代码抽离而来，目标是在后续城镇、道路、森林、岛屿关卡中直接复用，而不是把未白镇的布局写进公共层。

## 1. 边界与目录

```text
scripts/common/world/
├── world_kit.gd                 # WorldKit：材质、几何网格、标签、静态碰撞原语
├── ground_builder.gd            # GroundBuilder：地面碰撞与贴图平面
├── nature_palette.gd            # NaturePalette：植被/地面装饰的语义材质缓存
├── tree_builder.gd              # TreeBuilder：低模树与可选树干碰撞
├── flower_patch_builder.gd      # FlowerPatchBuilder：低模花丛
├── cottage_builder.gd           # CottageBuilder：可配置陶瓦小屋
└── shaders/
    └── roof_tiles.gdshader      # 通用瓦片/金属板程序化着色器
```

约定：

- 公共层只向下依赖 Godot 自带类型与自身文件，**不得**加载 `scenes/littleroot/`、主场景或城镇 HUD。
- 城市/区域专属物（未白镇的研究所、池塘、信箱、告示牌、北门、遮挡器、HUD）继续放在各自 `scenes/<area>/`。
- 项目设置 `application/config/global_classes` 只有 0 项，因此公共脚本首次加入后的命令行测试应使用 `preload` 或由编辑器扫描；不要依赖“刚写完就能全局按类名引用”。
- `tests/m1_smoke` 断言项目根 `res://shaders/` 不存在，共享 shader 不要放到项目根目录，放在 `scripts/common/world/shaders/`。

## 2. 快速调用

```gdscript
const GroundTools = preload("res://scripts/common/world/ground_builder.gd")
const TreeTools = preload("res://scripts/common/world/tree_builder.gd")
const FlowerTools = preload("res://scripts/common/world/flower_patch_builder.gd")
const CottageTools = preload("res://scripts/common/world/cottage_builder.gd")

# 地面：10×6 m 碰撞地板，顶面 y=1.25，另加草地平铺平面
var floor_body: StaticBody3D = GroundTools.build_collision(parent, {
    "name": "Floor",
    "size": Vector2(10.0, 6.0),
    "top_y": 1.25,
    "thickness": 0.5,
    "center": Vector2(3.0, -2.0),
})
var apron: MeshInstance3D = GroundTools.add_tiled_surface(parent, "res://assets/grass.png", {
    "size": Vector2(12.0, 8.0),
    "y": 1.25,
    "center": Vector2(3.0, -2.0),
    "tile_size": 1.6,                 # 自动换算 uv1_scale=(7.5,5,1)
})

# 树：可覆盖叶团材质与细分、碰撞半径；不传 options 时保持未白镇旧默认
var tree: Node3D = TreeTools.build_tree(parent, 7, Vector2(2.5, -3.5), 1.2, 1, 0.9, true, 2, {
    "node_name": "Oak",
    "ground_y": 0.4,
    "rotation_y_degrees": 30.0,
    "palette_overrides": {"leaf_mid": autumn_material},
})

# 花丛与可定制小屋
var flowers: Node3D = FlowerTools.build_flower_patch(parent, 5, Vector2(1.0, 2.0), 1, 3)
var house: Node3D = CottageTools.build_cottage(parent, {
    "node_name": "BlueLodge",
    "id": "blue_lodge",
    "name_zh": "蓝色旅店",
    "plaque": "蓝色旅店",
    "center": Vector2(20.0, 30.0),
    "width": 10.0,
    "depth": 7.0,
    "wall_height": 3.0,
    "plinth_h": 0.32,
}, null)  # font 可为 null，使用引擎默认字体
```

以上统一返回已挂到 `parent` 的节点；尺寸、颜色等均可在每处建筑/片区自行传参，不改公共脚本。

## 3. 模块 API

### 3.1 `GroundBuilder`（class_name `GroundBuilder`）

| 方法 | 返回 | 说明 |
| --- | --- | --- |
| `build_collision(parent, options = {})` | `StaticBody3D` | 生成 Box 静态地板。`size` 可 `Vector2` 或标量；`top_y` 是最终可行走顶面；`thickness` 默认 1.0；`center` 为 `Vector2(x,z)`。默认 `Ground` 32×32、顶面 y=0、层/遮罩 1。 |
| `add_tiled_surface(parent, texture, options = {})` | `MeshInstance3D` | 水平 PlaneMesh；支持 `Texture2D` 或 `res://` 路径。默认按 `tile_size=1.6` 推 `uv1_scale`；传 `uv_repeat` 可直接指定。材质默认 roughness 0.96 / metallic_specular 0.06 / 重复+各向异性 mip。 |
| `add_atlas_surface(parent, texture, options = {})` | `MeshInstance3D` | 整幅不重复喷绘图；默认 roughness 0.94 / metallic_specular 0.08 / 线性 mip。 |

两个 surface 方法共有选项：`name`, `size`, `y`, `center`, `roughness`, `metallic_specular`, `albedo_color`, `texture_filter`, `rotation_degrees`, `cast_shadow`。返回节点设 `ground_surface` meta；需在噪声/透明度处关闭阴影时可覆盖 `cast_shadow`。

### 3.2 `TreeBuilder`（class_name `TreeBuilder`）

```gdscript
build_tree(parent: Node3D, index: int, world_pos: Vector2, scale := 1.0,
           variant := 0, collision_radius := 1.02, has_collision := true,
           color_shift := 0, options := {}) -> Node3D
```

- `variant=0..3`，每个树型由 4 段树干/枝干网格 + 8 个球叶团组成（共 12 个 Mesh）；默认叶团 `leaf_segments=10` / `leaf_rings=5`，都可在 options 覆盖。
- 默认位置 `(world_pos.x, 0.05, world_pos.y)`；`rotation_y_degrees` 不传时沿用旧公式 `(index*37 + variant*19) % 360`；节点默认 `Tree_%02d`，带 `kind="tree"` meta。
- `palette_overrides`：语义键 → Material，可只换一个叶色；`NaturePalette.material(key)` 可取得共享材质。
- `has_collision=true` 时在 `Collision/TrunkCanopyBlocker` 放圆柱碰撞体，半径 `collision_radius`、高 `collision_height`（默认 2.5），`collision_layer/mask` 可传；默认 1/1。
- 默认材质缓存来自 `NaturePalette`，同一语义色复用同一资源，不会每棵树复制一份。

### 3.3 `FlowerPatchBuilder`（class_name `FlowerPatchBuilder`）

```gdscript
build_flower_patch(parent: Node3D, index: int, world_pos: Vector2, style := 0,
                   count := 2, options := {}) -> Node3D
```

每朵 `Blossom%d` 包含茎、4 片叶、花冠的 5 片花瓣与花粉，共 11 个 Mesh；`count=3` 即 33 个 Mesh。`style` 选择花型/颜色组合，`count` 是生成朵数（常用 2–5，位置模板循环复用）；`options`: `node_name`, `ground_y`（默认 0.05）, `palette_overrides`, `seed`（默认 `5000 + index*71 + style*13`）。

### 3.4 `CottageBuilder`（class_name `CottageBuilder`）

```gdscript
build_cottage(parent: Node3D, opts := {}, font: Font = null) -> Node3D
```

默认输出（不传 opts）与未白镇原住宅一致：`width=8.0, depth=5.8, wall_height=2.35, plinth_h=0.22, ground_y=0.05`，Footing/Plinth/Walls/CornerPost/EaveTrim/DoorFrame/DoorSlab/FrontWindow/FlowerBox/LanternGlow/RoofLower/RoofUpper/RidgeCap 等命名节点。屋顶为四坡收分网格，使用共享 `roof_tiles.gdshader`；上下层色不同但共享同一 Shader 资源。

关键自动布局公式：

```text
base_y       = 0.06 + plinth_h + 0.06
wall_top     = base_y + wall_height
eave_y       = wall_top - 0.11
lower_base_y = wall_top - 0.08
lower_bottom = (width + 1.16, depth + 1.02)
lower_top    = (0.8 * width, 0.66 * depth),  lower_h = roof_lower_height (默认 0.72)
upper_base_y = lower_base_y + lower_h - 0.045
upper_bottom = lower_top + (0.26, 0.26)
upper_top    = (0.54 * width, max(roof_ridge_depth, 0.16)), upper_h = roof_upper_height (默认 1.17)
碰撞体尺寸    = (width + 0.24, max(3.25, wall_top), depth + 0.24)
碰撞体中心 y  = 0.5 * 碰撞高度
```

常用 options：

| 类别 | 键 | 说明 |
| --- | --- | --- |
| 身份/位置 | `node_name`, `id` 或 `landmark_id`, `name_zh` 或 `display_name_zh`, `center`, `ground_y` | `center` 是 `Vector2(x,z)`；meta 可使用后查地标。 |
| 体量 | `width`, `depth`, `wall_height`, `plinth_h`, `door_x`, `window_x`, `knob_side`, `window_rows`, `window_cols`, `roof_lower_height`, `roof_upper_height`, `roof_ridge_depth` | 门窗/装饰位置随宽度与体量比例重排。 |
| 颜色/材质 | `colors`、`materials`、`roof_lower_material`、`roof_upper_material`、`roof_lower_params`、`roof_upper_params`、`roof_shader` | `colors` 的值为 `Color` 或十六进制字符串；`materials` / `roof_*_material` 直接传 Material。`materials` 优先于 `colors`。 |
| 屋顶 shader | 对应 `*_params` 的键 | `base_color`, `edge_color`, `highlight_color`, `tile_density`, `seam_x`, `seam_y`, `row_offset`, `curvature`, `roughness`。 |
| 招牌 | `plaque`, `plaque_width`, `plaque_height`, `plaque_y`, `plaque_z`, `plaque_tilt_degrees`, `plaque_background`, `plaque_ink` | `plaque` 为空（默认）不创建 NamePlaque；非空创建 `NamePlaque/Text` Label3D（MSDF、64 px），字体可用第二参数覆盖。 |
| 装饰 | `with_flower_box`（默认 true）, `with_lantern`（默认 true）, `porch_light_color`, `porch_light_energy`, `porch_light_range`, `porch_light_attenuation` | 可按片区需要关闭花箱/壁灯或调门廊灯；门与窗始终生成，可用 `window_rows` / `window_cols` 调窗格。 |
| 碰撞 | `collision`（默认 true）, `collision_height`, `collision_shape_name`, `collision_layer`, `collision_mask` | 默认 `Collision/HouseBodyShape`，层/遮罩 1/1；碰撞高度自动不小于 3.25 m，防止玩家跳/走上屋顶。 |

`colors` 可覆盖语义：`wood_dark`, `wood_mid`, `wood_door`, `wood_door_dark`, `cream`, `cream_light`, `stone`, `stone_light`, `frame_dark`, `mullion`, `window_glass`, `window_frame`, `window_shine`, `accent_leaf`, `accent_leaf_light`, `gold`, `dado`, `door_panel_inset`, `kick_plate`, `door_mat`, `lantern_glow`, `ridge_cap`, `ridge_finial`。`materials` 使用同名语义键；也可关闭部分零件以降低低端机开销。

### 3.5 `WorldKit` 与 `NaturePalette`

`WorldKit` 是所有构建器的底层工具：`material(color, roughness, metallic, emission_color, emission_energy, double_sided, unshaded)`、`shader_material`、`add_mesh`、`add_box`、`add_cylinder`、`add_sphere`、`add_torus`、`add_label_3d`、`add_capsule_like_plaque`、`make_truncated_hip_mesh` / `add_truncated_hip_roof`、`add_static_box` / `add_static_cylinder` / `add_static_capsule`、`make_ellipse_disc_mesh` / `make_ellipse_ring_mesh`、`rng_for`。新建筑类型优先组合这些原语；需要新共享材质时先加到 `NaturePalette`，不要在各城镇重复定义同色常量。

`NaturePalette` 维护按语义键缓存的材质（树干/叶团、花、石、池塘装饰等）；`material(key)` 返回 Material。`pond_water_cutout` 为未白镇池塘透明度材质键，仅为兼容留在公共调色板中。

## 4. 未白镇兼容包装

| 旧路径 | 现行实现 |
| --- | --- |
| `scenes/littleroot/scripts/littleroot_kit.gd` | `extends WorldKit` 的兼容别名；`preload(...).material(...)` 等旧静态调用保持可用。 |
| `scenes/littleroot/scripts/littleroot_buildings.gd` | `build_cottage` 仅调用 `CottageBuilder`；`build_lab`、信箱、告示牌、北门仍在本文件（使用 WorldKit 与共享瓦片 shader）。 |
| `scenes/littleroot/scripts/littleroot_nature.gd` | `palette` / `build_tree` / `build_flower_patch` 包装到通用模块；`build_pond` 及未白镇池塘几何/碰撞仍保留本地。 |
| `scenes/littleroot/scripts/littleroot.gd` | 通过 preload 直接调用 `GroundBuilder` / `TreeBuilder` / `FlowerPatchBuilder` / `CottageBuilder`；HUD、交互点、池塘、遮挡器为城镇专属。 |

旧路径保留是为了让后续阶段和其他调用方平滑迁移；**新代码应优先直接使用 `scripts/common/world/`**。

## 5. 验证与扩展约定

```powershell
$godot = 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe'

# 通用工具独立测试：14 项（不加载未白镇）
& $godot --headless --path 'D:\Code\pokemworld' res://tests/world_tools_smoke.tscn

# 既有回归
& $godot --headless --path 'D:\Code\pokemworld' res://tests/m1_smoke.tscn          # 49/49
& $godot --headless --path 'D:\Code\pokemworld' res://tests/littleroot_smoke.tscn  # 35/35
```

`tests/world_tools_smoke.gd` 自建临时 Node3D 与 ImageTexture，检查可配尺寸/层/朝向/材质/调色板/细分/招牌、默认住宅比例、共享 shader 路径及旧包装委托，不读取未白镇场景资源。其结果：**14/14 PASS**。

新增共享能力时：

1. 先把可跨区域复用的纯构造逻辑放进 `scripts/common/world/`，参数化尺寸、颜色、材质和节点名；不要引用未白镇节点路径或 HUD。
2. 需要新语义材质时扩展 `NaturePalette`；需要新 shader 时放 `scripts/common/world/shaders/`，不要复制到每个城镇。
3. 保持旧签名或保留旧路径的薄包装，并运行 `world_tools_smoke` + `m1_smoke` + `littleroot_smoke` 三项回归。
4. 性能敏感的新增装饰（例如更多树）优先在调用方规划 MultiMesh/可见性分层；本工具当前面向单实例低模，不做自动合批。
