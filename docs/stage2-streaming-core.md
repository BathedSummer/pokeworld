# Stage 2 流式世界核心（t6）设计与使用说明

本文档对应 t6 的独占交付物：区块数学、纯数据区块规划与流式加载调度。它不生成任何可见几何或物理节点；主线程视觉构建由 t7 的 `chunk_visual_builder.gd` 负责，地形/水域/结构数据由 world-core 的 `data/world/h01_region.json` 提供。

| 文件 | 职责 |
| --- | --- |
| `scripts/world/chunk_math.gd` | 坐标/索引换算、邻域排序、高度/法线/坡度采样、路径距离、区域数据校验 |
| `scripts/world/chunk_planner.gd` | `plan_chunk(region, coord) -> Dictionary`：地形代理、装饰、标牌/结构、预算、岸线墙与桥豁免 |
| `scripts/world/world_streamer.gd` | `WorldStreamer`（`Node3D`）：目标追踪、后台规划任务、LRU 计划缓存、限量提交、卸载与统计 |
| `tests/stage2_core_smoke.gd/.tscn` | 12 组无头烟测，含独立暴力对照 |
| `docs/stage2-contract.md` | 上游契约；本实现与其 §3–§5 对应 |

三个脚本均不使用 `class_name`，调用方一律 `preload()`。

## 1. 数据流与线程边界

```text
h01_region.json
   │  ChunkMath.validate_region()（configure / start 时）
   ▼
WorldStreamer.configure(region, target, options)   # 深拷贝区域快照
   │
   ▼  每一帧 / request_update_now()
读取 target.xz → 中心区块 → desired_coords（裁剪+排序+限量）
   ├─ 离开 desired 的已加载块 → 卸载并写入计划 LRU
   ├─ 后台任务：ChunkPlanner.plan_chunk(region_snapshot, coord)   [WorkerThreadPool]
   │      └─ 完成后回到主线程 poll → ready_plans 或 LRU
   └─ 主线程提交（受 max_commits_per_frame / process_budget_ms 限制）
          └─ chunk_factory.call(plan) -> Node3D → add_child → chunk_loaded
```

- `ChunkPlanner.plan_chunk` 是纯数据函数：不访问场景树、`Engine` 单例、文件、全局随机状态或可变静态变量，可在工作线程并发调用。
- `configure`、`start_streaming`、`stop_streaming`、`chunk_factory`、`add_child`、信号发射只在主线程发生。
- 计划中的嵌套数组/字典与 LRU 中的计划对象是共享只读数据；`chunk_factory` 不应改写传入的 `plan`。
- `configure` 保存的是 `region.duplicate(true)` 快照，调用方之后修改原区域字典不影响流式结果。

## 2. 区域数据校验（`ChunkMath.validate_region`）

`validate_region(region) -> PackedStringArray` 返回错误列表，空列表表示可规划。实际检查项：

- 基础：`chunk_size` 为有限正数；`grid_cols/grid_rows` 为正整数；`seed`（若存在）为数值；`view_radius`（若存在）≥0；`max_loaded_chunks`（若存在）整数且 ≥1。`schema_version`、`region_id`、`display_name_zh` 不参与校验。
- 地形：`sample_spacing > 0`；`samples_x/samples_z` 为 ≥2 的数（按整数使用）；`subdivisions` 为正整数；`chunk_size / subdivisions == sample_spacing`（默认 32 / 16 / 2.0）；`samples_x >= grid_cols * subdivisions + 1`、`samples_z >= grid_rows * subdivisions + 1`；`heights` 长度严格等于 `samples_x * samples_z` 且每项为有限数。
- 水域：`water.sea_level`、`water.walkable_min_height` 有限。
- 路径：`path.width` 有限且 ≥0；`path.points` 为 `Array` 或 `PackedVector2Array`，每个点为有限 `Vector2` 或至少两个有限数的 `[x, z]`（数组本身可以为空；正式数据“至少 6 点、南到北跨越 ≥7 块”等内容约束由数据生产/QA 保证）。
- 出生点：`spawn.position` 为至少 3 个有限数的数组。`spawn.chunk` 与位置的归属一致性、必须为陆地，以及 `y` 取地表高度，属于契约对正式数据的要求，**本校验器不检查**；集成方/数据方须保证。
- 地标：`landmarks` 为数组；每项为字典且 `position` 为至少两个有限数的数组；`kind` 为非空字符串（不校验 kind 枚举，未知非 sign 项允许）；非 `sign` 项必须有 ≥0 的整数 `mesh_cost`（`pond` 可为 0）；`size`（若存在且非 null）两项必须 >0 且有限；`radius`（若存在且非 null）有限且 ≥0。`kind=sign` 的中文名、landmark 的 `name_zh`/`style`/`yaw_degrees` 是否存在不在校验范围。
- 预算：`max_trees_per_chunk`、`max_rocks_per_chunk`、`max_flower_patches_per_chunk` 存在且为 ≥0 的数值（未检查整数性）；`max_meshes_per_chunk` 存在、数值且 **≥2**（地形 + 水材），按 `int` 使用。预算检查通过后，对每个含地标/签牌的区块计算 `mandatory = 1 + (chunk_has_water ? 1 : 0) + sign数量*6 + Σ结构 mesh_cost`，若超过 `max_meshes_per_chunk` 则追加错误。结构是必选项，不可靠丢弃结构来满足预算；装饰只能使用剩余额度。

校验是宽松扩展的：未知的顶层字段、地标/结构附加字段（如 `deck_y`、`clear_height`、`bridge_axis`、`radius`、`water_y`、`floors`）一律允许并透传。`configure` 校验失败会 `push_error` 并保持原有配置不变。

## 3. `chunk_math.gd` API

坐标约定：Godot 3D 的 `XZ` 平面在数学辅助函数里用 `Vector2(x, z)` 表示（`.x = 世界 X`，`.y = 世界 Z`）。区块边长为 `chunk_size`（默认 32 m）。

| 函数 | 说明 |
| --- | --- |
| `world_to_chunk(world_pos, size=32.0) -> Vector2i` | `floor(world_pos / size)`，负坐标也按向下取整 |
| `chunk_origin(coord, size=32.0) -> Vector2` | `(coord.x * size, coord.y * size)` |
| `chunk_center_world(coord, size)` / `chunk_rect(coord, size)` | 区块中心与 XZ 矩形 |
| `world_to_local(world_pos, coord, size)` / `local_to_world(local_pos, coord, size)` | 世界 XZ ↔ 区块局部 XZ |
| `is_chunk_in_region(coord, region)` | `0 <= x < grid_cols && 0 <= y < grid_rows` |
| `chunk_chebyshev(a, b)` | 区块 Chebyshev 距离 |
| `desired_coords(center, radius, region, max_chunks=-1) -> Array` | 裁剪到区域内的方形邻域；排序：Chebyshev 距离 → 平方欧氏距离 → z → x；中心排第一；`max_chunks >= 0` 时截断；`radius < 0` 按 0 |
| `terrain_subdivisions(region)` / `terrain_spacing(region)` | 从 `region.terrain` 取 16 / 2.0 |
| `sample_height_grid(region, ix, iz) -> float` | 全局采样网格索引 `iz * samples_x + ix` 的精确高度，索引夹紧到边界 |
| `sample_height_world(region, world_x, world_z) -> float` | 对全局高度网格做双线性采样，世界坐标夹紧到采样范围；在节点上返回节点高度 |
| `sample_normal_grid(region, ix, iz) -> Vector3` | 全局高度场中心差分：`dhdx=(h(x+1)-h(x-1))/(2s)`、`dhdz=(h(z+1)-h(z-1))/(2s)`，返回 `Vector3(-dhdx, 1, -dhdz).normalized()`；只在区域最外边界夹紧 |
| `terrain_normal_world(region, world_x, world_z)` | 四舍五入到最近全局节点的中心差分法线 |
| `slope_at_world(region, world_x, world_z) -> float` | 世界 XZ 处高度梯度模长 `sqrt(gx² + gz²)`（装饰筛选用的是法线 `1 - normal.y`，见 §4.4） |
| `path_points(region) -> PackedVector2Array` | 将 `[x, z]` 形式规范化为 `Vector2(x, z)` 数组 |
| `distance_point_to_segment(p, a, b)` / `distance_to_polyline(p, points)` | 点到线段/折线的最短 XZ 距离 |
| `chunk_has_water(region, coord) -> bool` | 块内任一顶点高度 `< sea_level + 0.02 - 0.0005`（3 位小数 JSON 的容差） |
| `structure_size(landmark) -> Vector2` | 显式正 `size` 归一化为 `Vector2(width, depth)`；缺省时 `building` 按样式回退：`lab → (11.2, 7.8)`，其余 → `(8.2, 6.0)`；非建筑且无 size → `(0, 0)` |
| `validate_region(region)` | 见 §2 |

法线在全局网格上计算，所以相邻区块共享边界节点时会得到逐位相同的法线；只有区域最外边界才夹紧。

## 4. `ChunkPlanner.plan_chunk`

签名：`ChunkPlanner.plan_chunk(region: Dictionary, coord: Vector2i) -> Dictionary`。输出字段按契约 §4：`coord`、`chunk_size`、`world_origin`、`terrain{vertices,normals,colors,uvs,indices,triangle_count}`、`water{visible,sea_level,chunk_size}`、`trees`、`rocks`、`flowers`、`signs`、`structures`、`shore_walls`、`budget`；另有桥豁免诊断：`shore_walls_skipped_for_bridges: int`、`shore_wall_skipped_indices: PackedInt32Array`。

### 4.1 地形代理 `terrain`

- `world_origin = (cx * chunk_size, cz * chunk_size)`。
- 顶点：`(subdivisions+1)² = 17×17 = 289`，行主序 z 外层、x 内层；`Vector3(lx, h, lz)`，`lx = lx_index * spacing`、`lz = lz_index * spacing`，`h` 取全局高度场（即契约的 2 m 采样网格节点高度）。
- 法线：由 `terrain_normal_world` 在节点处取全局高度场中心差分；相邻区块共享边界逐位一致。
- UV：`(lx / spacing, lz / spacing)`。
- 索引：每格两个三角形 `(i00, i10, i01)` 与 `(i10, i11, i01)`；Godot 正面为顺时针，从 +Y 看为朝上。`16×16×2 = 512` 三角形、`1536` 索引；无退化三角形。
- 顶点色（由世界坐标/高度/法线/路径决定，跨块连续）：
  - 低/中/高草地渐变，高处偏浅偏岩石；
  - 海平面以下按深度向暗青沙色过渡；
  - 近海平面高度带过渡为暖沙滩；
  - 坡度 `1 - normal.y` 越大越偏岩石；高处叠加岩色；
  - 小径：按到 `path.points` 的世界折线距离生成暖沙色核心与浅色边缘，只作用于干地（高度高于 `sea_level` 以上的一小段过渡），因此路径两侧颜色跨块一致；
  - 轻微确定性明暗马赛克，不依赖随机状态。

### 4.2 水域可见性

任一块内顶点满足 `height < sea_level + 0.02 - 0.0005` 时 `water.visible = true`；否则 `false`。规划器只返回 `water` 描述（`sea_level`、`chunk_size`），32×32 水面 Mesh 由 t7 生成。节点高度若恰好等于 `sea_level + 0.02` 则不算水下。

### 4.3 岸线墙 `shore_walls` 与桥豁免

岸线墙是给 t7 生成“不可见 Box 碰撞”的纯数据（`local_center: Vector2(x,z)`、`size: Vector3`、`center_y: float`），不是 Mesh，不计入 `estimated_meshes`。

**land 判定（契约规则 3）：**

- 每个 2 m 地形单元是全局网格单元：`global_cell_x = coord.x * subdivisions + gx`，`global_cell_z = coord.y * subdivisions + gz`。
- 单元四角为全局高度网格节点 `(gcx, gcz) .. (gcx+1, gcz+1)`，`land = (h00 + h10 + h01 + h11) / 4 >= water.walkable_min_height`。
- 邻域单元可跨区块：同一公式按全局网格索引取高度，因此相邻区块在同一条公共边两侧判定完全一致；区域外（`gcx/gcz` 越出 `grid_cols*subdivisions × grid_rows*subdivisions`）一律视为非 land。
- 注意：不是按单个顶点高度判定。测试 `planner_shore_wall_corner_avg` 专门覆盖“三个/一个高出阈值的角点但四点平均低于阈值”和反向场景。

**生成：** 对本块每个 land 单元，按固定方向顺序 `+X, -X, +Z, -Z` 检查 4 邻域；邻域非 land 时在共享边生成一段墙：

- `center_local = ((gx+0.5)*cell, (gz+0.5)*cell) + dir * (cell * 0.5)`，`cell = chunk_size / subdivisions = 2.0`；即中心落在共享的单元边上。
- 当 `dir` 沿 X 时 `size = Vector3(cell + 0.06, 6.0, 0.30)`；沿 Z 时 `size = Vector3(0.30, 6.0, cell + 0.06)`。`0.06` 的沿边重叠用于封住角点针孔；厚度 0.30 m，高 6 m。
- `center_y = sea_level + 2.5`。
- 区域最外边界上的 land 单元会对外侧非 land 生成边界墙；因此空海块无墙，全陆地区域角落区块只有外边界墙。
- 每个候选墙在豁免前获得 0 起始候选索引；豁免后不出现在 `shore_walls` 中，不参与 `budget.shore_wall_count`。

**桥洞口豁免（t6 必修，t7 不负责任）：**

- 规划器扫描**整个 region** 的 `landmarks` 中所有 `kind == "bridge"` 项（不仅本块），从而支持桥位于邻块、桥面跨界的洞口豁免。
- 桥的矩形：中心 `position`（世界 XZ），尺寸 `size = [width, length]`（`Vector2(width, depth)`），朝向 `rotation_y = deg_to_rad(yaw_degrees)`。`width <= 0`、`length <= 0`（例如缺省 size 的非建筑回退）不会豁免。
- 判定：对候选墙的**世界中心** `center_world = origin + center_local` 计算 `delta = center_world - bridge.position`；按 Godot Y 轴偏航的逆变换 `lx = delta.x*cos(yaw) - delta.z*sin(yaw)`、`lz = delta.x*sin(yaw) + delta.z*cos(yaw)`；当 `abs(lx) <= width/2` 且 `abs(lz) <= length/2`（零 margin）时墙被豁免。边界上的中心点也算在内。
- 诊断：`shore_walls_skipped_for_bridges` 是豁免数量（int）；`shore_wall_skipped_indices` 是被豁免墙在“无豁免候选序列”中的 0 起始索引（`PackedInt32Array`），长度等于前者。没有桥或没有命中时为 `0` / 空数组。
- 豁免只按 XZ 矩形中心判定，不检查竖向；桥面、护栏、桥台碰撞及确保两岸通行的责任在 `chunk_visual_builder.gd`。被跳过的墙不会以其他形式补回。
- 数据方应在 `bridge` 地标提供 `size: [width, length]`、`yaw_degrees`、`mesh_cost: 28`；`deck_y`、`clear_height`、`bridge_axis`、`length`、`width` 等额外字段会随结构原样透传。

### 4.4 装饰：树、岩石、花

预算内按 **树 → 岩石 → 花** 优先级放置；每项占用：树 12、岩石 2、花丛 22、标牌 6、结构 `mesh_cost`。每个类别有独立确定性 `RandomNumberGenerator`：

```text
mixed = (seed * 6364136223846793005
       + coord.x * 1442695040888963407
       + coord.y * 25214903917
       + salt * 2862933555777941757) & 0x7fffffffffffffff
rng.seed = mixed        # salt: 树 0x54524545 "TREE"；岩石 0x524F434B；花 0x464C4F57
```

不使用全局 `seed()`/`randf()`；改变全局 RNG 状态不影响结果，改 `region.seed` 会改变装饰。

放置规则（在区块局部 XZ 均匀采样于本块内侧）：树/岩石 `local_pos ∈ [0.35, chunk_size-0.35]²`，花 `[0.45, chunk_size-0.45]²`。尝试上限：树 `max_trees*16+24`、岩石 `max_rocks*16+24`、花 `max_flowers*20+24`。每个候选需通过：

- 地面探针有效（块内局部双线性高度/法线插值）；
- `height >= walkable_min_height + 0.0005`（排除水域及阈值以下）；
- `1 - normal.y <= 0.72`（排除陡坡；这是规划器采用的坡度度量）；
- 到 `path.points` 折线距离 `>= path.width/2 + 1.2`；
- 到 `spawn.position.xz` 距离 `>= 4.0`；
- 到**所有区域地标**的 XZ 中心距离 `>= 2.5`（本块、邻块地标都计入）；
- 与所有结构足迹不相交：若地标有正 `radius`（`exclude_radius` 优先于 `radius`）则按圆 `radius + margin` 排除；否则若有正 `size` 按朝向矩形排除。树 `margin = 1.4 m`，岩石/花 `margin = 0.6 m`。`pond` 常带 `radius`（如 8 m），会按圆排除。

每个装饰记录：树 `local_pos/world_pos/ground_y/scale(0.85..1.3)/variant(0..2)/collision_radius(0.42*scale)/color_shift(-1..1)`；岩石 `local_pos/ground_y/scale(Vector3 0.7..1.25, 0.45..0.8, 0.7..1.25)/rotation_y/color`；花 `local_pos/world_pos/ground_y/style(0..2)/count=2`。`ground_y` 取该 XZ 的双线性地面高度，而不是四舍五入节点高度。

### 4.5 标牌 `signs` 与非标牌结构 `structures`

- **标牌**：`kind == "sign"` 且属于本块的项进入 `signs`，每项：`id, name_zh, style, local_pos, world_pos, ground_y, rotation_y`（`rotation_y = deg_to_rad(yaw_degrees)`，缺省 yaw 0）。`style` 一并透传。标牌不可跳过，每个固定 6 Mesh 预算。
- **结构**：所有非 `sign` 地标（`building`、`pond`、`bridge`、`arch` 以及未来未知 kind）进入所属块的 `structures`。实现先 `duplicate(true)` 原地标，再补齐/覆盖以下规划字段：`id, kind, style(缺省 ""), name_zh(缺省 ""), local_pos, world_pos, ground_y, rotation_y, mesh_cost(int), size(Vector2)`。其余原始字段全部保留：例如 `position`、`yaw_degrees`、`radius`、`deck_y`、`clear_height`、`bridge_axis`、`water_y`、自定义 tags。
- 归属块由 `ChunkMath.world_to_chunk(world_pos, chunk_size)` 决定；跨块结构只在其中心所属块出现一次。桥豁免例外地读取整个 region 的桥。
- `pond` 仅作为结构/遮挡标记透传，`mesh_cost=0` 合法；是否生成水面仍由该块地形高度与 `water.visible` 决定，`water_y` 等字段由 t7 解释。
- `size` 归一化：显式 `size` 保留 `Vector2(width, depth)`（取绝对值）；建筑缺省按 §3 `structure_size` 回退；`arch`/`bridge` 无显式正 size 时为 `(0,0)`（也意味着不会按矩形排除装饰/不参与桥豁免）。`local_pos = world_pos - origin`。
- 结构是不可跳过的必选项；装饰必须为其全部 `mesh_cost` 让路（见预算）。

### 4.6 预算

```text
mandatory     = 1 + (water.visible ? 1 : 0) + signs.size()*6 + Σ structure.mesh_cost
remaining     = max(0, budgets.max_meshes_per_chunk - mandatory)
decor_budget  = remaining
estimated_meshes = mandatory + (trees*12 + rocks*2 + flowers*22)
```

装饰只从 `remaining` 中扣减：树不足 12 即停止；岩石不足 2 即停止；花不足 22 整丛跳过。`budget` 输出：`estimated_meshes`、`tree_count`、`rock_count`、`flower_patch_count`、`sign_count`、`structure_count`、`shore_wall_count`。`estimated_meshes <= budgets.max_meshes_per_chunk` 恒成立；岸线墙数据不占 Mesh 预算。`validate_region` 已保证 mandatory 本身可放下，否则配置被拒绝。

### 4.7 类型与确定性

- `terrain.vertices`、`normals` 为 `PackedVector3Array`，`colors` 为 `PackedColorArray`，`uvs` 为 `PackedVector2Array`，`indices` 为 `PackedInt32Array`；`trees/rocks/flowers/signs/structures/shore_walls` 为 `Array`。
- `plan_chunk` 对同一 `(region, coord)`（按值、未改动的 region）确定；`region` 中的 `Array`/`Dictionary` 只读访问，不修改入参。
- 所有数值有限；无 `INF`/`NaN` 输出。地标坐标非法时会被跳过（正常数据应由校验器拦截）。

## 5. `WorldStreamer`（`scripts/world/world_streamer.gd`，`extends Node3D`）

调用：

```gdscript
const WorldStreamer = preload("res://scripts/world/world_streamer.gd")

var streamer := WorldStreamer.new()
streamer.chunk_factory = Callable(visual_builder, "build_chunk")  # func(plan: Dictionary) -> Node3D
add_child(streamer)
streamer.configure(region_data, player, {
    "process_budget_ms": 3.0,
    "max_commits_per_frame": 1,
    "max_inflight_jobs": 4,
    "cache_capacity": 64,
    "use_worker_threads": true,
})
streamer.start_streaming()
```

### 5.1 信号、属性与 API

信号：

- `chunk_loaded(coord: Vector2i)`：节点已 `add_child` 到 streamer、命名 `Chunk_<x>_<z>`、统计更新后发射。
- `chunk_unloaded(coord: Vector2i)`：节点已从树上移除并 `queue_free()`、其计划进入 LRU 后发射。
- `streaming_settled`：流式运行中达到空闲的一次边沿信号（见 5.4）。

公开属性（初值）：

| 属性 | 默认 | 说明 |
| --- | --- | --- |
| `chunk_factory: Callable` | 无效 | 主线程调用 `func(plan: Dictionary) -> Node3D`；返回**尚未挂树**的根。`configure` 前必须已设置，或在 `options["chunk_factory"]` 提供 |
| `region_data: Dictionary` | `{}` | `configure` 后为校验过的深拷贝快照 |
| `target: Node3D` | `null` | 中心位置取 `target.global_position.xz`；configure 要求是有效 `Node3D`，start 时还要求位于场景树中 |
| `chunk_size: float` | 32.0 | 取自 region |
| `load_radius: int` | 2 | 取自 `region.view_radius` |
| `max_loaded_chunks: int` | 25 | 取自 `region.max_loaded_chunks`（至少 1） |
| `process_budget_ms: float` | 3.0 | 每帧提交耗时软预算；仅在已提交至少一个块后用于截断 |
| `max_commits_per_frame: int` | 1 | 每帧最多提交区块数（≥1） |
| `max_inflight_jobs: int` | 4 | 后台规划任务并发上限（≥1） |
| `cache_capacity: int` | 64 | LRU 计划条目上限（≥0；0 禁用） |
| `use_worker_threads: bool` | true | `false` 时规划在主线程同步执行（测试/无头确定性用） |

方法：

- `configure(region, p_target, options = {}) -> void`：校验 region、有效 `Node3D` target、有效 factory 与选项；失败仅 `push_error`，不破坏原状态。成功时若已有运行态或加载块，先完整清理并 `queue_free`，然后深拷贝区域、应用选项、关闭 `_process`，等待 `start_streaming()`。可选项键：`chunk_factory`、`process_budget_ms`、`max_commits_per_frame`、`max_inflight_jobs`、`cache_capacity`、`use_worker_threads`；数值类型非法或范围不符（预算 <0、提交上限 <1、并发 <1、缓存 <0）会拒绝。`load_radius/max_loaded_chunks/chunk_size` 来自 region，不在 options 中覆盖。
- `start_streaming() -> void`：要求已 configure、尚未 streaming、streamer 在场景树内、target 仍有效；否则 `push_error`/忽略。启动时重置空闲边沿，计算中心并刷新 desired，**同步**规划并提交中心块（不占 worker 槽；优先取 LRU 命中，其次现成 ready，最后主线程直接调用 planner），随后执行一次 `_stream_tick()`，开启 `_process`。因此 `start_streaming()` 返回时 `get_chunk_node(center)` 必然可用。
- `stop_streaming() -> void`：停止接受/提交任务，关闭 `_process`，等待所有已启动的 worker 任务完成并丢弃其结果（`wait_for_task_completion` 每个 task 恰好一次）；未提交的 ready 计划转入 LRU；**已加载节点保留**，可继续 `get_chunk_node`。清空失败标记。可再次 `start_streaming()`。
- `is_idle() -> bool`：没有 pending、没有 ready，并且 desired 中每个坐标都已加载。未 configure 时为 true。
- `get_center_chunk() -> Vector2i`：已 configure 且 target 有效并在树中时实时按当前位置计算；否则返回上次中心。
- `get_loaded_coords() -> Array`：当前已加载 coord 数组（字典 key 顺序，不保证排序）。
- `get_chunk_node(coord) -> Node3D`：已加载且有效则返回节点，否则 `null`。
- `get_stats() -> Dictionary`：统计快照，见 5.3。
- `request_update_now() -> void`：仅 streaming 时有效；在当前帧立即执行一次完整 tick。它与 `_process` 共用“同一 `Engine.get_process_frames()` 帧”的提交计数与耗时累计，不会绕过 `max_commits_per_frame`/预算。非 streaming 时是 no-op。

生命周期收尾：`_exit_tree()` 若正在 streaming 或有 pending 会调用 `stop_streaming()`（等待 worker，避免任务越过树拆卸）；`NOTIFICATION_PREDELETE` 时若仍有 pending 也会等待回收。

### 5.2 每帧 tick 与精确语义

`_stream_tick()` 顺序固定：

1. `_update_desired(false)`：读取 target 得中心；中心变化时把空闲边沿标记复位。用 `ChunkMath.desired_coords(center, load_radius, region_data, max_loaded_chunks)` 生成 desired 与集合。随后：
   - 对每个已加载但不在 desired 的 coord 调用 `_unload_chunk`：从 `_loaded/_loaded_plans` 移除，若父节点是 self 则 `remove_child`，`queue_free`，其计划放入 LRU，`total_unloads++`，发射 `chunk_unloaded`。
   - 对 ready 中已不在 desired 的计划：移出 ready 只写入 LRU（不提交）。
2. `_poll_jobs()`：遍历 pending；对已完成任务 `wait_for_task_completion` 并移除；结果为空/非字典视为失败（`_failed_coords[coord]=true` + `push_error`）。若仍 streaming、坐标仍在 desired、且尚未 loaded/ready，放入 ready；否则仅写 LRU（过期完成不生成节点）。
3. `_schedule_jobs()`：按 desired 优先级遍历：
   - 已 loaded / pending / ready / failed 的坐标跳过（失败坐标不会同一次 streaming 中自动重试；`stop_streaming()` 清空 failed，再启动可重试）。
   - 命中 LRU 的坐标**立即**取出并放入 ready，不受 worker 并发限制；`cache_hits++`。
   - 未命中且 pending 未达 `max_inflight_jobs`：`cache_misses++`；线程模式向 `WorkerThreadPool.add_task` 提交纯 `plan_chunk(region_snapshot, coord)` 闭包并把 `{task_id, shared, coord}` 记入 pending、`threaded_jobs++`；同步模式直接调用 planner，若仍 desired 且未加载/ready 则入 ready，否则写 LRU。
4. `_drain_ready()`：按 desired 优先级遍历 ready；每个块检查 `_commits_this_frame >= max_commits_per_frame` 则停止；若本帧已提交过至少一个块且 `_frame_commit_ms >= process_budget_ms` 则停止（保证即使预算为 0 每帧也有前向进展）。调用 `_commit_plan`。
5. `_update_settled_edge()`：若 streaming 且 `is_idle()` 且此前未在空闲边沿，发射一次 `streaming_settled`；中心变化或非空闲时复位，下一次重新空闲再发一次。

提交 `_commit_plan(coord, plan)`：

- 主线程调用 `chunk_factory.call(plan)`；用 `Time.get_ticks_usec()` 计时为 `build_ms`。
- 返回非 `Node3D` 或空：`push_error`，若为有效 `Node` 则 `queue_free`，记 `_failed_coords[coord]=true`，把计划放回 LRU，并仍计入一次提交耗时/次数。
- 返回 `Node3D`：若已有父节点且不是 self，先从原父移除；若已在 self 下（异常情况）重命名后登记；否则命名 `Chunk_<x>_<z>` 并 `add_child`。登记 `_loaded[coord]` 与 `_loaded_plans[coord]`，更新统计，发射 `chunk_loaded`。
- 提交统计：`last_commit_ms = build_ms`，累加到 `_frame_commit_ms`，`_commits_this_frame++`，`total_commits++`，`total_loads++`，更新 `peak_loaded` 与 `max_commits_in_frame`；递归统计节点下 `MeshInstance3D` 数量更新 `max_meshes_in_chunk`。若计划 `budget.max_meshes_per_chunk >= 0` 且实际 Mesh 数超过它，每坐标只 `push_warning` 一次（规划器当前输出不含该上限键，因此此告警仅对未来/自定义 plan 生效）。

帧边界：`_begin_commit_frame()` 用 `Engine.get_process_frames()` 识别新帧；帧号变化时清零 `_commits_this_frame` 与 `_frame_commit_ms`。因此 `start_streaming()` 中同步中心提交与随后的首个 tick 共享“启动所在帧”的额度（线程模式下首帧通常只再提交一个）；`request_update_now()` 重复调用若在同一引擎帧内，其累计次数/耗时仍然生效。

### 5.3 `get_stats()` 字段

| 键 | 含义 |
| --- | --- |
| `center_chunk` | 实时中心块（同 `get_center_chunk()`） |
| `desired_count` | 当前 desired 数量（裁剪/限量后） |
| `loaded_count` | 已加载节点数 |
| `pending_jobs` | pending worker 数 |
| `ready_count` | 已规划待提交数 |
| `peak_loaded` | 历史峰值加载数（`configure` 重置） |
| `total_loads` / `total_unloads` | 成功提交次数 / 卸载次数 |
| `total_commits` | 提交尝试次数（含 factory 失败） |
| `cache_hits` / `cache_misses` | LRU 取用次数 / 未命中后计划次数（中心启动也计入） |
| `plan_cache_size` | 当前 LRU 条目数 |
| `max_meshes_in_chunk` | 实际加载节点递归统计到的单块最大 MeshInstance3D 数 |
| `max_commits_in_frame` | 单帧最大提交尝试数（含同步中心 + 同帧 tick/手动 tick） |
| `threaded_jobs` | 累计提交到 WorkerThreadPool 的任务数（含已结束/被丢弃） |
| `last_commit_ms` | 最近一次 factory 调用耗时 |
| `budget_ms` | 当前 `process_budget_ms` |
| `max_commits_per_frame` | 当前提交上限 |
| `streaming` | 是否处于运行态 |

### 5.4 信号边沿示例

- 正常运行：`start_streaming()` 发射中心 `chunk_loaded`；随后逐帧后台规划并每帧提交至多 `max_commits_per_frame` 个；desired 全部加载且无 pending/ready 的那一帧发射一次 `streaming_settled`，之后空闲帧不重复。
- 目标移动/瞬移：中心变化，旧 desired 外的块立即 `chunk_unloaded`；若需新块则随后重新 settled。若只是边界裁剪变化但中心不变，也会在落后时重新 settled。
- `stop_streaming()` 后不发射 `streaming_settled`，不加载/卸载；保留节点可访问。

### 5.5 线程与缓存细节

- worker 闭包只调用纯 `ChunkPlanner.plan_chunk(region_snapshot, coord)` 并写各自共享字典 `shared["result"]`；主线程仅在 `is_task_completed` 后 `wait_for_task_completion` 再读，满足安全发布。
- `stop_streaming()` 会等待所有 pending 完成；契约保证 `plan_chunk` 轻量且无阻塞，但调用方应预期 stop/exit 可能短暂阻塞。
- LRU：`_cache_put` 对已存在 coord 刷新到队尾；新 coord 若满则淘汰最旧；`cache_capacity == 0` 不缓存。`_cache_take` 取出即从 LRU 移除。`configure` 重置全部计数与缓存并释放旧节点。
- 失败处理：规划返回空、factory 返回非 `Node3D`（含 `null`）时在主线程记录错误并把该坐标标为失败，之后同一次 streaming 不再重试；`stop_streaming()` 或重新 `configure` 后解除。GDScript 没有异常捕获；factory 内部的脚本运行时错误属于构建器缺陷，不在此失败处理保证内，工厂必须保证同步正常返回节点。

## 6. 与 t7/主场景的集成约定

- `chunk_factory` 签名为 `func(plan: Dictionary) -> Node3D`，返回的根节点应尚未挂树；streamer 负责命名与 `add_child`。构建器按 `plan["world_origin"]` 设置根位置（或直接以局部坐标构建并把根放在 `world_origin.x/z` 处）；`terrain.vertices` 已是区块局部坐标（y 为世界高度）。
- 可见 Mesh 数必须 ≤ `plan["budget"]["estimated_meshes"]`，且结构实际 Mesh 不得超过结构 `mesh_cost`；预算已保证 ≤ 区域硬上限。测试用 fake chunk 按 `estimated_meshes` 生成精确数量的 `MeshInstance3D`，真实构建器需同样自检（`get_stats().max_meshes_in_chunk` 可辅助）。
- `shore_walls`：每条生成一个不可见 `StaticBody3D` + `BoxShape3D`（`size`、中心 `(local_center.x, center_y, local_center.y)`），不生成可见 Mesh；不得自行再生成岸线墙，否则与桥豁免冲突。
- `structures`：原样读取所有字段；`pond`（`mesh_cost=0`）可用于池塘遮挡/装饰或额外景观，但水面可见性由 `plan.water.visible` 与 `plan.water.sea_level` 决定；`bridge` 负责桥面、护栏、桥台碰撞并保证两岸通行；`arch` 通行净宽；`building` 使用 `size`。`rotation_y` 为弧度，原始 `yaw_degrees` 也保留。
- 桥必须提供 `size=[width, length]`、`yaw_degrees`、`mesh_cost`，否则不享受洞口豁免（缺省 size 的 bridge 仍作为结构透传但装饰不按矩形排除）。
- 信号连接示例：`streamer.chunk_loaded.connect(...)`、`streamer.chunk_unloaded.connect(...)`、`streamer.streaming_settled.connect(...)`；`chunk_factory` 中应避免等待帧或修改 plan。

## 7. 无头烟测 `tests/stage2_core_smoke.gd/.tscn`

运行方式（Godot 4.8；始终通过 godot 工具链/无头场景运行，不通过受限 shell 启动）：

```powershell
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' res://tests/stage2_core_smoke.tscn
```

场景根节点直接运行测试，结束时 `get_tree().quit(0/1)` 并打印 `STAGE2_CORE_SMOKE_RESULT {...}`、`STAGE2_CORE_SMOKE_ALL_PASS` 或 `STAGE2_CORE_SMOKE_FAILED`、`STAGE2_CORE_SMOKE_EXIT_CODE=...`。`FakeChunk` 是带 `plan` 属性与若干 `MeshInstance3D` 的测试替身，不依赖 t7。

12 个分组：

| 组 | 覆盖重点 |
| --- | --- |
| `real_region_json` | 加载 `res://data/world/h01_region.json`，校验、全部 9×9 块可规划、结构/标牌归属与透传、预算与 Pending 桥豁免约束 |
| `chunk_math` | 坐标/负坐标、desired_coords 中心优先/裁剪/排序/限量、双线性与法线、路径距离、校验器拒绝用例、structure_size 缺省 |
| `planner_terrain_boundaries` | 17×17 顶点/法线、索引绕序与面积、跨块共享边高度/法线逐位一致、水可见性暴力对照（全部 25 块）、路径着色、确定性/seed/全局 RNG 隔离、**每块 shore_walls 对独立四角平均暴力参考的几何逐项比对（含跨块与区域边界）** |
| `planner_shore_wall_corner_avg` | 四角平均 vs 单点判定的正反阈值用例（棋盘高/低节点）、区域角边界墙数量、1×1 区域单一角落高节点形成的 3 个 land 单元/8 墙几何 |
| `planner_budget_structures_bridge` | 强制预算公式/硬上限、装饰优先级与排除（路径/出生点/地标/水体/坡度/结构足迹/pond 半径）、结构字段透传、桥旋转矩形豁免计数与索引、跨界桥、预算余量随装饰裁剪、非法输入默认值 |
| `streamer_initial_cache_reconfigure` | 真实线程模式初始 25 块异步加载、中心同步可用、settled 边沿、瞬移到边缘卸载/缓存、LRU 逐出与命中数、stop 保留节点、重配置清理并重新开始 |
| `streamer_inflight_stop_restart` | 有在途任务时 stop 等待/丢弃结果、不幽灵提交，restart 正确加载中心与邻块 |
| `streamer_sync_mode` | `use_worker_threads=false` 的同步规划路径、单帧预算/计数一致、无 worker job |
| `streamer_commit_cap` | `max_commits_per_frame=1` 的逐帧提交上限与顺序 |
| `streamer_time_budget` | 慢 factory + 小预算时单帧最多一次提交（保证进展） |
| `streamer_max_loaded_cap` | `max_loaded_chunks` 小于完整邻域时的 desired 限量与峰值 |
| `streamer_stale_inflight_cache` | 目标移出区域/过期完成只进 LRU 不提交；返回时复用缓存 |

最近一次验证（更新后的 9×9 `h01_region.json`，含 lab/cottage/rival_cottage/pond/bridge/arch/3 signs）：**12 组全部通过，22,733 项检查，0 失败，约 1.9 s**。初次实现后新增的 `planner_shore_wall_corner_avg` 与全块暴力几何对照，是为了捕获“误用逐顶点高度而非四单元平均”的岸线 land 判定缺陷而加入的回归保障。

## 8. 已知边界与排错

- **不生成几何/碰撞**：规划器只产出数据；水面平面、地形 ArrayMesh、树/花/石/标牌/建筑/桥 Mesh 与所有碰撞、t7 的可见构建、LOD、阴影等均不在 t6。
- **预算最小值 2**：`max_meshes_per_chunk < 2` 会被 `validate_region` 拒绝，即使该区域实际全是陆地。这是契约的硬边界，不是测试放宽项。
- **configure 前置条件**：先设置 `chunk_factory`（或 options 提供）再 configure；必须在树内才能 `start_streaming`；target 失效时 configure 被拒绝，运行中 target 被释放时 `_compute_center_chunk` 回退上次中心但不会崩溃。
- **桥豁免只在规划器**：t7 不要再建岸线碰撞或试图二次豁免；若桥未见效，检查 bridge 的 `size`/`yaw_degrees`、墙中心是否在矩形内（中心判定，零 margin）、桥是否真的在 region 的 `landmarks` 里（跨界桥也需在 region 列表中）。
- **结构透传不吞字段**：不要把未知 kind 当错误丢弃；未知非 sign 项必须有非负整数 `mesh_cost`。`pond` 预算 0；建筑缺省尺寸由 planner 回填。
- **worker 清理**：避免绕过 `stop_streaming()` 直接 `free` streamer；正常 `queue_free`/离开树会等待并清理 pending。无头测试结束用 `quit()`。
- **性能量级**：每块 289 顶点 + 512 三角形着色/法线 + 至多 16 次抽样尝试（树/石/花有次数上限），工作线程闭包很轻；`stop_streaming()` 的等待与 `get_stats()` 统计开销可忽略。
