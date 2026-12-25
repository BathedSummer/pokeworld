extends RefCounted
## Deterministic snapshot interpolator for remote characters.
##
## State per characterId (keys are normalised with key_of(), so JSON floats
## like 2.0 and ints like 2 address the same character):
##   {from_t, from_pos, from_yaw, to_t, to_pos, to_yaw}
## where the segment from->to is the last received state change.
##
## Time base: `clock_ms` in server-milliseconds. The caller advances it (for
## example by real delta: clock_ms += delta * 1000.0) and/or syncs it from the
## snapshot's serverTime. A sample at render time t = at_ms (or
## clock_ms - interpolation_delay_ms when at_ms < 0):
##   t <= from_t  -> from_pos / from_yaw
##   t >= to_t    -> to_pos / to_yaw   (clamped; never extrapolated)
##   otherwise    -> lerp(from_pos, to_pos, alpha), lerp_angle(from_yaw, to_yaw, alpha)
##   alpha = (t - from_t) / (to_t - from_t)
## So with two states at t=1000 and t=2000 and a render time of 1500 the
## result is exactly halfway between them. No randomness, no real-time
## dependency: tests inject fabricated timestamps.
##
## upsert() rules:
##   - server_time_ms earlier than the latest stored time is ignored (stale
##     packet), unless it is more than clock_reset_backwards_ms behind (server
##     time reset), in which case the state is snapped to the new time.
##   - equal time is accepted as a new target with a zero-length span.
##   - otherwise the current target becomes the new "from" and the new state
##     becomes the "to" target.
## sample() returns {pos: Vector3, yaw: float, found: bool, alpha: float}.
## prune(existing_ids) drops ids not in the given list and returns the count
## removed.

var clock_ms: float = 0.0
## Render this many milliseconds behind the newest state.
var interpolation_delay_ms: float = 100.0
## A timestamp this far behind the latest state is treated as a clock reset.
var clock_reset_backwards_ms: float = 5000.0

var _states: Dictionary = {}


## Normalise a characterId (int / float / String) to a canonical String key.
static func key_of(character_id) -> String:
	if character_id is float or character_id is int:
		var f := float(character_id)
		if is_equal_approx(f, round(f)):
			return str(int(round(f)))
		return str(f)
	return str(character_id)


func clear() -> void:
	_states.clear()


func count() -> int:
	return _states.size()


func has(character_id) -> bool:
	return _states.has(key_of(character_id))


func get_ids() -> Array:
	return _states.keys()


## Remove one character. Returns true when something was removed.
func remove(character_id) -> bool:
	var key := key_of(character_id)
	if _states.has(key):
		_states.erase(key)
		return true
	return false


## Update the target state of a character. Returns true when applied.
func upsert(character_id, pos: Vector3, yaw: float, server_time_ms: float) -> bool:
	var key := key_of(character_id)
	if not _states.has(key):
		_states[key] = _single_state(pos, yaw, server_time_ms)
		return true
	var s: Dictionary = _states[key]
	var latest_t: float = float(s["to_t"])
	if server_time_ms < latest_t:
		if latest_t - server_time_ms > clock_reset_backwards_ms:
			_states[key] = _single_state(pos, yaw, server_time_ms)
			return true
		return false
	if server_time_ms == latest_t:
		# Same server timestamp: replace the target with a zero-length span.
		_states[key] = _single_state(pos, yaw, server_time_ms)
		return true
	s["from_t"] = latest_t
	s["from_pos"] = s["to_pos"]
	s["from_yaw"] = s["to_yaw"]
	s["to_t"] = server_time_ms
	s["to_pos"] = pos
	s["to_yaw"] = yaw
	return true


## Sample the interpolated pose of a character at a server time (ms).
## at_ms < 0 uses the current render time (clock_ms - interpolation_delay_ms).
## Returns {pos: Vector3, yaw: float, found: bool, alpha: float}.
func sample(character_id, at_ms: float = -1.0) -> Dictionary:
	var key := key_of(character_id)
	if not _states.has(key):
		return {"pos": Vector3.ZERO, "yaw": 0.0, "found": false, "alpha": 0.0}
	var s: Dictionary = _states[key]
	var t: float = at_ms
	if t < 0.0:
		t = clock_ms - interpolation_delay_ms
	var from_t: float = float(s["from_t"])
	var to_t: float = float(s["to_t"])
	if t <= from_t:
		return {"pos": s["from_pos"], "yaw": float(s["from_yaw"]), "found": true, "alpha": 0.0}
	if t >= to_t:
		return {"pos": s["to_pos"], "yaw": float(s["to_yaw"]), "found": true, "alpha": 1.0}
	var span: float = to_t - from_t
	if span <= 0.0:
		return {"pos": s["to_pos"], "yaw": float(s["to_yaw"]), "found": true, "alpha": 1.0}
	var alpha: float = clampf((t - from_t) / span, 0.0, 1.0)
	var pos: Vector3 = (s["from_pos"] as Vector3).lerp(s["to_pos"], alpha)
	var yaw: float = lerp_angle(float(s["from_yaw"]), float(s["to_yaw"]), alpha)
	return {"pos": pos, "yaw": yaw, "found": true, "alpha": alpha}


## Sample the newest received state (no interpolation delay).
func sample_latest(character_id) -> Dictionary:
	var key := key_of(character_id)
	if not _states.has(key):
		return {"pos": Vector3.ZERO, "yaw": 0.0, "found": false, "alpha": 1.0}
	var s: Dictionary = _states[key]
	return {"pos": s["to_pos"], "yaw": float(s["to_yaw"]), "found": true, "alpha": 1.0}


## Drop every character whose key is not in existing_ids. Accepts ints, floats
## or strings. Returns the number of removed characters.
func prune(existing_ids: Array) -> int:
	var keep: Dictionary = {}
	for id in existing_ids:
		keep[key_of(id)] = true
	var removed: Array = []
	for key in _states.keys():
		if not keep.has(key):
			removed.append(key)
	for key in removed:
		_states.erase(key)
	return removed.size()


func _single_state(pos: Vector3, yaw: float, server_time_ms: float) -> Dictionary:
	return {
		"from_t": server_time_ms, "from_pos": pos, "from_yaw": yaw,
		"to_t": server_time_ms, "to_pos": pos, "to_yaw": yaw,
	}
