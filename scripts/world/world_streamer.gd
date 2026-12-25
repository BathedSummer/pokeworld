extends Node3D
## WorldStreamer — chunk streaming coordinator for Stage 2.
##
## Load with preload("res://scripts/world/world_streamer.gd") (no class_name).
## Planning runs on WorkerThreadPool; only this node's main-thread _process /
## request_update_now / start_streaming paths create scene nodes and call
## chunk_factory. Worker lambdas capture an immutable region snapshot and never
## touch the scene tree.

signal chunk_loaded(coord: Vector2i)
signal chunk_unloaded(coord: Vector2i)
signal streaming_settled

const ChunkMath = preload("res://scripts/world/chunk_math.gd")
const ChunkPlanner = preload("res://scripts/world/chunk_planner.gd")

# --- Public configuration (docs/stage2-contract.md §5) ---
var chunk_factory: Callable = Callable()
var region_data: Dictionary = {}
var target: Node3D = null
var chunk_size: float = 32.0
var load_radius: int = 2
var max_loaded_chunks: int = 25
var process_budget_ms: float = 3.0
var max_commits_per_frame: int = 1
var max_inflight_jobs: int = 4
var cache_capacity: int = 64
var use_worker_threads: bool = true

# --- Runtime state (main thread only) ---
var _configured: bool = false
var _streaming: bool = false
var _region_snapshot: Dictionary = {}
var _desired: Array = []
var _desired_set: Dictionary = {}
var _loaded: Dictionary = {}  # Vector2i -> Node3D
var _loaded_plans: Dictionary = {}  # Vector2i -> plan
var _plan_cache: Dictionary = {}  # Vector2i -> plan
var _lru_order: Array = []  # oldest first
var _pending: Dictionary = {}  # Vector2i -> {task_id:int, shared:Dictionary}
var _ready_plans: Dictionary = {}  # Vector2i -> plan
var _failed_coords: Dictionary = {}
var _center_chunk: Vector2i = Vector2i.ZERO
var _was_settled: bool = false
var _reported_mesh_over_budget: Dictionary = {}

# --- Stats ---
var _peak_loaded: int = 0
var _total_loads: int = 0
var _total_unloads: int = 0
var _cache_hits: int = 0
var _cache_misses: int = 0
var _max_meshes_in_chunk: int = 0
var _max_commits_in_frame: int = 0
var _total_commits: int = 0
var _threaded_jobs: int = 0
var _last_commit_ms: float = 0.0
var _commit_frame: int = -1
var _commits_this_frame: int = 0
var _frame_commit_ms: float = 0.0


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

func configure(region: Dictionary, p_target: Node3D, options: Dictionary = {}) -> void:
	var errors := ChunkMath.validate_region(region)
	if not errors.is_empty():
		push_error("WorldStreamer.configure: invalid region: %s" % "; ".join(errors))
		return
	if p_target == null or not is_instance_valid(p_target):
		push_error("WorldStreamer.configure: target must be a valid Node3D")
		return

	var new_factory: Callable = chunk_factory
	if options.has("chunk_factory"):
		new_factory = options["chunk_factory"]
	if not (new_factory is Callable) or not new_factory.is_valid():
		push_error("WorldStreamer.configure: chunk_factory must be a valid Callable")
		return

	var new_budget := process_budget_ms
	if options.has("process_budget_ms"):
		if not _is_number(options["process_budget_ms"]):
			push_error("WorldStreamer.configure: process_budget_ms must be numeric")
			return
		new_budget = float(options["process_budget_ms"])
	var new_max_commits := max_commits_per_frame
	if options.has("max_commits_per_frame"):
		if not _is_number(options["max_commits_per_frame"]):
			push_error("WorldStreamer.configure: max_commits_per_frame must be numeric")
			return
		new_max_commits = int(options["max_commits_per_frame"])
	var new_max_inflight := max_inflight_jobs
	if options.has("max_inflight_jobs"):
		if not _is_number(options["max_inflight_jobs"]):
			push_error("WorldStreamer.configure: max_inflight_jobs must be numeric")
			return
		new_max_inflight = int(options["max_inflight_jobs"])
	var new_cache_capacity := cache_capacity
	if options.has("cache_capacity"):
		if not _is_number(options["cache_capacity"]):
			push_error("WorldStreamer.configure: cache_capacity must be numeric")
			return
		new_cache_capacity = int(options["cache_capacity"])
	var new_use_threads := use_worker_threads
	if options.has("use_worker_threads"):
		new_use_threads = bool(options["use_worker_threads"])

	if new_budget < 0.0 or new_max_commits < 1 or new_max_inflight < 1 or new_cache_capacity < 0:
		push_error("WorldStreamer.configure: invalid budget/limit options")
		return

	# Validated: tear down any previous configuration safely before replacing it.
	if _configured or not _pending.is_empty() or not _loaded.is_empty():
		_reset_runtime()

	region_data = region.duplicate(true)
	_region_snapshot = region_data
	target = p_target
	chunk_size = float(region_data["chunk_size"])
	load_radius = int(region_data.get("view_radius", 2))
	max_loaded_chunks = maxi(int(region_data.get("max_loaded_chunks", 25)), 1)
	chunk_factory = new_factory
	process_budget_ms = new_budget
	max_commits_per_frame = new_max_commits
	max_inflight_jobs = new_max_inflight
	cache_capacity = new_cache_capacity
	use_worker_threads = new_use_threads
	_configured = true
	if is_inside_tree():
		set_process(false)


func start_streaming() -> void:
	if not _configured:
		push_error("WorldStreamer.start_streaming: configure() first")
		return
	if _streaming:
		return
	if not is_inside_tree():
		push_error("WorldStreamer.start_streaming: streamer must be inside the scene tree")
		return
	if target == null or not is_instance_valid(target):
		push_error("WorldStreamer.start_streaming: target is no longer valid")
		return
	_streaming = true
	_was_settled = false
	_commit_frame = -1
	_commits_this_frame = 0
	_frame_commit_ms = 0.0
	set_process(true)
	_begin_commit_frame()
	_center_chunk = _compute_center_chunk()
	_update_desired(true)

	# Guarantee ground under the player immediately: the first center chunk is
	# planned and committed synchronously, regardless of commit/budget limits.
	var center := _center_chunk
	if not _loaded.has(center):
		var center_plan: Dictionary = {}
		if _plan_cache.has(center):
			center_plan = _cache_take(center)
			_cache_hits += 1
		elif _ready_plans.has(center):
			center_plan = _ready_plans[center]
			_ready_plans.erase(center)
		else:
			_cache_misses += 1
			center_plan = ChunkPlanner.plan_chunk(_region_snapshot, center)
		if not center_plan.is_empty():
			_commit_plan(center, center_plan)

	_stream_tick()


func stop_streaming() -> void:
	_streaming = false
	_was_settled = false
	set_process(false)
	_discard_pending_jobs()
	# Uncommitted plans are safe to keep in the LRU; loaded nodes stay for
	# inspection as required by the contract.
	for coord in _ready_plans.keys():
		_cache_put(coord, _ready_plans[coord])
	_ready_plans.clear()
	_failed_coords.clear()


func is_idle() -> bool:
	if not _configured:
		return true
	if not _pending.is_empty() or not _ready_plans.is_empty():
		return false
	for coord in _desired:
		if not _loaded.has(coord):
			return false
	return true


func get_center_chunk() -> Vector2i:
	if _configured and target != null and is_instance_valid(target) and target.is_inside_tree():
		return _compute_center_chunk()
	return _center_chunk


func get_loaded_coords() -> Array:
	return _loaded.keys()


func get_chunk_node(coord: Vector2i) -> Node3D:
	var node_v: Variant = _loaded.get(coord, null)
	if node_v != null and is_instance_valid(node_v):
		return node_v
	return null


func get_stats() -> Dictionary:
	return {
		"center_chunk": get_center_chunk(),
		"desired_count": _desired.size(),
		"loaded_count": _loaded.size(),
		"pending_jobs": _pending.size(),
		"ready_count": _ready_plans.size(),
		"peak_loaded": _peak_loaded,
		"total_loads": _total_loads,
		"total_unloads": _total_unloads,
		"cache_hits": _cache_hits,
		"cache_misses": _cache_misses,
		"plan_cache_size": _plan_cache.size(),
		"max_meshes_in_chunk": _max_meshes_in_chunk,
		"max_commits_in_frame": _max_commits_in_frame,
		"total_commits": _total_commits,
		"threaded_jobs": _threaded_jobs,
		"last_commit_ms": _last_commit_ms,
		"budget_ms": process_budget_ms,
		"max_commits_per_frame": max_commits_per_frame,
		"streaming": _streaming,
	}


func request_update_now() -> void:
	if not _configured or not _streaming:
		return
	_begin_commit_frame()
	_stream_tick()


# ---------------------------------------------------------------------------
# Frame loop
# ---------------------------------------------------------------------------

func _ready() -> void:
	set_process(_streaming)


func _process(_delta: float) -> void:
	if not _streaming or not _configured:
		return
	_begin_commit_frame()
	_stream_tick()


func _exit_tree() -> void:
	# Never leave a WorkerThreadPool task running past tree teardown.
	if _streaming or not _pending.is_empty():
		stop_streaming()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if not _pending.is_empty():
			_discard_pending_jobs()


func _begin_commit_frame() -> void:
	var frame := Engine.get_process_frames()
	if frame != _commit_frame:
		_commit_frame = frame
		_commits_this_frame = 0
		_frame_commit_ms = 0.0


func _stream_tick() -> void:
	if not _streaming or not _configured:
		return
	_update_desired(false)
	_poll_jobs()
	_schedule_jobs()
	_drain_ready()
	_update_settled_edge()


func _compute_center_chunk() -> Vector2i:
	if target == null or not is_instance_valid(target):
		return _center_chunk
	var pos := target.global_position
	return ChunkMath.world_to_chunk(Vector2(pos.x, pos.z), chunk_size)


func _update_desired(force_refresh_center: bool) -> void:
	var center := _compute_center_chunk()
	if force_refresh_center or center != _center_chunk:
		if _streaming:
			_was_settled = false
		_center_chunk = center
	_desired = ChunkMath.desired_coords(_center_chunk, load_radius, region_data, max_loaded_chunks)
	_desired_set.clear()
	for coord in _desired:
		_desired_set[coord] = true

	# 1) Unload every loaded chunk that left the desired 5x5 set.
	for key in _loaded.keys():
		if not _desired_set.has(key):
			_unload_chunk(key)

	# 2) Ready plans whose coord is no longer desired go to LRU only.
	for key in _ready_plans.keys():
		if not _desired_set.has(key):
			var plan: Dictionary = _ready_plans[key]
			_ready_plans.erase(key)
			_cache_put(key, plan)


func _unload_chunk(coord: Vector2i) -> void:
	var node_v: Variant = _loaded.get(coord, null)
	var plan_v: Variant = _loaded_plans.get(coord, null)
	_loaded.erase(coord)
	_loaded_plans.erase(coord)
	if node_v != null and is_instance_valid(node_v):
		var node: Node3D = node_v
		if node.get_parent() == self:
			remove_child(node)
		node.queue_free()
	_total_unloads += 1
	if plan_v != null and plan_v is Dictionary and not (plan_v as Dictionary).is_empty():
		_cache_put(coord, plan_v)
	chunk_unloaded.emit(coord)


func _schedule_jobs() -> void:
	if not _streaming:
		return
	for coord_v in _desired:
		var coord: Vector2i = coord_v
		if _loaded.has(coord) or _pending.has(coord) or _ready_plans.has(coord) or _failed_coords.has(coord):
			continue
		# Cache hits are always taken immediately, even when worker slots are full.
		if _plan_cache.has(coord):
			var cached := _cache_take(coord)
			_cache_hits += 1
			_ready_plans[coord] = cached
			continue
		if _pending.size() >= max_inflight_jobs:
			continue
		_cache_misses += 1
		if use_worker_threads:
			_start_worker_job(coord)
		else:
			var plan := ChunkPlanner.plan_chunk(_region_snapshot, coord)
			if _desired_set.has(coord) and not _loaded.has(coord) and not _ready_plans.has(coord):
				_ready_plans[coord] = plan
			else:
				_cache_put(coord, plan)


func _start_worker_job(coord: Vector2i) -> void:
	# Shared memory is written only by the worker and read only after
	# WorkerThreadPool reports completion (safe publication edge).
	var shared: Dictionary = {"result": {}, "done": false}
	var region_snapshot: Dictionary = _region_snapshot
	var task_coord: Vector2i = coord
	var task_callable: Callable = func() -> void:
		shared["result"] = ChunkPlanner.plan_chunk(region_snapshot, task_coord)
		shared["done"] = true
	var task_id := WorkerThreadPool.add_task(task_callable, false, "stage2_plan_%d_%d" % [task_coord.x, task_coord.y])
	_pending[coord] = {"task_id": task_id, "shared": shared, "coord": coord}
	_threaded_jobs += 1


func _poll_jobs() -> void:
	for coord_v in _pending.keys():
		var coord: Vector2i = coord_v
		var rec: Dictionary = _pending[coord]
		var task_id: int = int(rec["task_id"])
		if not WorkerThreadPool.is_task_completed(task_id):
			continue
		WorkerThreadPool.wait_for_task_completion(task_id)
		_pending.erase(coord)
		var shared: Dictionary = rec["shared"]
		var result_v: Variant = shared.get("result", {})
		if not (result_v is Dictionary) or (result_v as Dictionary).is_empty():
			_failed_coords[coord] = true
			push_error("WorldStreamer: background planning failed for chunk %s" % str(coord))
			continue
		var plan: Dictionary = result_v
		if _streaming and _desired_set.has(coord) and not _loaded.has(coord) and not _ready_plans.has(coord):
			_ready_plans[coord] = plan
		else:
			# Completed after the coord left the desired set: cache only.
			_cache_put(coord, plan)


func _drain_ready() -> void:
	if _ready_plans.is_empty():
		return
	# Commit by desired priority order (center/dist to target first).
	for coord_v in _desired:
		if _ready_plans.is_empty():
			break
		var coord: Vector2i = coord_v
		if not _ready_plans.has(coord):
			continue
		if _loaded.has(coord):
			_ready_plans.erase(coord)
			continue
		if _commits_this_frame >= max_commits_per_frame:
			break
		# The elapsed-ms budget is enforced after at least one commit/frame so
		# tiny or zero budgets still make forward progress.
		if _commits_this_frame > 0 and _frame_commit_ms >= process_budget_ms:
			break
		var plan: Dictionary = _ready_plans[coord]
		_ready_plans.erase(coord)
		if not _commit_plan(coord, plan):
			continue


func _commit_plan(coord: Vector2i, plan: Dictionary) -> bool:
	var start_usec := Time.get_ticks_usec()
	var raw: Variant = chunk_factory.call(plan)
	var build_ms := float(Time.get_ticks_usec() - start_usec) / 1000.0
	if not (raw is Node3D):
		push_error("WorldStreamer: chunk_factory returned a non-Node3D for %s" % str(coord))
		if raw is Node and is_instance_valid(raw):
			(raw as Node).queue_free()
		_failed_coords[coord] = true
		_last_commit_ms = build_ms
		_frame_commit_ms += build_ms
		_commits_this_frame += 1
		_total_commits += 1
		_update_frame_commit_peak()
		_cache_put(coord, plan)
		return false
	var node: Node3D = raw
	if node.get_parent() != null:
		if node.get_parent() != self:
			node.get_parent().remove_child(node)
		else:
			node.name = "Chunk_%d_%d" % [coord.x, coord.y]
			_loaded[coord] = node
			_loaded_plans[coord] = plan
			_register_commit_stats(coord, node, plan, build_ms)
			return true
	node.name = "Chunk_%d_%d" % [coord.x, coord.y]
	add_child(node)
	_loaded[coord] = node
	_loaded_plans[coord] = plan
	_register_commit_stats(coord, node, plan, build_ms)
	return true


func _register_commit_stats(coord: Vector2i, node: Node3D, plan: Dictionary, build_ms: float) -> void:
	_last_commit_ms = build_ms
	_frame_commit_ms += build_ms
	_commits_this_frame += 1
	_total_commits += 1
	_total_loads += 1
	_peak_loaded = maxi(_peak_loaded, _loaded.size())
	_update_frame_commit_peak()
	var actual_meshes := _count_meshes_recursive(node)
	_max_meshes_in_chunk = maxi(_max_meshes_in_chunk, actual_meshes)
	var budget_v: Variant = plan.get("budget", {})
	if budget_v is Dictionary:
		var limit := int((budget_v as Dictionary).get("max_meshes_per_chunk", -1))
		if limit >= 0 and actual_meshes > limit and not _reported_mesh_over_budget.has(coord):
			_reported_mesh_over_budget[coord] = true
			push_warning("WorldStreamer: chunk %s built %d meshes > budget %d" % [str(coord), actual_meshes, limit])
	chunk_loaded.emit(coord)


func _update_frame_commit_peak() -> void:
	if _commits_this_frame > _max_commits_in_frame:
		_max_commits_in_frame = _commits_this_frame


func _update_settled_edge() -> void:
	if not _streaming:
		return
	if not is_idle():
		_was_settled = false
		return
	if not _was_settled:
		_was_settled = true
		streaming_settled.emit()


# ---------------------------------------------------------------------------
# Plan cache (LRU) and worker cleanup
# ---------------------------------------------------------------------------

func _cache_put(coord: Vector2i, plan: Dictionary) -> void:
	if cache_capacity <= 0 or plan.is_empty():
		return
	if _plan_cache.has(coord):
		_lru_order.erase(coord)
	else:
		while _plan_cache.size() >= cache_capacity and not _lru_order.is_empty():
			var oldest: Vector2i = _lru_order.pop_front()
			_plan_cache.erase(oldest)
	_plan_cache[coord] = plan
	_lru_order.append(coord)


func _cache_take(coord: Vector2i) -> Dictionary:
	if not _plan_cache.has(coord):
		return {}
	var plan: Dictionary = _plan_cache[coord]
	_plan_cache.erase(coord)
	_lru_order.erase(coord)
	return plan


func _discard_pending_jobs() -> void:
	# Wait for every launched worker before returning; results are intentionally
	# dropped because streaming stopped. Wait exactly once per task id.
	for coord_v in _pending.keys():
		var coord: Vector2i = coord_v
		var rec: Dictionary = _pending[coord]
		var task_id: int = int(rec["task_id"])
		WorkerThreadPool.wait_for_task_completion(task_id)
	_pending.clear()


func _reset_runtime() -> void:
	_streaming = false
	set_process(false)
	_discard_pending_jobs()
	for coord_v in _loaded.keys():
		var node_v: Variant = _loaded[coord_v]
		if node_v != null and is_instance_valid(node_v):
			var node: Node3D = node_v
			if node.get_parent() == self:
				remove_child(node)
			node.queue_free()
	_loaded.clear()
	_loaded_plans.clear()
	_ready_plans.clear()
	_plan_cache.clear()
	_lru_order.clear()
	_desired.clear()
	_desired_set.clear()
	_failed_coords.clear()
	_reported_mesh_over_budget.clear()
	_center_chunk = Vector2i.ZERO
	_was_settled = false
	_peak_loaded = 0
	_total_loads = 0
	_total_unloads = 0
	_cache_hits = 0
	_cache_misses = 0
	_max_meshes_in_chunk = 0
	_max_commits_in_frame = 0
	_total_commits = 0
	_threaded_jobs = 0
	_last_commit_ms = 0.0
	_commit_frame = -1
	_commits_this_frame = 0
	_frame_commit_ms = 0.0


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _count_meshes_recursive(node: Node) -> int:
	var count := 0
	if node is MeshInstance3D:
		count += 1
	for child in node.get_children():
		count += _count_meshes_recursive(child)
	return count


func _is_number(value: Variant) -> bool:
	return typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT
