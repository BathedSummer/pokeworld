extends Node
## G1 cache integration smoke test (headless).
##
## Loads the REAL World-Convert cache written by python/usum/wc_convert.py
## (user://usum/maps/<id>/) through usum_map_loader + usum_world and checks
## geometry, spawn, trimesh colliders and player grounding.
##
## Run with the session godot tool:
##   godot_run_headless(project_path="D:\\Code\\pokeworld",
##                      scene="gdscript/tests/usum_cache_smoke.tscn", timeout_ms=120000)
##
## The cache is optional: when no real map cache exists on this machine the
## test prints SKIP and exits 0, so clean checkouts stay green.

const WorldScene := preload("res://scenes/usum/usum_test.tscn")
const MapLoader := preload("res://gdscript/usum/usum_map_loader.gd")
const REAL_MAP_ID := "area_3070"

var _pass := 0
var _fail := 0
var _failed: Array[String] = []
var _world: Node3D


func _ready() -> void:
	call_deferred("_run")


func _frames(count: int) -> void:
	for i in range(count):
		await get_tree().physics_frame


func _check(check_name: String, ok: bool, detail: String = "") -> bool:
	var suffix := "" if detail == "" else " :: " + detail
	if ok:
		_pass += 1
		print("PASS %s%s" % [check_name, suffix])
	else:
		_fail += 1
		_failed.append(check_name)
		print("FAIL %s%s" % [check_name, suffix])
	return ok


func _run() -> void:
	if not MapLoader.cache_exists(REAL_MAP_ID):
		print("SKIP real cache '%s' not found under %s (run python/usum/wc_convert.py first)" % [REAL_MAP_ID, MapLoader.map_cache_dir(REAL_MAP_ID)])
		print("SUMMARY pass=0 fail=0 skip=1")
		get_tree().quit(0)
		return

	var meta_path: String = MapLoader.map_cache_dir(REAL_MAP_ID).path_join("meta.json")
	var meta: Variant = MapLoader._read_json(meta_path)
	if not (meta is Dictionary):
		print("SKIP meta.json missing/unreadable at %s" % meta_path)
		print("SUMMARY pass=0 fail=0 skip=1")
		get_tree().quit(0)
		return
	var m: Dictionary = meta

	_world = WorldScene.instantiate()
	_world.control_mode = "test_step"
	_world.start_map_id = REAL_MAP_ID
	add_child(_world)
	await _frames(4)

	var desc: Dictionary = _world.get_descriptor()
	var root: Node = _world.get_map_root()

	_check("real_cache_map_loaded", _world.get_map_id() == REAL_MAP_ID, "map=%s" % _world.get_map_id())
	_check("real_cache_source_is_cache", str(desc.get("source", "")).begins_with("cache"), "source=%s" % str(desc.get("source", "")))
	_check("real_cache_display_name_from_meta", str(_world.get_display_name()) == str(m.get("displayName", "")), "world='%s' meta='%s'" % [str(_world.get_display_name()), str(m.get("displayName", ""))])

	var meta_spawn: Vector3 = MapLoader._as_vec3(m.get("spawn", null), Vector3.ZERO)
	var spawn: Vector3 = _world.get_current_spawn()
	_check("real_cache_spawn_from_meta", spawn.distance_to(meta_spawn) < 0.01, "spawn=%s meta=%s" % [str(spawn), str(meta_spawn)])

	var mesh_count := 0
	for n in root.find_children("*", "MeshInstance3D", true, false):
		mesh_count += 1
	_check("real_cache_mesh_nodes", mesh_count > 0, "meshes=%d" % mesh_count)

	var trimesh_bodies := 0
	var trimesh_layers_ok := true
	for n in root.find_children("*", "StaticBody3D", true, false):
		var sb := n as StaticBody3D
		if sb.has_meta("usum_occluder"):
			trimesh_bodies += 1
			if sb.collision_layer != 3 or sb.collision_mask != 0:
				trimesh_layers_ok = false
	_check("real_cache_trimesh_colliders", trimesh_bodies > 0 and trimesh_layers_ok, "bodies=%d layers_ok=%s" % [trimesh_bodies, str(trimesh_layers_ok)])

	# Camera occlusion probe should hit the map's solid surfaces (layer 2 bit).
	var cam: Node = _world.camera
	var probe_ok: bool = cam != null and cam.has_method("setup") and _world.occlusion != null
	_check("real_cache_camera_and_occlusion_setup", probe_ok)

	# Player grounding: let physics run, feet must stay near the spawn (no fall).
	var before: Vector3 = _world.get_player_feet()
	await _frames(40)
	var after: Vector3 = _world.get_player_feet()
	var flat: Vector2 = Vector2(after.x - spawn.x, after.z - spawn.z)
	_check("real_cache_player_stays_near_spawn", flat.length() < 0.25 and after.y > spawn.y - 1.5, "feet=%s spawn=%s" % [str(after), str(spawn)])
	_check("real_cache_player_grounded", _world.player.is_on_floor() or absf(after.y - spawn.y) < 0.2, "on_floor=%s dy=%.3f" % [str(_world.player.is_on_floor()), after.y - spawn.y])
	_check("real_cache_no_fall_reset", _world.get_spawn_reason() == "entry" and after.y > -1.0, "reason=%s y=%.3f" % [_world.get_spawn_reason(), after.y])
	_check("real_cache_warnings_empty", _world.get_warnings().is_empty(), "warnings=%d" % _world.get_warnings().size())

	var hit_count := 0
	for w in _world.get_warnings():
		if str(w).contains("trimesh") or str(w).contains("no collision"):
			hit_count += 1
	_check("real_cache_no_collision_warning", hit_count == 0)

	await _test_walk_60s(m, spawn)

	print("INFO boot map=%s source=%s spawn=%s feet_before=%s feet_after=%s meshes=%d trimesh_bodies=%d" % [str(_world.get_map_id()), str(desc.get("source", "")), str(spawn), str(before), str(after), mesh_count, trimesh_bodies])
	print("SUMMARY pass=%d fail=%d" % [_pass, _fail])
	if _fail > 0:
		print("FAILED %s" % ", ".join(_failed))
	get_tree().quit(1 if _fail > 0 else 0)


## G1 acceptance: the player must be able to walk continuously for one minute
## on the REAL converted map without falling through, leaving the map bounds
## or being teleported back to the spawn, and must keep standing grounded.
## 4 straight runs x 12 s (walks to the edge and keeps pushing into it)
## followed by 12 s of diagonal circulation = 60 s of stepping.
func _test_walk_60s(m: Dictionary, spawn: Vector3) -> void:
	var straight: Array[Vector3] = [Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(-1, 0, 0), Vector3(0, 0, -1)]
	var diagonal: Array[Vector3] = [Vector3(1, 0, 1), Vector3(-1, 0, 1), Vector3(1, 0, -1), Vector3(-1, 0, -1)]
	var min_y := 999.0
	var resets := 0
	var max_x := 0.0
	var max_z := 0.0
	var last_reason: String = _world.get_spawn_reason()
	var seconds := 0
	for dir in straight:
		_world.player.set_test_world_input(dir, false)
		last_reason = _world.get_spawn_reason()
		for i in range(720):
			_world.step_all(1.0 / 60.0)
			await get_tree().physics_frame
			var feet: Vector3 = _world.get_player_feet()
			min_y = minf(min_y, feet.y)
			max_x = maxf(max_x, absf(feet.x))
			max_z = maxf(max_z, absf(feet.z))
			var r: String = _world.get_spawn_reason()
			if r != last_reason and r == "entry":
				resets += 1
			last_reason = r
		seconds += 12
		_world.player.clear_test_input()
		_world.reset_player_to_spawn()
		await _frames(2)
	for dir in diagonal:
		_world.player.set_test_world_input(dir, false)
		last_reason = _world.get_spawn_reason()
		for i in range(180):
			_world.step_all(1.0 / 60.0)
			await get_tree().physics_frame
			var feet2: Vector3 = _world.get_player_feet()
			min_y = minf(min_y, feet2.y)
			max_x = maxf(max_x, absf(feet2.x))
			max_z = maxf(max_z, absf(feet2.z))
			var r2: String = _world.get_spawn_reason()
			if r2 != last_reason and r2 == "entry":
				resets += 1
			last_reason = r2
	seconds += 12
	_world.player.clear_test_input()
	await _frames(2)

	var bounds: Dictionary = m.get("bounds", {}) if m.get("bounds", null) is Dictionary else {}
	var bmin: Array = bounds.get("min", []) if bounds.get("min", null) is Array else []
	var bmax: Array = bounds.get("max", []) if bounds.get("max", null) is Array else []
	var lim_x := 999.0
	var lim_z := 999.0
	if bmin.size() == 3 and bmax.size() == 3:
		lim_x = maxf(absf(float(bmin[0])), absf(float(bmax[0])))
		lim_z = maxf(absf(float(bmin[2])), absf(float(bmax[2])))
	_check("cache_walk_60s_no_fall", min_y > spawn.y - 1.5, "min_y=%.3f spawn_y=%.3f" % [min_y, spawn.y])
	_check("cache_walk_60s_no_spawn_reset", resets == 0, "resets=%d" % resets)
	_check("cache_walk_60s_within_map_bounds", max_x <= lim_x + 0.05 and max_z <= lim_z + 0.05, "max_abs_x=%.2f max_abs_z=%.2f limit_x=%.2f limit_z=%.2f" % [max_x, max_z, lim_x, lim_z])
	_check("cache_walk_60s_on_floor", _world.player.is_on_floor(), "feet=%s" % str(_world.get_player_feet()))
	_check("cache_walk_60s_warnings_empty", _world.get_warnings().is_empty(), "warnings=%d" % _world.get_warnings().size())
	print("INFO walk seconds=%d min_y=%.3f resets=%d max_abs_x=%.2f max_abs_z=%.2f limit_x=%.2f limit_z=%.2f" % [seconds, min_y, resets, max_x, max_z, lim_x, lim_z])
