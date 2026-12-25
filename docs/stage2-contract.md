# Stage 2 · 分区块连续世界开发契约（Captain 制定，2026-12-25）

> 本文件是阶段二并行开发的接口契约。实现内容以本文件为准，任何接口调整先通知 Captain。
> M1 保留：`res://scenes/main.tscn` 仍是工程默认主场景，不改其节点树、`project.godot`、玩家/相机脚本与既有三套回归测试。
> 阶段二新入口：`res://scenes/stage2/stage2.tscn`，用 `Godot_v4.8...console.exe --path D:\Code\pokemworld res://scenes/stage2/stage2.tscn` 启动。

## 1. 目标与硬约束

下一阶段交付 **数据驱动、真正分块的连续地形垂直切片**：

- 区块大小 `32 m × 32 m`；`view_radius = 2`，稳定时最多 `5 × 5 = 25` 个已加载区块。
- 地形来自区域 JSON 的全局高度采样；相邻区块共享同一边界采样与法线，因此高度、法线、颜色、道路、水域在区块边界连续。
- 规划（纯数据计算）在 `WorkerThreadPool` 后台线程执行；场景节点只能在主线程提交，且受每帧提交数量与毫秒预算限制。
- 离开半径即卸载；卸载后计划进入 LRU 缓存，回头可复用，缓存命中不重新跑后台计算。
- 每个区块的网格/装饰数量有硬上限；**禁止**把整张地图或单个大地块塞进一个节点。生产区块目标准上限见 §4。
- 支持草地、沙岸/海岸、岩坡、高地、水面；玩家能在连续地形上跨区块真实步行，海岸由不可见岸线碰撞阻挡。
- 不依赖 ROM 素材；植被/花丛复用 `scripts/common/world/` 的 `TreeBuilder` / `FlowerPatchBuilder`。

## 2. 目录与文件所有权（禁止跨所有权写文件）

| 所有者 | 文件 |
| --- | --- |
| Captain | `docs/stage2-contract.md`、`docs/stage2-chunk-system.md`、`README.md`、最终集成/文档；默认不改实现文件 |
| godot-senior | `scripts/world/chunk_math.gd`、`scripts/world/chunk_planner.gd`、`scripts/world/world_streamer.gd`、`tests/stage2_core_smoke.gd`、`tests/stage2_core_smoke.tscn`、`docs/stage2-streaming-core.md` |
| world-core | `tools/world/generate_h01_region.py`、`data/world/h01_region.json`、`scripts/world/chunk_visual_builder.gd`、`scripts/world/stage2_main.gd`、`scripts/world/stage2_hud.gd`、`scripts/world/shaders/stage2_water.gdshader`、`scenes/stage2/stage2.tscn`、`docs/stage2-terrain.md` |
| asset-pipeline / QA | `tests/stage2_acceptance.gd`、`tests/stage2_acceptance.tscn`、`docs/stage2-acceptance-report.md`（只读实现文件；发现缺陷报告 Captain/对应所有者，不直接改实现） |

不要在未通知的情况下改 `scripts/common/world/*`、`scenes/littleroot/*`、`scripts/main.gd`、`scripts/player_controller.gd`、`scripts/isometric_camera_rig.gd`、`project.godot`、`tests/m1_smoke.*`、`tests/littleroot_smoke.*`、`tests/world_tools_smoke.*`、`addons/**`。不创建 git commit/push，不碰 `.agent-teams`。

## 3. 坐标与区域数据

### 3.1 坐标约定

- 世界 XZ 是连续二维平面，Y 向上。区块 `Vector2i(cx, cz)` 覆盖世界矩形 `[cx*32,(cx+1)*32) × [cz*32,(cz+1)*32)`。
- `chunk_origin(coord, size) = Vector2(cx*size, cz*size)`；区块局部坐标 `(lx,lz)` 取 `[0,size)`，世界坐标 = 区块原点 + 局部坐标。
- 区块根节点 `Node3D.position = Vector3(origin.x, 0.0, origin.y)`。生成网格顶点用局部 X/Z、Y 用世界高度（即 `Vector3(lx, h, lz)`）。
- 区域 H01 试验段：`9 × 9 = 81` 个 32m 区块，世界范围 `[0,288] × [0,288]`。最外圈为海，岛体完全在内部，海岸线以不可见碰撞阻挡；边界采样范围包含两端 `[0,288]`。

### 3.2 `data/world/h01_region.json` 精确 schema

```json
{
  "schema_version": 1,
  "region_id": "H01",
  "display_name_zh": "H01 西南原野 · 阶段二连续地形试验段",
  "seed": 20261225,
  "chunk_size": 32.0,
  "grid_cols": 9,
  "grid_rows": 9,
  "view_radius": 2,
  "max_loaded_chunks": 25,
  "terrain": {
    "sample_spacing": 2.0,
    "samples_x": 145,
    "samples_z": 145,
    "subdivisions": 16,
    "heights": [0.0]
  },
  "water": {"sea_level": 0.0, "walkable_min_height": 0.45},
  "path": {"name": "朝露小径", "width": 4.2, "points": [[x, z]]},
  "spawn": {"position": [x, y, z], "chunk": [cx, cz], "yaw_degrees": 0.0},
  "landmarks": [
    {"id": "birch_lab", "kind": "building", "style": "lab", "name_zh": "小田卷研究所", "position": [x, z], "yaw_degrees": 0.0, "mesh_cost": 70},
    {"id": "forest_trail", "kind": "sign", "style": "wood", "name_zh": "树影林道", "position": [x, z], "yaw_degrees": 0.0, "mesh_cost": 6}
  ],
  "budgets": {
    "max_trees_per_chunk": 12,
    "max_rocks_per_chunk": 4,
    "max_flower_patches_per_chunk": 1,
    "max_meshes_per_chunk": 192
  }
}
```

- `heights` 长度必须 `samples_x * samples_z`，行主序 `index = z_index * samples_x + x_index`；采样点世界坐标 `(x_index*2.0, z_index*2.0)`。`subdivisions=16` 正好每个 32m 区块覆盖 16×16 个 2m 地形四边形（17×17 采样）。
- `spawn.position` 是玩家脚底所在的地表点（`y` 取该 XZ 的地表高度；主场景会把玩家放到 `y + 0.08` 左右再落地）。`spawn.chunk` 与 `world_to_chunk(pos.xz)` 一致且为陆地。
- `path.points` 为世界 XZ 折线（至少 6 个点，从南到北横跨 ≥7 个区块），宽度 `width`；小径处地形应被整形为平缓可走、且高度高于 `walkable_min_height`。
- `landmarks` 的 `kind="sign"` 会变成世界标牌；新增 `kind="building"`（`style` 为 `lab`/`cottage`/`rival_cottage`）与 `kind="bridge"`（或 `arch`）等结构会原样进入 plan 的 `structures` 供主线程视觉构建。结构必须带 `mesh_cost`（保守上限：lab/cottage 70、bridge 28、arch 20、sign 6），实际构建 Mesh 数不得超过它。`building` 可带 `size`（世界米，默认 lab≈[11.2,7.8]、cottage≈[8.2,6.0]）供规划器排除树木和碰撞。
- 至少 3 个 `kind="sign"`，跨越不同区块，位于路径旁且可达；主路径 `path.points` 必须依次经过研究所附近 → 池塘旁 → 森林 → 101 号道路地标，路宽、高度沿全程平缓，桥/拱门处通行净宽足够。名称用中文。
- 所有数值为有限数；`heights` 可用 3 位小数以节省体积。

## 4. 规划结果 `plan`（`ChunkPlanner.plan_chunk(region, coord) -> Dictionary`）

`plan_chunk` 必须是**纯数据计算**：不访问场景树、Engine 单例、文件或全局可变状态；可在 WorkerThreadPool 线程调用；同一 `(region, coord)` 结果确定。

```gdscript
{
  "coord": Vector2i,
  "chunk_size": 32.0,
  "world_origin": Vector2(ox, oz),
  "terrain": {
    "vertices": PackedVector3Array,  # 局部 (lx, 世界高度, lz)，行主序 z 外层、x 内层，17×17=289
    "normals": PackedVector3Array,   # 用全局高度场中心差分；边界与邻块完全相同
    "colors": PackedColorArray,      # 草地/沙岸/岩坡/高地/小径着色
    "uvs": PackedVector2Array,       # (lx/2, lz/2)
    "indices": PackedInt32Array,     # 16×16×2 三角形=1536 索引；Godot 正向朝上
    "triangle_count": 512
  },
  "water": {"visible": bool, "sea_level": 0.0, "chunk_size": 32.0},
  "trees": [{"local_pos": Vector2, "world_pos": Vector2, "ground_y": float, "scale": float, "variant": int, "collision_radius": float, "color_shift": int}],
  "rocks": [{"local_pos": Vector2, "ground_y": float, "scale": Vector3, "rotation_y": float, "color": Color}],
  "flowers": [{"local_pos": Vector2, "world_pos": Vector2, "ground_y": float, "style": int, "count": int}],
  "signs": [{"id": String, "name_zh": String, "local_pos": Vector2, "world_pos": Vector2, "ground_y": float, "rotation_y": float}],
  "structures": [{"id": String, "kind": String, "style": String, "name_zh": String, "local_pos": Vector2, "world_pos": Vector2, "ground_y": float, "rotation_y": float, "mesh_cost": int, "size": Vector2, ...其余地标字段原样透传}],
  "shore_walls": [{"local_center": Vector2, "size": Vector3, "center_y": float}],
  "budget": {"estimated_meshes": int, "tree_count": int, "rock_count": int, "flower_patch_count": int, "sign_count": int, "structure_count": int, "shore_wall_count": int}
}
```

规则：

1. **地形**：每块 16×16 四边形（2m），顶点取全局高度采样；法线由全局高度场（含相邻采样）计算，邻块共享边界点法线一致。着色按高度/坡度/至 `path.points` 的距离；`sea_level` 以下为水下沙/暗色；坡度大或高处为岩石/山体；小径处覆盖暖沙色。
2. **水域**：块内任一顶点低于 `sea_level + 0.02` 时 `water.visible=true`，主线程生成 32×32 水面平面（y=`sea_level`）。
3. **岸线碰撞**：对每个 2m 网格单元，以四角平均高度判断 land（`>= water.walkable_min_height`）；land 单元每个非 land 的 4 邻域生成一段不可见 Box 碰撞（厚 0.30m，沿单元边，高 6m，中心 y=`sea_level+2.5`）。邻域可跨区块/区域边界；区域外按非 land 处理。不能重复/漏掉；玩家因此不能走入水域。
4. **植被/岩石/花**：确定性随机（`region.seed` 与 coord 哈希，禁止全局 RNG），排除水域、坡度>0.72、路径半宽+1.2m、出生点 4m、地标 2.5m 的范围；`budgets` 为硬上限。树为 `TreeBuilder`（每棵 12 Mesh），花丛为 `FlowerPatchBuilder`（count=2，每丛 22 Mesh），岩石每块 2 Mesh。其他对象不生成。
5. **标牌与结构**：`landmarks` 中 `kind="sign"` 落在本块的项转成本块 `signs`；非 sign 的 landmark 放入 `structures`，字段 `id/kind/style/name_zh/local_pos/world_pos/ground_y/rotation_y/mesh_cost/size` 等原样透传。结构是必选项不可跳过；装饰生成须为所有 structure mesh_cost 预留预算。
   - **桥洞口豁免**：若某 `kind="bridge"` 结构位于本块或邻近跨界，规划器生成 `shore_walls` 时必须跳过其桥面世界 XZ 矩形（按 yaw 旋转，使用 `size=[width,length]`）范围内的岸线墙；桥面/护栏/桥台碰撞由 `chunk_visual_builder.gd` 负责并保证可从两岸通行。被跳过的数量可记录在诊断字段，不参与预算。
   - `kind="pond"` 仅作景观/水域/遮挡标记透传，`mesh_cost` 可为 0；是否生成水面仍由地形高度决定。未知的非 sign 字段必须原样保留，不得因扩展而报错。
6. **预算**：`estimated_meshes = 1(地形) + (1 if water.visible else 0) + trees*12 + rocks*2 + flower_patches*22 + signs*6 + sum(structure.mesh_cost)`，必须 `<= budgets.max_meshes_per_chunk`（默认 192）。若装饰会超限，规划器必须按树→岩石→花的顺序减少或跳过装饰保证硬上限；实际构建的 MeshInstance3D 数量也必须 ≤ 该上限（由 QA 实测）。
7. 空海块也可只含地形+水材（2 Mesh）；不能生成无限对象。

## 5. `WorldStreamer`（`res://scripts/world/world_streamer.gd`，`extends Node3D`）

不依赖 `class_name` 全局注册，调用方用 `preload()`。

```gdscript
signal chunk_loaded(coord: Vector2i)
signal chunk_unloaded(coord: Vector2i)
signal streaming_settled

var chunk_factory: Callable = Callable()  # 主线程调用：func(plan: Dictionary) -> Node3D（返回尚未挂树的根）
var region_data: Dictionary
var target: Node3D
var chunk_size: float
var load_radius: int
var max_loaded_chunks: int
var process_budget_ms: float = 3.0
var max_commits_per_frame: int = 1
var max_inflight_jobs: int = 4
var cache_capacity: int = 64

func configure(region: Dictionary, p_target: Node3D, options: Dictionary = {}) -> void
func start_streaming() -> void
func stop_streaming() -> void
func is_idle() -> bool
func get_center_chunk() -> Vector2i
func get_loaded_coords() -> Array
func get_chunk_node(coord: Vector2i) -> Node3D
func get_stats() -> Dictionary
func request_update_now() -> void
```

行为与统计：

- `configure` 验证并保存 region、target、chunk_size、load_radius、max_loaded_chunks；`options` 可覆盖 `chunk_factory/process_budget_ms/max_commits_per_frame/max_inflight_jobs/cache_capacity/use_worker_threads`（默认 true）。
- `start_streaming` 以 `target.global_position.xz` 所在区块初始化；**首个中心区块同步提交**保证出生脚下有地面，其余 desired 区块走后台规划+预算提交。`stop_streaming` 停止处理、安全等待在途 worker（不可泄漏/崩溃）、保留已加载块供检查。
- 每帧：由 target 位置计算 center；desired = 区域内所有 Chebyshev 距离 ≤ load_radius 的区块（最多 `max_loaded_chunks`=25）；先卸载离开 desired 的已加载块（`queue_free` + 立即从记录移除，缓存 plan）；再从 plan 缓存取命中或提交 WorkerThreadPool 后台任务。计划完成后按“距 target 近/中心优先”进入 ready 队列；主线程按每帧 `max_commits_per_frame` 且累计构建耗时不超过 `process_budget_ms` 提交（用 `chunk_factory.call(plan)` 构建根节点、`add_child`、挂在 streamer 下，节点名 `Chunk_cx_cz`）。若计划完成时 coord 已不在 desired，则仅放缓存不创建节点。
- 缓存：卸载后 plan 进入 LRU，容量 `cache_capacity`；再次需要时命中直接复用（`cache_hits += 1`），不再后台计算。新计算 `cache_misses += 1`。
- `get_loaded_coords() -> Array` 返回 `Vector2i` 数组（无序即可）；`get_chunk_node(coord)` 返回已加载根或 null。
- `is_idle()`：无在途 job、ready 队列为空、且 desired 中每个区块都已加载。settled 变为 true 时发一次 `streaming_settled`；重新出现 pending 时重置边沿。
- `get_stats()` 至少包含键：`center_chunk: Vector2i`、`desired_count:int`、`loaded_count:int`、`pending_jobs:int`、`ready_count:int`、`peak_loaded:int`、`total_loads:int`、`total_unloads:int`、`cache_hits:int`、`cache_misses:int`、`plan_cache_size:int`、`max_meshes_in_chunk:int`、`max_commits_in_frame:int`、`total_commits:int`、`threaded_jobs:int`、`last_commit_ms:float`、`budget_ms:float`、`max_commits_per_frame:int`。`max_meshes_in_chunk` 在提交时递归统计 chunk 根下 `MeshInstance3D` 数量并取历史最大值。
- 退出/重配置：等待/清理全部在途任务，不能出现 “WorkerThreadPool: Task ... still running” 或悬空回调。
- 为独立核心测试，`chunk_factory` 可注入假工厂（无需真实视觉构建器）。

## 6. 视觉与入口

### 6.1 `res://scripts/world/chunk_visual_builder.gd`（world-core）

`static func build_chunk(plan: Dictionary) -> Node3D`：纯主线程构建，不 `add_child` 到 streamer（由 streamer 挂）。返回的根 `Node3D` 含：

- `Terrain`：`MeshInstance3D`（ArrayMesh，顶点色材质，roughness≈0.95，关闭/开启阴影按性能设定），名字 `TerrainMesh`，meta `ground_mesh`。
- `Collision`：`StaticBody3D`（层/遮罩 1/1），一个 `CollisionShape3D` `ConcavePolygonShape3D`（由 terrain 三角形生成本地碰撞面），岸线 `BoxShape3D` 子形状（`ShoreWall_i`），以及 chunk meta：`chunk_coord`、`plan_budget`、`mesh_count_actual`。
- `Water`：当 `plan.water.visible`，`MeshInstance3D` 32×32 平面 y=sea_level，使用 `scripts/world/shaders/stage2_water.gdshader`（半透明青蓝、轻柔波纹；块间边界视觉连续）。
- `Decor`：树（`TreeBuilder.build_tree`，`ground_y` 用 plan 的、`has_collision=true`）、花丛（`FlowerPatchBuilder.build_flower_patch`，count=plan.count）、岩石（`WorldKit` 低模 2 Mesh/块，可用球体+扁平底座，不增加碰撞；放置在地表上）、标牌（木桩+牌面+`Label3D`，约 6 Mesh，无碰撞或细柱）。一律 `set_meta("kind", ...)`、`set_meta("world_pos", ...)`，方便验收。
- 根节点名可先 `Chunk`（streamer 会重命名），根 `position = Vector3(world_origin.x, 0, world_origin.y)`。确保节点/网格数≤预算；实际 Mesh 数写入 meta `mesh_count_actual`，并断言不超过 `budget.max_meshes_per_chunk`。主线程还要按 `plan.structures` 构建建筑（复用 `CottageBuilder`，研究所同风格屋顶/墙面/投影）、桥/拱门与碰撞，并计入实际 Mesh 数。

### 6.2 `res://scenes/stage2/stage2.tscn` + `scripts/world/stage2_main.gd`（world-core）

- 根 `Node3D` 名 `Main`，脚本 `stage2_main.gd`，group `"stage2_main"`。
- 子节点：`WorldEnvironment`（明亮晴和，ambient 充足）、`DirectionalLight3D`（暖白、阴影）、`WorldStreamer`（`world_streamer.gd`，在 `_ready` 时由主脚本 configure/start，不自动）、`Player`（实例 `res://scenes/player.tscn`，初始位置=spawn）、`CameraRig`（`isometric_camera_rig.gd`，target_path=`../Player`，`ortho_size=27.0` 或按试验场略调，固定 45°）、`HUD/CanvasLayer`（运行时脚本 `stage2_hud.gd` 可创建）。
- `stage2_main.gd` 公开：`get_streamer() -> Node`、`get_player() -> Node3D`、`get_spawn_position() -> Vector3`、`respawn_player() -> void`。`_ready` 读取 region JSON，设置玩家与 spawn（脚底 y+0.08）、`set_spawn_transform`、`camera_rig.snap_to_target()`，设置 streamer 的 `chunk_factory = Callable(ChunkVisualBuilder, "build_chunk")` 并 `configure(region, player, {})`、`start_streaming()`。玩家 `input_enabled=true`；低于 `y=-8` 自动重生。
- HUD：显示区域标题“H01 西南原野 · 阶段二连续地形试验段”、操作提示 `WASD/方向键移动 · Shift 奔跑`、实时状态行 `区块 (cx, cz) · 已加载 n/25 · 后台 k · 缓存命中 h`（约每 0.2s 更新）。底部可显示最近地标/到达新区域的短提示。干净不遮挡角色。
- 真实画面：玩家开局看到起伏绿丘、暖沙小径、沙滩、蓝色海面、低模树/花/岩石、中文标牌；FPS 应稳定，无脚本/资源错误。水/地形/装饰跨区块无缝。

## 7. 验收测试

- `tests/stage2_core_smoke.*`（godot-senior）：坐标转换含负数/边界；区域 JSON 加载；相邻块边界高度/法线一致；预算硬上限；注入假工厂的流式加载/卸载/缓存复用/每帧提交数/最大25/跨区块中心切换；无头 exit 0。
- `tests/stage2_acceptance.*`（QA）：实例化真实 `scenes/stage2/stage2.tscn`。检查初始稳定 25 块、每块实际 MeshInstance3D ≤ `budgets.max_meshes_per_chunk`（默认 192）、loaded集合精确为区块(4,4)半径2；真实 Input 驱动玩家沿主路径从研究所→池塘→森林→101号道路 landmarks 跨至少 4 个区块边界步行（连续坐标无重置、不落水/不穿地/on_floor、相机跟随；无场景 reload），旧块卸载/新块加载/缓存复用；远距传送后 streaming settled 且 loaded≤25；检查 HUD/中文/资源错误为空；报告数据（peak、max mesh、loads/unloads/cache hits、耗时）。如有失败，记录到报告并发消息给所有者/Captain；不修改实现文件。详细用户验收路线见 `docs/stage2-route-requirements.md`。
- 全部既有回归保持：`m1_smoke` 49/49、`littleroot_smoke` 35/35、`world_tools_smoke` 14/14。
- 实机：Captain 复跑真实渲染（D3D12/Mobile）截图/必要时 MCP，核对画面与性能。

## 8. 推进顺序

1. godot-senior 先实现 `chunk_math.gd`/`chunk_planner.gd` 与核心测试；随后 `world_streamer.gd` + 注入假工厂测试。
2. world-core 先产出生成器与区域 JSON（立即），再实现 `chunk_visual_builder.gd`、入口/HUD/shader，做 visual smoke；真实数据路径对所有块规划应可过。
3. QA 拿到本契约即编写独立验收测试，待真实入口可用后运行；先跑核心/视觉/回归，再运行完整验收。
4. Captain 汇总、修接口边界、更新 README/阶段二文档、做真实渲染与最终报告。
