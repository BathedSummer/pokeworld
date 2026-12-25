# G1 验收汇总（Phase 1 · PC 单地图 2.5D 原型）— v3.1.0

- 日期：2026-12-25（Asia/Shanghai）
- 依据：`docs/project-plan-v3.md` §9.3「G1 验收」6 条
- 分项 QA 记录：[g1-importer.md](g1-importer.md)（Java 导入器）、[g1-world-convert.md](g1-world-convert.md)（GFModel → glTF 转换）、[g1-client-world.md](g1-client-world.md)（Godot 2.5D 世界与转场）
- 环境：Windows；Godot 4.8.stable（headless）；JBR 25 `javac --release 17`；uv / Python 3.14.11；真实 ROM `D:\Pokemon.onl\精灵宝可梦：究极之日.cci`（只读，不入库）。

## 结论总表

| # | G1 验收项（规划原文） | 结果 | 证据 |
|---|---|---|---|
| 1 | 任意一台没有 keys 的电脑，用同一 CCI 和导入器能生成相同缓存统计 | ✅ 本机可复现（跨机未测） | 导入器无 ROM 单测 74/74（合成字节，不读 CCI、不需要 keys）；真实 CCI 集成 76/76（本机 CCI `NoCrypto=true`，不依赖 keys）；`wc_convert` 两次运行产物 SHA-256 逐文件一致（见 §1） |
| 2 | 一张 USUM 地图稳定转换并加载；报告含面数/贴图数/坐标范围/耗时 | ✅ | `area_3070`：412 面 / 437 顶点 / 2 mesh / 3 材质 / 4 贴图 / 范围 `[-31.453,0,-32.562]..[31.453,44.375,32.562]` / `timings.totalMs=1315.7`；`wc_verify` ok；Godot 真实缓存冒烟 17/17（见 §2） |
| 3 | 玩家连续行走 1 分钟以上，不穿地、不卡边界；高低差和相机遮挡正常 | ✅（真实图 60 s 行走 + 占位图高低差/遮挡） | 真实缓存 60 s 行走：`min_y=2.500`（spawn 2.55）、`resets=0`、`max_abs_x=26.57 ≤ 31.45`、`max_abs_z=29.97 ≤ 32.56`、`on_floor=true`、`warnings=0`；占位图 world smoke 54/54：坡道、0.25 m 台阶、水域阻挡、遮挡透明 alpha 0.25、相机拉近 2.419（见 §3） |
| 4 | 双图预加载切换不黑屏（或 ≤ 1 秒转场）；切换后位置正确 | ✅（占位双图，规划允许） | transition smoke 54/54：总时长 0.720 s（44 帧 = 0.733 s）、遮罩峰值 alpha 0.45（上限 0.6）、换图在 0.30 s / 帧 18、到达点正确、往返成功、0 次 `change_scene`（见 §4） |
| 5 | 删除缓存后，能从真实入口重新导入；错误信息可读 | ✅ | 删 `area_3070` 后 `wc_verify` exit 2 + 可读中文错误；`wc_convert` 从 CCI 重建 exit 0；`wc_verify` 再次 ok（见 §5） |
| 6 | 形成第一份性能读数（PC 1080p/60fps 是否达标，否则记录偏差） | ⚠️ 有 headless 读数；1080p/60fps **未实测** | 读数见 §6；偏差：仅 headless（无渲染管线/GPU 帧时间），不能宣称 1080p/60fps 达标 |

## 1. 可复现性（验收项 1）

- 导入器 `java/importer/build.ps1 -Task test`：无 ROM 环境 **74 通过 / 0 失败**（合成字节单测，不读 CCI）；带 `POKEWORLD_USUM_CCI` 时 **76 通过 / 0 失败**（+2 条只读集成，`CciIntegrationTest`）。
- `inventory`：747 文件 / 333 GARC / 产品码 `CTR-P-A2AA` / Title ID `00040000001B5000` / `NoCrypto=true`。
- `wc_convert` 两次独立运行（输出到两个不同目录）产物哈希完全一致：
  - `scene.glb` SHA-256 `A449E0072FB8…`（两次相同）、`meta.json`、`walkable.json`、4 张 `textures/*.png` 全部一致
  - 统计 equal：三角面 412 / 顶点 437 / 贴图 4 / spawn `(0.047119, 2.55, -0.061714)` / bounds 相同
  - 耗时：run1 1335.5 ms，run2 1284.3 ms
- ⚠️ 跨机复现**未验证**（只有这一台机器）；`NoCrypto=true` 的 CCI 不依赖 keys 这一点由 NCCH flags 的直接解析结果保证（`0000000001030004`，flush 后无加密层）。

## 2. 真实地图转换与加载（验收项 2）

产物目录 `C:\Users\1\AppData\Roaming\Godot\app_userdata\pokeworld\usum\maps\area_3070\`：

- 入口：`a/0/8/2` GARC 槽位 3070（BG 容器 8 part：4 贴图包 + shader 包 + 3 GFModel）
- `scene.glb` 31,628 B；贴图 4 张（128/128/128/32 px）；`meta.json`、`walkable.json`、`conversion-report.json`（含 `timings.totalMs`）；不写 `collision.json`（Godot 侧 trimesh 回退）
- 面/顶点/mesh/材质/贴图：412 / 437 / 2 / 3 / 4
- 坐标范围（米）：min `[-31.453, 0, -32.562]` max `[31.453, 44.375, 32.562]`；spawn `(0.047, 2.55, -0.0617)`（几何采样自由地面，见 report `spawnSource`）
- `wc_verify.py`：`ok:true`、`jsonChunk=valid`、`accessorBounds=ok`、`reportConsistency=ok`、`loaderCompat=ok`、`collisionMode=trimesh`
- Godot 真实缓存联调 `gdscript/tests/usum_cache_smoke.tscn`（17 项断言全过，stderr 干净）：
  - `real_cache_map_loaded`、`real_cache_source_is_cache`（`source=cache`）、`real_cache_display_name_from_meta`、`real_cache_spawn_from_meta`
  - `real_cache_mesh_nodes`（2）、`real_cache_trimesh_colliders`（2 body，`collision_layer=3`、`mask=0`）
  - `real_cache_camera_and_occlusion_setup`、`real_cache_player_grounded`（`dy=0.127`）
  - `real_cache_player_stays_near_spawn`、`real_cache_no_fall_reset`、`real_cache_warnings_empty`、`real_cache_no_collision_warning`
  - 60 s 行走 5 项（见 §3）

## 3. 真实地图 60 秒行走 + 边界（验收项 3）

`usum_cache_smoke.gd::_test_walk_60s`：4 个直向各 12 s（一直顶到边缘）+ 对角轮转 12 s = 60 s，每帧 `step_all(1/60)` + `await physics_frame`：

```
PASS cache_walk_60s_no_fall :: min_y=2.500 spawn_y=2.550
PASS cache_walk_60s_no_spawn_reset :: resets=0
PASS cache_walk_60s_within_map_bounds :: max_abs_x=26.57 max_abs_z=29.97 limit_x=31.45 limit_z=32.56
PASS cache_walk_60s_on_floor :: feet=(0.372209, 2.6796, -0.3825)
PASS cache_walk_60s_warnings_empty :: warnings=0
INFO walk seconds=60 min_y=2.500 resets=0 max_abs_x=26.57 max_abs_z=29.97 limit_x=31.45 limit_z=32.56
```

- 转向前进：`usum_player.gd` 的朝向插值由 `Vector3.slerp()` 改为归一化叉积轴 `rotated()`（Godot 4.8 `Vector3.slerp` 在近 90° 转向时把未归一化叉积传给 `Basis.set_axis_angle` 刷 `axis must be normalized` 错误）；修复后 48 s 四向边缘探针 stderr 干净、数值同上。
- 高低差与相机遮挡（占位图 `placeholder_a`，world smoke 54/54）：坡道上平台 `(-4.5,1.001,-7.566)`、0.25 m 台阶 `(3,0.251,0.087)`、水域阻挡、越界阻挡、遮挡透明 `alpha=0.250`、遮挡后碰撞仍启用、相机拉近 `distance=2.419`、离开后恢复 `alpha=1.000`、相机不穿建筑。
- ⚠️ 真实图 `area_3070` 的可行走地面集中在 y≈2.5–2.68 的平地（44.375 m 高差来自建筑/背板网格），本图内**没有**验证坡道/台阶；高低差能力以占位图冒烟为准。

## 4. 双图预加载与短转场（验收项 4）

`usum_transition_smoke.tscn` 54/54（占位 `placeholder_a ↔ placeholder_b`，规划允许先以两个入口验证机制）：

```
PASS transition_timing_0_5_to_1s :: total=0.720s fade_out=0.30 hold=0.02 fade_in=0.40 swap_at=0.30
PASS transition_alpha_limit_not_black :: peak=0.45 limit=0.60
PASS transition_duration_0_5_to_1s :: frames=44 elapsed=0.733s
PASS transition_swap_once_midway :: swap_frame=18 of 44
PASS arrival_map_is_placeholder_b / arrival_spawn_point_is_correct :: feet=(-9.0,0.0,0.0) reason=entrance
PASS return_transition_completes_within_budget :: frames=44 elapsed=0.733s max_alpha=0.450
PASS return_arrival_spawn_a :: map=placeholder_a feet=(9.0,0.0,0.0)
PASS no_change_scene_world_kept
```

- 不黑屏：遮罩为 `ColorRect`，颜色 `(0.05,0.07,0.12)`、峰值 alpha 0.45（硬上限 0.6），转场中 0 帧全黑。
- 预加载状态机 IDLE→LOADING→READY/FAILED、离开半径取消、未知目标失败不崩溃、到达后 2 帧防回弹、旧图 `queue_free()`。
- ⚠️ 真实 `area_3070` 的邻居 `entrances` 尚未解码（`meta.json` 中 `neighbors/entrances` 为空）；真实双图切换要等区域表解析（G1 之后）。当前双图机制在两张占位图上通过。

## 5. 删缓存重建与可读错误（验收项 5）

```
1) 移除 user://usum/maps/area_3070 → 目录改名 area_3070.bak
2) uv run python python/usum/wc_verify.py "<cache>/area_3070"
   → exit 2，stderr/stdout: wc_verify: 缓存不完整或不存在：…（先运行 wc_convert 重新生成）
3) $env:POKEWORLD_USUM_CCI='D:\Pokemon.onl\精灵宝可梦：究极之日.cci';
   uv run python python/usum/wc_convert.py --garc a/0/8/2 --slot 3070 --map-id area_3070
   → exit 0，写出缓存
4) uv run python python/usum/wc_verify.py "<cache>/area_3070"
   → ok:true（glbBytes 31628 / triangles 412 / textures 4 / timings.totalMs 1315.7）
```

- `wc_verify` 的 `__main__`：缺参数 → 用法 + exit 2；缺文件 → 中文可读错误 + exit 2；校验失败（`AssertionError`）→ `wc_verify: 校验失败：…` + exit 1。
- Godot 侧缓存缺失：`load_map` 回退 `placeholder_a` 并记 warning（文案 `map cache missing for '<id>'; falling back to placeholder 'placeholder_a'`），未知预加载 → `PRELOAD_FAILED` + warning，不崩溃（world smoke / transition smoke 各自覆盖）。

## 6. 性能读数（验收项 6，PC 1080p/60fps 未实测）

| 指标 | 读数 | 来源 |
|---|---|---|
| 导入器 `inventory`（冷，含 JVM 启动） | 263 ms（open 4 ms，inventory 184 ms） | g1-importer.md |
| 导入器单测（带 CCI 集成） | 2.3 s（构建约 1.1 s） | g1-importer.md |
| `wc_convert`（area_3070） | 1284–1336 ms（`timings.totalMs`） | §1 |
| `wc_verify`（area_3070） | ok，结构/贴图/报告一致 | §2 |
| 占位地图首次装载（headless，含测试侧实例化） | `boot_usec≈20 900–37 215 µs`（最近一次 37.2 ms） | g1-client-world.md §7 / world smoke INFO |
| 占位地图重载 | `placeholder_reload_usec=7354 µs`（≈7.4 ms） | world smoke |
| world smoke 全程 | 629 physics frames（≈10.5 s 墙钟，含断言等待，不含渲染） | world smoke |
| 转场 | 44 物理帧 ≈ 0.733 s / 次；`swap_frame=18`；0 次 `change_scene` | transition smoke |
| 占位地图节点数 | 28 | world smoke INFO |

⚠️ **偏差记录**：以上全部是 headless 读数（服务器/无渲染）。**PC 1080p/60fps 尚未实测**——没有窗口化运行时的 GPU 帧时间、draw call、真实着色器编译数据；不能对外宣称「1080p/60fps 达标」。下一步在带显示器会话执行 `godot_run_project` 用游戏内 FPS/帧时间采样，或导出后实测；在此之前性能结论记为「未验证」。

## 7. 复现命令一览

```powershell
# 导入器（Java，JBR 25）
cd D:\Code\pokeworld\java\importer
pwsh ./build.ps1 -Task build
pwsh ./build.ps1 -Task test          # 74/74（无 ROM）
$env:POKEWORLD_USUM_CCI='D:\Pokemon.onl\精灵宝可梦：究极之日.cci'
pwsh ./build.ps1 -Task test          # 76/76
pwsh ./build.ps1 -Task inventory -OutFile "$env:TEMP\g1-inventory.json"

# 世界转换 + 校验（Python，uv）
cd D:\Code\pokeworld
$env:PYTHONUTF8='1'
uv run python python/usum/wc_convert.py --garc a/0/8/2 --slot 3070 --map-id area_3070
uv run python python/usum/wc_verify.py "$env:APPDATA\Godot\app_userdata\pokeworld\usum\maps\area_3070"

# Godot 冒烟（经 godot_* 工具，禁止 shell 直跑）
godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/usum_world_smoke.tscn", timeout_ms=300000)       # 54/54
godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/usum_transition_smoke.tscn", timeout_ms=300000)  # 54/54
godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/usum_cache_smoke.tscn", timeout_ms=300000)       # 17/17（需要真实缓存，缺失则 SKIP exit 0）
```

## 8. 已知限制 / 未完成项（不阻塞 G1 出口门，转入后续阶段）

- `meta.json` 的 `neighbors/entrances/npc/trigger` 为空（区域表未解码）；真实双图切换 / NPC / 触发点目前只在占位图生效。
- 未做骨骼/蒙皮（PC/CM 模型只导出静态网格）；材质颜色常量、UV 变换、贴图过滤寻址未写入 glTF。
- 水面/阻挡为 XZ 包围矩形 + 玩家脚底中心点采样（5 点），`water/blocked` 目前为空。
- 遮挡只有透明 + 相机拉近，无 cutaway/dither；无自由镜头旋转。
- 无真实渲染下的 1080p/60fps 读数（见 §6 偏差）。
- 跨机可复现未实测（见 §1）。
- `usum_cache_smoke` 依赖本机 `user://usum/maps/area_3070/`，干净检出上自动 SKIP。

## 9. 禁止提交检查

- 工作树无 `*.cci/*.keys/*.bch/*.bflim/*.png(贴图提取物)` 入库（`git status --short` 与 `git ls-files` 复核；`out/`、`user://` 缓存均在 `.gitignore` 之外本机）。
- 仓库存量：仅代码、文档、协议、场景文本；转换产物全部在本机用户目录。
