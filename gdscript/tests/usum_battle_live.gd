extends Node
## G3 battle live test against the REAL Java WebSocket server (+ sidecar).
##
## Server must be started with `--encounter-steps 1` and a runnable sidecar
## (default: `node` + javascript/showdown-sidecar/src/main.js).
##
## Endpoint: ws://127.0.0.1:7777, overridden by env PW_BATTLE_URL, else
## PW_SERVER_URL, else a `ws://...` argument or `--url <ws://...>` in the user
## args (after `--`). Account: env PW_BATTLE_USER / PW_BATTLE_PASS, else a fresh
## `live_user_<random>` with password `live-pass-123` (auto-registered).
##
## Scenario:
##   1. connect -> auth.login -> auth.ok -> world.enter area_3070 -> world.snapshot
##   2. send player.move until battle.start arrives (battleId / self.moves / turn=1 /
##      resume=false / lastSeq=-1 / balls)
##   3. repeatedly use the first damaging move via battle.action, asserting that
##      battle.event seqs are contiguous from 0, until battle.end arrives
##      (result in win|lose|run|capture, state.turn/turns/self/opponent present)
##   4. send player.move again: no BATTLE_ACTIVE error (battle ref cleared, the
##      character is free to move). With --encounter-steps 1 this re-triggers an
##      encounter; then battle#2: throw a ball (`item`), and if the battle is not
##      over yet, `run`.
##   5. battle id cleared on the client, disconnect, print result.
##
## Every wait is bounded (8 s; 12 s for the first battle.start because the
## sidecar is spawned lazily) and a global watchdog (150 s) prints the result and
## quits(1) if anything still hangs.
##
## Run (server up):
##   godot_run_headless(project_path="D:\\Code\\pokeworld",
##     scene="gdscript/tests/usum_battle_live.tscn", timeout_ms=180000)
## Result lines: LIVE RESULT pass=<n> fail=<n> skip=<n>, SUMMARY ..., QUIT_OK
## (or QUIT_FAIL). Exit 0 only when fail == 0. No server -> SKIP + exit 0.

const ClientScript = preload("res://gdscript/net/usum_net_client.gd")

const DEFAULT_URL := "ws://127.0.0.1:7777"
const DEFAULT_MAP := "area_3070"
const WAIT_CONNECT := 4.0
const WAIT_AUTH := 8.0
const WAIT_SNAPSHOT := 8.0
const WAIT_BATTLE_START := 12.0
const WAIT_STEP := 8.0
const SETTLE_QUIET_MS := 450
const MAX_ENCOUNTER_MOVES := 16
const MAX_BATTLE_ACTIONS := 40
const HARD_TIMEOUT_S := 150.0
const VALID_RESULTS := ["win", "lose", "run", "capture"]

var _client = null
var _passes: int = 0
var _fails: int = 0
var _skips: int = 0
var _rec: Dictionary = {}
var _seqs: Dictionary = {}
var _done: bool = false
var _deadline_ms: int = 0
var _start_pos: Vector3 = Vector3.ZERO
var _move_index: int = 0
var _used_run: bool = false
var _actions_last: int = 0


func _ready() -> void:
	call_deferred("_run")


func _process(_delta: float) -> void:
	if _done or _deadline_ms == 0:
		return
	if Time.get_ticks_msec() > _deadline_ms + 5000:
		_done = true
		_fails += 1
		print("FAIL live.hard_timeout - exceeded %d s" % int(HARD_TIMEOUT_S))
		print("LIVE RESULT pass=%d fail=%d skip=%d" % [_passes, _fails, _skips])
		print("SUMMARY pass=%d fail=%d skip=%d" % [_passes, _fails, _skips])
		print("QUIT_FAIL")
		get_tree().quit(1)


# ---------------------------------------------------------------------------
# Main flow
# ---------------------------------------------------------------------------

func _run() -> void:
	_deadline_ms = Time.get_ticks_msec() + int(HARD_TIMEOUT_S * 1000.0)
	var url := _resolve_url()
	print("INFO battle live url = %s" % url)

	_client = ClientScript.new()
	_client.name = "BattleLiveClient"
	add_child(_client)
	_client.auto_reconnect = false
	_client.connect_timeout = 3.0
	_rec = {"started": [], "events": [], "ended": [], "errors": [], "snapshots": [], "auth_ok": [], "disconnected": []}
	_client.connection_state_changed.connect(_rec_state)
	_client.disconnected.connect(_rec_disconnected)
	_client.auth_ok.connect(_rec_auth_ok)
	_client.world_snapshot.connect(_rec_snapshot)
	_client.server_error.connect(_rec_error)
	_client.battle_started.connect(_rec_battle_started)
	_client.battle_event.connect(_rec_battle_event)
	_client.battle_ended.connect(_rec_battle_ended)

	# --- connect ------------------------------------------------------------
	_client.connect_to_server(url)
	var ok: bool = await _wait_until(WAIT_CONNECT, func(): return _client.get_state() == "connected" or _client.get_state() == "failed")
	if not ok or _client.get_state() != "connected":
		_skips += 1
		print("SKIP live.server_unreachable - state=%s reason=%s url=%s" % [_client.get_state(), _client.get_last_disconnect_reason(), url])
		await _finish(0)
		return
	_check("connect.connected", true)

	# --- auth ---------------------------------------------------------------
	var username := OS.get_environment("PW_BATTLE_USER").strip_edges()
	if username == "":
		username = "live_user_%d" % (randi() % 100000000)
	var password := OS.get_environment("PW_BATTLE_PASS").strip_edges()
	if password == "":
		password = "live-pass-123"
	print("INFO account = %s" % username)
	_check("auth_login.sent", _client.login(username, password))
	ok = await _wait_until(WAIT_AUTH, func(): return _rec["auth_ok"].size() >= 1 or not _rec["errors"].is_empty() or _client.get_state() == "disconnected" or _client.get_state() == "failed")
	if not ok or _rec["auth_ok"].is_empty():
		_check("auth_ok.received", false, "state=%s errors=%s" % [_client.get_state(), str(_rec["errors"])])
		await _close_and_finish(1)
		return
	_check("auth_ok.received", true)

	# --- world.enter / world.snapshot ---------------------------------------
	_check("world_enter.sent", _client.enter_world(DEFAULT_MAP, ""))
	ok = await _wait_until(WAIT_SNAPSHOT, func(): return _rec["snapshots"].size() >= 1 or not _rec["errors"].is_empty() or _client.get_state() == "disconnected" or _client.get_state() == "failed")
	if not ok or _rec["snapshots"].is_empty():
		_check("world_snapshot.received", false, "state=%s errors=%s" % [_client.get_state(), str(_rec["errors"])])
		await _close_and_finish(1)
		return
	_check("world_snapshot.received", true)
	var snap: Dictionary = _rec["snapshots"][0]
	var self_v = snap.get("self", null)
	if self_v is Dictionary:
		var pv = (self_v as Dictionary).get("pos", null)
		if pv is Dictionary:
			_start_pos = Vector3(float(pv.get("x", 0.0)), float(pv.get("y", 0.0)), float(pv.get("z", 0.0)))
	_check("state.in_world", _client.get_state() == "in_world", "state=%s" % _client.get_state())

	# --- trigger the encounter by walking ------------------------------------
	var err_mark: int = _rec["errors"].size()
	var triggers_sent: int = 0
	var got_start: bool = _has_battle_start()
	while triggers_sent < MAX_ENCOUNTER_MOVES and not got_start and _rec["errors"].size() == err_mark:
		if _client.send_move(_next_move_pos(), 0.0) == "":
			break
		triggers_sent += 1
		# Wait for the server to answer this walk step before sending another:
		# the first encounter spawns the sidecar lazily (can take a couple of
		# seconds), and extra moves arriving after the battle is active are
		# (correctly) rejected with BATTLE_ACTIVE.
		got_start = await _wait_until(4.0, func(): return _has_battle_start() or _rec["errors"].size() > err_mark)
		if not got_start and _rec["errors"].size() > err_mark:
			break
	if not got_start:
		got_start = await _wait_until(WAIT_BATTLE_START, func(): return _has_battle_start())
	_check("encounter.trigger_move_sent", triggers_sent >= 1)
	if not got_start:
		_check("encounter.battle_start_received", false, "moves=%d errors=%s" % [triggers_sent, str(_rec["errors"].slice(err_mark))])
		await _close_and_finish(1)
		return
	_check("encounter.battle_start_received", true)
	print("INFO encounter triggered after %d move(s)" % triggers_sent)

	# --- battle#1: battle.start shape ----------------------------------------
	var st1: Dictionary = _rec["started"][0]
	var bid1 := str(st1.get("battleId", ""))
	_check("battle#1.start_battle_id", bid1 != "" and bid1.begins_with("b-"), "battleId='%s'" % bid1)
	var self1 = st1.get("self", null)
	var moves1: Array = []
	if self1 is Dictionary and (self1 as Dictionary).get("moves", null) is Array:
		moves1 = (self1 as Dictionary)["moves"]
	var moves_ok: bool = moves1.size() > 0
	for m in moves1:
		if not (m is Dictionary) or str((m as Dictionary).get("id", "")) == "":
			moves_ok = false
	_check("battle#1.start_self_moves", moves_ok, "moves=%s" % str(moves1))
	_check("battle#1.start_turn_1", int(st1.get("turn", -1)) == 1, "turn=%s" % str(st1.get("turn", null)))
	_check("battle#1.start_resume_false", st1.has("resume") and not bool(st1.get("resume", true)), "resume=%s" % str(st1.get("resume", null)))
	_check("battle#1.start_last_seq_minus1", st1.has("lastSeq") and int(st1.get("lastSeq", 0)) == -1, "lastSeq=%s" % str(st1.get("lastSeq", null)))
	_check("battle#1.start_self_side", self1 is Dictionary and str((self1 as Dictionary).get("speciesId", "")) != ""
		and int((self1 as Dictionary).get("maxHp", 0)) > 0 and int((self1 as Dictionary).get("hp", -1)) >= 0,
		"self=%s" % str(self1))
	var opp1 = st1.get("opponent", null)
	_check("battle#1.start_opponent_side", opp1 is Dictionary and str((opp1 as Dictionary).get("speciesId", "")) != ""
		and int((opp1 as Dictionary).get("maxHp", 0)) > 0, "opponent=%s" % str(opp1))
	_check("battle#1.start_balls", st1.get("balls", null) is Dictionary, "balls=%s" % str(st1.get("balls", null)))
	_check("battle#1.client_battle_id_set", _client.get_battle_id() == bid1, "client='%s'" % _client.get_battle_id())

	# --- battle#1: play with moves until battle.end --------------------------
	var play1_err: String = await _play_with_moves(bid1)
	_check("battle#1.end_received", play1_err == "" and _ends_for(bid1) >= 1,
		"err='%s' actions=%d events=%d errors=%s" % [play1_err, _actions_last, _events_for(bid1), str(_rec["errors"])])
	if _ends_for(bid1) < 1:
		await _close_and_finish(1)
		return

	var seqs1: Array = _seqs.get(bid1, [])
	var types1: Array = _event_types(bid1)
	_check("battle#1.events_received", seqs1.size() > 0, "events=%d" % seqs1.size())
	_check("battle#1.seq_continuous_from_0", _seqs_contiguous(seqs1), "seqs=%s" % str(seqs1))
	_check("battle#1.has_move_event", types1.has("move"), "types=%s" % str(types1))
	_check("battle#1.has_damage_event", types1.has("damage"), "types=%s" % str(types1))

	var end1: Dictionary = _first_end_for(bid1)
	var res1 := str(end1.get("result", ""))
	_check("battle#1.end_result_valid", VALID_RESULTS.has(res1), "result='%s'" % res1)
	var state1 = end1.get("state", null)
	var state1_ok: bool = state1 is Dictionary and (state1 as Dictionary).get("self", null) is Dictionary \
		and (state1 as Dictionary).get("opponent", null) is Dictionary \
		and (state1 as Dictionary).has("turn") and (state1 as Dictionary).has("turns") \
		and int((state1 as Dictionary)["self"].get("hp", -1)) >= 0 \
		and int((state1 as Dictionary)["opponent"].get("hp", -1)) >= 0
	_check("battle#1.end_state_shape", state1_ok, "state=%s" % str(state1))
	_check("battle#1.client_battle_id_cleared", _client.get_battle_id() == "", "client='%s'" % _client.get_battle_id())
	print("INFO battle#1 result=%s actions=%d events=%d types=%s state.turns=%s selfHp=%s opponentHp=%s" % [
		res1, _actions_last, seqs1.size(), str(types1),
		str((state1 as Dictionary).get("turns", null)) if state1 is Dictionary else "?",
		str((state1 as Dictionary)["self"].get("hp", null)) if state1 is Dictionary and (state1 as Dictionary).get("self", null) is Dictionary else "?",
		str((state1 as Dictionary)["opponent"].get("hp", null)) if state1 is Dictionary and (state1 as Dictionary).get("opponent", null) is Dictionary else "?"])

	# --- after the battle: movement is accepted again (no BATTLE_ACTIVE) -----
	await _sleep(0.3)
	var err_mark2: int = _rec["errors"].size()
	var starts_before2: int = _rec["started"].size()
	_check("post_end.move_sent", _client.send_move(_next_move_pos(), 0.0) != "")
	var second_started: bool = await _wait_until(WAIT_BATTLE_START, func(): return _rec["started"].size() > starts_before2 or _rec["errors"].size() > err_mark2)
	var new_errs: Array = _rec["errors"].slice(err_mark2)
	var battle_active: bool = false
	for e in new_errs:
		if e is Array and str(e[0]) == "BATTLE_ACTIVE":
			battle_active = true
	_check("post_end.move_not_rejected_battle_active", not battle_active, "errors=%s" % str(new_errs))

	# --- battle#2 (only if the post-battle move triggered a new encounter) ----
	if _rec["started"].size() > starts_before2:
		var st2: Dictionary = _rec["started"][starts_before2]
		var bid2 := str(st2.get("battleId", ""))
		_check("battle#2.new_battle_id", bid2 != "" and bid2 != bid1 and not bool(st2.get("resume", false)), "battleId='%s' prev='%s'" % [bid2, bid1])
		var play2_err: String = await _play_item_then_run(bid2)
		_check("battle#2.end_received", play2_err == "" and _ends_for(bid2) >= 1, "err='%s' events=%d errors=%s" % [play2_err, _events_for(bid2), str(_rec["errors"])])
		var seqs2: Array = _seqs.get(bid2, [])
		var types2: Array = _event_types(bid2)
		_check("battle#2.seq_continuous_from_0", seqs2.size() > 0 and _seqs_contiguous(seqs2), "seqs=%s" % str(seqs2))
		_check("battle#2.ball_event", types2.has("ball"), "types=%s" % str(types2))
		var end2: Dictionary = _first_end_for(bid2)
		var res2 := str(end2.get("result", ""))
		_check("battle#2.end_result_valid", ["capture", "run"].has(res2), "result='%s'" % res2)
		if res2 == "capture":
			_check("battle#2.capture_event", types2.has("capture"), "types=%s" % str(types2))
		if _used_run:
			_check("battle#2.run_event", types2.has("run"), "types=%s" % str(types2))
		_check("battle#2.client_battle_id_cleared", _client.get_battle_id() == "", "client='%s'" % _client.get_battle_id())
		print("INFO battle#2 result=%s events=%d types=%s used_run=%s" % [res2, seqs2.size(), str(types2), str(_used_run)])
	else:
		_skips += 1
		print("SKIP battle#2.second_encounter_not_triggered - server probably not started with --encounter-steps 1 (errors=%s)" % str(new_errs))
		if second_started:
			print("INFO battle#2 start flag arrived without a new battle.start payload")

	await _close_and_finish(0 if _fails == 0 else 1)


# ---------------------------------------------------------------------------
# Battle play helpers
# ---------------------------------------------------------------------------

func _play_with_moves(bid: String) -> String:
	_actions_last = 0
	var actions: int = 0
	while _ends_for(bid) == 0:
		if actions >= MAX_BATTLE_ACTIONS:
			_actions_last = actions
			return "battle did not end after %d move actions" % actions
		var mid := _pick_move(bid)
		if mid == "":
			_actions_last = actions
			return "no usable move in self.moves"
		var ev_before: int = _events_for(bid)
		var end_before: int = _ends_for(bid)
		var err_before: int = _rec["errors"].size()
		var sent: String = _client.send_battle_action("move", {"moveId": mid})
		if sent == "":
			_actions_last = actions
			return "battle.action not sent (no active battle on the client?)"
		actions += 1
		_actions_last = actions
		var progressed: bool = await _wait_for_progress(bid, ev_before, end_before, err_before)
		if not progressed:
			return "no battle.event within %.1f s after move action #%d (%s); errors=%s" % [WAIT_STEP, actions, mid, str(_rec["errors"].slice(err_before))]
		if _rec["errors"].size() > err_before:
			return "server error after move action #%d (%s): %s" % [actions, mid, str(_rec["errors"].slice(err_before))]
	return ""


func _play_item_then_run(bid: String) -> String:
	_used_run = false
	var balls: Dictionary = _balls_for(bid)
	var item_id := ""
	if balls.has("pokeball") and int(balls["pokeball"]) > 0:
		item_id = "pokeball"
	else:
		for k in balls.keys():
			if str(k) != "" and int(balls[k]) > 0:
				item_id = str(k)
				break
	if item_id == "":
		print("INFO battle#2 no ball in stock; falling back to run")
		return await _play_run(bid)
	var ev_before: int = _events_for(bid)
	var end_before: int = _ends_for(bid)
	var err_before: int = _rec["errors"].size()
	if _client.send_battle_action("item", {"itemId": item_id}) == "":
		return "battle.action item not sent"
	var progressed: bool = await _wait_for_progress(bid, ev_before, end_before, err_before)
	if not progressed:
		return "no battle.event within %.1f s after item action (%s); errors=%s" % [WAIT_STEP, item_id, str(_rec["errors"].slice(err_before))]
	if _rec["errors"].size() > err_before:
		return "server error after item action (%s): %s" % [item_id, str(_rec["errors"].slice(err_before))]
	if _ends_for(bid) > end_before:
		return ""
	# Ball failed -> the turn resolved and the battle is still running: run away.
	return await _play_run(bid)


func _play_run(bid: String) -> String:
	_used_run = true
	var ev_before: int = _events_for(bid)
	var end_before: int = _ends_for(bid)
	var err_before: int = _rec["errors"].size()
	if _client.send_battle_action("run") == "":
		return "battle.action run not sent"
	var progressed: bool = await _wait_for_progress(bid, ev_before, end_before, err_before)
	if not progressed:
		return "no battle.event within %.1f s after run; errors=%s" % [WAIT_STEP, str(_rec["errors"].slice(err_before))]
	if _rec["errors"].size() > err_before:
		return "server error after run: %s" % str(_rec["errors"].slice(err_before))
	if _ends_for(bid) <= end_before:
		return "battle.end not received after run"
	return ""


## Waits until at least one new battle.event / battle.end / server error shows up
## for `bid`, then until the event stream goes quiet for SETTLE_QUIET_MS.
func _wait_for_progress(bid: String, ev_before: int, end_before: int, err_before: int) -> bool:
	var ok: bool = await _wait_until(WAIT_STEP, func(): return _events_for(bid) > ev_before or _ends_for(bid) > end_before or _rec["errors"].size() > err_before)
	if not ok:
		return false
	if _rec["errors"].size() > err_before:
		return true
	var quiet_since: int = Time.get_ticks_msec()
	var last_n: int = _events_for(bid) + _ends_for(bid) + _rec["errors"].size()
	while Time.get_ticks_msec() - quiet_since < SETTLE_QUIET_MS:
		if Time.get_ticks_msec() > _deadline_ms:
			return false
		await get_tree().process_frame
		var n: int = _events_for(bid) + _ends_for(bid) + _rec["errors"].size()
		if n != last_n:
			last_n = n
			quiet_since = Time.get_ticks_msec()
	return true


## First usable damaging move (not disabled / pp > 0 / power > 0), else the first
## usable move, else the first move with an id (so the server can reject it).
func _pick_move(bid: String) -> String:
	var st: Dictionary = _start_payload_for(bid)
	var self_v = st.get("self", null)
	if not (self_v is Dictionary):
		return ""
	var moves_v = (self_v as Dictionary).get("moves", null)
	if not (moves_v is Array):
		return ""
	var first_any := ""
	var first_usable := ""
	var first_damaging := ""
	for m in moves_v:
		if not (m is Dictionary):
			continue
		var d: Dictionary = m
		var mid := str(d.get("id", ""))
		if mid == "":
			continue
		if first_any == "":
			first_any = mid
		if bool(d.get("disabled", false)):
			continue
		if d.has("pp") and int(d.get("pp", 0)) <= 0:
			continue
		if first_usable == "":
			first_usable = mid
		var cat := str(d.get("category", ""))
		var power_v = d.get("power", null)
		var is_damaging: bool = cat != "status" and (not (power_v is float) or float(power_v) > 0.0) and (not (power_v is int) or int(power_v) > 0)
		if is_damaging and first_damaging == "":
			first_damaging = mid
	if first_damaging != "":
		return first_damaging
	if first_usable != "":
		return first_usable
	return first_any


func _balls_for(bid: String) -> Dictionary:
	var st: Dictionary = _start_payload_for(bid)
	var b = st.get("balls", null)
	if b is Dictionary:
		return b
	return {}


# ---------------------------------------------------------------------------
# Recorders / lookups
# ---------------------------------------------------------------------------

func _rec_state(state: String) -> void:
	print("INFO state -> %s" % state)


func _rec_disconnected(reason: String) -> void:
	_rec["disconnected"].append(reason)
	print("INFO disconnected: %s" % reason)


func _rec_auth_ok(character: Dictionary) -> void:
	_rec["auth_ok"].append(character)


func _rec_snapshot(snapshot: Dictionary) -> void:
	_rec["snapshots"].append(snapshot)


func _rec_error(code: String, message: String, ref_id: String) -> void:
	_rec["errors"].append([code, message, ref_id])
	print("INFO server_error: code=%s message=%s refId=%s" % [code, message, ref_id])


func _rec_battle_started(payload: Dictionary) -> void:
	_rec["started"].append(payload)
	var bid := str(payload.get("battleId", ""))
	if bid != "" and not _seqs.has(bid):
		_seqs[bid] = []
	print("INFO battle.start battleId=%s resume=%s turn=%s lastSeq=%s self=%s opponent=%s balls=%s" % [
		bid, str(payload.get("resume", null)), str(payload.get("turn", null)), str(payload.get("lastSeq", null)),
		str(payload.get("self", null)), str(payload.get("opponent", null)), str(payload.get("balls", null))])


func _rec_battle_event(payload: Dictionary) -> void:
	_rec["events"].append(payload)
	var bid := str(payload.get("battleId", ""))
	if not _seqs.has(bid):
		_seqs[bid] = []
	(_seqs[bid] as Array).append(int(payload.get("seq", -1)))
	var ev = payload.get("event", null)
	var t := "?"
	if ev is Dictionary:
		t = str((ev as Dictionary).get("type", "?"))
	print("INFO battle.event seq=%d type=%s battleId=%s" % [int(payload.get("seq", -1)), t, bid])


func _rec_battle_ended(payload: Dictionary) -> void:
	_rec["ended"].append(payload)
	print("INFO battle.end battleId=%s result=%s" % [str(payload.get("battleId", "")), str(payload.get("result", ""))])


func _has_battle_start() -> bool:
	return (_rec["started"] as Array).size() > 0


func _events_for(bid: String) -> int:
	var n: int = 0
	for p in _rec["events"]:
		if str(p.get("battleId", "")) == bid:
			n += 1
	return n


func _ends_for(bid: String) -> int:
	var n: int = 0
	for p in _rec["ended"]:
		if str(p.get("battleId", "")) == bid:
			n += 1
	return n


func _first_end_for(bid: String) -> Dictionary:
	for p in _rec["ended"]:
		if str(p.get("battleId", "")) == bid:
			return p
	return {}


func _start_payload_for(bid: String) -> Dictionary:
	for p in _rec["started"]:
		if str(p.get("battleId", "")) == bid:
			return p
	return {}


func _event_types(bid: String) -> Array:
	var out: Array = []
	for p in _rec["events"]:
		if str(p.get("battleId", "")) != bid:
			continue
		var ev = p.get("event", null)
		if ev is Dictionary:
			out.append(str((ev as Dictionary).get("type", "")))
	return out


func _seqs_contiguous(seqs: Array) -> bool:
	if seqs.is_empty():
		return false
	for i in range(seqs.size()):
		if int(seqs[i]) != i:
			return false
	return true


# ---------------------------------------------------------------------------
# Plumbing
# ---------------------------------------------------------------------------

func _resolve_url() -> String:
	var env := OS.get_environment("PW_BATTLE_URL").strip_edges()
	if env == "":
		env = OS.get_environment("PW_SERVER_URL").strip_edges()
	if env != "":
		return env
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		var a := str(args[i])
		if a.begins_with("ws://") or a.begins_with("wss://"):
			return a
		if (a == "--url" or a == "--server") and i + 1 < args.size():
			return str(args[i + 1])
		i += 1
	return DEFAULT_URL


func _next_move_pos() -> Vector3:
	_move_index += 1
	return _start_pos + Vector3(0.1 * float(_move_index), 0.0, 0.0)


func _check(name: String, cond: bool, detail: String = "") -> void:
	if cond:
		_passes += 1
		print("PASS %s" % name)
	else:
		_fails += 1
		if detail == "":
			print("FAIL %s" % name)
		else:
			print("FAIL %s - %s" % [name, detail])


func _wait_until(timeout_s: float, pred: Callable) -> bool:
	var deadline: int = min(Time.get_ticks_msec() + int(timeout_s * 1000.0), _deadline_ms)
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if pred.call():
			return true
	return bool(pred.call())


func _sleep(seconds: float) -> void:
	await _wait_until(seconds, func(): return false)


func _close_quietly() -> void:
	if _client != null:
		_client.disconnect_from_server()
	await get_tree().process_frame


func _close_and_finish(code: int) -> void:
	await _close_quietly()
	await _finish(code)


func _finish(code: int) -> void:
	_done = true
	await get_tree().process_frame
	await get_tree().process_frame
	print("LIVE RESULT pass=%d fail=%d skip=%d" % [_passes, _fails, _skips])
	print("SUMMARY pass=%d fail=%d skip=%d" % [_passes, _fails, _skips])
	if code == 0:
		print("QUIT_OK")
	else:
		print("QUIT_FAIL")
	get_tree().quit(code)
