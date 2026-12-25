# G1 Client-World — 2.5D 世界入口 + 双图预加载/短转场（QA 记录）

归属：Client-World（G1-3 / G1-4）。QA 可直接复用两条冒烟测试。
范围：`gdscript/usum/`、`scenes/usum/`、`gdscript/tests/usum_world_smoke.*`、`gdscript/tests/usum_transition_smoke.*`、本文件。
未改动：`scripts/world/`、`scripts/common/`、`scripts/stage2/`（legacy 冻结）、`project.godot`、`addons/`、`data/usum/`、`gdscript/net|battle|ui/`、`scenes/ui/`。

## 1. 交付文件

| 文件 | 职责 |
|---|---|
| `scenes/usum/usum_test.tscn` | 2.5D 测试入口（单根节点 `UsumTestWorld` + `gdscript/usum/usum_world.gd`），全部内容运行时由脚本程序化构建 |
| `gdscript/usum/usum_world.gd` | 根管理：舞台/相机/玩家/NPC/触发点/UI 组装，地图加载与切换，双图预加载状态机，转场编排，失败复位，测试钩子 |
| `gdscript/usum/usum_camera.gd` | 固定俯视透视相机：yaw/pitch/FOV 常量、FOV 缩放、平滑跟随、`Camera3D` 球形遮挡扫掠 + 拉近、转场 FOV 推移 |
| `gdscript/usum/usum_player.gd` | `CharacterBody3D` 胶囊占位；WASD/方向键 + 手柄左摇杆（相对相机）、八方向归一化；坡度/台阶；水域与边界阻挡（用 `test_move` 预判，不穿水）；掉落复位 |
| `gdscript/usum/usum_map_loader.gd` | `user://usum/maps/<mapId>/` 缓存读取（`scene.glb`/`scene.gltf` + `meta.json` + `collision.json` + `walkable.json`），分步 `advance()`；缺失回退占位地图并记 warning |
| `gdscript/usum/usum_placeholder_maps.gd` | 两张内置占位地图 `placeholder_a` / `placeholder_b` 的 descriptor 与程序化几何（地面、坡道、平台、台阶、建筑、水域、连接点、NPC、触发点） |
| `gdscript/usum/usum_transition.gd` | 短转场曲线（总 0.72 s）、非黑屏遮罩（峰值 alpha 0.45）、FOV 推移曲线 |
| `gdscript/usum/usum_occlusion.gd` | 相机→玩家球形扫掠命中遮挡物时临时透明（alpha 0.25），碰撞保持启用；离开后恢复 |
| `gdscript/tests/usum_world_smoke.tscn|.gd` | G1-3 冒烟（54 项断言） |
| `gdscript/tests/usum_transition_smoke.tscn|.gd` | G1-4 冒烟（54 项断言） |
| `gdscript/tests/usum_cache_smoke.tscn|.gd` | 真实缓存联调 + 60 s 行走冒烟（17 项断言；无缓存时 SKIP） |

## 2. 关键常量（脚本常量，测试断言）

### 相机（`gdscript/usum/usum_camera.gd`）
- `CAMERA_YAW_DEG = 45.0`，`CAMERA_PITCH_DEG = 40.0`，`CAMERA_FOV_DEG = 30.0`（透视，`PROJECTION_PERSPECTIVE`）
- 缩放：**FOV 范围 24–40°**（`CAMERA_FOV_MIN_DEG = 24.0` / `CAMERA_FOV_MAX_DEG = 40.0`，步进 2°/格，滚轮或 `zoom_in()/zoom_out()`，`reset_zoom()` 回 30°）
- 距离 `CAMERA_DISTANCE = 9.0`，注视点高度 `CAMERA_TARGET_HEIGHT = 0.35`，跟随速度 `CAMERA_FOLLOW_SPEED = 8.0`（指数平滑）
- 无自由旋转/旋转输入；朝向固定（从玩家指向 `yaw=45°, pitch=40°` 的固定偏航/俯仰）
- 遮挡：相机从注视点向期望机位做射线检测（`OCCLUDER_LAYER_MASK = 2`，建筑在层 2/3），命中时相机沿视线拉近（`CAMERA_COLLISION_MARGIN = 0.35`，最近 `CAMERA_MIN_DISTANCE = 1.5` m）；`usum_occlusion.gd` 同时从聚焦点向期望机位做射线（层 2），把命中的最近遮挡物临时透明（alpha 0.25，碰撞体保持启用；`BaseMaterial3D` 走逐 surface 复制材质 + override，其他材质回退 `GeometryInstance3D` 透明；离开后 alpha 恢复 1.0、override 清空）

### 玩家（`gdscript/usum/usum_player.gd`）
- 胶囊：`PLAYER_RADIUS = 0.35`、`PLAYER_HEIGHT = 1.4`（`CapsuleShape3D`），`CharacterBody3D`，`collision_layer = 4`、`collision_mask = 3`
- 速度：`WALK_SPEED = 4.0` m/s，`SPRINT_SPEED = 6.0` m/s；输入死区 0.15（键盘/动作）、摇杆死区 0.25（设备 0 左摇杆，运行时 `Input.get_joy_axis` 读取）
- 使用 `project.godot` 已有动作 `move_left/move_right/move_up/move_down/sprint`（只读，不改 `project.godot`）
- 坡度：`FLOOR_MAX_ANGLE_DEG = 46.0`（`floor_max_angle`），`FLOOR_SNAP_LENGTH = 0.35`
- 台阶：`STEP_MAX_HEIGHT = 0.3`，自定义向上台阶探测（`test_move` 抬升 → 前进 → 落下），坡面（法线 y>0.5）交给 `move_and_slide`
- 重力 20.0；不做跳跃/攀爬/游泳；内置 ±30 m 安全边界
- 水域/越界：世界把 `blocking_filter`（`is_blocked_position`：`bounds` 外 / `water` / `blocked` 矩形，按脚底中心点判定）装到玩家；`move_and_slide` 后若脚底落入阻挡区则回退该步，并依次尝试只沿 X、只沿 Z 位移以贴边滑动，仍阻挡则整步取消（不穿入水域/越界）
- 掉落复位：脚底 `y < -5`（`FALL_RESET_Y`）或出界过远由世界复位到当前出生点（`reset_player_to_spawn()`，保留 spawn_reason）
- 八方向归一化：对角线速度与直线一致（4.0，不出现 5.66）
- 朝向插值：不用 `Vector3.slerp()`（Godot 4.8 在近 90° 转向时把未归一化叉积传给 `Basis.set_axis_angle`，刷 `axis must be normalized` 错误），改为 `_facing.rotated(cross.normalized(), _facing.angle_to(face_dir) * clampf(TURN_SPEED * delta, 0, 1)).normalized()`；面朝方向始终是单位向量

### 转场 / 预加载（`gdscript/usum/usum_transition.gd`、`gdscript/usum/usum_world.gd`）
- 总时长 `TOTAL_TIME = 0.72 s`（`FADE_OUT_TIME 0.30` + `HOLD_TIME 0.02` + `FADE_IN_TIME 0.40`，`SWAP_AT = 0.30 s` 时换图），满足 0.5–1 s
- 遮罩：`CanvasLayer` 层 20（HUD 层 10）上的全屏 `ColorRect`，颜色 `(0.05,0.07,0.12)`，**峰值 alpha 0.45**（硬上限 `ALPHA_LIMIT = 0.6`），空闲时隐藏——不黑屏，转场中仍可看到场景与镜头
- 镜头推移：`FOV_PUSH_DEG = 4.0`（转场中 FOV 向 +4° 推近再回 30°，转场中最小 FOV 26°）
- 预加载状态机（`preload_state`）：`PRELOAD_IDLE 0` → `PRELOAD_LOADING 1` → `PRELOAD_READY 2`（或 `PRELOAD_FAILED 3`）；信号 `preload_state_changed(state)`
- 连接点：`DEFAULT_ENTER_RADIUS = 0.8` m，`DEFAULT_PRELOAD_RADIUS = 3.0` m
- 流程：站在连接点 `preload_radius` 内 → 后台分步加载邻图（`PRELOAD_STEPS_PER_FRAME = 1`，暂存节点不挂树）；离开半径 → 取消；在 `enter_radius` 内且邻图 READY → 开始转场 → `SWAP_AT` 时把旧图摘树 `queue_free()`、新图挂上，玩家放到入口的 `target_spawn`（无则用邻图 `spawn`）→ 转场结束解锁输入、清预加载状态
- 到达后 `ENTRANCE_GUARD_FRAMES = 2` 帧内不触发入口判定（防止到达点落在反向连接点半径内来回弹）
- 同图内**不调用 `change_scene`**（`get_tree().current_scene` 始终是同一个世界实例）

## 3. 操作（实机）

- 移动：WASD / 方向键 / 手柄左摇杆（相对相机方向）；`sprint` 动作冲刺
- 缩放：鼠标滚轮（FOV 24–40°）
- 交互：`E` / `Enter`（或手柄 A）与 NPC 对话（`NPC_INTERACT_RANGE = 2.2` m 内）；触发点自动出占位对话（`DIALOGUE_SHOW_TIME = 4.0` s 自动消失，`Esc` 关闭）；`simulate_action("interact"|"dismiss"|"cancel")` 为测试入口
- 连接点：占位地图 A 东侧 `(12.5,0,0)` ↔ 占位地图 B 西侧 `(-12.5,0,0)`；到达点 A `(9,0,0)` / B `(-9,0,0)`

## 4. 缓存契约（供 World-Convert / 联调）

目录 `user://usum/maps/<mapId>/`（Windows：`%APPDATA%\Godot\app_userdata\pokeworld\usum\maps\<mapId>\`）：

- `scene.glb` 或 `scene.gltf`：必需；`GLTFDocument.append_from_file()` + `generate_scene()` 加载（失败时回退 `ResourceLoader.load()` → 仍是 `PackedScene` 则实例化）
- `meta.json`（可选；缺失时显示名回落为 mapId 并记 warning，**显示名不硬编码**）：
  - `displayName`（或 `display_name` / `name`）；`spawn`（`[x,y,z]` 或 `{x,y,z}`，别名 `playerSpawn`）
  - `neighbors`: `["id", ...]` 或 `[{mapId}]`
  - `entrances`: `[{ id?, targetMapId, position:[x,y,z], enterRadius?, preloadRadius?, targetSpawn?:[x,y,z], label? }]`
  - `npc`: `{ name, position, dialogue }`；`trigger`: `{ position, radius, text }`
  - `mapId`（可选，缺省用请求的目录名）
- `collision.json`（可选）：`{ "boxes": [{ "center":[x,y,z], "size":[x,y,z], "rotation"? }] }`；也接受 `colliders` 数组或裸数组，`position`+`extents|halfExtents` 别名；无碰撞文件时对网格生成 trimesh（≤60k 三角形）。碰撞盒生成 3 个碰撞体：层 1 地形、层 2 遮挡、层 3 实体遮挡
- `walkable.json`（可选）：`{ "bounds": rect, "water": [rect...], "blocked": [rect...] }`；rect 为 `[x,z,w,h]` 或 `{x,z,width,height}`（别名 `waterRects`/`blockedRects`/`obstacles`）。`bounds` 存在时启用越界阻挡；`water`/`blocked` 在世界层做点判定预阻挡（`is_blocked_position(feet)`）
- 发现逻辑：`MapLoader.discover_primary_map()` 优先读 `user://usum/manifest.json` 的 `maps[0].mapId`（若有缓存），否则 `placeholder_a`；`start_map_id` 可显式覆盖
- 缺失缓存：`load_map('<id>')` 回退到 `placeholder_a` 并记 warning（`map cache missing for '<id>'; falling back to placeholder 'placeholder_a'`）；不存在的预加载请求 → `PRELOAD_FAILED` + warning，不崩溃
- 缓存地图的 `source` 字段：`cache` / `cache_no_meta` / `placeholder`

## 5. 测试钩子（headless 可验证）

`usum_world.gd`：
- 导出属性（建议在 `add_child` 前设置）：`start_map_id`（空=自动发现）、`control_mode`（`"physics"` 默认 / `"test_step"` 手动步进）、`auto_trigger_enabled`、`auto_interact_enabled`
- 手动步进（`control_mode = "test_step"` 时用）：`step_all(delta)`（= 掉出检查 + 入口逻辑 + 预加载 + 转场）、`step_entrance_logic(delta)`、`step_preload()`（每调用推进 1 步 loader）、`complete_preload_sync()`（同步推进预加载到 READY）、`step_transition(delta)`；玩家/相机/遮挡在该模式下仍各自走 `_physics_process`（需 `await get_tree().physics_frame` 驱动或直接调 `_physics_process`）
- 查询：`get_map_id()`、`get_display_name()`、`get_descriptor()`、`get_map_root()`、`get_current_spawn()`、`get_spawn_reason()`、`get_player_feet()`、`get_preload_state()`、`get_preload_map_id()`、`get_staged_map_id()`、`has_staged_map()`、`is_preload_ready_for(id)`、`get_preload_state_history()`、`is_transitioning()`、`is_player_locked()`、`is_blocked_position(feet)`、`get_warnings()`、`get_last_load_warning()`、`get_map_label_text()`、`get_status_text()`、`get_map_node_count()`、`get_hud_layer()`、`get_map_label`/相机/玩家节点
- 调用：`request_preload(map_id)`、`cancel_preload()`、`load_map(map_id, spawn_override=null, reason="entry")`、`reset_player_to_spawn()`、`debug_teleport_player(feet, snap_camera=true)`、`debug_move_player_instant(offset)`、`try_interact()`、`simulate_action(action_name)`、`hide_dialogue()`
- 信号：`map_changed(map_id, display_name)`、`map_load_warning(map_id, msg)`、`preload_state_changed(state)`、`transition_started(from, to)`、`transition_finished(map_id)`、`dialogue_shown(text)`
- `usum_camera.gd`（挂在 `Camera3D` 上）：`setup(player_target)`、`snap_to_target()`、`get_focus_point()`、`is_tracking()`、`get_desired_camera_position()`、`get_desired_camera_offset()`、`get_move_basis()`（相机相对移动基）、`is_valid_fov()`、`set_zoom_fov(fov)`、`zoom_in()/zoom_out()/reset_zoom()`；属性 `fov`、`zoom_fov_deg`、`transition_push`（带 setter，立即刷新实际 FOV）、`current_distance`（遮挡拉近后的当前距离）、`follow_speed`；常量见 §2
- `usum_player.gd`（挂在 `CharacterBody3D` 上）：`set_feet_position(feet)`、`get_feet_position()`、`get_facing_direction()`、`compute_direction(screen)`、`read_move_direction()`、`is_sprinting()`、`set_test_world_input(dir, sprint=false)`、`set_test_screen_input(screen, sprint=false)`、`clear_test_input()`；属性 `test_input_enabled`、`test_input_world`、`test_input_screen`、`test_sprint`、`input_locked`、`blocking_filter`、`last_move_direction`、`velocity`、`is_on_floor()`
- `usum_transition.gd`（`CanvasLayer`，层 20）：`start(swap_callback)`、`advance(delta)`（返回是否结束）、`cancel()`、`is_active()`、`is_swap_done()`、`get_progress()`、`get_overlay_alpha()`、`is_overlay_visible()`、`compute_alpha(t)`、`compute_push(t)`；属性 `active`、`local_time`、`completed_count`、`peak_alpha_reached`、`camera`

## 6. 运行（必须经 godot_* 工具，禁止 shell 直跑 godot）

```
godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/usum_world_smoke.tscn", timeout_ms=180000)
godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/usum_transition_smoke.tscn", timeout_ms=180000)
godot_run_headless(project_path="D:\\Code\\pokeworld", scene="gdscript/tests/usum_cache_smoke.tscn", timeout_ms=300000)
```

### 结果（2026-12-25，Godot 4.8.stable，headless D3D12 工程配置）

- `usum_world_smoke`：**SUMMARY pass=54 fail=0**，exit_code 0，629 physics frames
- `usum_transition_smoke`：**SUMMARY pass=54 fail=0**，exit_code 0，28 manual physics steps（44 转场帧 ≈ 0.733 s/次）
- `usum_cache_smoke`（真实 `area_3070` 缓存）：**SUMMARY pass=17 fail=0**，exit_code 0，stderr 干净（含 60 s 行走 5 项，见 §9）
- world/transition 两份 stderr 都只含测试故意触发的 `push_warning`（缓存缺失回退 / 未知预加载目标），无脚本错误

关键 PASS 行（world smoke）：
```
PASS camera_constants :: yaw=45.0 pitch=40.0 fov=30.0 range=24.0..40.0
PASS camera_zoom_clamps_24_40 :: min=24.00 max=40.00 max2=40.00 reset=30.00
PASS player_constants :: radius=0.35 height=1.40 walk=4.0 sprint=6.0
PASS player_floor_max_angle_is_46 :: 46.00 deg
PASS player_walk_speed_4 / player_sprint_speed_6 / player_diagonal_not_faster
PASS player_climbs_ramp_to_platform :: (-4.5, 1.001, -7.566482)
PASS player_steps_up_0_25_ledge :: (3.0, 0.251, 0.087435)
PASS player_blocked_by_water :: (-2.0, 0.001, 8.000001)
PASS camera_pulls_in_when_occluded :: distance=2.419
PASS occlusion_fades_occluder :: alpha=0.250
PASS occlusion_restores_occluder :: alpha=1.000
PASS missing_cache_falls_back_to_placeholder :: map=placeholder_a
PASS cache_loader_gltf_meta_collision_walkable :: source=cache_gltf meshes=1 shapes=1 state=1
PASS cache_world_uses_meta_display_name :: 冒烟缓存图  [__usum_loader_smoke__]
PASS cache_world_applies_walkable_data :: water_blocks=true land_free=true outside_bounds_blocks=true
```

关键 PASS 行（transition smoke）：
```
PASS transition_timing_0_5_to_1s :: total=0.720s fade_out=0.30 hold=0.02 fade_in=0.40 swap_at=0.30
PASS transition_alpha_limit_not_black :: peak=0.45 limit=0.60
PASS transition_duration_0_5_to_1s :: frames=44 elapsed=0.733s
PASS transition_overlay_visible_not_black :: max_alpha=0.450
PASS transition_fov_push_applied :: max_push=4.00 min_fov=26.00
PASS transition_swap_once_midway :: swap_frame=18 of 44
PASS standing_near_entrance_starts_preload :: state=1 preload=placeholder_b map=placeholder_a
PASS preload_ready_with_staged_map :: state=2 staged=placeholder_b
PASS staged_map_is_offstage :: parent=<Object#null>
PASS arrival_spawn_point_is_correct :: feet=(-9.0, 0.0, 0.0) spawn=(-9.0, 0.0, 0.0) reason=entrance
PASS return_arrival_spawn_a :: map=placeholder_a feet=(9.0, 0.0, 0.0)
PASS preload_state_history_sequence :: [0, 1, 2, 0, 1, 2, 0, 1, 2, 0, 3, 1, 0]
PASS no_change_scene_world_kept
PASS unknown_preload_fails_with_warning :: state=3 warning=preload('__g1_no_such_map__'): no cache scene and no placeholder
```

## 7. headless 可测性能数据

- 占位地图节点数：28（`map_nodes=28`）
- 占位地图首次装载（含构建几何/碰撞）：`boot_usec ≈ 20 900 µs`（约 21 ms，含测试侧首次实例化）
- 占位地图重载（`placeholder_reload_usec`）：≈ 5 000 µs（约 5 ms）
- world smoke 全程 629 physics frames（约 10.5 s 墙钟，含测试断言/帧等待；不含真实渲染）
- 转场：每次 44 物理帧 ≈ 0.733 s，换图在帧 18 发生，过程 0 次 `change_scene`

## 8. 未完成项 / 风险

- ~~**真实 glb 缓存未联调**~~ → 已联调（见 §9）：`area_3070` 的 `scene.glb` + `meta.json` + `walkable.json` 经 `usum_cache_smoke` 验证，`source=cache`；真实图的 `neighbors/entrances/npc/trigger` 仍为空（区域表未解码），真实双图切换待后续
- 遮挡透明：真实缓存里由 `usum_map_loader` 的 trimesh 回退生成的遮挡碰撞体在层 2/3（`usum_occluder` 元数据，`collision_layer=3`），`usum_occlusion` 能命中并透明化对应 `MeshInstance3D`（`usum_occluder_mesh`）；`collision.json` 碰撞盒同样生效；仅点判定/射线判定，无 cutaway
- 水域/越界是**点判定**（玩家脚底中心点 + 半径的 5 个采样），矩形边界按脚底中心；边缘处视觉上可能贴边 0.35 m
- 遮挡仅做透明 + 相机拉近，未做几何 cutaway / dither
- 无自由镜头旋转（按设计固定 yaw/pitch）；缩放只走 FOV，不改相机距离
- 转场遮罩为 `ColorRect` 全屏矩形（层 20，空闲隐藏）；未做圆形 iris 遮罩
- 测试会临时创建并清理 `user://usum/maps/__usum_loader_smoke__/`；若与并行测试冲突，改 `CACHE_TEST_ID`
- `start_map_id` 为空时启动会读 `user://usum/manifest.json` 决定主地图（有真实缓存时优先该图）；两条冒烟测试都显式固定 `start_map_id = placeholder_a`，不受本地缓存影响
- 占位地图几何完全程序化（BoxMesh/QuadMesh + StandardMaterial3D 纯色），无任何 ROM 提取物/官方素材

## 9. 真实缓存联调 + 60 秒行走（2026-12-25 补测，Lead）

真实 World-Convert 产物 `area_3070`（`user://usum/maps/area_3070/`：`scene.glb` 31,628 B / 2 mesh / 412 面 / 4 贴图 + `meta.json` + `walkable.json`）经 `gdscript/tests/usum_cache_smoke.tscn` 驱动：

```
PASS real_cache_map_loaded :: map=area_3070
PASS real_cache_source_is_cache :: source=cache
PASS real_cache_display_name_from_meta :: world='Heahea City (f0701ph0201_ev01)'
PASS real_cache_spawn_from_meta :: spawn=(0.047119, 2.55, -0.061714)
PASS real_cache_mesh_nodes :: meshes=2
PASS real_cache_trimesh_colliders :: bodies=2 layers_ok=true
PASS real_cache_camera_and_occlusion_setup
PASS real_cache_player_stays_near_spawn :: feet=(0.047119, 2.677423, -0.061714)
PASS real_cache_player_grounded :: on_floor=true dy=0.127
PASS real_cache_no_fall_reset :: reason=entry y=2.677
PASS real_cache_warnings_empty :: warnings=0
PASS real_cache_no_collision_warning
PASS cache_walk_60s_no_fall :: min_y=2.500 spawn_y=2.550
PASS cache_walk_60s_no_spawn_reset :: resets=0
PASS cache_walk_60s_within_map_bounds :: max_abs_x=26.57 max_abs_z=29.97 limit_x=31.45 limit_z=32.56
PASS cache_walk_60s_on_floor :: feet=(0.372209, 2.6796, -0.3825)
PASS cache_walk_60s_warnings_empty :: warnings=0
SUMMARY pass=17 fail=0
```

- 加载器修复：`usum_map_loader.gd` 的 trimesh 遮挡回退在节点尚未入树时 `mi.get_path()` 报错（`Cannot get path of node as it is not in a scene tree`），改为 `mi.get_path() if mi.is_inside_tree() else NodePath("")`（遮挡按父网格兜底），复跑无 stderr。
- 玩家转向修复：`Vector3.slerp()` 改归一化叉积 `rotated()`（见 §2），48 s 四向边缘探针（每向 12 s 顶边）stderr 干净、`min_y=2.500`、`resets=0`、`warnings=0`。
- 真实图边缘：+X 停 `x≈26.57`、+Z 停 `z≈29.97`、-X 停 `x≈-26.57`、-Z 停 `z≈-29.92`（均在 `walkable.bounds` ±31.45/±32.56 内，未穿出、未掉落）；`on_floor=true` 保持。
- 性能：`usum_cache_smoke` 全程含 60 s 位移模拟，headless；真实渲染 1080p/60fps 仍未测（见 `g1-acceptance.md` §6）。
- `usum_cache_smoke` 在无缓存的干净检出上打印 `SKIP` 并 exit 0。
