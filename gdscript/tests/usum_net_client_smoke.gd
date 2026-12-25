extends Node
## G2 self-contained network smoke test.
##
## Spins up an in-process WebSocket mock server (TCPServer + server-side
## WebSocketPeer.accept_stream) on 127.0.0.1:<ephemeral>, drives UsumNetClient
## through the full protocol script (auth -> world -> moves -> chat -> error ->
## malformed frames -> abrupt drop -> reconnect -> failed), and unit-tests the
## interpolator and the peer view. No external server, no Java, no network.
##
## Run: godot_run_headless(project_path="D:\\Code\\pokeworld",
##        scene="gdscript/tests/usum_net_client_smoke.tscn", timeout_ms=180000)
## Prints PASS/FAIL lines and a final "SUMMARY pass=N fail=M".

const ClientScript = preload("res://gdscript/net/usum_net_client.gd")
const MockServerScript = preload("res://gdscript/tests/usum_net_mock_server.gd")
const InterpolatorScript = preload("res://gdscript/net/usum_net_interpolator.gd")
const PeerViewScript = preload("res://gdscript/net/usum_net_peer_view.gd")

var _mock = null
var _passes: int = 0
var _fails: int = 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_interpolator()
	await _test_client_flow()
	await _test_peer_view()
	if _mock != null:
		_mock.stop_listening()
	await get_tree().process_frame
	await get_tree().process_frame
	print("SUMMARY pass=%d fail=%d" % [_passes, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------------------
# Assertions / waiting
# ---------------------------------------------------------------------------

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


## Pump the mock + wait frames until pred() is true or timeout_s elapsed.
## Returns true when pred() became true before the timeout.
func _pump(timeout_s: float, pred: Callable) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if _mock != null:
			_mock.poll()
		await get_tree().process_frame
		if pred.call():
			return true
	return false


func _sleep(seconds: float) -> void:
	await _pump(seconds, func(): return false)


# ---------------------------------------------------------------------------
# Signal recorders
# ---------------------------------------------------------------------------

func _rec_state(state: String, rec: Dictionary) -> void:
	rec["states"].append(state)


func _rec_connected(rec: Dictionary) -> void:
	rec["connected"] = int(rec["connected"]) + 1


func _rec_disconnected(reason: String, rec: Dictionary) -> void:
	rec["disconnected"].append(reason)


func _rec_auth_ok(character: Dictionary, rec: Dictionary) -> void:
	rec["auth_ok"].append(character)


func _rec_snapshot(snapshot: Dictionary, rec: Dictionary) -> void:
	rec["snapshots"].append(snapshot)


func _rec_player_moved(state: Dictionary, rec: Dictionary) -> void:
	rec["player_moved"].append(state)


func _rec_map_changed(payload: Dictionary, rec: Dictionary) -> void:
	rec["map_changed"].append(payload)


func _rec_chat(payload: Dictionary, rec: Dictionary) -> void:
	rec["chat"].append(payload)


func _rec_server_error(code: String, message: String, ref_id: String, rec: Dictionary) -> void:
	rec["errors"].append([code, message, ref_id])


func _rec_pong(payload: Dictionary, rec: Dictionary) -> void:
	rec["pong"].append(payload)


func _rec_response(request_id: String, msg_type: String, payload: Dictionary, rec: Dictionary) -> void:
	rec["responses"].append([request_id, msg_type, payload])


func _make_client() -> Dictionary:
	var client = ClientScript.new()
	client.name = "NetClient"
	add_child(client)
	var rec: Dictionary = {
		"states": [], "connected": 0, "disconnected": [], "auth_ok": [],
		"snapshots": [], "player_moved": [], "map_changed": [], "chat": [],
		"errors": [], "pong": [], "responses": [],
	}
	client.connection_state_changed.connect(_rec_state.bind(rec))
	client.connected.connect(_rec_connected.bind(rec))
	client.disconnected.connect(_rec_disconnected.bind(rec))
	client.auth_ok.connect(_rec_auth_ok.bind(rec))
	client.world_snapshot.connect(_rec_snapshot.bind(rec))
	client.player_moved.connect(_rec_player_moved.bind(rec))
	client.map_changed.connect(_rec_map_changed.bind(rec))
	client.chat_message.connect(_rec_chat.bind(rec))
	client.server_error.connect(_rec_server_error.bind(rec))
	client.pong.connect(_rec_pong.bind(rec))
	client.response.connect(_rec_response.bind(rec))
	return {"client": client, "rec": rec}


func _last_response(rec: Dictionary) -> Array:
	if rec["responses"].is_empty():
		return []
	return rec["responses"][rec["responses"].size() - 1]


func _last_error(rec: Dictionary) -> Array:
	if rec["errors"].is_empty():
		return []
	return rec["errors"][rec["errors"].size() - 1]


# ---------------------------------------------------------------------------
# Interpolator unit tests (fabricated timestamps, no network)
# ---------------------------------------------------------------------------

func _test_interpolator() -> void:
	var interp = InterpolatorScript.new()
	_check("interp.empty_sample_not_found", not bool(interp.sample(5)["found"]))
	interp.interpolation_delay_ms = 0.0
	_check("interp.upsert_first", interp.upsert(5, Vector3(0, 0, 0), 0.0, 1000.0))
	_check("interp.count_one", interp.count() == 1)

	var before: Dictionary = interp.sample(5, 900.0)
	_check("interp.before_first_clamps", bool(before["found"]) and (before["pos"] as Vector3).is_equal_approx(Vector3.ZERO) and is_equal_approx(float(before["yaw"]), 0.0))

	_check("interp.upsert_second", interp.upsert(5, Vector3(10, 0, 0), 2.0, 2000.0))
	var mid: Dictionary = interp.sample(5, 1500.0)
	_check("interp.mid_pos_between", bool(mid["found"]) and (mid["pos"] as Vector3).is_equal_approx(Vector3(5, 0, 0)), "pos=%s" % str(mid["pos"]))
	_check("interp.mid_yaw_between", is_equal_approx(float(mid["yaw"]), 1.0), "yaw=%f" % float(mid["yaw"]))
	var after: Dictionary = interp.sample(5, 2500.0)
	_check("interp.after_last_clamps", (after["pos"] as Vector3).is_equal_approx(Vector3(10, 0, 0)) and is_equal_approx(float(after["yaw"]), 2.0))

	var stale_ok: bool = interp.upsert(5, Vector3(99, 0, 0), 0.0, 1500.0)
	var still: Dictionary = interp.sample(5, 2000.0)
	_check("interp.stale_ignored", not stale_ok and (still["pos"] as Vector3).is_equal_approx(Vector3(10, 0, 0)))

	# Render time derived from clock - interpolation_delay.
	var interp_c = InterpolatorScript.new()
	interp_c.interpolation_delay_ms = 100.0
	interp_c.upsert(3, Vector3(0, 0, 0), 0.0, 1000.0)
	interp_c.upsert(3, Vector3(20, 0, 0), 0.0, 2000.0)
	interp_c.clock_ms = 1600.0
	var via_clock: Dictionary = interp_c.sample(3)
	_check("interp.clock_minus_delay", (via_clock["pos"] as Vector3).is_equal_approx(Vector3(10, 0, 0)), "pos=%s" % str(via_clock["pos"]))
	interp_c.clock_ms = 2150.0
	var clamped_clock: Dictionary = interp_c.sample(3)
	_check("interp.clock_after_last_clamps", (clamped_clock["pos"] as Vector3).is_equal_approx(Vector3(20, 0, 0)))

	# Shortest-arc yaw wrap: 3.0 -> -3.0 crosses +pi, not 0.
	var interp_w = InterpolatorScript.new()
	interp_w.upsert(4, Vector3.ZERO, 3.0, 0.0)
	interp_w.upsert(4, Vector3.ZERO, -3.0, 1000.0)
	var wrapped: Dictionary = interp_w.sample(4, 500.0)
	_check("interp.yaw_shortest_arc", absf(absf(float(wrapped["yaw"])) - PI) < 0.01, "yaw=%f" % float(wrapped["yaw"]))

	# Numeric key normalisation (JSON numbers arrive as float).
	var interp_k = InterpolatorScript.new()
	interp_k.upsert(2.0, Vector3(1, 0, 0), 0.0, 0.0)
	_check("interp.key_normalised", interp_k.has(2) and interp_k.has("2") and interp_k.has(2.0))

	# Equal timestamp overwrites target with a zero-length span.
	var interp_e = InterpolatorScript.new()
	interp_e.upsert(1, Vector3(1, 0, 0), 0.0, 100.0)
	interp_e.upsert(1, Vector3(2, 0, 0), 0.0, 100.0)
	_check("interp.equal_timestamp_accepted", (interp_e.sample(1, 100.0)["pos"] as Vector3).is_equal_approx(Vector3(2, 0, 0)))

	# Backwards clock reset (> clock_reset_backwards_ms) snaps to the new time.
	var interp_r = InterpolatorScript.new()
	interp_r.upsert(1, Vector3(1, 0, 0), 0.0, 10000.0)
	interp_r.upsert(1, Vector3(2, 0, 0), 0.0, 2000.0)
	_check("interp.clock_reset_accepted", (interp_r.sample(1, 2000.0)["pos"] as Vector3).is_equal_approx(Vector3(2, 0, 0)))

	# prune removes stale characters.
	var interp_p = InterpolatorScript.new()
	interp_p.upsert(5, Vector3.ZERO, 0.0, 0.0)
	interp_p.upsert(6, Vector3.ZERO, 0.0, 0.0)
	interp_p.upsert(7, Vector3.ZERO, 0.0, 0.0)
	var removed: int = interp_p.prune([5, "6"])
	_check("interp.prune_removes_stale", removed == 1 and interp_p.count() == 2 and not interp_p.has(7) and interp_p.has(6) and interp_p.has(5), "removed=%d count=%d" % [removed, interp_p.count()])
	_check("interp.prune_keeps_all", interp_p.prune([5, 6]) == 0 and interp_p.count() == 2)
	_check("interp.remove", interp_p.remove(5) and not interp_p.remove(5) and interp_p.count() == 1)
	interp_p.clear()
	_check("interp.clear", interp_p.count() == 0)


# ---------------------------------------------------------------------------
# Client flow against the in-process mock
# ---------------------------------------------------------------------------

func _test_client_flow() -> void:
	_mock = MockServerScript.new()
	var listening: bool = _mock.start()
	_check("mock.listen", listening, "TCPServer failed to listen on 127.0.0.1")
	if not listening:
		return
	var port: int = _mock.get_port()
	_check("mock.ephemeral_port", port > 0, "port=%d" % port)
	var url := "ws://127.0.0.1:%d" % port
	var c := _make_client()
	var client = c["client"]
	var rec: Dictionary = c["rec"]

	# --- connect ---------------------------------------------------------
	_check("connect.not_connected_initially", client.get_state() == "disconnected")
	var started: bool = client.connect_to_server(url)
	_check("connect.returns_true", started)
	_check("connect.state_connecting", client.get_state() == "connecting", "state=%s" % client.get_state())
	var ok: bool = await _pump(6.0, func(): return client.get_state() == "connected" and int(rec["connected"]) >= 1)
	_check("connect.connected_state_and_signal", ok, "state=%s connected=%d" % [client.get_state(), int(rec["connected"])])
	ok = await _pump(6.0, func(): return _mock.get_open_client_count() == 1)
	_check("mock.accepted_ws_client", ok, "open=%d" % _mock.get_open_client_count())

	# --- login / auth.login envelope --------------------------------------
	var login_ret: bool = client.login("ash", "pikachu")
	_check("login.returns_true", login_ret)
	_check("login.state_authenticating", client.get_state() == "authenticating", "state=%s" % client.get_state())
	ok = await _pump(6.0, func(): return _mock.count_received("auth.login") >= 1)
	_check("auth_login.received_by_server", ok)
	if not ok:
		return
	var login_msg: Dictionary = _mock.get_received_of_type("auth.login")[0]
	var login_id: String = login_msg["id"]
	_check("auth_login.envelope_v1", int(login_msg["v"]) == 1)
	_check("auth_login.envelope_id_pattern", login_id == "c-000001", "id=%s" % login_id)
	_check("auth_login.envelope_four_keys", login_msg["msg"].size() == 4 and login_msg["msg"].has("v") and login_msg["msg"].has("id") and login_msg["msg"].has("type") and login_msg["msg"].has("payload"))
	_check("auth_login.payload_fields", str(login_msg["payload"].get("username", "")) == "ash" and str(login_msg["payload"].get("password", "")) == "pikachu")

	# --- auth.ok (s-<same suffix> pairs with c-<suffix>) -------------------
	var cid: int = _mock.get_latest_client_id()
	_mock.send_to(cid, "auth.ok", {
		"token": "tok-test-12345678",
		"character": {"id": 7, "name": "Ash", "mapId": "area_3070"},
	}, "s-" + login_id.substr(2))
	ok = await _pump(6.0, func(): return rec["auth_ok"].size() == 1 and client.get_state() == "connected")
	_check("auth_ok.signal_and_state_connected", ok, "state=%s auth_ok=%d" % [client.get_state(), rec["auth_ok"].size()])
	if rec["auth_ok"].size() >= 1:
		var ch: Dictionary = rec["auth_ok"][0]
		_check("auth_ok.character_fields", int(ch.get("id", -1)) == 7 and str(ch.get("name", "")) == "Ash" and str(ch.get("mapId", "")) == "area_3070")
	_check("auth_ok.token_stored", client.get_token() == "tok-test-12345678")
	_check("auth_ok.authenticated_flag", client.is_authenticated())
	var resp1: Array = _last_response(rec)
	_check("response.pairs_auth_ok_to_login", resp1.size() == 3 and str(resp1[0]) == login_id and str(resp1[1]) == "auth.ok", "resp=%s" % str(resp1))

	# --- world.enter -------------------------------------------------------
	var enter_ret: bool = client.enter_world("area_3070", "south")
	_check("enter_world.returns_true_when_authed", enter_ret)
	ok = await _pump(6.0, func(): return _mock.count_received("world.enter") >= 1)
	_check("world_enter.received_by_server", ok)
	var enter_msg: Dictionary = _mock.get_received_of_type("world.enter")[0]
	var enter_id: String = enter_msg["id"]
	_check("world_enter.payload", str(enter_msg["payload"].get("mapId", "")) == "area_3070" and str(enter_msg["payload"].get("entranceId", "")) == "south", "payload=%s" % str(enter_msg["payload"]))

	# --- world.snapshot ----------------------------------------------------
	_mock.send_to(cid, "world.snapshot", {
		"mapId": "area_3070",
		"self": {"characterId": 7, "name": "Ash", "pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "yaw": 0.0},
		"players": [
			{"characterId": 7, "name": "Ash", "pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "yaw": 0.0},
			{"characterId": 8, "name": "Gary", "pos": {"x": 2.0, "y": 0.0, "z": 1.0}, "yaw": 0.5},
		],
		"serverTime": 1700000000000,
	}, "s-" + enter_id.substr(2))
	ok = await _pump(6.0, func(): return rec["snapshots"].size() == 1 and client.get_state() == "in_world")
	_check("world_snapshot.signal_and_state_in_world", ok, "state=%s snapshots=%d" % [client.get_state(), rec["snapshots"].size()])
	if rec["snapshots"].size() >= 1:
		var snap: Dictionary = rec["snapshots"][0]
		var self_v = snap.get("self", {})
		_check("world_snapshot.self_present", self_v is Dictionary and int(self_v.get("characterId", -1)) == 7 and str(self_v.get("name", "")) == "Ash")
		_check("world_snapshot.players_present", snap.get("players", []) is Array and (snap.get("players", []) as Array).size() == 2)
	var resp2: Array = _last_response(rec)
	_check("response.pairs_snapshot_to_world_enter", resp2.size() == 3 and str(resp2[0]) == enter_id and str(resp2[1]) == "world.snapshot", "resp=%s" % str(resp2))
	_check("world.current_map_and_entrance", client.get_current_map_id() == "area_3070" and client.get_current_entrance_id() == "south")

	# --- player.move c2s ---------------------------------------------------
	var move_id1: String = client.send_move(Vector3(1.0, 0.0, 2.0), 0.5)
	_check("send_move.returns_id", move_id1.begins_with("c-"), "id=%s" % move_id1)
	ok = await _pump(6.0, func(): return _mock.count_received("player.move") >= 1)
	_check("player_move.received_by_server", ok)
	if ok:
		var m1: Dictionary = _mock.get_received_of_type("player.move")[0]
		var p1: Dictionary = m1["payload"]
		_check("player_move.payload_seq0", int(p1.get("seq", -1)) == 0, "payload=%s" % str(p1))
		_check("player_move.payload_pos", p1.get("pos", {}) is Dictionary and is_equal_approx(float(p1["pos"].get("x", 0.0)), 1.0) and is_equal_approx(float(p1["pos"].get("y", 0.0)), 0.0) and is_equal_approx(float(p1["pos"].get("z", 0.0)), 2.0))
		_check("player_move.payload_yaw", is_equal_approx(float(p1.get("yaw", -1.0)), 0.5))
	var move_id2: String = client.send_move(Vector3(1.5, 0.0, 2.5), 0.75)
	ok = await _pump(6.0, func(): return _mock.count_received("player.move") >= 2)
	_check("player_move.second_seq1", ok and int(_mock.get_received_of_type("player.move")[1]["payload"].get("seq", -1)) == 1)

	# --- player.move s2c ---------------------------------------------------
	_mock.send_to(cid, "player.move", {
		"characterId": 8, "name": "Gary",
		"pos": {"x": 2.5, "y": 0.0, "z": 2.0}, "yaw": 0.25, "serverTime": 1700000000123,
	})
	ok = await _pump(6.0, func(): return rec["player_moved"].size() == 1)
	_check("player_moved.signal", ok)
	if rec["player_moved"].size() >= 1:
		var pm: Dictionary = rec["player_moved"][0]
		_check("player_moved.fields", int(pm.get("characterId", -1)) == 8 and str(pm.get("name", "")) == "Gary" and is_equal_approx(float(pm.get("yaw", -1.0)), 0.25) and is_equal_approx(float(pm["pos"].get("z", 0.0)), 2.0))

	# --- chat.message ------------------------------------------------------
	_mock.send_to(cid, "chat.message", {
		"channel": "map",
		"from": {"characterId": 8, "name": "Gary"},
		"text": "smell ya later",
		"serverTime": 1700000000200,
	})
	ok = await _pump(6.0, func(): return rec["chat"].size() == 1)
	_check("chat_message.signal", ok)
	if rec["chat"].size() >= 1:
		var cm: Dictionary = rec["chat"][0]
		_check("chat_message.fields", str(cm.get("channel", "")) == "map" and str(cm.get("text", "")) == "smell ya later" and int((cm.get("from", {}) as Dictionary).get("characterId", -1)) == 8)

	# --- error (unpaired, then paired by refId) ----------------------------
	_mock.send_to(cid, "error", {"code": "RATE_LIMITED", "message": "slow down"})
	ok = await _pump(6.0, func(): return rec["errors"].size() == 1)
	var e1: Array = _last_error(rec)
	_check("server_error.unpaired", ok and e1[0] == "RATE_LIMITED" and e1[1] == "slow down" and e1[2] == "", "err=%s" % str(e1))
	_mock.send_to(cid, "error", {"code": "MOVE_REJECTED", "message": "bad move", "refId": move_id2})
	ok = await _pump(6.0, func(): return rec["errors"].size() == 2)
	var e2: Array = _last_error(rec)
	_check("server_error.paired_refid", ok and e2[0] == "MOVE_REJECTED" and e2[2] == move_id2, "err=%s" % str(e2))
	var resp_e: Array = _last_response(rec)
	_check("response.pairs_error_to_refid", resp_e.size() == 3 and str(resp_e[0]) == move_id2 and str(resp_e[1]) == "error", "resp=%s" % str(resp_e))

	# --- malformed frames: client must survive without crashing ------------
	var errs_before: int = rec["errors"].size()
	var bad_before: int = client.get_bad_frame_count()
	_mock.send_raw(cid, "{this is not json")
	ok = await _pump(6.0, func(): return rec["errors"].size() == errs_before + 1)
	_check("bad_json.emit_bad_json_error", ok and _last_error(rec)[0] == "BAD_JSON", "err=%s" % str(_last_error(rec)))
	_mock.send_raw(cid, "[1,2,3]")
	ok = await _pump(6.0, func(): return rec["errors"].size() == errs_before + 2)
	_check("bad_json.non_object_rejected", ok and _last_error(rec)[0] == "BAD_JSON", "err=%s" % str(_last_error(rec)))
	_mock.send_raw(cid, "{\"v\":1,\"id\":\"s-000900\",\"type\":\"chat.message\"}")
	ok = await _pump(6.0, func(): return rec["errors"].size() == errs_before + 3)
	_check("bad_message.missing_payload", ok and _last_error(rec)[0] == "BAD_MESSAGE", "err=%s" % str(_last_error(rec)))
	_mock.send_raw(cid, "{\"v\":2,\"id\":\"s-000901\",\"type\":\"pong\",\"payload\":{}}")
	ok = await _pump(6.0, func(): return rec["errors"].size() == errs_before + 4)
	_check("bad_message.bad_version", ok and _last_error(rec)[0] == "BAD_MESSAGE", "err=%s" % str(_last_error(rec)))
	_check("bad_frame.counter", client.get_bad_frame_count() == bad_before + 4, "bad=%d" % client.get_bad_frame_count())

	# unknown type: tolerated (warning only), no server_error emitted
	var errs_now: int = rec["errors"].size()
	var unknown_before: int = client.get_unknown_type_count()
	_mock.send_to(cid, "mystery.message", {"what": "future"})
	ok = await _pump(1.0, func(): return client.get_unknown_type_count() == unknown_before + 1)
	_check("unknown_type.ignored_without_error", ok and rec["errors"].size() == errs_now and client.get_state() == "in_world", "unknown=%d state=%s" % [client.get_unknown_type_count(), client.get_state()])

	# --- ping / pong (pong id does not match by suffix -> oldest ping) ------
	var ping_id: String = client.send_ping("nonce-1")
	ok = await _pump(6.0, func(): return _mock.count_received("ping") >= 1)
	_check("ping.received_with_nonce", ok and str(_mock.get_received_of_type("ping")[0]["payload"].get("nonce", "")) == "nonce-1")
	_mock.send_to(cid, "pong", {"nonce": "nonce-1"}, "s-424242")
	ok = await _pump(6.0, func(): return rec["pong"].size() == 1)
	var resp_p: Array = _last_response(rec)
	_check("pong.signal_and_pairing", ok and str(rec["pong"][0].get("nonce", "")) == "nonce-1" and resp_p.size() == 3 and str(resp_p[0]) == ping_id and str(resp_p[1]) == "pong", "resp=%s" % str(resp_p))

	# --- world.map_change / world.map_changed ------------------------------
	var mc1_id: String = client.send_map_change("placeholder_a", "north")
	ok = await _pump(6.0, func(): return _mock.count_received("world.map_change") >= 1)
	_check("map_change.payload", ok and str(_mock.get_received_of_type("world.map_change")[0]["payload"].get("toMapId", "")) == "placeholder_a" and str(_mock.get_received_of_type("world.map_change")[0]["payload"].get("entranceId", "")) == "north")
	_mock.send_to(cid, "world.map_changed", {
		"mapId": "placeholder_a", "entranceId": "north",
		"spawn": {"x": 1.0, "y": 0.0, "z": 2.0, "yaw": 0.0},
	}, "s-" + mc1_id.substr(2))
	ok = await _pump(6.0, func(): return rec["map_changed"].size() == 1)
	_check("map_changed.signal", ok and client.get_current_map_id() == "placeholder_a" and client.get_current_entrance_id() == "north" and client.get_state() == "in_world", "map=%s entrance=%s state=%s" % [client.get_current_map_id(), client.get_current_entrance_id(), client.get_state()])
	var resp_mc: Array = _last_response(rec)
	_check("response.pairs_map_changed", resp_mc.size() == 3 and str(resp_mc[0]) == mc1_id and str(resp_mc[1]) == "world.map_changed", "resp=%s" % str(resp_mc))
	var mc2_id: String = client.send_map_change("area_3070", "south")
	ok = await _pump(6.0, func(): return _mock.count_received("world.map_change") >= 2)
	_mock.send_to(cid, "world.map_changed", {
		"mapId": "area_3070", "entranceId": "south",
		"spawn": {"x": 0.0, "y": 0.0, "z": 0.0, "yaw": 0.0},
	}, "s-" + mc2_id.substr(2))
	ok = await _pump(6.0, func(): return rec["map_changed"].size() == 2)
	_check("map_changed.back_to_area_3070", ok and client.get_current_map_id() == "area_3070" and client.get_current_entrance_id() == "south")

	# --- reconnect settings and backoff math -------------------------------
	client.reconnect_backoff_base = 0.1
	client.reconnect_backoff_max = 0.4
	client.connect_timeout = 0.8
	_check("backoff.values", is_equal_approx(client.reconnect_delay_for_attempt(1), 0.1) and is_equal_approx(client.reconnect_delay_for_attempt(2), 0.2) and is_equal_approx(client.reconnect_delay_for_attempt(3), 0.4) and is_equal_approx(client.reconnect_delay_for_attempt(4), 0.4), "d1=%f d2=%f d3=%f d4=%f" % [client.reconnect_delay_for_attempt(1), client.reconnect_delay_for_attempt(2), client.reconnect_delay_for_attempt(3), client.reconnect_delay_for_attempt(4)])
	_check("backoff.defaults", is_equal_approx(ClientScript.new().reconnect_delay_for_attempt(1), 0.5) and is_equal_approx(ClientScript.new().reconnect_delay_for_attempt(6), 8.0))
	var login_count_before: int = _mock.count_received("auth.login")
	var enter_count_before: int = _mock.count_received("world.enter")
	var connected_before: int = int(rec["connected"])
	var auth_ok_before: int = rec["auth_ok"].size()
	var disc_before: int = rec["disconnected"].size()
	var accepted_before: int = _mock.accepted_count
	var states_before: int = rec["states"].size()

	# --- abrupt drop -> reconnecting; accept is delayed ~0.25 s ------------
	_mock.set_accepting(false)
	_mock.drop_client(cid)
	ok = await _pump(6.0, func(): return client.get_state() == "reconnecting")
	_check("reconnect.state_reconnecting", ok, "state=%s" % client.get_state())
	_check("reconnect.disconnected_signal", rec["disconnected"].size() == disc_before + 1, "disconnected=%s" % str(rec["disconnected"]))
	_check("reconnect.is_reconnecting_flag", client.is_reconnecting())
	_check("reconnect.not_authenticated_while_down", not client.is_authenticated())
	await _sleep(0.25)
	_mock.set_accepting(true)
	ok = await _pump(8.0, func(): return _mock.count_received("auth.login") >= login_count_before + 1)
	_check("reconnect.resends_auth_login", ok and _mock.accepted_count == accepted_before + 1, "auth.login=%d accepted=%d" % [_mock.count_received("auth.login"), _mock.accepted_count])
	var cid2: int = _mock.get_latest_client_id()
	var login2: Dictionary = _mock.get_received_of_type("auth.login")[login_count_before]
	_check("reconnect.auth_login_envelope", str(login2["payload"].get("username", "")) == "ash" and str(login2["payload"].get("password", "")) == "pikachu" and int(login2["v"]) == 1 and str(login2["id"]).begins_with("c-"), "payload_keys=%s" % str(login2["payload"].keys()))
	_check("reconnect.state_still_reconnecting_before_snapshot", client.get_state() == "reconnecting", "state=%s" % client.get_state())
	_mock.send_to(cid2, "auth.ok", {"token": "tok-test-12345678", "character": {"id": 7, "name": "Ash", "mapId": "area_3070"}}, "s-" + str(login2["id"]).substr(2))
	ok = await _pump(8.0, func(): return _mock.count_received("world.enter") >= enter_count_before + 1)
	_check("reconnect.resends_world_enter", ok, "world.enter=%d" % _mock.count_received("world.enter"))
	var enter2: Dictionary = _mock.get_received_of_type("world.enter")[enter_count_before]
	_check("reconnect.world_enter_payload", str(enter2["payload"].get("mapId", "")) == "area_3070" and str(enter2["payload"].get("entranceId", "")) == "south", "payload=%s" % str(enter2["payload"]))
	_check("reconnect.auth_ok_emitted_again", rec["auth_ok"].size() == auth_ok_before + 1)
	_check("reconnect.connected_emitted_again", int(rec["connected"]) == connected_before + 1, "connected=%d" % int(rec["connected"]))
	_mock.send_to(cid2, "world.snapshot", {
		"mapId": "area_3070",
		"self": {"characterId": 7, "name": "Ash", "pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "yaw": 0.0},
		"players": [{"characterId": 8, "name": "Gary", "pos": {"x": 2.0, "y": 0.0, "z": 1.0}, "yaw": 0.5}],
		"serverTime": 1700000001000,
	}, "s-" + str(enter2["id"]).substr(2))
	ok = await _pump(8.0, func(): return client.get_state() == "in_world" and rec["snapshots"].size() == 2)
	_check("reconnect.returns_to_in_world", ok, "state=%s snapshots=%d" % [client.get_state(), rec["snapshots"].size()])
	_check("reconnect.attempts_reset", client.get_reconnect_attempts() == 0 and not client.is_reconnecting(), "attempts=%d" % client.get_reconnect_attempts())
	var tail: Array = rec["states"].slice(states_before)
	_check("reconnect.state_history", tail == ["reconnecting", "in_world"], "tail=%s" % str(tail))
	_check("reconnect.total_attempts_one", client.get_total_reconnect_attempts() == 1, "total=%d" % client.get_total_reconnect_attempts())

	# --- stop_reconnect(): cancel a pending reconnect ----------------------
	client.reconnect_backoff_base = 5.0
	client.reconnect_backoff_max = 8.0
	var conn_before_stop: int = client.get_connect_count()
	var accepted_before_stop: int = _mock.accepted_count
	_mock.set_accepting(false)
	_mock.drop_client(cid2)
	ok = await _pump(6.0, func(): return client.get_state() == "reconnecting")
	_check("stop_reconnect.entered_reconnecting", ok, "state=%s" % client.get_state())
	var total_before_stop: int = client.get_total_reconnect_attempts()
	client.stop_reconnect()
	_check("stop_reconnect.state_disconnected", client.get_state() == "disconnected", "state=%s" % client.get_state())
	await _sleep(0.8)
	_check("stop_reconnect.no_further_attempts", client.get_state() == "disconnected" and client.get_connect_count() == conn_before_stop and _mock.accepted_count == accepted_before_stop and client.get_total_reconnect_attempts() == total_before_stop, "state=%s conn=%d accepted=%d" % [client.get_state(), client.get_connect_count(), _mock.accepted_count])
	_mock.set_accepting(true)

	# --- manual disconnect_from_server(): clean close, no reconnect ---------
	var login_count_after_reconnect: int = _mock.count_received("auth.login")
	var c_man := _make_client()
	var man = c_man["client"]
	var mrec: Dictionary = c_man["rec"]
	_check("manual.connect_starts", man.connect_to_server(url))
	ok = await _pump(6.0, func(): return man.get_state() == "connected")
	_check("manual.connected", ok, "state=%s" % man.get_state())
	man.login("brock", "onix")
	ok = await _pump(6.0, func(): return _mock.count_received("auth.login") >= login_count_after_reconnect + 1)
	_check("manual.login_sent", ok)
	var man_cid: int = _mock.get_latest_client_id()
	_mock.send_to(man_cid, "auth.ok", {"token": "tok-man-12345678", "character": {"id": 10, "name": "Brock", "mapId": "area_3070"}})
	ok = await _pump(6.0, func(): return man.get_state() == "connected" and mrec["auth_ok"].size() == 1)
	_check("manual.authenticated", ok, "state=%s" % man.get_state())
	man.disconnect_from_server()
	_check("manual.state_disconnected", man.get_state() == "disconnected")
	_check("manual.disconnected_reason", mrec["disconnected"].size() == 1 and str(mrec["disconnected"][0]) == "manual_disconnect", "disconnected=%s" % str(mrec["disconnected"]))
	_check("manual.clears_credentials", not man.is_authenticated() and man.get_username() == "" and man.get_token() == "", "auth=%s user=%s" % [str(man.is_authenticated()), man.get_username()])
	await _sleep(0.3)
	_check("manual.no_reconnect", man.get_state() == "disconnected" and man.get_total_reconnect_attempts() == 0, "state=%s total=%d" % [man.get_state(), man.get_total_reconnect_attempts()])
	man.queue_free()
	client.queue_free()
	await get_tree().process_frame

	# --- give up after max_reconnect_attempts (max=1) -> failed ------------
	var c_fail := _make_client()
	var fc = c_fail["client"]
	var frec: Dictionary = c_fail["rec"]
	fc.max_reconnect_attempts = 1
	fc.reconnect_backoff_base = 0.05
	fc.reconnect_backoff_max = 0.1
	fc.connect_timeout = 0.5
	_check("fail.connect_starts", fc.connect_to_server(url))
	ok = await _pump(6.0, func(): return fc.get_state() == "connected")
	_check("fail.initial_connected", ok, "state=%s" % fc.get_state())
	fc.login("misty", "starmie")
	ok = await _pump(6.0, func(): return _mock.count_received("auth.login") >= login_count_after_reconnect + 2)
	_check("fail.login_sent", ok)
	var fail_cid: int = _mock.get_latest_client_id()
	_mock.send_to(fail_cid, "auth.ok", {"token": "tok-fail-12345678", "character": {"id": 9, "name": "Misty", "mapId": "area_3070"}})
	ok = await _pump(6.0, func(): return fc.get_state() == "connected" and frec["auth_ok"].size() == 1)
	_check("fail.authenticated", ok, "state=%s" % fc.get_state())
	_mock.stop_listening()
	ok = await _pump(8.0, func(): return fc.get_state() == "failed")
	_check("fail.state_failed_after_max_attempts", ok, "state=%s attempts=%d" % [fc.get_state(), fc.get_total_reconnect_attempts()])
	_check("fail.disconnected_reconnect_failed", frec["disconnected"].size() >= 1 and str(frec["disconnected"][frec["disconnected"].size() - 1]) == "reconnect_failed", "disconnected=%s" % str(frec["disconnected"]))
	_check("fail.attempts_capped", fc.get_reconnect_attempts() == 1 and fc.get_total_reconnect_attempts() == 1, "attempts=%d total=%d" % [fc.get_reconnect_attempts(), fc.get_total_reconnect_attempts()])
	_check("fail.last_reason", fc.get_last_disconnect_reason() == "reconnect_failed", "reason=%s" % fc.get_last_disconnect_reason())
	var fail_tail: Array = frec["states"].slice(frec["states"].size() - 2)
	_check("fail.state_history", fail_tail == ["reconnecting", "failed"], "tail=%s" % str(fail_tail))
	var conn_count_at_fail: int = fc.get_connect_count()
	await _sleep(0.6)
	_check("fail.no_retry_after_failed", fc.get_state() == "failed" and fc.get_connect_count() == conn_count_at_fail and fc.get_total_reconnect_attempts() == 1, "state=%s conn=%d total=%d" % [fc.get_state(), fc.get_connect_count(), fc.get_total_reconnect_attempts()])

	# --- connect to a dead port fails cleanly (auto_reconnect off) ---------
	var c_dead := _make_client()
	var dc = c_dead["client"]
	var drec: Dictionary = c_dead["rec"]
	dc.auto_reconnect = false
	dc.connect_timeout = 0.5
	_check("dead.connect_returns_true", dc.connect_to_server(url))
	ok = await _pump(6.0, func(): return dc.get_state() == "failed")
	# Depending on how fast the OS refuses the TCP connect, the failure is
	# reported either as "connect_failed" (peer closed) or "connect_timeout".
	var dead_reason: String = str(drec["disconnected"][0]) if drec["disconnected"].size() == 1 else ""
	_check("dead.connect_fails_cleanly", ok and drec["disconnected"].size() == 1 and (dead_reason == "connect_failed" or dead_reason == "connect_timeout") and dc.get_last_disconnect_reason() == dead_reason, "state=%s disconnected=%s" % [dc.get_state(), str(drec["disconnected"])])
	fc.queue_free()
	dc.queue_free()
	await get_tree().process_frame


# ---------------------------------------------------------------------------
# Peer view
# ---------------------------------------------------------------------------

func _test_peer_view() -> void:
	var view = PeerViewScript.new()
	view.name = "PeerView"
	view.local_character_id = 7
	add_child(view)
	await get_tree().process_frame
	view.on_snapshot({
		"mapId": "area_3070",
		"self": {"characterId": 7, "name": "Ash", "pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "yaw": 0.0},
		"players": [
			{"characterId": 7, "name": "Ash", "pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "yaw": 0.0},
			{"characterId": 8, "name": "Gary", "pos": {"x": 2.0, "y": 0.0, "z": 1.0}, "yaw": 0.5},
		],
		"serverTime": 1700000000000,
	})
	await get_tree().process_frame
	_check("view.snapshot_spawns_remote_only", view.get_peer_count() == 1 and view.get_peer_node(8) != null and view.get_peer_node(7) == null, "count=%d" % view.get_peer_count())
	var node: Node3D = view.get_peer_node(8)
	if node != null:
		var label = node.get_node_or_null("NameLabel")
		_check("view.capsule_and_label", node.get_node_or_null("Body") is MeshInstance3D and label is Label3D and str(label.text) == "Gary")
		_check("view.initial_position", node.position.is_equal_approx(Vector3(2.0, 0.0, 1.0)), "pos=%s" % str(node.position))

	# s2c move without serverTime falls back to the interpolator clock.
	view.on_player_moved({"characterId": 8, "name": "Gary", "pos": {"x": 3.0, "y": 0.0, "z": 1.0}, "yaw": 1.0})
	view.set_interpolation_delay_ms(0.0)
	view.get_interpolator().clock_ms = 1700000000500.0
	await get_tree().process_frame
	await get_tree().process_frame
	if node != null:
		_check("view.follows_interpolator", node.position.x >= 2.0 and node.position.x <= 3.001 and absf(node.rotation.y - 1.0) < 0.01, "pos=%s yaw=%f" % [str(node.position), node.rotation.y])

	view.on_player_moved({"characterId": 8, "name": "Gary", "pos": {"x": 4.0, "y": 0.0, "z": 1.0}, "yaw": 1.0, "serverTime": 1700000001500.0})
	await get_tree().process_frame
	view.on_player_moved({"characterId": 99, "name": "Ghost", "pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "yaw": 0.0, "serverTime": 1700000001500.0})
	_check("view.adds_new_peer", view.get_peer_count() == 2 and view.get_peer_node(99) != null)

	view.on_snapshot({
		"mapId": "area_3070",
		"self": {"characterId": 7, "name": "Ash", "pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "yaw": 0.0},
		"players": [{"characterId": 8, "name": "Gary", "pos": {"x": 5.0, "y": 0.0, "z": 1.0}, "yaw": 0.5}],
		"serverTime": 1700000002000.0,
	})
	_check("view.prunes_missing_peers", view.get_peer_count() == 1 and view.get_peer_node(99) == null, "count=%d" % view.get_peer_count())
	view.remove_peer(8)
	_check("view.remove_peer", view.get_peer_count() == 0)
	view.on_snapshot({
		"mapId": "area_3070",
		"players": [{"characterId": 8, "name": "Gary", "pos": {"x": 5.0, "y": 0.0, "z": 1.0}, "yaw": 0.5}],
		"serverTime": 1700000002100.0,
	})
	_check("view.respawn_after_remove", view.get_peer_count() == 1)
	view.on_map_changed({"mapId": "placeholder_a"})
	_check("view.on_map_changed_clears", view.get_peer_count() == 0)
	view.queue_free()
	await get_tree().process_frame
