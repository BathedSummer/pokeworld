extends Node
## Headless unit tests for the G2-3 network layer (no server, no scene files
## needed): protocol codec, session state machine + reconnect backoff, move /
## chat throttling, remote-player diff + interpolation, UI signals, controller.
##
## Run: godot --headless --path . res://gdscript/tests/net/test_net_logic.tscn
## The scene calls get_tree().quit(1) if any check failed.

const Protocol := preload("res://gdscript/net/net_protocol.gd")
const NetSession := preload("res://gdscript/net/net_session.gd")
const RemotePlayers := preload("res://gdscript/net/net_remote_players.gd")
const NetUI := preload("res://gdscript/net/net_ui.gd")
const NetController := preload("res://gdscript/net/net_controller.gd")
const FakeTransport := preload("res://gdscript/tests/net/fake_transport.gd")


class FakeClock:
	var now := 0.0

	func now_fn() -> float:
		return now


class MockWorld extends Node3D:
	var map_id := "placeholder_a"
	var feet := Vector3(2.0, 0.0, 7.0)
	var yaw := 0.0
	var snapshot_calls: Array = []
	var map_calls: Array = []

	func get_map_id() -> String:
		return map_id

	func get_player_feet() -> Vector3:
		return feet

	func get_player_yaw() -> float:
		return yaw

	func apply_net_self_snapshot(mid: String, pos: Vector3, y: float) -> void:
		snapshot_calls.append({"mapId": mid, "pos": pos, "yaw": y})
		map_id = mid
		feet = pos
		yaw = y

	func apply_net_map_changed(mid: String, eid: String, spawn: Vector3, y: float) -> void:
		map_calls.append({"mapId": mid, "entranceId": eid, "spawn": spawn, "yaw": y})
		map_id = mid
		feet = spawn
		yaw = y


var _passed := 0
var _failed := 0
var _failures: Array[String] = []


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	await get_tree().process_frame
	test_envelope_ids()
	test_json_roundtrip()
	test_decode_tolerance()
	test_parsers()
	test_handshake()
	test_move_upload()
	test_chat_throttle()
	test_reconnect_backoff()
	test_retry_now_and_disconnect()
	test_bad_message_tolerance()
	test_handshake_error_fatal()
	test_timeouts()
	test_ping_pong()
	test_map_change()
	test_remote_players()
	test_ui()
	test_controller()
	print("NET TEST SUMMARY passed=%d failed=%d" % [_passed, _failed])
	if _failed > 0:
		print("NET TEST FAILURES: " + ", ".join(_failures))
	get_tree().quit(1 if _failed > 0 else 0)


# --- Harness ------------------------------------------------------------------------

func check(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		_failures.append(name)
	if not cond:
		print("FAIL %s%s" % [name, (" :: " + detail) if detail != "" else ""])


func eq(actual: Variant, expected: Variant, name: String) -> void:
	check(actual == expected, name, "got=%s want=%s" % [str(actual), str(expected)])


func _make_session(clk: FakeClock) -> Dictionary:
	var s: RefCounted = NetSession.new()
	s.clock = Callable(clk, "now_fn")
	var created: Array = []
	s.transport_factory = func() -> RefCounted:
		var t: RefCounted = FakeTransport.new()
		created.append(t)
		return t
	return {"s": s, "created": created, "clk": clk}


func _snapshot_payload(map_id: String = "placeholder_a", self_pos: Vector3 = Vector3(2.0, 0.0, 7.0)) -> Dictionary:
	return {
		"mapId": map_id,
		"self": {"characterId": 11, "name": "爱丽丝", "pos": {"x": self_pos.x, "y": self_pos.y, "z": self_pos.z}, "yaw": 0.0},
		"players": [{"characterId": 12, "name": "小红", "pos": {"x": 4.0, "y": 0.0, "z": 7.0}, "yaw": 0.0}],
		"serverTime": 1000,
		"online": 2,
	}


func _push_raw(tr: FakeTransport, text: String) -> void:
	tr.events.append({"type": "message", "text": text})


func _push_env(tr: FakeTransport, type: String, payload: Dictionary, id: String = "s-1") -> void:
	tr.events.append({"type": "message", "text": JSON.stringify({"v": 1, "id": id, "type": type, "payload": payload})})


func _last_env(tr: FakeTransport, type: String) -> Dictionary:
	for i in range(tr.sent.size() - 1, -1, -1):
		var decoded: Dictionary = Protocol.decode_message(tr.sent[i])
		if decoded.get("ok", false):
			var env: Dictionary = decoded["envelope"]
			if str(env["type"]) == type:
				return env
	return {}


func _count_env(tr: FakeTransport, type: String) -> int:
	var n := 0
	for text in tr.sent:
		var decoded: Dictionary = Protocol.decode_message(text)
		if decoded.get("ok", false) and str((decoded["envelope"] as Dictionary)["type"]) == type:
			n += 1
	return n


func _ready_session(ctx: Dictionary) -> FakeTransport:
	var s: RefCounted = ctx["s"]
	s.start("alice", "pw123456")
	var tr: FakeTransport = ctx["created"][0]
	tr.events.append({"type": "open"})
	s.poll()
	_push_env(tr, "auth.ok", {"token": "tk-1", "character": {"id": 11, "name": "爱丽丝", "mapId": "placeholder_a"}})
	s.poll()
	_push_env(tr, "world.snapshot", _snapshot_payload())
	s.poll()
	return tr


# --- Protocol -----------------------------------------------------------------------

func test_envelope_ids() -> void:
	check(Protocol.is_valid_id("c-abc"), "id_c_valid")
	check(Protocol.is_valid_id("s-A.b_c-1"), "id_s_valid")
	check(not Protocol.is_valid_id("c-"), "id_empty_suffix_rejected")
	check(not Protocol.is_valid_id("x-1"), "id_bad_prefix_rejected")
	check(not Protocol.is_valid_id(""), "id_empty_rejected")
	check(not Protocol.is_valid_id("c-a b"), "id_space_rejected")
	check(not Protocol.is_valid_id("c-a/b"), "id_slash_rejected")
	check(not Protocol.is_valid_id("c-中文"), "id_non_ascii_rejected")
	check(not Protocol.is_valid_id("c-" + "a".repeat(63)), "id_too_long_rejected")
	check(Protocol.is_valid_id("c-" + "a".repeat(62)), "id_max_len_accepted")
	check(not Protocol.is_valid_id(123), "id_non_string_rejected")
	var id1: String = Protocol.next_id("c")
	var id2: String = Protocol.next_id("c")
	check(Protocol.is_valid_id(id1) and id1.begins_with("c-"), "next_id_c_valid", id1)
	var sid: String = Protocol.next_id("s")
	check(Protocol.is_valid_id(sid) and sid.begins_with("s-"), "next_id_s_valid", sid)
	check(id1 != id2, "next_id_unique")
	var env: Dictionary = Protocol.make_envelope("player.move", {"seq": 1})
	check(int(env["v"]) == 1 and Protocol.is_valid_id(str(env["id"])) and str(env["type"]) == "player.move", "make_envelope_fields")
	eq((env["payload"] as Dictionary)["seq"], 1, "make_envelope_payload")
	eq(str(Protocol.make_envelope("ping", {}, "c-fixed-1")["id"]), "c-fixed-1", "make_envelope_keeps_valid_id")
	var replaced: Dictionary = Protocol.make_envelope("ping", {}, "zzz")
	check(Protocol.is_valid_id(str(replaced["id"])) and str(replaced["id"]) != "zzz", "make_envelope_replaces_bad_id")


func test_json_roundtrip() -> void:
	var env: Dictionary = Protocol.make_envelope("auth.login", {"username": "小明", "password": "p@ss"})
	var text: String = Protocol.encode(env)
	var decoded: Dictionary = Protocol.decode_message(text)
	check(decoded.get("ok", false), "json_decode_ok")
	var got: Dictionary = decoded["envelope"]
	eq(int(got["v"]), 1, "json_v")
	eq(str(got["id"]), str(env["id"]), "json_id")
	eq(str(got["type"]), "auth.login", "json_type")
	eq(str((got["payload"] as Dictionary)["username"]), "小明", "json_unicode_payload")
	check(text.contains("小明"), "json_not_ascii_escaped")
	# payload omitted / null → {}
	var no_payload: Dictionary = Protocol.decode_message('{"v":1,"id":"s-9","type":"ping"}')
	check(no_payload.get("ok", false) and (no_payload["envelope"]["payload"] as Dictionary).is_empty(), "json_missing_payload_is_empty")
	var null_payload: Dictionary = Protocol.decode_message('{"v":1,"id":"s-9","type":"ping","payload":null}')
	check(null_payload.get("ok", false) and (null_payload["envelope"]["payload"] as Dictionary).is_empty(), "json_null_payload_is_empty")


func test_decode_tolerance() -> void:
	var bad_cases: Array = [
		["", "empty"],
		["{not json", "syntax"],
		["[]", "array"],
		["\"str\"", "string"],
		["{}", "no_version"],
		['{"v":2,"id":"s-1","type":"ping","payload":{}}', "v2"],
		['{"v":"1","id":"s-1","type":"ping","payload":{}}', "v_string"],
		['{"v":1,"id":"s-1","type":"","payload":{}}', "empty_type"],
		['{"v":1,"id":"s-1","payload":{}}', "no_type"],
		['{"v":1,"id":"x-1","type":"ping","payload":{}}', "bad_id"],
		['{"v":1,"type":"ping","payload":{}}', "no_id"],
		['{"v":1,"id":"s-1","type":"ping","payload":[]}', "payload_array"],
		['{"v":1,"id":"s-1","type":"ping","payload":"x"}', "payload_string"],
	]
	for c in bad_cases:
		var r: Dictionary = Protocol.decode_message(c[0] as String)
		check(not r.get("ok", false), "decode_rejects_%s" % str(c[1]))


func test_parsers() -> void:
	# auth.ok
	var auth: Dictionary = Protocol.parse_auth_ok({"token": "t", "character": {"id": 7, "name": "甲", "mapId": "placeholder_a"}})
	check(auth.get("ok", false) and int((auth["character"] as Dictionary)["id"]) == 7, "parse_auth_ok")
	check(not Protocol.parse_auth_ok({"character": {"id": 7}}).get("ok", false), "parse_auth_no_token")
	check(not Protocol.parse_auth_ok({"token": "t"}).get("ok", false), "parse_auth_no_character")
	check(not Protocol.parse_auth_ok({"token": "t", "character": {"id": 0}}).get("ok", false), "parse_auth_bad_id")
	# snapshot: self dropped from players, duplicate + malformed dropped
	var snap_payload: Dictionary = {
		"mapId": "placeholder_a",
		"self": {"characterId": 11, "name": "爱丽丝", "pos": {"x": 2, "y": 0, "z": 7}, "yaw": 0.0},
		"players": [
			{"characterId": 12, "name": "小红", "pos": {"x": 4, "y": 0, "z": 7}, "yaw": 0.0},
			{"characterId": 11, "name": "自己", "pos": {"x": 2, "y": 0, "z": 7}, "yaw": 0.0},
			{"characterId": 12, "name": "重复", "pos": {"x": 4, "y": 0, "z": 7}, "yaw": 0.0},
			{"characterId": 13, "name": "坏坐标", "pos": {"x": "no", "y": 0, "z": 0}, "yaw": 0.0},
			"junk",
		],
		"serverTime": 123,
		"online": 9,
	}
	var snap: Dictionary = Protocol.parse_snapshot(snap_payload)
	check(snap.get("ok", false), "parse_snapshot_ok")
	eq((snap["players"] as Array).size(), 1, "parse_snapshot_players_filtered")
	eq(int(((snap["players"] as Array)[0] as Dictionary)["characterId"]), 12, "parse_snapshot_player_id")
	eq(int(snap["dropped_players"]), 4, "parse_snapshot_dropped_count")
	eq(int(snap["online"]), 9, "parse_snapshot_online")
	check((snap["self"] as Dictionary)["pos"] == Vector3(2, 0, 7), "parse_snapshot_self_pos")
	check(not Protocol.parse_snapshot({"mapId": "placeholder_a"}).get("ok", false), "parse_snapshot_no_self")
	check(not Protocol.parse_snapshot({"self": {"characterId": 1, "pos": {"x": 0, "y": 0, "z": 0}, "yaw": 0}}).get("ok", false), "parse_snapshot_no_map")
	var snap_no_online: Dictionary = Protocol.parse_snapshot({"mapId": "m", "self": {"characterId": 1, "pos": {"x": 0, "y": 0, "z": 0}, "yaw": 0}})
	check(snap_no_online.get("ok", false) and int(snap_no_online["online"]) == -1, "parse_snapshot_online_absent")
	# move
	check(Protocol.is_remote_move({"characterId": 12, "pos": {}, "yaw": 0}), "is_remote_move_true")
	check(not Protocol.is_remote_move({"seq": 1, "pos": {}, "yaw": 0}), "is_remote_move_echo_false")
	var mv: Dictionary = Protocol.parse_move({"characterId": 12, "pos": {"x": 1, "y": 0, "z": 2}, "yaw": 0.5, "serverTime": 8})
	check(mv.get("ok", false) and mv["pos"] == Vector3(1, 0, 2) and is_equal_approx(float(mv["yaw"]), 0.5), "parse_move")
	eq(str(mv["name"]), "玩家12", "parse_move_default_name")
	eq(str(Protocol.parse_move({"characterId": 12, "pos": {"x": 1, "y": 0, "z": 2}, "yaw": 0}, "旧名")["name"]), "旧名", "parse_move_fallback_name")
	check(not Protocol.parse_move({"characterId": 12, "pos": {"x": 1, "y": 0, "z": 2}}).get("ok", false), "parse_move_no_yaw")
	# chat
	var chat: Dictionary = Protocol.parse_chat({"channel": "map", "from": {"characterId": 12, "name": "小红"}, "text": "你好", "serverTime": 3})
	check(chat.get("ok", false) and str(chat["text"]) == "你好" and str(chat["channel"]) == "map", "parse_chat")
	check(not Protocol.parse_chat({"text": "x"}).get("ok", false), "parse_chat_no_from")
	check(not Protocol.parse_chat({"from": {"characterId": 1}, "text": "  "}).get("ok", false), "parse_chat_empty_text")
	# map_changed
	var mc: Dictionary = Protocol.parse_map_changed({"mapId": "placeholder_b", "entranceId": "to_placeholder_b", "spawn": {"x": 1, "y": 0, "z": 2, "yaw": 0.25}})
	check(mc.get("ok", false) and mc["spawn"] == Vector3(1, 0, 2) and is_equal_approx(float(mc["yaw"]), 0.25), "parse_map_changed")
	check(not Protocol.parse_map_changed({"mapId": "placeholder_b"}).get("ok", false), "parse_map_changed_no_spawn")
	check(Protocol.is_valid_chat_text(" 你好 ") and not Protocol.is_valid_chat_text("   ") and not Protocol.is_valid_chat_text("a".repeat(201)), "is_valid_chat_text")


# --- Session ------------------------------------------------------------------------

func test_handshake() -> void:
	var clk := FakeClock.new()
	var ctx: Dictionary = _make_session(clk)
	var s: RefCounted = ctx["s"]
	check(s.start(" alice ", "pw"), "hs_start_ok")
	eq(s.state, NetSession.STATE_CONNECTING, "hs_connecting")
	eq(s.get_phase(), NetSession.PHASE_WS_CONNECTING, "hs_phase_ws")
	var created: Array = ctx["created"]
	eq(created.size(), 1, "hs_transport_created")
	var tr: FakeTransport = created[0]
	eq(tr.url, "ws://127.0.0.1:8765", "hs_default_url")
	check(not s.tick_move(Vector3.ZERO, 0.0), "hs_move_ignored_while_connecting")
	tr.events.append({"type": "open"})
	s.poll()
	eq(_count_env(tr, "auth.login"), 1, "hs_auth_sent")
	var auth: Dictionary = _last_env(tr, "auth.login")
	var ap: Dictionary = auth["payload"]
	eq(str(ap["username"]), "alice", "hs_auth_username_trimmed")
	eq(str(ap["password"]), "pw", "hs_auth_password")
	check(Protocol.is_valid_id(str(auth["id"])) and str(auth["id"]).begins_with("c-"), "hs_auth_id_valid")
	eq(int(auth["v"]), 1, "hs_auth_envelope_v")
	eq(s.get_phase(), NetSession.PHASE_AUTH_SENT, "hs_phase_auth")
	_push_env(tr, "auth.ok", {"token": "tk", "character": {"id": 11, "name": "爱丽丝", "mapId": "placeholder_a"}})
	s.poll()
	eq(s.get_phase(), NetSession.PHASE_ENTER_SENT, "hs_phase_enter")
	var enter: Dictionary = _last_env(tr, "world.enter")
	eq(str((enter["payload"] as Dictionary)["mapId"]), "placeholder_a", "hs_enter_map")
	check(not (enter["payload"] as Dictionary).has("entranceId"), "hs_enter_no_empty_entrance")
	eq(s.get_token(), "tk", "hs_token")
	eq(int((s.get_character() as Dictionary)["id"]), 11, "hs_character")
	check(not s.is_connected_ready(), "hs_not_ready_before_snapshot")
	_push_env(tr, "world.snapshot", _snapshot_payload())
	s.poll()
	check(s.is_connected_ready(), "hs_ready_after_snapshot")
	eq(s.state, NetSession.STATE_CONNECTED, "hs_state_connected")
	eq(s.current_map_id, "placeholder_a", "hs_current_map")
	eq(s.get_remote_players().size(), 1, "hs_remote_one")
	check(s.get_remote_players().has(12) and not s.get_remote_players().has(11), "hs_remote_excludes_self")
	# entrance id passed through after a local map change updates map_provider
	s.map_provider = func() -> String: return "placeholder_b"
	s.entrance_id = "to_placeholder_b"
	s.stop()
	s.start("alice", "pw")
	var tr2: FakeTransport = created[1]
	tr2.events.append({"type": "open"})
	s.poll()
	_push_env(tr2, "auth.ok", {"token": "tk", "character": {"id": 11, "name": "爱丽丝", "mapId": "placeholder_a"}})
	s.poll()
	var enter2: Dictionary = _last_env(tr2, "world.enter")["payload"]
	eq(str(enter2["mapId"]), "placeholder_b", "hs_reenter_uses_map_provider")
	eq(str(enter2["entranceId"]), "to_placeholder_b", "hs_reenter_entrance")
	# chat.send not allowed before ready
	check(not s.send_chat("hello"), "hs_chat_ignored_before_ready")


func test_move_upload() -> void:
	var clk := FakeClock.new()
	clk.now = 5.0
	var ctx: Dictionary = _make_session(clk)
	var s: RefCounted = ctx["s"]
	var tr: FakeTransport = _ready_session(ctx)
	eq(s.get_move_seq(), 0, "mv_seq_starts_at_0")
	check(s.tick_move(Vector3(2, 0, 7), 0.0), "mv_first_sent")
	var m1: Dictionary = _last_env(tr, "player.move")["payload"]
	eq(int(m1["seq"]), 0, "mv_seq0")
	eq(float(m1["yaw"]), 0.0, "mv_yaw0")
	eq(float((m1["pos"] as Dictionary)["x"]), 2.0, "mv_pos_x")
	check(not s.tick_move(Vector3(2, 0, 7), 0.0), "mv_throttled_same_instant")
	clk.now = 5.05
	check(not s.tick_move(Vector3(2.5, 0, 7), 0.0), "mv_throttled_50ms")
	clk.now = 5.11
	check(not s.tick_move(Vector3(2, 0, 7), 0.0), "mv_unchanged_skipped")
	check(s.tick_move(Vector3(2.5, 0, 7), 0.0), "mv_changed_sent")
	eq(int((_last_env(tr, "player.move")["payload"] as Dictionary)["seq"]), 1, "mv_seq1")
	clk.now = 5.22
	check(s.tick_move(Vector3(2.5, 0, 7), 0.4), "mv_yaw_change_sent")
	eq(int((_last_env(tr, "player.move")["payload"] as Dictionary)["seq"]), 2, "mv_seq2")
	clk.now = 5.33
	check(not s.tick_move(Vector3(2.51, 0, 7), 0.4), "mv_small_move_skipped")
	# ~10 Hz over one simulated second
	clk.now = 10.0
	s.reset_move_tracking()
	var sent_n := 0
	var t := 10.0
	for i in 60:
		t += 1.0 / 60.0
		clk.now = t
		if s.tick_move(Vector3(3.0 + 0.05 * i, 0, 7), 0.0):
			sent_n += 1
	check(sent_n >= 8 and sent_n <= 11, "mv_rate_about_10hz", "sent=%d" % sent_n)
	# failed send must not advance seq or tracking
	clk.now = 20.0
	tr.send_ok = false
	check(not s.tick_move(Vector3(9, 0, 9), 0.0), "mv_send_fail_returns_false")
	eq(s.get_move_seq(), 3 + sent_n - 0, "mv_seq_not_advanced_on_fail")
	eq(s.state, NetSession.STATE_RECONNECTING, "mv_send_fail_schedules_reconnect")
	s.stop()
	check(not s.tick_move(Vector3(9, 0, 9), 1.0), "mv_ignored_offline")


func test_chat_throttle() -> void:
	var clk := FakeClock.new()
	clk.now = 20.0
	var ctx: Dictionary = _make_session(clk)
	var s: RefCounted = ctx["s"]
	var tr: FakeTransport = _ready_session(ctx)
	var errs: Array = []
	s.error_received.connect(func(code: String, _m: String, _r: String) -> void: errs.append(code))
	for i in 5:
		clk.now = 20.0 + i * 0.25
		check(s.send_chat("msg %d" % i), "chat_send_%d" % i)
	eq(_count_env(tr, "chat.send"), 5, "chat_five_sent")
	clk.now = 21.1
	check(not s.send_chat("too fast"), "chat_sixth_throttled")
	check(errs.has("CLIENT_CHAT_THROTTLED"), "chat_throttle_error_code")
	eq(_count_env(tr, "chat.send"), 5, "chat_sixth_not_sent")
	clk.now = 22.3
	check(s.send_chat("after window"), "chat_allowed_after_window")
	clk.now = 23.0
	check(s.send_chat("  带空格  "), "chat_trimmed_sent")
	eq(str((_last_env(tr, "chat.send")["payload"] as Dictionary)["text"]), "带空格", "chat_payload_trimmed")
	clk.now = 24.0
	check(not s.send_chat("   "), "chat_empty_rejected")
	check(errs.has("CLIENT_CHAT_EMPTY"), "chat_empty_error_code")
	clk.now = 25.0
	check(not s.send_chat("a".repeat(201)), "chat_too_long_rejected")
	check(errs.has("CLIENT_CHAT_TOO_LONG"), "chat_too_long_error_code")
	s.stop()
	check(not s.send_chat("offline"), "chat_offline_rejected")
	check(errs.has("CLIENT_NOT_CONNECTED"), "chat_offline_error_code")


func test_reconnect_backoff() -> void:
	var clk := FakeClock.new()
	clk.now = 100.0
	var ctx: Dictionary = _make_session(clk)
	var s: RefCounted = ctx["s"]
	var created: Array = ctx["created"]
	var tr: FakeTransport = _ready_session(ctx)
	check(s.is_connected_ready(), "bk_ready")
	var lost: Array = []
	s.connection_lost.connect(func(reason: String) -> void: lost.append(reason))
	var sched: Array = []
	s.reconnect_scheduled.connect(func(attempt: int, delay: float) -> void: sched.append([attempt, delay]))
	tr.events.append({"type": "close", "code": 1006, "reason": "gone"})
	s.poll()
	eq(s.state, NetSession.STATE_RECONNECTING, "bk_reconnecting")
	eq(lost.size(), 1, "bk_lost_emitted")
	eq(s.get_reconnect_attempt(), 1, "bk_attempt1")
	eq(sched.size(), 1, "bk_sched1")
	check(is_equal_approx(float((sched[0] as Array)[1]), 1.0), "bk_delay_1")
	check(s.get_retry_delay_remaining() <= 1.0 and s.get_retry_delay_remaining() > 0.0, "bk_remaining_positive")
	eq(s.get_remote_players().size(), 0, "bk_remotes_cleared_on_close")
	clk.now = 100.9
	s.poll()
	eq(created.size(), 1, "bk_no_reconnect_before_delay")
	clk.now = 101.0
	s.poll()
	eq(created.size(), 2, "bk_reconnect_at_delay")
	var tr2: FakeTransport = created[1]
	tr2.events.append({"type": "close", "code": 1006, "reason": "gone"})
	s.poll()
	eq(s.get_reconnect_attempt(), 2, "bk_attempt2")
	check(is_equal_approx(float((sched[1] as Array)[1]), 2.0), "bk_delay_2")
	eq(s.state, NetSession.STATE_RECONNECTING, "bk_still_reconnecting")
	clk.now = 102.9
	s.poll()
	eq(created.size(), 2, "bk_waits_full_2s")
	clk.now = 103.0
	s.poll()
	eq(created.size(), 3, "bk_open_attempt2")
	var tr3: FakeTransport = created[2]
	tr3.events.append({"type": "close", "code": 1006, "reason": "gone"})
	s.poll()
	check(is_equal_approx(float((sched[2] as Array)[1]), 4.0), "bk_delay_4")
	clk.now += 4.0
	s.poll()
	eq(created.size(), 4, "bk_open_attempt3")
	var tr4: FakeTransport = created[3]
	tr4.events.append({"type": "close", "code": 1006, "reason": "gone"})
	s.poll()
	check(is_equal_approx(float((sched[3] as Array)[1]), 8.0), "bk_delay_8")
	clk.now += 8.0
	s.poll()
	eq(created.size(), 5, "bk_open_attempt4")
	var tr5: FakeTransport = created[4]
	tr5.events.append({"type": "close", "code": 1006, "reason": "gone"})
	s.poll()
	check(is_equal_approx(float((sched[4] as Array)[1]), 15.0), "bk_delay_15")
	clk.now += 15.0
	s.poll()
	eq(created.size(), 6, "bk_open_attempt5")
	var tr6: FakeTransport = created[5]
	tr6.events.append({"type": "close", "code": 1006, "reason": "gone"})
	s.poll()
	check(is_equal_approx(float((sched[5] as Array)[1]), 15.0), "bk_delay_capped_at_15")
	# Recover on the next attempt: open → auth.login → auth.ok → world.enter → snapshot.
	clk.now += 15.0
	s.poll()
	eq(created.size(), 7, "bk_open_attempt6")
	var tr7: FakeTransport = created[6]
	tr7.events.append({"type": "open"})
	s.poll()
	var auth7: Dictionary = _last_env(tr7, "auth.login")
	check(not auth7.is_empty(), "bk_re_auth_sent")
	eq(str((auth7["payload"] as Dictionary)["username"]), "alice", "bk_re_auth_user")
	_push_env(tr7, "auth.ok", {"token": "tk2", "character": {"id": 11, "name": "爱丽丝", "mapId": "placeholder_a"}})
	s.poll()
	_push_env(tr7, "world.snapshot", _snapshot_payload())
	s.poll()
	check(s.is_connected_ready(), "bk_ready_again")
	eq(s.get_reconnect_attempt(), 0, "bk_attempt_reset")
	eq(s.get_remote_players().size(), 1, "bk_snapshot_restores_remotes")
	tr7.events.append({"type": "close", "code": 1006, "reason": "gone"})
	s.poll()
	check(is_equal_approx(float((sched[sched.size() - 1] as Array)[1]), 1.0), "bk_backoff_reset_to_1s")


func test_retry_now_and_disconnect() -> void:
	var clk := FakeClock.new()
	clk.now = 200.0
	var ctx: Dictionary = _make_session(clk)
	var s: RefCounted = ctx["s"]
	var created: Array = ctx["created"]
	var tr: FakeTransport = _ready_session(ctx)
	tr.events.append({"type": "close", "code": 1006, "reason": "gone"})
	s.poll()
	eq(s.state, NetSession.STATE_RECONNECTING, "rt_reconnecting")
	check(s.retry_now(), "rt_retry_now_true")
	s.poll()
	eq(created.size(), 2, "rt_retry_now_opens_immediately")
	check(not s.retry_now(), "rt_retry_now_false_when_transport_open")
	var tr2: FakeTransport = created[1]
	# user disconnect while reconnecting: no further attempts
	s.stop()
	eq(s.state, NetSession.STATE_DISCONNECTED, "dc_state_disconnected")
	check(tr2.closed, "dc_transport_closed")
	clk.now += 100.0
	s.poll()
	eq(created.size(), 2, "dc_no_reconnect_after_user_disconnect")
	check(not s.retry_now(), "dc_retry_now_false_offline")
	eq(s.get_retry_delay_remaining(), 0.0, "dc_no_retry_delay_offline")


func test_bad_message_tolerance() -> void:
	var clk := FakeClock.new()
	clk.now = 300.0
	var ctx: Dictionary = _make_session(clk)
	var s: RefCounted = ctx["s"]
	var tr: FakeTransport = _ready_session(ctx)
	var warnings: Array = []
	s.protocol_warning.connect(func(m: String) -> void: warnings.append(m))
	var moves: Array = []
	s.remote_moved.connect(func(m: Dictionary) -> void: moves.append(m))
	_push_raw(tr, "{not json")
	s.poll()
	eq(s.get_bad_message_count(), 1, "bad_json_counted")
	eq(s.state, NetSession.STATE_CONNECTED, "bad_json_keeps_connection")
	check(warnings.size() == 1, "bad_json_warned")
	_push_env(tr, "totally.unknown", {"x": 1})
	s.poll()
	eq(s.get_unknown_type_count(), 1, "unknown_type_counted")
	eq(s.state, NetSession.STATE_CONNECTED, "unknown_type_keeps_connection")
	_push_raw(tr, JSON.stringify([1, 2, 3]))
	s.poll()
	eq(s.get_bad_message_count(), 2, "array_frame_rejected")
	_push_raw(tr, JSON.stringify({"v": 1, "id": "s-1", "type": "world.snapshot", "payload": {"mapId": "placeholder_a"}}))
	s.poll()
	eq(s.get_bad_message_count(), 3, "bad_snapshot_counted")
	eq(s.get_remote_players().size(), 1, "bad_snapshot_keeps_remotes")
	_push_env(tr, "player.move", {"characterId": 12, "pos": "oops", "yaw": 0})
	s.poll()
	eq(s.get_bad_message_count(), 4, "bad_move_counted")
	_push_env(tr, "chat.message", {"text": "no from"})
	s.poll()
	eq(s.get_bad_message_count(), 5, "bad_chat_counted")
	eq(moves.size(), 0, "bad_messages_no_events")
	# own echo shape (seq, no characterId) ignored
	_push_env(tr, "player.move", {"seq": 3, "pos": {"x": 1, "y": 0, "z": 1}, "yaw": 0})
	s.poll()
	# own characterId echoed ignored
	_push_env(tr, "player.move", {"characterId": 11, "pos": {"x": 1, "y": 0, "z": 1}, "yaw": 0, "serverTime": 1})
	s.poll()
	eq(moves.size(), 0, "own_move_echo_ignored")
	# a valid remote move still works
	_push_env(tr, "player.move", {"characterId": 12, "name": "小红", "pos": {"x": 5, "y": 0, "z": 7}, "yaw": 1.5, "serverTime": 2})
	s.poll()
	eq(moves.size(), 1, "valid_remote_move_emitted")
	check((moves[0] as Dictionary)["pos"] == Vector3(5, 0, 7) and is_equal_approx(float((moves[0] as Dictionary)["yaw"]), 1.5), "remote_move_values")
	eq(s.remote_moved.get_connections().size(), 1, "remote_move_signal_connected")


func test_handshake_error_fatal() -> void:
	var clk := FakeClock.new()
	clk.now = 400.0
	var ctx: Dictionary = _make_session(clk)
	var s: RefCounted = ctx["s"]
	var created: Array = ctx["created"]
	var errs: Array = []
	s.error_received.connect(func(code: String, msg: String, ref_id: String) -> void: errs.append([code, msg, ref_id]))
	check(s.start("alice", "wrong"), "he_start")
	var tr: FakeTransport = created[0]
	tr.events.append({"type": "open"})
	s.poll()
	var auth_id := str(_last_env(tr, "auth.login")["id"])
	_push_env(tr, "error", {"code": "AUTH_FAILED", "message": "用户名或密码错误", "refId": auth_id})
	s.poll()
	eq(s.state, NetSession.STATE_DISCONNECTED, "he_auth_failed_disconnects")
	eq(errs.size(), 1, "he_auth_failed_emitted")
	eq(str((errs[0] as Array)[0]), "AUTH_FAILED", "he_error_code")
	eq(str((errs[0] as Array)[1]), "用户名或密码错误", "he_error_message")
	clk.now += 100.0
	s.poll()
	eq(created.size(), 1, "he_auth_failed_no_reconnect_storm")
	# Bad input never opens a socket
	var s2: RefCounted = NetSession.new()
	var errs2: Array = []
	s2.error_received.connect(func(code: String, _m: String, _r: String) -> void: errs2.append(code))
	var created2: Array = []
	s2.transport_factory = func() -> RefCounted:
		var t: RefCounted = FakeTransport.new()
		created2.append(t)
		return t
	check(not s2.start("", "pw"), "he_empty_user_false")
	check(not s2.start("alice", ""), "he_empty_pass_false")
	s2.url = "http://127.0.0.1:8765"
	check(not s2.start("alice", "pw"), "he_bad_url_false")
	eq(created2.size(), 0, "he_bad_input_no_transport")
	check(errs2.has("CLIENT_INVALID_INPUT"), "he_invalid_input_code")
	check(errs2.has("CLIENT_BAD_URL"), "he_bad_url_code")
	# Runtime error after connected only shows the banner: stay connected.
	var ctx3: Dictionary = _make_session(clk)
	var s3: RefCounted = ctx3["s"]
	var tr3: FakeTransport = _ready_session(ctx3)
	var errs3: Array = []
	s3.error_received.connect(func(code: String, _m: String, _r: String) -> void: errs3.append(code))
	_push_env(tr3, "error", {"code": "CHAT_RATE_LIMITED", "message": "too fast"})
	s3.poll()
	eq(s3.state, NetSession.STATE_CONNECTED, "he_runtime_error_stays_connected")
	eq(errs3.size(), 1, "he_runtime_error_emitted")
	# a close during handshake (enter sent) leads to reconnect, not stuck
	var ctx4: Dictionary = _make_session(clk)
	var s4: RefCounted = ctx4["s"]
	s4.start("alice", "pw")
	var tr4: FakeTransport = ctx4["created"][0]
	tr4.events.append({"type": "open"})
	s4.poll()
	_push_env(tr4, "auth.ok", {"token": "tk", "character": {"id": 11, "name": "爱丽丝", "mapId": "placeholder_a"}})
	s4.poll()
	eq(s4.get_phase(), NetSession.PHASE_ENTER_SENT, "he_phase_enter_before_close")
	tr4.events.append({"type": "close", "code": 1001, "reason": "bye"})
	s4.poll()
	eq(s4.state, NetSession.STATE_RECONNECTING, "he_close_during_handshake_reconnects")
	eq(s4.get_phase(), NetSession.PHASE_IDLE, "he_phase_reset_on_close")


func test_timeouts() -> void:
	var clk := FakeClock.new()
	clk.now = 700.0
	var ctx: Dictionary = _make_session(clk)
	var s: RefCounted = ctx["s"]
	var created: Array = ctx["created"]
	s.connect_timeout = 2.0
	check(s.start("alice", "pw"), "to_start")
	clk.now = 701.9
	s.poll()
	eq(created.size(), 1, "to_not_before_connect_timeout")
	check(not (created[0] as FakeTransport).closed, "to_transport_still_open_before_timeout")
	clk.now = 702.0
	s.poll()
	eq(s.state, NetSession.STATE_RECONNECTING, "to_connect_timeout_reconnects")
	check((created[0] as FakeTransport).closed, "to_connect_timeout_closes_transport")
	# Next attempt opens; the socket opens, then the server stays silent during auth.
	clk.now = 703.0
	s.poll()
	eq(created.size(), 2, "to_second_attempt_after_backoff")
	var tr2: FakeTransport = created[1]
	tr2.events.append({"type": "open"})
	s.poll()
	eq(s.get_phase(), NetSession.PHASE_AUTH_SENT, "to_auth_sent")
	check(is_equal_approx(s.handshake_timeout, 10.0), "to_default_handshake_timeout")
	clk.now = 712.9
	s.poll()
	# During a reconnect attempt state stays RECONNECTING until snapshot; only
	# the handshake timeout must not fire yet.
	eq(s.state, NetSession.STATE_RECONNECTING, "to_handshake_not_timed_out_at_9_9s")
	eq(s.get_phase(), NetSession.PHASE_AUTH_SENT, "to_still_in_auth_at_9_9s")
	check(not tr2.closed, "to_transport_open_at_9_9s")
	clk.now = 713.0
	s.poll()
	eq(s.state, NetSession.STATE_RECONNECTING, "to_handshake_timeout_reconnects")
	check(tr2.closed, "to_handshake_timeout_closes_transport")
	# A live handshake (auth.ok then enter then snapshot) completes before the timeout.
	var ctx2: Dictionary = _make_session(clk)
	var s2: RefCounted = ctx2["s"]
	s2.start("alice", "pw")
	var tr3: FakeTransport = ctx2["created"][0]
	tr3.events.append({"type": "open"})
	s2.poll()
	clk.now += 3.0
	_push_env(tr3, "auth.ok", {"token": "tk", "character": {"id": 11, "name": "爱丽丝", "mapId": "placeholder_a"}})
	s2.poll()
	clk.now += 3.0
	_push_env(tr3, "world.snapshot", _snapshot_payload())
	s2.poll()
	check(s2.is_connected_ready(), "to_handshake_within_budget_ok")
	clk.now += 100.0
	s2.poll()
	check(s2.is_connected_ready(), "to_idle_sends_ping_not_timeout")
	clk.now += 46.0
	s2.poll()
	eq(s2.state, NetSession.STATE_RECONNECTING, "to_idle_pong_timeout_eventually")


func test_ping_pong() -> void:
	var clk := FakeClock.new()
	clk.now = 50.0
	var ctx: Dictionary = _make_session(clk)
	var s: RefCounted = ctx["s"]
	var tr: FakeTransport = _ready_session(ctx)
	# server → ping gets a pong with the same nonce
	_push_env(tr, "ping", {"nonce": "srv-1"})
	s.poll()
	var pong: Dictionary = _last_env(tr, "pong")
	eq(str((pong["payload"] as Dictionary).get("nonce", "")), "srv-1", "ping_pong_nonce")
	# heartbeat ping after 10 s
	clk.now = 60.0
	s.poll()
	var ping: Dictionary = _last_env(tr, "ping")
	check(not ping.is_empty(), "hb_ping_sent")
	var nonce := str((ping["payload"] as Dictionary).get("nonce", ""))
	check(nonce.begins_with("hb-"), "hb_ping_nonce", nonce)
	clk.now = 60.4
	_push_env(tr, "pong", {"nonce": nonce})
	s.poll()
	eq(s.get_latency_ms(), 400, "hb_latency_ms")
	var before := _count_env(tr, "ping")
	clk.now = 65.4
	s.poll()
	eq(_count_env(tr, "ping"), before, "hb_no_extra_ping_within_interval")
	# next ping at 70.0 goes unanswered → timeout after 45 s
	clk.now = 70.4
	s.poll()
	eq(_count_env(tr, "ping"), before + 1, "hb_second_ping_sent")
	clk.now = 115.0
	s.poll()
	eq(s.state, NetSession.STATE_CONNECTED, "hb_not_timed_out_at_44s")
	clk.now = 115.5
	s.poll()
	eq(s.state, NetSession.STATE_RECONNECTING, "hb_pong_timeout_reconnects")
	# stale pong for an old nonce is ignored
	var ctx2: Dictionary = _make_session(clk)
	var s2: RefCounted = ctx2["s"]
	var tr2: FakeTransport = _ready_session(ctx2)
	_push_env(tr2, "pong", {"nonce": "stale"})
	s2.poll()
	eq(s2.get_latency_ms(), -1, "hb_stale_pong_ignored")


func test_map_change() -> void:
	var clk := FakeClock.new()
	clk.now = 500.0
	var ctx: Dictionary = _make_session(clk)
	var s: RefCounted = ctx["s"]
	var tr: FakeTransport = _ready_session(ctx)
	var changes: Array = []
	s.map_changed.connect(func(mid: String, eid: String, spawn: Vector3, yaw: float) -> void:
		changes.append({"mapId": mid, "entranceId": eid, "spawn": spawn, "yaw": yaw})
	)
	check(s.send_map_change("placeholder_b", "to_placeholder_b"), "mc_send_ok")
	var sent: Dictionary = _last_env(tr, "world.map_change")
	var sp: Dictionary = sent["payload"]
	eq(str(sp["toMapId"]), "placeholder_b", "mc_send_to_map")
	eq(str(sp["entranceId"]), "to_placeholder_b", "mc_send_entrance")
	check(s.send_map_change("placeholder_a", ""), "mc_send_empty_entrance_ok")
	eq(str((_last_env(tr, "world.map_change")["payload"] as Dictionary)["entranceId"]), "entrance", "mc_empty_entrance_default")
	check(not s.send_map_change("", "x"), "mc_empty_map_rejected")
	_push_env(tr, "world.map_changed", {"mapId": "placeholder_b", "entranceId": "to_placeholder_b", "spawn": {"x": 1, "y": 0, "z": 2, "yaw": 0.25}})
	s.poll()
	eq(changes.size(), 1, "mc_changed_emitted")
	var c: Dictionary = changes[0]
	eq(str(c["mapId"]), "placeholder_b", "mc_changed_map")
	eq(str(c["entranceId"]), "to_placeholder_b", "mc_changed_entrance")
	check(c["spawn"] == Vector3(1, 0, 2) and is_equal_approx(float(c["yaw"]), 0.25), "mc_changed_spawn_yaw")
	eq(s.current_map_id, "placeholder_b", "mc_current_map_updated")
	eq(s.get_remote_players().size(), 0, "mc_remotes_cleared")
	# malformed map_changed is tolerated
	_push_env(tr, "world.map_changed", {"mapId": "placeholder_b"})
	s.poll()
	eq(s.get_bad_message_count(), 1, "mc_bad_payload_counted")
	eq(changes.size(), 1, "mc_bad_payload_not_emitted")
	eq(s.current_map_id, "placeholder_b", "mc_bad_payload_map_unchanged")


# --- Remote player visuals ------------------------------------------------------------

func test_remote_players() -> void:
	var rp: Node3D = RemotePlayers.new()
	add_child(rp)
	eq(rp.get_remote_count(), 0, "rp_empty")
	rp.apply_snapshot([
		{"characterId": 12, "name": "小红", "pos": Vector3(4, 0, 7), "yaw": 0.5},
		{"characterId": 13, "name": "小明", "pos": Vector3(0, 0, 2), "yaw": 1.0},
		{"characterId": 11, "name": "自己", "pos": Vector3(2, 0, 7), "yaw": 0.0},
		{"characterId": 12, "name": "重复", "pos": Vector3.ZERO, "yaw": 0.0},
		{"characterId": 0, "name": "坏", "pos": Vector3.ZERO, "yaw": 0.0},
	], 11)
	eq(rp.get_remote_count(), 2, "rp_self_dup_invalid_dropped")
	check(rp.has_remote(12) and rp.has_remote(13) and not rp.has_remote(11), "rp_ids")
	eq(rp.get_remote_name(12), "小红", "rp_name_12")
	eq(rp.get_remote_name(13), "小明", "rp_name_13")
	var n12: Node3D = rp.get_remote_node(12)
	check(n12 != null and n12.position == Vector3(4, 0, 7), "rp_node_at_snapshot_pos")
	var mesh12: MeshInstance3D = n12.find_child("Body", true, false) as MeshInstance3D
	var n13: Node3D = rp.get_remote_node(13)
	var mesh13: MeshInstance3D = n13.find_child("Body", true, false) as MeshInstance3D
	check(mesh12 != null and mesh12.mesh is CapsuleMesh, "rp_capsule_body")
	check(mesh12.material_override != null and mesh12.material_override == mesh13.material_override, "rp_material_shared")
	check(mesh12.mesh == mesh13.mesh, "rp_mesh_shared")
	var label: Label3D = n12.find_child("NameLabel", true, false) as Label3D
	check(label != null and label.text == "小红" and label.billboard == BaseMaterial3D.BILLBOARD_ENABLED, "rp_label3d_style")
	check(label.font != null, "rp_label_font_set")
	# diff: snapshot with only 12 → 13 removed, 12 reused, position snapped
	rp.apply_snapshot([
		{"characterId": 12, "name": "小红", "pos": Vector3(6, 0, 7), "yaw": 0.0},
	], 11)
	eq(rp.get_remote_count(), 1, "rp_diff_removes_missing")
	check(not rp.has_remote(13), "rp_13_removed")
	check(rp.get_remote_node(12) == n12, "rp_12_node_reused")
	eq(n12.position, Vector3(6, 0, 7), "rp_snapshot_snaps_position")
	# player.move → target updated, interpolated over frames
	rp.apply_move({"characterId": 12, "name": "小红", "pos": Vector3(10, 0, 7), "yaw": 1.2})
	eq(rp.get_target_position(12), Vector3(10, 0, 7), "rp_move_target")
	eq(n12.position, Vector3(6, 0, 7), "rp_move_not_instant")
	rp._process(0.05)
	check(n12.position.x > 6.0 and n12.position.x < 10.0, "rp_interpolates", str(n12.position))
	var visual: Node3D = n12.find_child("Visual", true, false) as Node3D
	check(visual.rotation.y > 0.0 and visual.rotation.y < 1.2, "rp_yaw_interpolates", str(visual.rotation.y))
	for i in 40:
		rp._process(0.05)
	check(n12.position.distance_to(Vector3(10, 0, 7)) < 0.05, "rp_converges_to_target", str(n12.position))
	check(absf(visual.rotation.y - 1.2) < 0.05, "rp_yaw_converges", str(visual.rotation.y))
	# unknown id in a move is spawned on demand
	rp.apply_move({"characterId": 21, "name": "新来的", "pos": Vector3(1, 0, 1), "yaw": 0.0})
	eq(rp.get_remote_count(), 2, "rp_move_spawns_unknown")
	eq(rp.get_remote_name(21), "新来的", "rp_new_name")
	# empty name keeps the existing label text
	rp.apply_move({"characterId": 12, "name": "", "pos": Vector3(10, 0, 7), "yaw": 1.2})
	eq(rp.get_remote_name(12), "小红", "rp_empty_name_keeps_label")
	# invalid id ignored
	rp.apply_move({"characterId": 0, "pos": Vector3.ZERO, "yaw": 0.0})
	eq(rp.get_remote_count(), 2, "rp_invalid_move_ignored")
	rp.clear()
	eq(rp.get_remote_count(), 0, "rp_clear_empties")
	remove_child(rp)
	rp.free()


# --- UI -------------------------------------------------------------------------------

func test_ui() -> void:
	var ui: CanvasLayer = NetUI.new()
	add_child(ui)
	eq(ui.get_url(), "ws://127.0.0.1:8765", "ui_default_url")
	eq(ui.get_username(), "", "ui_default_user_empty")
	check(not ui.is_typing(), "ui_not_typing_initially")
	check(not ui.is_banner_visible(), "ui_banner_hidden_initially")
	var logins: Array = []
	ui.login_requested.connect(func(url: String, u: String, p: String) -> void: logins.append([url, u, p]))
	ui.set_inputs("ws://127.0.0.1:9000", "bob", "secret")
	ui.get_connect_button().pressed.emit()
	eq(logins.size(), 1, "ui_login_signal")
	eq(str((logins[0] as Array)[0]), "ws://127.0.0.1:9000", "ui_login_url")
	eq(str((logins[0] as Array)[1]), "bob", "ui_login_user")
	eq(str((logins[0] as Array)[2]), "secret", "ui_login_pass")
	ui.set_status(NetSession.STATE_RECONNECTING, "重连中（服务器不可用）")
	ui.set_counts(7, 3)
	ui.set_character("鲍勃", "placeholder_b")
	var chat: Array = []
	ui.chat_submitted.connect(func(t: String) -> void: chat.append(t))
	var input: LineEdit = ui.get_chat_input()
	input.text = "   "
	input.text_submitted.emit("   ")
	eq(chat.size(), 0, "ui_chat_empty_not_submitted")
	input.text = "  你好世界  "
	input.text_submitted.emit("  你好世界  ")
	eq(chat.size(), 1, "ui_chat_submitted")
	eq(str(chat[0]), "你好世界", "ui_chat_trimmed")
	eq(input.text, "", "ui_chat_input_cleared")
	ui.append_chat("小红", "欢迎来到起始镇")
	var logged: String = (ui as Variant).get("_chat_log").get_parsed_text()
	check(logged.contains("小红：欢迎来到起始镇"), "ui_chat_log_line", logged)
	ui.append_system("已连接服务器")
	check((ui as Variant).get("_chat_log").get_parsed_text().contains("· 已连接服务器"), "ui_chat_system_line")
	# reconnect banner
	ui.show_reconnect(3, 4.0)
	check(ui.is_banner_visible() and ui.is_reconnect_banner(), "ui_reconnect_banner_visible")
	check(ui.get_banner_text().contains("服务器不可用"), "ui_reconnect_text", ui.get_banner_text())
	check(ui.get_banner_text().contains("第 3 次"), "ui_reconnect_attempt_text", ui.get_banner_text())
	var retries: Array = []
	ui.retry_requested.connect(func() -> void: retries.append(1))
	(ui as Variant).get("_banner_retry").pressed.emit()
	eq(retries.size(), 1, "ui_retry_signal")
	# close keeps it hidden across further reconnect updates
	(ui as Variant).get("_banner_close").pressed.emit()
	check(not ui.is_banner_visible(), "ui_banner_closed")
	ui.show_reconnect(4, 14.0)
	check(not ui.is_banner_visible(), "ui_closed_reconnect_banner_stays_hidden")
	# an error re-opens it in error style
	ui.show_error("CHAT_RATE_LIMITED：聊天太快了")
	check(ui.is_banner_visible() and not ui.is_reconnect_banner(), "ui_error_banner_visible")
	check(ui.get_banner_text().contains("CHAT_RATE_LIMITED"), "ui_error_banner_text")
	ui.hide_banner()
	check(not ui.is_banner_visible(), "ui_hide_banner")
	ui.show_reconnect(1, 1.0)
	check(ui.is_banner_visible(), "ui_banner_reappears_after_hide")
	# connection state button enable/disable
	ui.set_connection_state(NetSession.STATE_CONNECTING)
	check(ui.get_connect_button().disabled, "ui_connect_button_disabled_connecting")
	ui.set_connection_state(NetSession.STATE_CONNECTED)
	check(ui.get_connect_button().disabled and not (ui as Variant).get("_disconnect_button").disabled, "ui_connected_button_state")
	ui.set_connection_state(NetSession.STATE_DISCONNECTED)
	check(not ui.get_connect_button().disabled and (ui as Variant).get("_disconnect_button").disabled, "ui_offline_button_state")
	# typing focus
	ui.focus_chat()
	check(ui.is_typing(), "ui_typing_after_focus")
	ui.release_chat_focus()
	check(not ui.is_typing(), "ui_not_typing_after_release")
	# disconnected button
	var disconnects: Array = []
	ui.disconnect_requested.connect(func() -> void: disconnects.append(1))
	(ui as Variant).get("_disconnect_button").disabled = false
	(ui as Variant).get("_disconnect_button").pressed.emit()
	eq(disconnects.size(), 1, "ui_disconnect_signal")
	remove_child(ui)
	ui.free()


# --- Controller against a mock world ------------------------------------------------

func test_controller() -> void:
	var clk := FakeClock.new()
	clk.now = 1000.0
	var mock := MockWorld.new()
	add_child(mock)
	var ctrl: Node = NetController.new()
	ctrl.read_cli_args = false
	ctrl.clock = Callable(clk, "now_fn")
	var created: Array = []
	ctrl.transport_factory = func() -> RefCounted:
		var t: RefCounted = FakeTransport.new()
		created.append(t)
		return t
	add_child(ctrl)
	ctrl.setup(mock, mock)
	ctrl.ui.set_inputs("ws://127.0.0.1:8765", "alice", "pw")
	check(ctrl.connect_from_ui(), "ctrl_connect_started")
	eq(ctrl.session.state, NetSession.STATE_CONNECTING, "ctrl_state_connecting")
	eq(created.size(), 1, "ctrl_transport_created")
	var tr: FakeTransport = created[0]
	tr.events.append({"type": "open"})
	ctrl._physics_process(0.016)
	var auth: Dictionary = _last_env(tr, "auth.login")
	eq(str((auth["payload"] as Dictionary).get("username", "")), "alice", "ctrl_auth_username")
	_push_env(tr, "auth.ok", {"token": "tk", "character": {"id": 11, "name": "爱丽丝", "mapId": "placeholder_a"}})
	ctrl._physics_process(0.016)
	eq(str((_last_env(tr, "world.enter")["payload"] as Dictionary).get("mapId", "")), "placeholder_a", "ctrl_enter_local_map")
	_push_env(tr, "world.snapshot", _snapshot_payload())
	ctrl._physics_process(0.016)
	eq(ctrl.session.state, NetSession.STATE_CONNECTED, "ctrl_connected")
	eq(mock.snapshot_calls.size(), 1, "ctrl_snapshot_applied_to_world")
	var snap_call: Dictionary = mock.snapshot_calls[0]
	check(snap_call["pos"] == Vector3(2, 0, 7) and str(snap_call["mapId"]) == "placeholder_a", "ctrl_snapshot_values")
	eq(ctrl.remote_players.get_remote_count(), 1, "ctrl_remote_spawned")
	eq(ctrl.remote_players.get_remote_name(12), "小红", "ctrl_remote_name")
	# The snapshot tick itself resets move tracking, so the first player.move
	# (seq 0, the snapshot pose) goes out immediately after the snapshot.
	eq(_count_env(tr, "player.move"), 1, "ctrl_move_after_snapshot_tick")
	eq(int((_last_env(tr, "player.move")["payload"] as Dictionary)["seq"]), 0, "ctrl_move_seq0")
	# a moved pose is uploaded at the next ~10 Hz slot with the next seq
	mock.feet = Vector3(3.0, 0.0, 7.0)
	clk.now = 1001.0
	ctrl._physics_process(0.016)
	eq(_count_env(tr, "player.move"), 2, "ctrl_move_sent")
	var mv: Dictionary = _last_env(tr, "player.move")["payload"]
	eq(int(mv["seq"]), 1, "ctrl_move_seq1")
	check((mv["pos"] as Dictionary)["x"] == 3.0, "ctrl_move_pos")
	# unchanged pose → no new frame within a second of physics ticks
	clk.now = 1002.0
	ctrl._physics_process(0.016)
	eq(_count_env(tr, "player.move"), 2, "ctrl_move_skips_unchanged")
	# remote move
	_push_env(tr, "player.move", {"characterId": 12, "name": "小红", "pos": {"x": 5, "y": 0, "z": 7}, "yaw": 1.0, "serverTime": 5})
	ctrl._physics_process(0.016)
	check(ctrl.remote_players.get_target_position(12).distance_to(Vector3(5, 0, 7)) < 0.001, "ctrl_remote_move_target")
	# chat through UI signal path
	ctrl.ui.focus_chat()
	check(ctrl.is_ui_typing(), "ctrl_typing_focus")
	clk.now = 1003.0
	var input: LineEdit = ctrl.ui.get_chat_input()
	input.text = "你好"
	input.text_submitted.emit("你好")
	eq(_count_env(tr, "chat.send"), 1, "ctrl_chat_sent")
	eq(str((_last_env(tr, "chat.send")["payload"] as Dictionary)["text"]), "你好", "ctrl_chat_payload")
	_push_env(tr, "chat.message", {"channel": "map", "from": {"characterId": 12, "name": "小红"}, "text": "欢迎", "serverTime": 6})
	ctrl._physics_process(0.016)
	var chat_log: String = ctrl.ui.get("_chat_log").get_parsed_text()
	check(chat_log.contains("小红：欢迎"), "ctrl_chat_shown", chat_log)
	# server error → banner, no crash
	_push_env(tr, "error", {"code": "CHAT_RATE_LIMITED", "message": "聊天太快了"})
	ctrl._physics_process(0.016)
	check(ctrl.ui.is_banner_visible() and ctrl.ui.get_banner_text().contains("CHAT_RATE_LIMITED"), "ctrl_error_banner", ctrl.ui.get_banner_text())
	# local map change → world.map_change sent
	ctrl.on_local_map_changed("placeholder_b", "to_placeholder_b")
	var mc: Dictionary = _last_env(tr, "world.map_change")["payload"]
	eq(str(mc.get("toMapId", "")), "placeholder_b", "ctrl_map_change_sent")
	eq(str(mc.get("entranceId", "")), "to_placeholder_b", "ctrl_map_change_entrance")
	# server world.map_changed → world hook + remotes cleared
	_push_env(tr, "world.map_changed", {"mapId": "placeholder_b", "entranceId": "to_placeholder_b", "spawn": {"x": 1, "y": 0, "z": 2, "yaw": 0.5}})
	ctrl._physics_process(0.016)
	eq(mock.map_calls.size(), 1, "ctrl_map_changed_applied_to_world")
	eq(ctrl.remote_players.get_remote_count(), 0, "ctrl_remotes_cleared_on_map_change")
	# reconnect flow
	tr.events.append({"type": "close", "code": 1006, "reason": "gone"})
	clk.now = 1004.0
	ctrl._physics_process(0.016)
	eq(ctrl.session.state, NetSession.STATE_RECONNECTING, "ctrl_reconnecting")
	check(ctrl.ui.is_reconnect_banner(), "ctrl_reconnect_banner")
	check(ctrl.ui.get_banner_text().contains("重连"), "ctrl_reconnect_banner_text", ctrl.ui.get_banner_text())
	clk.now = 1005.0
	ctrl._physics_process(0.016)
	eq(created.size(), 2, "ctrl_reconnect_transport_created")
	var tr2: FakeTransport = created[1]
	tr2.events.append({"type": "open"})
	ctrl._physics_process(0.016)
	var auth2: Dictionary = _last_env(tr2, "auth.login")
	eq(str((auth2["payload"] as Dictionary)["username"]), "alice", "ctrl_relogin")
	_push_env(tr2, "auth.ok", {"token": "tk-2", "character": {"id": 11, "name": "爱丽丝", "mapId": "placeholder_b"}})
	ctrl._physics_process(0.016)
	eq(str((_last_env(tr2, "world.enter")["payload"] as Dictionary)["mapId"]), "placeholder_b", "ctrl_reenter_current_map")
	_push_env(tr2, "world.snapshot", {
		"mapId": "placeholder_b",
		"self": {"characterId": 11, "name": "爱丽丝", "pos": {"x": 1.0, "y": 0.0, "z": 2.0}, "yaw": 0.5},
		"players": [
			{"characterId": 31, "name": "路人甲", "pos": {"x": 3.0, "y": 0.0, "z": 1.0}, "yaw": 0.0},
			{"characterId": 32, "name": "路人乙", "pos": {"x": 4.0, "y": 0.0, "z": 1.0}, "yaw": 0.0},
		],
		"serverTime": 2000,
	})
	ctrl._physics_process(0.016)
	eq(ctrl.session.state, NetSession.STATE_CONNECTED, "ctrl_reconnected")
	eq(ctrl.remote_players.get_remote_count(), 2, "ctrl_remotes_restored_from_snapshot")
	check(ctrl.remote_players.has_remote(31) and ctrl.remote_players.has_remote(32), "ctrl_restored_ids")
	check(not ctrl.ui.is_reconnect_banner(), "ctrl_banner_hidden_after_reconnect")
	eq(mock.snapshot_calls.size(), 2, "ctrl_second_snapshot_applied")
	# retry button while offline: disconnected → reconnects from UI inputs
	ctrl.disconnect_from_ui()
	eq(ctrl.session.state, NetSession.STATE_DISCONNECTED, "ctrl_user_disconnect")
	eq(ctrl.remote_players.get_remote_count(), 0, "ctrl_remotes_cleared_on_disconnect")
	check(ctrl.ui.get_banner() != null, "ctrl_banner_exists")
	ctrl.retry_now()
	eq(ctrl.session.state, NetSession.STATE_CONNECTING, "ctrl_retry_reconnects_from_offline")
	remove_child(ctrl)
	ctrl.free()
	remove_child(mock)
	mock.free()
