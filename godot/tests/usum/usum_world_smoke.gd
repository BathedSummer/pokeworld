extends Node
## G1-3 / G1-4 client-world smoke test (headless).
##
## Run with the session godot tool:
##   godot_run_headless(project_path="D:\\Code\\pokeworld",
##                      scene="tests/usum/usum_world_smoke.tscn", timeout_ms=120000)
##
## The world is put in "test_step" control mode: the player, camera and
## occlusion keep running on the normal physics loop, while entrance logic,
## preload steps and transition steps are driven explicitly by this test so
## the state machine is deterministic. Everything uses the built-in
## placeholder maps (no CCI / glTF cache required).

const WorldScene := preload("res://scenes/usum/usum_test.tscn")
const PlaceholderMaps := preload("res://scripts/usum/usum_placeholder_maps.gd")
const MapLoader := preload("res://scripts/usum/usum_map_loader.gd")
const CameraScript := preload("res://scripts/usum/usum_camera.gd")
const PlayerScript := preload("res://scripts/usum/usum_player.gd")

const CACHE_TEST_ID := "__usum_loader_smoke__"
const MISSING_MAP_ID := "__g1_no_such_map__"
const CACHE_TEST_DISPLAY := "冒烟缓存图"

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


func _near(check_name: String, value: float, expected: float, tol: float, unit: String = "") -> bool:
	return _check(check_name, absf(value - expected) <= tol, "value=%.4f expected=%.4f tol=%.3f%s" % [value, expected, tol, unit])


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

func _run() -> void:
	var t0 := Time.get_ticks_usec()
	_world = WorldScene.instantiate()
	_world.control_mode = "test_step"
	# Pin the start map so the test does not depend on user://usum/manifest.json
	# (World-Convert may have written a real map manifest in the same user dir).
	_world.start_map_id = PlaceholderMaps.MAP_A
	add_child(_world)
	var boot_usec := Time.get_ticks_usec() - t0
	await _frames(4)

	await _test_scene_and_camera()
	await _test_player_controls()
	await _test_terrain_blocking()
	await _test_occlusion()
	await _test_npc_and_trigger()
	await _test_cache_fallback()
	await _test_cache_roundtrip()

	print("INFO boot_usec=%d map_nodes=%d physics_frames=%d" % [boot_usec, _world.get_map_node_count(), Engine.get_physics_frames()])
	print("SUMMARY pass=%d fail=%d" % [_pass, _fail])
	if _fail > 0:
		print("FAILED %s" % ", ".join(_failed))
	get_tree().quit(1 if _fail > 0 else 0)


# ---------------------------------------------------------------------------
# Scene / camera
# ---------------------------------------------------------------------------

func _test_scene_and_camera() -> void:
	var desc_a: Dictionary = PlaceholderMaps.descriptor(PlaceholderMaps.MAP_A)
	var cam = _world.camera
	var player = _world.player

	_check("scene_loaded", _world.is_inside_tree() and _world.get_map_root() != null and _world.get_map_root().is_inside_tree())
	_check("default_map_is_placeholder_a", _world.get_map_id() == PlaceholderMaps.MAP_A, str(_world.get_map_id()))
	_check(
		"display_name_from_descriptor",
		str(_world.get_display_name()) == str(desc_a["display_name"]) and str(_world.get_map_label_text()).contains(str(desc_a["display_name"])),
		str(_world.get_map_label_text())
	)
	_check("builtin_placeholder_has_no_warnings", _world.get_warnings().is_empty(), str(_world.get_warnings()))
	_check("camera_current_perspective", cam.is_inside_tree() and cam.current and cam.projection == Camera3D.PROJECTION_PERSPECTIVE)

	_check(
		"camera_constants",
		is_equal_approx(CameraScript.CAMERA_YAW_DEG, 45.0)
		and is_equal_approx(CameraScript.CAMERA_PITCH_DEG, 40.0)
		and is_equal_approx(CameraScript.CAMERA_FOV_DEG, 30.0)
		and is_equal_approx(CameraScript.CAMERA_FOV_MIN_DEG, 24.0)
		and is_equal_approx(CameraScript.CAMERA_FOV_MAX_DEG, 40.0),
		"yaw=%.1f pitch=%.1f fov=%.1f range=%.1f..%.1f" % [CameraScript.CAMERA_YAW_DEG, CameraScript.CAMERA_PITCH_DEG, CameraScript.CAMERA_FOV_DEG, CameraScript.CAMERA_FOV_MIN_DEG, CameraScript.CAMERA_FOV_MAX_DEG]
	)
	var rot: Vector3 = cam.rotation_degrees
	_check("camera_fixed_pose", absf(rot.x + CameraScript.CAMERA_PITCH_DEG) < 0.01 and absf(rot.y - CameraScript.CAMERA_YAW_DEG) < 0.01 and absf(rot.z) < 0.01, str(rot))
	_near("camera_initial_fov", float(cam.fov), 30.0, 0.001, " deg")

	# Zoom (FOV-based): clamp to 24..40 deg, reset back to 30.
	for i in range(20):
		cam.zoom_in()
	var min_fov: float = cam.fov
	var min_zoom: float = cam.zoom_fov_deg
	for i in range(30):
		cam.zoom_out()
	var max_fov: float = cam.fov
	for i in range(20):
		cam.zoom_out()
	var max_fov_2: float = cam.fov
	cam.reset_zoom()
	_check(
		"camera_zoom_clamps_24_40",
		is_equal_approx(min_fov, 24.0) and is_equal_approx(min_zoom, 24.0) and is_equal_approx(max_fov, 40.0) and is_equal_approx(max_fov_2, 40.0) and is_equal_approx(cam.fov, 30.0),
		"min=%.2f max=%.2f max2=%.2f reset=%.2f" % [min_fov, max_fov, max_fov_2, cam.fov]
	)

	# Smooth follow: the camera focus catches up with the player.
	_world.debug_teleport_player(Vector3(0.0, 0.0, 9.0))
	await _frames(3)
	player.set_test_world_input(Vector3(1.0, 0.0, 0.0))
	await _frames(40)
	player.clear_test_input()
	await _frames(45)
	var expected_focus: Vector3 = player.global_position + Vector3(0.0, CameraScript.CAMERA_TARGET_HEIGHT, 0.0)
	var focus_err: float = cam.get_focus_point().distance_to(expected_focus)
	_check("camera_follows_player", focus_err < 0.2, "focus_err=%.4f" % focus_err)


# ---------------------------------------------------------------------------
# Player controls
# ---------------------------------------------------------------------------

func _test_player_controls() -> void:
	var player = _world.player
	var yaw := deg_to_rad(CameraScript.CAMERA_YAW_DEG)
	var exp_fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var exp_right := Vector3(cos(yaw), 0.0, -sin(yaw))

	var fwd: Vector3 = player.compute_direction(Vector2(0.0, -1.0))
	var right: Vector3 = player.compute_direction(Vector2(1.0, 0.0))
	var diag: Vector3 = player.compute_direction(Vector2(1.0, -1.0))
	var dead: Vector3 = player.compute_direction(Vector2(0.05, 0.03))
	_check("direction_forward_follows_camera_yaw", fwd.distance_to(exp_fwd) < 0.001, str(fwd))
	_check("direction_right_follows_camera_yaw", right.distance_to(exp_right) < 0.001, str(right))
	_check("direction_diagonal_normalized", absf(diag.length() - 1.0) < 0.001, str(diag))
	_check("direction_deadzone_is_zero", dead.is_zero_approx(), str(dead))

	# Player constants + collision setup.
	var shape_ok := false
	var cs := player.get_node_or_null("BodyShape") as CollisionShape3D
	if cs != null and cs.shape is CapsuleShape3D:
		var cap := cs.shape as CapsuleShape3D
		shape_ok = is_equal_approx(cap.radius, PlayerScript.PLAYER_RADIUS) and is_equal_approx(cap.height, PlayerScript.PLAYER_HEIGHT)
	_check(
		"player_constants",
		player is CharacterBody3D
		and is_equal_approx(PlayerScript.PLAYER_RADIUS, 0.35)
		and is_equal_approx(PlayerScript.PLAYER_HEIGHT, 1.4)
		and is_equal_approx(PlayerScript.WALK_SPEED, 4.0)
		and is_equal_approx(PlayerScript.SPRINT_SPEED, 6.0)
		and shape_ok,
		"radius=%.2f height=%.2f walk=%.1f sprint=%.1f" % [PlayerScript.PLAYER_RADIUS, PlayerScript.PLAYER_HEIGHT, PlayerScript.WALK_SPEED, PlayerScript.SPRINT_SPEED]
	)
	_check("player_floor_max_angle_is_46", absf(rad_to_deg(player.floor_max_angle) - 46.0) < 0.01, "%.2f deg" % rad_to_deg(player.floor_max_angle))
	_check("player_collision_layer_mask", player.collision_layer == 4 and player.collision_mask == 3, "layer=%d mask=%d" % [player.collision_layer, player.collision_mask])
	_check(
		"input_actions_present",
		InputMap.has_action("move_left") and InputMap.has_action("move_right") and InputMap.has_action("move_up") and InputMap.has_action("move_down") and InputMap.has_action("sprint")
	)

	# Walk speed (60 physics frames = 1 s at 4 m/s).
	_world.debug_teleport_player(Vector3(-2.0, 0.0, 12.0))
	await _frames(4)
	var p0: Vector3 = player.get_feet_position()
	player.set_test_world_input(Vector3(1.0, 0.0, 0.0))
	await _frames(60)
	var vel_walk := Vector2(player.velocity.x, player.velocity.z).length()
	var p1: Vector3 = player.get_feet_position()
	player.clear_test_input()
	var walked := Vector2(p1.x - p0.x, p1.z - p0.z).length()
	_check("player_walk_speed_4", walked > 3.5 and walked < 4.4 and absf(vel_walk - 4.0) < 0.05, "walked=%.3f vel=%.3f" % [walked, vel_walk])

	# Diagonal input must not be faster than straight input.
	_world.debug_teleport_player(Vector3(-2.0, 0.0, 12.0))
	await _frames(3)
	player.set_test_world_input(Vector3(1.0, 0.0, 1.0))
	await _frames(6)
	var vel_diag := Vector2(player.velocity.x, player.velocity.z).length()
	player.clear_test_input()
	_near("player_diagonal_not_faster", vel_diag, 4.0, 0.05)

	# Sprint.
	player.set_test_world_input(Vector3(1.0, 0.0, 0.0), true)
	await _frames(6)
	var vel_sprint := Vector2(player.velocity.x, player.velocity.z).length()
	player.clear_test_input()
	_near("player_sprint_speed_6", vel_sprint, 6.0, 0.05)

	# Screen-space input (what WASD / left stick produce) is camera-relative.
	_world.debug_teleport_player(Vector3(0.0, 0.0, 10.0))
	await _frames(3)
	var s0: Vector3 = player.get_feet_position()
	player.set_test_screen_input(Vector2(0.0, -1.0))
	await _frames(30)
	var s1: Vector3 = player.get_feet_position()
	player.clear_test_input()
	var delta := s1 - s0
	var along := delta.dot(exp_fwd)
	var lateral := (delta - exp_fwd * along).length()
	_check("player_walks_camera_forward", along > 1.2 and lateral < 0.12, "along=%.3f lateral=%.3f" % [along, lateral])

	# Gravity landing.
	_world.debug_teleport_player(Vector3(0.0, 2.0, 12.0))
	await _frames(70)
	var feet_land: Vector3 = player.get_feet_position()
	_check("player_lands_on_ground", absf(feet_land.y) < 0.06 and player.is_on_floor(), "y=%.4f on_floor=%s" % [feet_land.y, str(player.is_on_floor())])
	player.clear_test_input()


# ---------------------------------------------------------------------------
# Terrain / blocking
# ---------------------------------------------------------------------------

func _test_terrain_blocking() -> void:
	var player = _world.player

	# Building wall.
	_world.debug_teleport_player(Vector3(7.0, 0.0, -2.5))
	await _frames(4)
	player.set_test_world_input(Vector3(0.0, 0.0, -1.0))
	await _frames(50)
	var feet_wall: Vector3 = player.get_feet_position()
	player.clear_test_input()
	_check("player_blocked_by_building", feet_wall.z > -4.78 and feet_wall.z < -4.5 and absf(feet_wall.y) < 0.06, str(feet_wall))

	# Water rect blocks the player (feet point).
	_world.debug_teleport_player(Vector3(-2.0, 0.0, 9.0))
	await _frames(4)
	player.set_test_world_input(Vector3(0.0, 0.0, -1.0))
	await _frames(40)
	var feet_water: Vector3 = player.get_feet_position()
	player.clear_test_input()
	_check("player_blocked_by_water", feet_water.z >= 8.0 - 0.001 and feet_water.z <= 8.2 and absf(feet_water.x + 2.0) < 0.05, str(feet_water))
	_check("water_and_land_queries", _world.is_blocked_position(Vector3(-2.0, 0.0, 6.0)) and not _world.is_blocked_position(Vector3(5.0, 0.0, 5.0)))

	# Map bounds.
	_world.debug_teleport_player(Vector3(13.0, 0.0, 11.0))
	await _frames(4)
	player.set_test_world_input(Vector3(1.0, 0.0, 0.0))
	await _frames(40)
	var feet_oob: Vector3 = player.get_feet_position()
	player.clear_test_input()
	_check("player_blocked_at_map_bounds", feet_oob.x <= 14.5 and feet_oob.x > 14.3, "x=%.3f" % feet_oob.x)

	# Ramp: walk from the flat ground up to the 1 m platform.
	_world.debug_teleport_player(Vector3(-4.5, 0.0, -1.0))
	await _frames(4)
	player.set_test_world_input(Vector3(0.0, 0.0, -1.0))
	await _frames(100)
	var feet_ramp: Vector3 = player.get_feet_position()
	player.clear_test_input()
	_check("player_climbs_ramp_to_platform", feet_ramp.y > 0.9 and feet_ramp.y < 1.1 and feet_ramp.z < -7.2 and feet_ramp.z > -10.5, str(feet_ramp))

	# Step up a 0.25 m ledge.
	_world.debug_teleport_player(Vector3(3.0, 0.0, 2.5))
	await _frames(4)
	player.set_test_world_input(Vector3(0.0, 0.0, -1.0))
	await _frames(30)
	var feet_step: Vector3 = player.get_feet_position()
	player.clear_test_input()
	_check("player_steps_up_0_25_ledge", absf(feet_step.y - 0.25) < 0.05 and feet_step.z < 0.9 and feet_step.z > -0.6, str(feet_step))

	# Falling out of the map resets to the current spawn.
	var spawn_before: Vector3 = _world.get_current_spawn()
	_world.debug_teleport_player(Vector3(0.0, -12.0, 0.0), false)
	_world.step_all(1.0 / 60.0)
	var feet_reset: Vector3 = player.get_feet_position()
	_check("player_fall_resets_to_spawn", feet_reset.distance_to(spawn_before) < 0.05, "feet=%s spawn=%s" % [str(feet_reset), str(spawn_before)])
	await _frames(4)


# ---------------------------------------------------------------------------
# Occlusion
# ---------------------------------------------------------------------------

func _test_occlusion() -> void:
	var cam = _world.camera
	var occl = _world.occlusion
	var map_root: Node3D = _world.get_map_root()
	var body_a := map_root.get_node_or_null("Building_A") as StaticBody3D
	var mesh_a: MeshInstance3D = null
	if body_a != null:
		mesh_a = body_a.get_node_or_null("Mesh") as MeshInstance3D
	_check("occluder_nodes_present", body_a != null and mesh_a != null and body_a.collision_layer == PlaceholderMaps.LAYER_OCCLUDER)
	if body_a == null or mesh_a == null:
		return

	# Stand behind Building_A relative to the camera (+x +z side).
	_world.debug_teleport_player(Vector3(4.5, 0.0, -10.5))
	await _frames(25)
	var hit: CollisionObject3D = occl.probe_occluder()
	var cam_pos: Vector3 = cam.global_position
	var cam_dist: float = cam.current_distance
	var inside_building := cam_pos.x > 5.0 and cam_pos.x < 9.0 and cam_pos.y > 0.0 and cam_pos.y < 6.0 and cam_pos.z > -9.0 and cam_pos.z < -5.0
	_check("occlusion_probe_hits_building", hit == body_a, str(hit))
	_check("occlusion_fades_occluder", occl.is_collider_faded(body_a) and occl.get_mesh_alpha(mesh_a) < 0.3, "alpha=%.3f" % occl.get_mesh_alpha(mesh_a))
	_check("occluder_collision_stays_enabled", body_a.collision_layer == PlaceholderMaps.LAYER_OCCLUDER and body_a.get_shape_owners().size() > 0)
	_check("camera_pulls_in_when_occluded", cam_dist < CameraScript.CAMERA_DISTANCE - 0.5 and cam_dist >= CameraScript.CAMERA_MIN_DISTANCE - 0.01, "distance=%.3f" % cam_dist)
	_check("camera_never_inside_building", not inside_building, str(cam_pos))

	# Moving back to the open restores the material.
	_world.debug_teleport_player(Vector3(0.0, 0.0, 10.0))
	await _frames(30)
	var override_after: Material = mesh_a.get_surface_override_material(0)
	_check(
		"occlusion_restores_occluder",
		not occl.is_collider_faded(body_a) and override_after == null and is_equal_approx(occl.get_mesh_alpha(mesh_a), 1.0) and occl.probe_occluder() == null,
		"alpha=%.3f override=%s" % [occl.get_mesh_alpha(mesh_a), str(override_after)]
	)


# ---------------------------------------------------------------------------
# NPC + trigger
# ---------------------------------------------------------------------------

func _test_npc_and_trigger() -> void:
	var map_root: Node3D = _world.get_map_root()
	var npc_nodes: Array = []
	for n in get_tree().get_nodes_in_group("usum_npc"):
		if map_root.is_ancestor_of(n):
			npc_nodes.append(n)
	_check("npc_placeholder_present", npc_nodes.size() == 1, "count=%d" % npc_nodes.size())
	if npc_nodes.size() == 1:
		var npc: Node3D = npc_nodes[0]
		var label := npc.find_child("NameLabel", true, false) as Label3D
		_check("npc_name_comes_from_descriptor", label != null and label.text == PlaceholderMaps.NPC_A_NAME, "" if label == null else label.text)

	# Interaction range is 2.2 m.
	_world.debug_teleport_player(PlaceholderMaps.NPC_A_POS + Vector3(0.0, 0.0, 1.0))
	await _frames(3)
	var interacted: bool = _world.try_interact()
	var dlg: String = _world.get_dialogue_text()
	_check(
		"npc_interact_shows_placeholder_dialogue",
		interacted and _world.is_dialogue_visible() and dlg.contains(PlaceholderMaps.NPC_A_NAME) and dlg.contains(PlaceholderMaps.NPC_A_DIALOGUE) and _world.interact_count == 1,
		dlg
	)

	# Far away there is nothing to interact with.
	_world.hide_dialogue()
	_world.debug_teleport_player(Vector3(-2.0, 0.0, 12.0))
	await _frames(3)
	_check("npc_out_of_range_no_interact", not _world.try_interact() and not _world.is_dialogue_visible())

	# Auto trigger point: entering the sphere shows its dialogue once.
	_world.debug_teleport_player(PlaceholderMaps.TRIGGER_A_POS)
	await _frames(6)
	var trig_dlg: String = _world.get_dialogue_text()
	_check("trigger_zone_fires_dialogue", _world.trigger_count == 1 and _world.is_dialogue_visible() and trig_dlg == PlaceholderMaps.TRIGGER_A_TEXT, "count=%d text=%s" % [_world.trigger_count, trig_dlg])
	_world.hide_dialogue()
	_check("dialogue_dismiss", not _world.is_dialogue_visible())


# ---------------------------------------------------------------------------
# Cache fallback (missing cache must not crash)
# ---------------------------------------------------------------------------

func _test_cache_fallback() -> void:
	var desc_a: Dictionary = PlaceholderMaps.descriptor(PlaceholderMaps.MAP_A)
	var ok: bool = _world.load_map(MISSING_MAP_ID)
	var last: String = str(_world.get_last_load_warning())
	_check(
		"missing_cache_falls_back_to_placeholder",
		ok and _world.get_map_id() == PlaceholderMaps.MAP_A and _world.is_inside_tree() and _world.get_map_root() != null,
		"map=%s" % str(_world.get_map_id())
	)
	_check(
		"missing_cache_records_warning",
		not _world.get_warnings().is_empty() and last.contains(MISSING_MAP_ID) and str(_world.get_display_name()) == str(desc_a["display_name"]),
		last
	)

	# Reload the placeholder and time it (info only, not asserted).
	var t0 := Time.get_ticks_usec()
	var reload_ok: bool = _world.load_map(PlaceholderMaps.MAP_A)
	var reload_usec := Time.get_ticks_usec() - t0
	_check("placeholder_reload_after_fallback", reload_ok and _world.get_map_id() == PlaceholderMaps.MAP_A and _world.get_spawn_reason() == "entry", "reload_usec=%d" % reload_usec)
	print("INFO placeholder_reload_usec=%d map_nodes=%d" % [reload_usec, _world.get_map_node_count()])

	# meta.json → descriptor (display name is data, never hardcoded).
	var meta := {
		"mapId": "custom_x",
		"displayName": "自定义地图·测试",
		"spawn": [1.0, 0.0, 2.0],
		"neighbors": ["placeholder_a"],
		"entrances": [{"id": "gate", "targetMapId": "placeholder_b", "position": [3.0, 0.0, 4.0], "enterRadius": 1.0, "preloadRadius": 4.0, "targetSpawn": [-9.0, 0.0, 0.0]}],
		"npc": {"name": "测试NPC", "dialogue": "你好"},
	}
	var d: Dictionary = MapLoader.descriptor_from_meta(meta, "custom_x")
	var entrances_arr: Array = d.get("entrances", [])
	var e: Dictionary = entrances_arr[0] if entrances_arr.size() > 0 else {}
	var meta_ok := (
		str(d.get("display_name", "")) == "自定义地图·测试"
		and str(d.get("map_id", "")) == "custom_x"
		and (d.get("spawn", Vector3.ZERO) as Vector3).is_equal_approx(Vector3(1.0, 0.0, 2.0))
		and (d.get("neighbors", []) as Array).has("placeholder_a")
		and entrances_arr.size() == 1
		and str(e.get("map_id", "")) == "placeholder_b"
		and (e.get("position", Vector3.ZERO) as Vector3).is_equal_approx(Vector3(3.0, 0.0, 4.0))
		and is_equal_approx(float(e.get("enter_radius", 0.0)), 1.0)
		and is_equal_approx(float(e.get("preload_radius", 0.0)), 4.0)
		and bool(e.get("has_target_spawn", false))
		and (e.get("target_spawn", Vector3.ZERO) as Vector3).is_equal_approx(Vector3(-9.0, 0.0, 0.0))
	)
	_check("meta_descriptor_fields", meta_ok, "display_name=%s" % str(d.get("display_name", "")))
	var no_meta: Dictionary = MapLoader.descriptor_from_meta({}, "no_name_map")
	_check("meta_without_display_name_uses_map_id", str(no_meta.get("display_name", "")) == "no_name_map")

	# walkable.json parsing (object and array rect forms).
	var wd := {
		"bounds": {"x": -10.0, "z": -10.0, "width": 20.0, "height": 20.0},
		"water": [[-2.0, -2.0, 4.0, 4.0]],
		"blocked": [{"x": 1.0, "z": 1.0, "w": 2.0, "h": 3.0}],
	}
	var wd_desc: Dictionary = MapLoader.basic_cache_descriptor("walk_test")
	var applied: int = MapLoader.apply_walkable(wd_desc, wd)
	_check(
		"walkable_parse",
		applied == 3 and bool(wd_desc.get("bounds_enabled", false)) and (wd_desc.get("bounds", Rect2()) as Rect2).is_equal_approx(Rect2(-10.0, -10.0, 20.0, 20.0))
		and (wd_desc.get("water", []) as Array).size() == 1 and (wd_desc.get("water", []) as Array)[0] == Rect2(-2.0, -2.0, 4.0, 4.0)
		and (wd_desc.get("blocked", []) as Array).size() == 1 and (wd_desc.get("blocked", []) as Array)[0] == Rect2(1.0, 1.0, 2.0, 3.0),
		"applied=%d" % applied
	)

	# collision.json parsing + StaticBody3D generation.
	var boxes: Array = MapLoader.extract_collision_boxes({"boxes": [{"center": [1.0, 2.0, 3.0], "size": [4.0, 5.0, 6.0]}]})
	var holder := Node3D.new()
	add_child(holder)
	var sc: int = MapLoader.add_collision_boxes(holder, boxes)
	var col_body := holder.get_node_or_null("UsumCollision") as StaticBody3D
	var cols_ok: bool = col_body != null and col_body.collision_layer == 3 and col_body.get_child_count() == 1 and col_body.get_child(0) is CollisionShape3D
	_check("collision_boxes_parse_and_build", boxes.size() == 1 and sc == 1 and cols_ok, "boxes=%d shapes=%d" % [boxes.size(), sc])
	holder.queue_free()


# ---------------------------------------------------------------------------
# Cache roundtrip: hand-written minimal glTF + meta/collision/walkable
# ---------------------------------------------------------------------------

func _test_cache_roundtrip() -> void:
	var dir: String = MapLoader.map_cache_dir(CACHE_TEST_ID)
	var abs_dir: String = ProjectSettings.globalize_path(dir)
	_cleanup_cache_dir(abs_dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)

	# 1) minimal textured-free triangle glTF (embedded base64 buffer).
	var buf := PackedByteArray()
	buf.resize(42)
	var pos := PackedFloat32Array([-1.0, 0.0, -1.0, 1.0, 0.0, -1.0, 0.0, 0.0, 1.0])
	for i in range(9):
		buf.encode_float(i * 4, pos[i])
	buf.encode_u16(36, 0)
	buf.encode_u16(38, 1)
	buf.encode_u16(40, 2)
	var gltf := {
		"asset": {"version": "2.0", "generator": "usum_world_smoke"},
		"scene": 0,
		"scenes": [{"nodes": [0]}],
		"nodes": [{"mesh": 0, "name": "SmokeMesh"}],
		"meshes": [{"name": "SmokeMesh", "primitives": [{"attributes": {"POSITION": 0}, "indices": 1}]}],
		"accessors": [
			{"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3", "min": [-1.0, 0.0, -1.0], "max": [1.0, 0.0, 1.0]},
			{"bufferView": 1, "componentType": 5123, "count": 3, "type": "SCALAR"},
		],
		"bufferViews": [
			{"buffer": 0, "byteOffset": 0, "byteLength": 36},
			{"buffer": 0, "byteOffset": 36, "byteLength": 6},
		],
		"buffers": [{"byteLength": 42, "uri": "data:application/octet-stream;base64," + Marshalls.raw_to_base64(buf)}],
	}
	_write_json(dir + "/scene.gltf", gltf)
	_write_json(dir + "/meta.json", {
		"schemaVersion": 1,
		"mapId": CACHE_TEST_ID,
		"displayName": CACHE_TEST_DISPLAY,
		"spawn": [0.0, 0.2, 0.0],
		"neighbors": [PlaceholderMaps.MAP_A],
		"entrances": [],
	})
	_write_json(dir + "/collision.json", {"boxes": [{"center": [0.0, 0.5, -3.0], "size": [2.0, 1.0, 2.0]}]})
	_write_json(dir + "/walkable.json", {
		"bounds": {"x": -8.0, "z": -8.0, "width": 16.0, "height": 16.0},
		"water": [[2.0, 2.0, 3.0, 3.0]],
	})

	# 2) loader directly.
	var loader = MapLoader.new()
	loader.begin(CACHE_TEST_ID)
	loader.complete_sync()
	var lnode: Node = loader.node
	var mesh_count := 0
	if lnode != null:
		for m in lnode.find_children("*", "MeshInstance3D", true, false):
			mesh_count += 1
	var ldesc: Dictionary = loader.descriptor
	var loader_ok: bool = (
		loader.state == MapLoader.STATE_DONE
		and loader.source == "cache_gltf"
		and loader.cache_used
		and lnode is Node3D
		and mesh_count >= 1
		and loader.collision_shape_count == 1
		and str(ldesc.get("display_name", "")) == CACHE_TEST_DISPLAY
		and bool(ldesc.get("bounds_enabled", false))
		and (ldesc.get("water", []) as Array).size() == 1
		and (ldesc.get("neighbors", []) as Array).has(PlaceholderMaps.MAP_A)
	)
	_check("cache_loader_gltf_meta_collision_walkable", loader_ok, "source=%s meshes=%d shapes=%d state=%d" % [loader.source, mesh_count, loader.collision_shape_count, loader.state])
	if lnode != null and not lnode.is_inside_tree():
		lnode.free()

	# 3) the world loads it (display name comes from meta.json, not code).
	var ok_world: bool = _world.load_map(CACHE_TEST_ID)
	await _frames(3)
	_check(
		"cache_world_uses_meta_display_name",
		ok_world and _world.get_map_id() == CACHE_TEST_ID and str(_world.get_display_name()) == CACHE_TEST_DISPLAY and str(_world.get_map_label_text()).contains(CACHE_TEST_DISPLAY),
		str(_world.get_map_label_text())
	)
	_check(
		"cache_world_applies_walkable_data",
		_world.is_blocked_position(Vector3(3.0, 0.0, 3.0)) and not _world.is_blocked_position(Vector3(-5.0, 0.0, -5.0)) and _world.is_blocked_position(Vector3(-9.0, 0.0, 0.0)),
		"water_blocks=%s land_free=%s outside_bounds_blocks=%s" % [str(_world.is_blocked_position(Vector3(3.0, 0.0, 3.0))), str(not _world.is_blocked_position(Vector3(-5.0, 0.0, -5.0))), str(_world.is_blocked_position(Vector3(-9.0, 0.0, 0.0)))]
	)

	# 4) back to the built-in placeholder, then remove the temp cache.
	_world.load_map(PlaceholderMaps.MAP_A)
	_cleanup_cache_dir(abs_dir)
	_check("cache_roundtrip_cleanup", not DirAccess.dir_exists_absolute(abs_dir) and _world.get_map_id() == PlaceholderMaps.MAP_A)


func _write_json(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(data))
	f.close()


func _cleanup_cache_dir(abs_dir: String) -> void:
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	for f in ["scene.gltf", "scene.glb", "meta.json", "collision.json", "walkable.json"]:
		var p: String = abs_dir + "/" + String(f)
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	DirAccess.remove_absolute(abs_dir)
