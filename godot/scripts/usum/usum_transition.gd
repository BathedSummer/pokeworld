extends CanvasLayer
## USUM G1-4 short, non-black transition.
##
## Timeline (total 0.72 s, inside the 0.5–1 s budget):
##   0.00–0.30  overlay fades in to PEAK_ALPHA (0.45 of a dark blue, never black)
##   at 0.30    the world swaps the staged map (swap_callback)
##   0.32–0.72  overlay fades back out to 0
## While the overlay is up the camera pushes in slightly (FOV -4°) and relaxes
## back, so the screen reads as a camera move rather than a cut.
##
## The world drives advance(delta) from its physics step (or manually in tests).

const FADE_OUT_TIME := 0.3
const HOLD_TIME := 0.02
const FADE_IN_TIME := 0.4
const TOTAL_TIME := FADE_OUT_TIME + HOLD_TIME + FADE_IN_TIME
const SWAP_AT := FADE_OUT_TIME
const PEAK_ALPHA := 0.45
const ALPHA_LIMIT := 0.6
const FOV_PUSH_DEG := 4.0
const OVERLAY_COLOR := Color(0.05, 0.07, 0.12)
const OVERLAY_LAYER := 20

var camera: Camera3D
var active := false
var local_time := 0.0
var completed_count := 0
var peak_alpha_reached := 0.0

var _swap_done := false
var _swap_callback: Callable = Callable()
var _overlay: ColorRect


func _ready() -> void:
	layer = OVERLAY_LAYER
	visible = false
	_overlay = ColorRect.new()
	_overlay.name = "Overlay"
	_overlay.color = Color(OVERLAY_COLOR.r, OVERLAY_COLOR.g, OVERLAY_COLOR.b, 0.0)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.visible = false
	add_child(_overlay)


func start(swap_callback: Callable) -> bool:
	if active:
		return false
	active = true
	local_time = 0.0
	_swap_done = false
	_swap_callback = swap_callback
	peak_alpha_reached = 0.0
	visible = true
	_overlay.visible = true
	_set_alpha(0.0)
	if camera != null:
		camera.transition_push = FOV_PUSH_DEG * compute_push(0.0)
	return true


## Advance the timeline. Returns true when the transition just completed.
func advance(delta: float) -> bool:
	if not active:
		return false
	local_time += delta
	if not _swap_done and local_time >= SWAP_AT:
		_swap_done = true
		if _swap_callback.is_valid():
			_swap_callback.call()
	var a := compute_alpha(local_time)
	_set_alpha(a)
	peak_alpha_reached = maxf(peak_alpha_reached, a)
	if camera != null:
		camera.transition_push = FOV_PUSH_DEG * compute_push(local_time)
	if local_time >= TOTAL_TIME:
		_finish()
		return true
	return false


## Cancel without completing (debug / teardown).
func cancel() -> void:
	if not active:
		return
	_swap_done = true
	_swap_callback = Callable()
	_finish()


func is_active() -> bool:
	return active


func is_swap_done() -> bool:
	return _swap_done


func get_progress() -> float:
	if not active:
		return 1.0
	return clampf(local_time / TOTAL_TIME, 0.0, 1.0)


func get_overlay_alpha() -> float:
	if _overlay == null:
		return 0.0
	return _overlay.color.a


func is_overlay_visible() -> bool:
	return _overlay != null and _overlay.visible


## Alpha at a given local time: never exceeds PEAK_ALPHA.
func compute_alpha(t: float) -> float:
	if t <= 0.0:
		return 0.0
	if t < FADE_OUT_TIME:
		return PEAK_ALPHA * smoothstep(0.0, 1.0, t / FADE_OUT_TIME)
	if t < FADE_OUT_TIME + HOLD_TIME:
		return PEAK_ALPHA
	var x := clampf((t - FADE_OUT_TIME - HOLD_TIME) / FADE_IN_TIME, 0.0, 1.0)
	return PEAK_ALPHA * (1.0 - smoothstep(0.0, 1.0, x))


## 0 → 1 → 0 over the whole timeline (used for the camera push).
func compute_push(t: float) -> float:
	return sin(PI * clampf(t / TOTAL_TIME, 0.0, 1.0))


func _set_alpha(a: float) -> void:
	var c := _overlay.color
	c.a = clampf(a, 0.0, PEAK_ALPHA)
	_overlay.color = c


func _finish() -> void:
	active = false
	_swap_done = false
	_swap_callback = Callable()
	visible = false
	if _overlay != null:
		_overlay.color.a = 0.0
		_overlay.visible = false
	if camera != null:
		camera.transition_push = 0.0
	completed_count += 1
