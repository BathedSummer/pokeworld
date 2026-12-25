# 阶段二分区块世界系统

> 状态：实现与验收进行中。本文件是集成层说明；最终实测数字在验收完成后回填。
> 详细接口与数据字段以 `docs/stage2-contract.md` 为准。

## 1. 目标与边界

阶段二把世界拆成可独立生成、独立释放的小区块，避免一次构建整张地图造成卡顿和内存峰值。

- **区块尺寸**：32 m × 32 m；高度场采样步长 2 m，每块 17 × 17 个顶点、16 × 16 个四边形（512 三角形）。
- **区域布局**：H01 试验岛为 9 × 9 个区块，覆盖 288 m × 288 m；外圈是海，玩家活动范围是内部 7 × 7 的陆地区域。
- **并发上限**：加载半径 2，任何时刻最多 5 × 5 = 25 个活动区块。
- **预算**：每块网格数硬上限 192（含建筑/桥/地标，默认区块 132 的旧上限已上调以容纳 3D 建筑）；每帧最多提交 1 个区块且主线程提交预算 3 ms；后台规划最多 4 个在途任务。
- **连续路线**：H01 不是空白岛，主路径依次连接小田卷研究所 → 池塘 → 森林 → 101 号道路；地形包含坡地、台地、悬崖、河流、桥与海岸；详见 `docs/stage2-route-requirements.md`。
- **隔离 M1**：`res://scenes/main.tscn` 仍是 M1 未白镇的默认主场景，阶段二入口为 `res://scenes/stage2/stage2.tscn`；M1 的既有冒烟测试仍须通过。

## 2. 分层

```text
WorldStreamer (Node3D，主线程生命周期与提交预算)
  ├─ ChunkMath (纯函数：坐标、索引、确定性哈希、邻域查询)
  ├─ ChunkPlanner (纯数据：高度/法线/顶点色/装饰/碰撞规划)
  │    └─ WorkerThreadPool 后台执行；不访问场景树
  └─ ChunkVisualBuilder (主线程：把 plan 转 Node3D/ArrayMesh/碰撞/装饰)
```

区域数据在 `data/world/h01_region.json`，只保存生成参数与逻辑地标，不保存网格或节点，因此可由 GDScript 和 Python 各自消费。

## 3. 流式加载生命周期

1. `start_streaming()` 读取目标点所在区块，立即同步提交中心块，保证首帧有可站立地面。
2. 每帧根据玩家当前位置计算所需区块集合：中心块 (cx, cz) 的 Chebyshev 距离 ≤ `load_radius` 且在区域边界内的区块，数量裁剪到 `max_loaded_chunks`。
3. 缺少的区块先查 LRU 计划缓存；命中则秒复用并计 `cache_hits`，未命中则提交后台规划并计 `cache_misses`。
4. 后台结果回到主线程队列；主线程在每帧 `max_commits_per_frame` 和 `process_budget_ms` 预算内构建视觉节点并挂载。
5. 离开目标集合的区块立即从场景树移除并释放节点及独占网格资源，计划进入容量 64 的 LRU 缓存。
6. `stop_streaming()` 停止接收新任务并等待在途任务结束后清理队列；`is_idle()` 用于测试与退出保护。

## 4. 接缝与地形一致性

地形高度是世界坐标的确定性函数 `height = f(world_x, world_z)`；区块顶点只保存局部坐标 `(lx, world_height, lz)`，根节点平移到 `world_origin`。相邻区块共享边界顶点时使用相同世界坐标和函数值；法线用全区域高度场中心差分求得，所以边界两侧法线一致，不依赖各自区块内部顶点。

高度颜色分区：沙滩/浅岸、低地草甸、高地草坡、陡坡岩石、道路暖沙色；顶点色直接写入 `ArrayMesh`，不引入外部贴图依赖。

## 5. 碰撞与海岸

- 地形碰撞：每块用 `ConcavePolygonShape3D` 由同一三角形数据生成，保证视觉与物理一致。
- 入水阻挡：对高度低于 `sea_level + 0.02` 的水域不生成可站立陆地；对陆地与水域交界的 2 m 单元边生成不可见的岸线碰撞盒，玩家可走到水边但不能进入深水。
- 区块根节点 `Chunk_cx_cz`，其位移即 `world_origin`；碰撞体是块的子节点，随块一起加载/卸载。

## 6. 装饰与每块预算

装饰点由确定性哈希按世界坐标生成，同一坐标重复生成结果一致；放置时排除水域、陡坡、道路和出生/标牌保护半径。

| 装饰 | 单块上限 | 单个 Mesh 数（约） | 说明 |
| --- | ---: | ---: | --- |
| 树 | 12 | 12 | 复用 `scripts/common/world/tree_builder.gd`；森林区优先填满 |
| 岩石 | 4 | 2 | 低面数岩石 |
| 花丛 | 1 | 22 | 复用 `scripts/common/world/flower_patch_builder.gd` |
| 标牌 | 仅地标所在块 | ~6 | 中文地面标牌 |
| 建筑/桥/拱门 | 地标所在块 | 按 `mesh_cost` 计 | 复用 `CottageBuilder` 或同风格；全部计入硬预算 |
| 地形 | 1 | 1 | ArrayMesh |
| 水面 | ≤1 | 1 | 仅块内低洼处生成 |

**总 Mesh 数不超过 132**。达到预算时只跳过装饰，不裁地形、水面或碰撞；实际 Mesh 数写入区块根节点 meta，验收时递归统计核对。

## 7. 公开入口

阶段二入口场景根节点脚本 `scripts/world/stage2_main.gd` 提供：

- `get_streamer() -> Node3D`
- `get_player() -> CharacterBody3D`
- `get_spawn_position() -> Vector3`
- `respawn_player()`

HUD 实时显示：当前区块坐标、已加载区块数/25、后台任务数、缓存命中数；区域标题为「H01 西南原野 · 阶段二连续地形试验段」，操作与 M1 一致：WASD/方向键移动、Shift 奔跑。

## 8. 验证入口（占位，待回填实测）

```powershell
$godot = 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe'
& $godot --path 'D:\Code\pokemworld' res://scenes/stage2/stage2.tscn
& $godot --headless --path 'D:\Code\pokemworld' res://tests/stage2_core_smoke.tscn
& $godot --headless --path 'D:\Code\pokemworld' res://tests/stage2_acceptance.tscn
& $godot --headless --path 'D:\Code\pokemworld' res://tests/m1_smoke.tscn
& $godot --headless --path 'D:\Code\pokemworld' res://tests/littleroot_smoke.tscn
& $godot --headless --path 'D:\Code\pokemworld' res://tests/world_tools_smoke.tscn
```

验收通过后在此记录各自实测通过数与关键性能数字。
