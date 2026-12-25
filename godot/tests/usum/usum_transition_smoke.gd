extends Node
## G1-4 two-map preload + short transition smoke test (headless).
##
## Run with the session godot tool:
##   godot_run_headless(project_path="D:\\Code\\pokeworld",
##                      scene="tests/usum/usum_transition_smoke.tscn", timeout_ms=120000)
##
## Uses the two built-in placeholder maps (placeholder_a <-> placeholder_b) so
## the mechanism can be verified without any glTF cache. The world runs in
## "test_step" mode: entrance logic, preload steps and transition steps are
## driven by this test, the player/camera/occlusion stay on the physics loop.

const WorldScene := preload("res://scenes/usum/usum_test.tscn")
const PlaceholderMaps := preload("res://scripts/usum/usum_placeholder_maps.gd")
const WorldScript := preload("res://scripts/usum/usum_world.gd")
const TransitionScript := preload("res://scripts/usum/usum_transition.gd")
const CameraScript := preload("res://scripts/usum/usum_camera.gd")

const MAP_A := "placeholder_a"
const MAP_B := "placeholder_b"
const STEP := 1.0 / 60.0

var _pass := 0
var _fail := 0
var _failed: Array[String] = []
var _started_events: Array = []
var _finished_events: Array = []
var _state_events: Array = []
var _old_root: Node3D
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


func _on_transition_started(from_map: String, to_map: String) -> void:
	_started_events.append([from_map, to_map])


func _on_transition_finished(map_id: String) -> void:
	_finished_events.append(map_id)


func _on_preload_state_changed(state: int) -> void:
	_state_events.append(state)


func _inside_building_a(p: Vector3) -> bool:
	# Building_A: centre (7, 3, -7), size (4, 6, 4) -> x 5..9, y 0..6, z -9..-5.
	return p.x > 5.0 and p.x < 9.0 and p.y > 0.0 and p.y < 6.0 and p.z > -9.0 and p.z < -5.0


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

func _run() -> void:
	_world = WorldScene.instantiate()
	_world.control_mode = "test_step"
	_world.start_map_id = MAP_A
	add_child(_world)
	await _frames(4)

	_world.transition_started.connect(_on_transition_started)
	_world.transition_finished.connect(_on_transition_finished)
	_world.preload_state_changed.connect(_on_preload_state_changed)

	var cam = _world.camera
	var player = _world.player
	var world_instance_id: int = _world.get_instance_id()
	var desc_a: Dictionary = PlaceholderMaps.descriptor(MAP_A)
	var desc_b: Dictionary = PlaceholderMaps.descriptor(MAP_B)

	await _test_constants_and_initial_state()
	await _test_preload_without_swap()
	await _test_forward_transition()
	await _test_no_auto_reentry()
	await _test_return_transition()
	_test_failure_and_cancel()
	await _frames(2)

	# ---- final bookkeeping ---------------------------------------------------
	var history: Array = _world.get_preload_state_history()
	var expected_history: Array = [0, 1, 2, 0, 1, 2, 0, 1, 2, 0, 3, 1, 0]
	_check("preload_state_history_sequence", history == expected_history, str(history))
	var expected_states: Array = [1, 2, 0, 1, 2, 0, 1, 2, 0, 3, 1, 0]
	_check("preload_state_signal_matches_history", _state_events == expected_states, str(_state_events))
	_check("transition_signals", _started_events.size() == 2 and _finished_events.size() == 2 and _started_events[0] == [MAP_A, MAP_B] and _started_events[1] == [MAP_B, MAP_A] and _finished_events[0] == MAP_B and _finished_events[1] == MAP_A, "started=%s finished=%s" % [str(_started_events), str(_finished_events)])
	_check("no_change_scene_world_kept", _world.get_instance_id() == world_instance_id and _world.is_inside_tree() and get_tree().current_scene != _world, "instance=%d" % world_instance_id)
	_check("ends_idle_on_map_a", _world.get_map_id() == MAP_A and _world.get_preload_state() == WorldScript.PRELOAD_IDLE and not _world.is_transitioning() and not _world.transition.is_overlay_visible() and is_zero_approx(_world.transition.get_overlay_alpha()))
	_check("final_display_name_a", str(_world.get_display_name()) == str(desc_a["display_name"]) and str(_world.get_map_label_text()).contains(str(desc_a["display_name"])), str(_world.get_map_label_text()))
	_check("final_player_unlocked_and_on_ground", not _world.is_player_locked() and player.is_on_floor() and _world.get_player_feet().distance_to(PlaceholderMaps.ARRIVAL_A) < 0.08, str(_world.get_player_feet()))
	_check("camera_restored_after_transitions", is_equal_approx(cam.fov, CameraScript.CAMERA_FOV_DEG) and is_zero_approx(cam.transition_push) and cam.current, "fov=%.2f push=%.2f" % [cam.fov, cam.transition_push])

	print("INFO physics_frames=%d map_nodes=%d" % [Engine.get_physics_frames(), _world.get_map_node_count()])
	print("SUMMARY pass=%d fail=%d" % [_pass, _fail])
	if _fail > 0:
		print("FAILED %s" % ", ".join(_failed))
	get_tree().quit(1 if _fail > 0 else 0)


# ---------------------------------------------------------------------------

func _test_constants_and_initial_state() -> void:
	var total: float = TransitionScript.TOTAL_TIME
	var peak: float = TransitionScript.PEAK_ALPHA
	var limit: float = TransitionScript.ALPHA_LIMIT
	_check(
		"transition_timing_0_5_to_1s",
		total >= 0.5 and total <= 1.0 and TransitionScript.FADE_OUT_TIME > 0.0 and TransitionScript.HOLD_TIME >= 0.0 and TransitionScript.FADE_IN_TIME > 0.0 and is_equal_approx(total, TransitionScript.FADE_OUT_TIME + TransitionScript.HOLD_TIME + TransitionScript.FADE_IN_TIME),
		"total=%.3fs fade_out=%.2f hold=%.2f fade_in=%.2f swap_at=%.2f" % [total, TransitionScript.FADE_OUT_TIME, TransitionScript.HOLD_TIME, TransitionScript.FADE_IN_TIME, TransitionScript.SWAP_AT]
	)
	_check("transition_alpha_limit_not_black", peak <= limit and limit < 1.0 and peak >= 0.25, "peak=%.2f limit=%.2f" % [peak, limit])

	# The alpha curve never exceeds PEAK_ALPHA (never fully opaque / black).
	var max_alpha := 0.0
	var t := 0.0
	while t <= total + 0.001:
		max_alpha = maxf(max_alpha, _sample_alpha(t))
		t += 0.01
	_check("transition_curve_never_black", max_alpha <= limit + 0.0001 and max_alpha <= peak + 0.0001 and absf(max_alpha - peak) < 0.01, "max_alpha=%.3f" % max_alpha)
	# The camera FOV push is positive mid-transition and zero at both ends.
	var push_mid: float = _sample_push(total * 0.5)
	var push_start: float = _sample_push(0.0)
	var push_end: float = _sample_push(total)
	_check("transition_fov_push_curve", push_start < 0.001 and push_mid > 0.99 and push_end < 0.001 and TransitionScript.FOV_PUSH_DEG > 0.0, "push_mid=%.3f deg=%.1f" % [push_mid, TransitionScript.FOV_PUSH_DEG])

	_check(
		"preload_starts_idle_on_map_a",
		_world.get_preload_state() == WorldScript.PRELOAD_IDLE and _world.get_preload_map_id() == "" and _world.get_preload_state_history() == [0] and _world.get_map_id() == MAP_A and not _world.has_staged_map(),
		"state=%d map=%s" % [_world.get_preload_state(), str(_world.get_map_id())]
	)
	_check("overlay_layer_above_hud", _world.transition.layer == TransitionScript.OVERLAY_LAYER and _world.transition.layer > _world.get_hud_layer().layer, "overlay=%d hud=%d" % [_world.transition.layer, _world.get_hud_layer().layer])
	_check("overlay_hidden_at_rest", _world.transition.get_overlay_alpha() == 0.0 and not _world.transition.is_overlay_visible() and _world.transition.completed_count == 0)


func _sample_alpha(t: float) -> float:
	return _world.transition.compute_alpha(t)


func _sample_push(t: float) -> float:
	return _world.transition.compute_push(t)


# ---------------------------------------------------------------------------

func _test_preload_without_swap() -> void:
	var portal_a: Vector3 = PlaceholderMaps.PORTAL_A_TO_B
	# 1.8 m from the portal: inside preload radius (3.0), outside enter radius (0.8).
	_world.debug_teleport_player(portal_a + Vector3(0.0, 0.0, 1.8))
	await _frames(2)
	_world.step_entrance_logic(STEP)
	_check(
		"standing_near_entrance_starts_preload",
		_world.get_preload_state() == WorldScript.PRELOAD_LOADING and _world.get_preload_map_id() == MAP_B and _world.get_map_id() == MAP_A and not _world.is_transitioning(),
		"state=%d preload=%s map=%s" % [_world.get_preload_state(), _world.get_preload_map_id(), str(_world.get_map_id())]
	)

	var ready_ok: bool = _world.complete_preload_sync()
	var staged: Node = _world._staged_root
	_check("preload_ready_with_staged_map", ready_ok and _world.get_preload_state() == WorldScript.PRELOAD_READY and _world.is_preload_ready_for(MAP_B) and _world.has_staged_map() and _world.get_staged_map_id() == MAP_B, "state=%d staged=%s" % [_world.get_preload_state(), _world.get_staged_map_id()])
	_check("staged_map_is_offstage", staged != null and staged.get_parent() == null and not staged.is_inside_tree(), "parent=%s" % (str(staged.get_parent()) if staged != null else "null"))
	_check("preload_ready_keeps_current_map", _world.get_map_id() == MAP_A and _world.get_map_root() != null and _world.get_display_name() == str(PlaceholderMaps.descriptor(MAP_A).get("display_name", "")) and _world.get_spawn_reason() == "entry")

	# Walking away cancels the ready preload; no swap happened.
	_world.debug_teleport_player(Vector3(5.0, 0.0, 8.0))
	await _frames(2)
	_world.step_entrance_logic(STEP)
	_check("leaving_radius_cancels_preload", _world.get_preload_state() == WorldScript.PRELOAD_IDLE and not _world.has_staged_map() and _world.get_preload_map_id() == "" and _world.get_map_id() == MAP_A, "state=%d" % _world.get_preload_state())

	# Manual hook: request + synchronous completion.
	var req: bool = _world.request_preload(MAP_B)
	_check("request_preload_starts_loading", req and _world.get_preload_state() == WorldScript.PRELOAD_LOADING and _world.get_preload_map_id() == MAP_B)
	var ready2: bool = _world.complete_preload_sync()
	_check("complete_preload_sync_reaches_ready", ready2 and _world.get_preload_state() == WorldScript.PRELOAD_READY and _world.has_staged_map())
	_check("preload_same_map_rejected", not _world.request_preload(MAP_A))


# ---------------------------------------------------------------------------

func _test_forward_transition() -> void:
	var cam = _world.camera
	var player = _world.player
	var desc_b: Dictionary = PlaceholderMaps.descriptor(MAP_B)
	var old_root: Node3D = _world.get_map_root()
	_old_root = old_root

	_world.debug_teleport_player(PlaceholderMaps.PORTAL_A_TO_B)
	await _frames(2)
	_world.step_entrance_logic(STEP)
	_check(
		"entrance_starts_transition_when_preload_ready",
		_world.is_transitioning() and _world.transition.active and _world.is_player_locked() and _world.transition.is_overlay_visible() and _started_events.size() == 1 and _started_events[0] == [MAP_A, MAP_B],
		"started=%s" % str(_started_events)
	)
	_check("transition_does_not_swap_immediately", _world.get_map_id() == MAP_A and _world.get_map_root() == old_root and not _world.transition.is_swap_done())
	# Input is locked while transitioning.
	player.set_test_world_input(Vector3(1.0, 0.0, 0.0))
	await _frames(6)
	player.clear_test_input()
	_check("player_input_locked_during_transition", player.read_move_direction().is_zero_approx() and _world.get_player_feet().distance_to(PlaceholderMaps.PORTAL_A_TO_B) < 0.05, str(_world.get_player_feet()))

	var frames := 0
	var max_alpha := 0.0
	var min_fov := 999.0
	var max_push := 0.0
	var overlay_seen := false
	var swap_frame := -1
	var camera_ok := true
	var camera_inside := false
	var locked_all := true
	while _world.transition.active and frames < 400:
		_world.step_transition(STEP)
		frames += 1
		max_alpha = maxf(max_alpha, _world.transition.get_overlay_alpha())
		if _world.transition.is_overlay_visible():
			overlay_seen = true
		min_fov = minf(min_fov, cam.fov)
		max_push = maxf(max_push, cam.transition_push)
		if _world.transition.active and not _world.is_player_locked():
			locked_all = false
		if swap_frame < 0 and _world.get_map_id() == MAP_B:
			swap_frame = frames
		if not cam.is_inside_tree() or not cam.current:
			camera_ok = false
		var d: float = cam.global_position.distance_to(cam.get_focus_point())
		if d < CameraScript.CAMERA_MIN_DISTANCE - 0.05 or d > CameraScript.CAMERA_DISTANCE + 0.05:
			camera_ok = false
		if _inside_building_a(cam.global_position):
			camera_inside = true
	var elapsed := float(frames) * STEP

	_check("transition_duration_0_5_to_1s", frames > 0 and frames < 400 and elapsed >= 0.5 and elapsed <= 1.0, "frames=%d elapsed=%.3fs" % [frames, elapsed])
	_check("transition_overlay_visible_not_black", overlay_seen and max_alpha >= 0.3 and max_alpha <= TransitionScript.ALPHA_LIMIT + 0.0001 and max_alpha <= TransitionScript.PEAK_ALPHA + 0.02, "max_alpha=%.3f" % max_alpha)
	_check("transition_overlay_hidden_after", not _world.transition.is_overlay_visible() and is_zero_approx(_world.transition.get_overlay_alpha()) and _world.transition.completed_count == 1)
	_check("transition_fov_push_applied", max_push > 3.0 and min_fov < 27.0 and min_fov >= CameraScript.CAMERA_FOV_MIN_DEG - 0.001, "max_push=%.2f min_fov=%.2f" % [max_push, min_fov])
	_check("transition_camera_always_valid", camera_ok and not camera_inside, "camera_ok=%s inside_building=%s" % [str(camera_ok), str(camera_inside)])
	_check("transition_player_locked_whole_time", locked_all)
	_check("transition_swap_once_midway", swap_frame > 0 and swap_frame < frames and _world.transition_swap_count == 1, "swap_frame=%d of %d" % [swap_frame, frames])

	# After the transition: new map, entrance spawn, unlocked.
	var feet: Vector3 = _world.get_player_feet()
	_check("arrival_map_is_placeholder_b", _world.get_map_id() == MAP_B and _world.get_map_root() != null and _world.get_map_root() != old_root, str(_world.get_map_id()))
	_check("arrival_spawn_point_is_correct", feet.distance_to(PlaceholderMaps.ARRIVAL_B) < 0.08 and _world.get_spawn_reason() == "entrance" and _world.get_current_spawn().distance_to(PlaceholderMaps.ARRIVAL_B) < 0.001, "feet=%s spawn=%s reason=%s" % [str(feet), str(_world.get_current_spawn()), _world.get_spawn_reason()])
	_check("arrival_finished_signals", not _world.is_transitioning() and not _world.is_player_locked() and _world.transition_completed_count == 1 and _finished_events == [MAP_B], str(_finished_events))
	_check("arrival_display_name_from_b_descriptor", _world.get_display_name() == str(desc_b["display_name"]) and _world.get_map_label_text().contains(str(desc_b["display_name"])), str(_world.get_map_label_text()))
	_check("arrival_clears_preload_state", _world.get_preload_state() == WorldScript.PRELOAD_IDLE and _world.get_preload_map_id() == "" and not _world.has_staged_map())
	_check("arrival_old_map_removed_from_tree", _world.get_map_root() != old_root and (not is_instance_valid(old_root) or old_root.is_queued_for_deletion() or old_root.get_parent() == null), "old_root_valid=%s" % str(is_instance_valid(old_root)))
	_check("arrival_camera_restored", is_equal_approx(cam.fov, CameraScript.CAMERA_FOV_DEG) and is_zero_approx(cam.transition_push))
	_check("arrival_world_has_no_new_warnings", _world.get_warnings().is_empty(), str(_world.get_warnings()))


func _test_no_auto_reentry() -> void:
	await _frames(5)
	for i in range(3):
		_world.step_entrance_logic(STEP)
	# ARRIVAL_B (-9,0,0) is 3.5 m from the return portal (-12.5,0,0): outside the
	# 3.0 m preload radius, so standing at the arrival point must not re-arm it.
	_check("old_map_root_freed_after_frame", not is_instance_valid(_old_root), "old_root_valid=%s" % str(is_instance_valid(_old_root)))
	_check(
		"no_auto_reentry_at_arrival_point",
		_world.get_map_id() == MAP_B and not _world.is_transitioning() and _world.get_preload_state() == WorldScript.PRELOAD_IDLE and _world.transition_swap_count == 1,
		"state=%d map=%s" % [_world.get_preload_state(), str(_world.get_map_id())]
	)


func _test_return_transition() -> void:
	# Return portal at (-12.5, 0, 0); stand 2.5 m east of it.
	_world.debug_teleport_player(Vector3(-10.0, 0.0, 0.0))
	await _frames(2)
	_world.step_entrance_logic(STEP)
	_check("return_preload_starts_near_portal", _world.get_preload_state() == WorldScript.PRELOAD_LOADING and _world.get_preload_map_id() == MAP_A, "state=%d preload=%s" % [_world.get_preload_state(), _world.get_preload_map_id()])
	var ready_ok: bool = _world.complete_preload_sync()
	_check("return_preload_ready", ready_ok and _world.get_preload_state() == WorldScript.PRELOAD_READY and _world.has_staged_map() and _world.get_staged_map_id() == MAP_A)

	_world.debug_teleport_player(PlaceholderMaps.PORTAL_B_TO_A)
	await _frames(2)
	_world.step_entrance_logic(STEP)
	_check("return_transition_starts", _world.is_transitioning() and _world.is_player_locked() and _started_events.size() == 2 and _started_events[1] == [MAP_B, MAP_A], str(_started_events))
	var frames := 0
	var max_alpha := 0.0
	while _world.transition.active and frames < 400:
		_world.step_transition(STEP)
		frames += 1
		max_alpha = maxf(max_alpha, _world.transition.get_overlay_alpha())
	_check("return_transition_completes_within_budget", frames > 0 and frames < 400 and float(frames) * STEP >= 0.5 and float(frames) * STEP <= 1.0 and max_alpha <= TransitionScript.ALPHA_LIMIT + 0.0001, "frames=%d elapsed=%.3fs max_alpha=%.3f" % [frames, float(frames) * STEP, max_alpha])
	var feet: Vector3 = _world.get_player_feet()
	_check("return_arrival_spawn_a", _world.get_map_id() == MAP_A and feet.distance_to(PlaceholderMaps.ARRIVAL_A) < 0.08 and _world.get_spawn_reason() == "entrance", "map=%s feet=%s" % [str(_world.get_map_id()), str(feet)])
	_check("return_completed_counters", _world.transition_swap_count == 2 and _world.transition_completed_count == 2 and not _world.is_transitioning() and not _world.is_player_locked() and _finished_events == [MAP_B, MAP_A], "finished=%s" % str(_finished_events))
	_check("return_display_name_from_a_descriptor", _world.get_display_name() == str(PlaceholderMaps.descriptor(MAP_A).get("display_name", "")) and _world.get_map_label_text().contains(str(PlaceholderMaps.descriptor(MAP_A).get("display_name", ""))), str(_world.get_map_label_text()))


func _test_failure_and_cancel() -> void:
	var bad: bool = _world.request_preload("__g1_no_such_map__")
	_check(
		"unknown_preload_fails_with_warning",
		not bad and _world.get_preload_state() == WorldScript.PRELOAD_FAILED and _world.get_preload_map_id() == "__g1_no_such_map__" and not _world.get_warnings().is_empty() and not _world.has_staged_map(),
		"state=%d warning=%s" % [_world.get_preload_state(), _world.get_last_load_warning()]
	)
	var ok2: bool = _world.request_preload(MAP_B)
	_check("preload_recovers_after_failure", ok2 and _world.get_preload_state() == WorldScript.PRELOAD_LOADING and _world.get_preload_map_id() == MAP_B, "state=%d" % _world.get_preload_state())
	_world.cancel_preload()
	_check("cancel_preload_returns_idle", _world.get_preload_state() == WorldScript.PRELOAD_IDLE and not _world.has_staged_map() and _world.get_preload_map_id() == "" and _world.get_map_id() == MAP_A)
	_check("cancel_preload_keeps_current_map", _world.get_map_id() == MAP_A and not _world.is_transitioning() and _world.transition_swap_count == 2)
