extends RefCounted
## PokeWorld protocol v1 wire helpers (G2-3, pure static, no scene dependency).
##
## Envelope: {v: 1, id: "c-..." | "s-...", type: "...", payload: {...}}
## id pattern (schema.json): ^[cs]-[A-Za-z0-9_.-]+$ (max 64 chars).
##
## Every parse function is tolerant: it never throws and never crashes on
## malformed input. It returns {"ok": false, "error": "..."} instead, and the
## session turns that into a protocol_warning.
##
## NOTE on JSON numbers: Godot's JSON parser returns every number as float, so
## integer fields (characterId, seq, serverTime) are converted with int().

const VERSION := 1
const ID_PATTERN := "^[cs]-[A-Za-z0-9_.-]+$"
const ID_MAX_LENGTH := 64
const CHAT_MAX_LENGTH := 200
const NAME_MAX_LENGTH := 24

static var _id_regex: RegEx
static var _id_counter := 0


static func _regex() -> RegEx:
	if _id_regex == null:
		_id_regex = RegEx.create_from_string(ID_PATTERN)
	return _id_regex


static func is_valid_id(value: Variant) -> bool:
	if not (value is String):
		return false
	var s := value as String
	if s.is_empty() or s.length() > ID_MAX_LENGTH:
		return false
	return _regex().search(s) != null


## Client envelope id. Always matches ^[cs]-[A-Za-z0-9_.-]+$ and fits in 64 chars.
static func next_id(prefix: String = "c") -> String:
	if prefix != "c" and prefix != "s":
		prefix = "c"
	_id_counter += 1
	var stamp := int(Time.get_unix_time_from_system() * 1000.0)
	var raw := "%s-%d-%d-%d" % [prefix, stamp, _id_counter, randi() % 100000]
	if raw.length() > ID_MAX_LENGTH:
		raw = raw.substr(0, ID_MAX_LENGTH)
	return raw


static func make_envelope(type: String, payload: Dictionary = {}, id: String = "") -> Dictionary:
	var use_id := id if is_valid_id(id) else next_id("c")
	return {"v": VERSION, "id": use_id, "type": type, "payload": payload}


static func encode(envelope: Dictionary) -> String:
	return JSON.stringify(envelope)


## Decode one text frame. Returns {"ok": true, "envelope": {...}} or
## {"ok": false, "error": "..."}.
static func decode_message(text: String) -> Dictionary:
	var json := JSON.new()
	var err := json.parse(text)
	if err != OK:
		return {"ok": false, "error": "invalid_json"}
	var data: Variant = json.data
	if not (data is Dictionary):
		return {"ok": false, "error": "not_object"}
	var env := data as Dictionary
	if not env.has("v"):
		return {"ok": false, "error": "missing_version"}
	var v: Variant = env.get("v")
	if not _is_number(v) or int(v) != VERSION:
		return {"ok": false, "error": "unsupported_version"}
	var type_v: Variant = env.get("type")
	if not (type_v is String) or str(type_v).is_empty():
		return {"ok": false, "error": "missing_type"}
	if not env.has("id") or not is_valid_id(env.get("id")):
		return {"ok": false, "error": "invalid_id"}
	var payload: Variant = env.get("payload", {})
	if payload == null:
		payload = {}
	if not (payload is Dictionary):
		return {"ok": false, "error": "payload_not_object"}
	var clean := {
		"v": VERSION,
		"id": str(env["id"]),
		"type": str(type_v),
		"payload": payload as Dictionary,
	}
	return {"ok": true, "envelope": clean}


# --- Value helpers -----------------------------------------------------------------

static func _is_number(v: Variant) -> bool:
	return v is int or v is float


static func _is_finite_number(v: Variant) -> bool:
	if not _is_number(v):
		return false
	var f := float(v)
	return not is_nan(f) and not is_inf(f)


static func vec3_from(value: Variant) -> Dictionary:
	if not (value is Dictionary):
		return {"ok": false, "pos": Vector3.ZERO}
	var d := value as Dictionary
	for key in ["x", "y", "z"]:
		if not _is_finite_number(d.get(key)):
			return {"ok": false, "pos": Vector3.ZERO}
	return {"ok": true, "pos": Vector3(float(d["x"]), float(d["y"]), float(d["z"]))}


static func vec3_to_dict(pos: Vector3) -> Dictionary:
	return {"x": pos.x, "y": pos.y, "z": pos.z}


static func _parse_spawn(value: Variant) -> Dictionary:
	if not (value is Dictionary):
		return {"ok": false, "pos": Vector3.ZERO, "yaw": 0.0}
	var d := value as Dictionary
	var pos_r := vec3_from(d)
	if not pos_r.get("ok", false):
		return {"ok": false, "pos": Vector3.ZERO, "yaw": 0.0}
	if not _is_finite_number(d.get("yaw")):
		return {"ok": false, "pos": Vector3.ZERO, "yaw": 0.0}
	return {"ok": true, "pos": pos_r["pos"], "yaw": float(d["yaw"])}


## playerState: {characterId, name, pos:{x,y,z}, yaw}
static func parse_player_state(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {"ok": false, "error": "player_not_object"}
	var d := raw as Dictionary
	var cid_v: Variant = d.get("characterId")
	if not _is_number(cid_v) or int(cid_v) < 1:
		return {"ok": false, "error": "player_bad_character_id"}
	var cid := int(cid_v)
	var name_v: Variant = d.get("name", "")
	if name_v != null and not (name_v is String):
		return {"ok": false, "error": "player_bad_name"}
	var cname := str(name_v) if name_v != null else ""
	if cname.is_empty():
		cname = "玩家%d" % cid
	var pos_r := vec3_from(d.get("pos"))
	if not pos_r.get("ok", false):
		return {"ok": false, "error": "player_bad_pos"}
	var yaw_v: Variant = d.get("yaw")
	if not _is_finite_number(yaw_v):
		return {"ok": false, "error": "player_bad_yaw"}
	return {
		"ok": true,
		"characterId": cid,
		"name": cname,
		"pos": pos_r["pos"],
		"yaw": float(yaw_v),
	}


## auth.ok payload: {token, character:{id,name,mapId}, expiresAt?}
static func parse_auth_ok(payload: Dictionary) -> Dictionary:
	var token_v: Variant = payload.get("token")
	if not (token_v is String) or str(token_v).is_empty():
		return {"ok": false, "error": "auth_missing_token"}
	var ch_v: Variant = payload.get("character")
	if not (ch_v is Dictionary):
		return {"ok": false, "error": "auth_missing_character"}
	var ch := ch_v as Dictionary
	var id_v: Variant = ch.get("id")
	if not _is_number(id_v) or int(id_v) < 1:
		return {"ok": false, "error": "auth_bad_character_id"}
	var name_v: Variant = ch.get("name", "")
	if name_v != null and not (name_v is String):
		return {"ok": false, "error": "auth_bad_character_name"}
	var map_v: Variant = ch.get("mapId", "")
	if map_v != null and not (map_v is String):
		return {"ok": false, "error": "auth_bad_character_map"}
	var cname := str(name_v) if name_v != null else ""
	if cname.is_empty():
		cname = "训练家%d" % int(id_v)
	return {
		"ok": true,
		"token": str(token_v),
		"character": {
			"id": int(id_v),
			"name": cname,
			"mapId": str(map_v) if map_v != null else "",
		},
	}


## world.snapshot payload. `players` is filtered defensively so it can never
## contain `self` even if the server misbehaves.
static func parse_snapshot(payload: Dictionary) -> Dictionary:
	var map_v: Variant = payload.get("mapId")
	if not (map_v is String) or str(map_v).is_empty():
		return {"ok": false, "error": "snapshot_missing_map"}
	var self_r := parse_player_state(payload.get("self"))
	if not self_r.get("ok", false):
		return {"ok": false, "error": "snapshot_" + str(self_r.get("error", "bad_self"))}
	var self_state := {
		"characterId": int(self_r["characterId"]),
		"name": str(self_r["name"]),
		"pos": self_r["pos"] as Vector3,
		"yaw": float(self_r["yaw"]),
	}
	var players_raw: Variant = payload.get("players", [])
	if not (players_raw is Array):
		return {"ok": false, "error": "snapshot_bad_players"}
	var players: Array = []
	var dropped := 0
	var seen := {}
	var self_id := int(self_state["characterId"])
	for raw in (players_raw as Array):
		var p := parse_player_state(raw)
		if not p.get("ok", false):
			dropped += 1
			continue
		var cid := int(p["characterId"])
		if cid == self_id:
			# Contract: players never contains self. Drop it defensively.
			dropped += 1
			continue
		if seen.has(cid):
			dropped += 1
			continue
		seen[cid] = true
		players.append({
			"characterId": cid,
			"name": str(p["name"]),
			"pos": p["pos"] as Vector3,
			"yaw": float(p["yaw"]),
		})
	var server_time := 0
	if _is_number(payload.get("serverTime")):
		server_time = int(payload.get("serverTime"))
	var online := -1
	if _is_number(payload.get("online")):
		online = int(payload.get("online"))
	return {
		"ok": true,
		"mapId": str(map_v),
		"self": self_state,
		"players": players,
		"serverTime": server_time,
		"online": online,
		"dropped_players": dropped,
	}


## S->C player.move payload: {characterId, name?, pos, yaw, serverTime}.
## C->S echoes carry `seq` and no `characterId`; is_remote_move() distinguishes.
static func is_remote_move(payload: Dictionary) -> bool:
	return payload.has("characterId") and not payload.has("seq")


static func parse_move(payload: Dictionary, fallback_name: String = "") -> Dictionary:
	var cid_v: Variant = payload.get("characterId")
	if not _is_number(cid_v) or int(cid_v) < 1:
		return {"ok": false, "error": "move_bad_character_id"}
	var cid := int(cid_v)
	var pos_r := vec3_from(payload.get("pos"))
	if not pos_r.get("ok", false):
		return {"ok": false, "error": "move_bad_pos"}
	var yaw_v: Variant = payload.get("yaw")
	if not _is_finite_number(yaw_v):
		return {"ok": false, "error": "move_bad_yaw"}
	var name_v: Variant = payload.get("name", "")
	var cname := str(name_v) if (name_v is String) else ""
	if cname.is_empty():
		cname = fallback_name
	if cname.is_empty():
		cname = "玩家%d" % cid
	var server_time := 0
	if _is_number(payload.get("serverTime")):
		server_time = int(payload.get("serverTime"))
	return {
		"ok": true,
		"characterId": cid,
		"name": cname,
		"pos": pos_r["pos"] as Vector3,
		"yaw": float(yaw_v),
		"serverTime": server_time,
	}


## chat.message payload: {channel:"map", from:{characterId,name}, text, serverTime}
static func parse_chat(payload: Dictionary) -> Dictionary:
	var from_v: Variant = payload.get("from")
	if not (from_v is Dictionary):
		return {"ok": false, "error": "chat_missing_from"}
	var from_d := from_v as Dictionary
	var cid_v: Variant = from_d.get("characterId")
	if not _is_number(cid_v) or int(cid_v) < 1:
		return {"ok": false, "error": "chat_bad_from_id"}
	var name_v: Variant = from_d.get("name", "")
	var from_name := str(name_v) if (name_v is String) else ""
	if from_name.is_empty():
		from_name = "玩家%d" % int(cid_v)
	var text_v: Variant = payload.get("text", "")
	if not (text_v is String):
		return {"ok": false, "error": "chat_bad_text"}
	var text := (str(text_v) if text_v != null else "").strip_edges()
	if text.is_empty():
		return {"ok": false, "error": "chat_empty_text"}
	var server_time := 0
	if _is_number(payload.get("serverTime")):
		server_time = int(payload.get("serverTime"))
	return {
		"ok": true,
		"channel": str(payload.get("channel", "map")),
		"from": {"characterId": int(cid_v), "name": from_name},
		"text": text,
		"serverTime": server_time,
	}


## world.map_changed payload: {mapId, entranceId, spawn:{x,y,z,yaw}}
static func parse_map_changed(payload: Dictionary) -> Dictionary:
	var map_v: Variant = payload.get("mapId")
	if not (map_v is String) or str(map_v).is_empty():
		return {"ok": false, "error": "map_changed_missing_map"}
	var entrance_id := ""
	var e_v: Variant = payload.get("entranceId", "")
	if e_v is String:
		entrance_id = str(e_v)
	var spawn_r := _parse_spawn(payload.get("spawn"))
	if not spawn_r.get("ok", false):
		return {"ok": false, "error": "map_changed_bad_spawn"}
	return {
		"ok": true,
		"mapId": str(map_v),
		"entranceId": entrance_id,
		"spawn": spawn_r["pos"] as Vector3,
		"yaw": float(spawn_r["yaw"]),
	}


static func is_valid_chat_text(text: String) -> bool:
	var t := text.strip_edges()
	return not t.is_empty() and t.length() <= CHAT_MAX_LENGTH


# --- G3 battle wire helpers (docs/usum/battle/sidecar-protocol.md) -------------------

const BATTLE_ID_MAX_LENGTH := 64
const BATTLE_MOVE_MAX_LENGTH := 32
const BATTLE_STATUS_MAX_LENGTH := 8
const BATTLE_ACTION_VALUES := ["move", "switch", "item", "run"]
const BATTLE_RESULT_VALUES := ["win", "lose", "run", "capture"]
const BATTLE_SPECIES_MAX_LENGTH := 64


static func _nonempty_limited_string(value: Variant, max_length: int) -> String:
	if not (value is String):
		return ""
	var s := (value as String).strip_edges()
	if s.is_empty() or s.length() > max_length:
		return ""
	return s


## battleSide: {speciesId, level, hp, maxHp, status?, moves?}
static func _parse_battle_side(raw: Dictionary) -> Dictionary:
	var species := _nonempty_limited_string(raw.get("speciesId"), BATTLE_SPECIES_MAX_LENGTH)
	if species == "":
		return {"ok": false, "error": "bad_species"}
	var level_v: Variant = raw.get("level")
	if not _is_finite_number(level_v) or int(level_v) != float(level_v) or int(level_v) < 1 or int(level_v) > 100:
		return {"ok": false, "error": "bad_level"}
	var max_hp_v: Variant = raw.get("maxHp")
	if not _is_finite_number(max_hp_v) or int(max_hp_v) < 1:
		return {"ok": false, "error": "bad_max_hp"}
	var hp_v: Variant = raw.get("hp")
	if not _is_finite_number(hp_v) or int(hp_v) < 0:
		return {"ok": false, "error": "bad_hp"}
	var side := {
		"speciesId": species,
		"level": int(level_v),
		"hp": int(hp_v),
		"maxHp": int(max_hp_v),
	}
	var status_v: Variant = raw.get("status", null)
	if status_v != null:
		if not (status_v is String):
			return {"ok": false, "error": "bad_status"}
		var status := (status_v as String).strip_edges().to_lower()
		if status.length() > BATTLE_STATUS_MAX_LENGTH:
			return {"ok": false, "error": "bad_status"}
		side["status"] = status
	var moves_v: Variant = raw.get("moves", null)
	if moves_v != null:
		if not (moves_v is Array):
			return {"ok": false, "error": "bad_moves"}
		var moves: Array = []
		for item in (moves_v as Array):
			var move_id := _nonempty_limited_string(item, BATTLE_MOVE_MAX_LENGTH)
			if move_id == "":
				continue
			if not moves.has(move_id):
				moves.append(move_id)
		if not moves.is_empty():
			side["moves"] = moves
	return {"ok": true, "side": side}


## S->C battle.start payload: {battleId, kind:"wild", self, opponent, turn}
static func parse_battle_start(payload: Dictionary) -> Dictionary:
	var battle_id := _nonempty_limited_string(payload.get("battleId"), BATTLE_ID_MAX_LENGTH)
	if battle_id == "":
		return {"ok": false, "error": "battle_start_missing_id"}
	var kind_v: Variant = payload.get("kind", null)
	if kind_v != null and (not (kind_v is String) or str(kind_v) != "wild"):
		return {"ok": false, "error": "battle_start_bad_kind"}
	var self_v: Variant = payload.get("self")
	var opponent_v: Variant = payload.get("opponent")
	if not (self_v is Dictionary) or not (opponent_v is Dictionary):
		return {"ok": false, "error": "battle_start_missing_sides"}
	var self_r := _parse_battle_side(self_v as Dictionary)
	if not self_r.get("ok", false):
		return {"ok": false, "error": "battle_start_self_" + str(self_r.get("error", "bad"))}
	var opponent_r := _parse_battle_side(opponent_v as Dictionary)
	if not opponent_r.get("ok", false):
		return {"ok": false, "error": "battle_start_opponent_" + str(opponent_r.get("error", "bad"))}
	var turn := 1
	if payload.has("turn") and payload.get("turn") != null:
		var turn_v: Variant = payload.get("turn")
		if not _is_finite_number(turn_v) or int(turn_v) < 1:
			return {"ok": false, "error": "battle_start_bad_turn"}
		turn = int(turn_v)
	return {
		"ok": true,
		"payload": {
			"battleId": battle_id,
			"kind": "wild",
			"self": self_r["side"],
			"opponent": opponent_r["side"],
			"turn": turn,
		},
	}


## S->C battle.event payload: {battleId, seq, event:{type, ...}}
static func parse_battle_event(payload: Dictionary) -> Dictionary:
	var battle_id := _nonempty_limited_string(payload.get("battleId"), BATTLE_ID_MAX_LENGTH)
	if battle_id == "":
		return {"ok": false, "error": "battle_event_missing_id"}
	var seq_v: Variant = payload.get("seq")
	if not _is_finite_number(seq_v) or int(seq_v) < 0:
		return {"ok": false, "error": "battle_event_bad_seq"}
	var event_v: Variant = payload.get("event")
	if not (event_v is Dictionary):
		return {"ok": false, "error": "battle_event_missing_event"}
	var event_dict := event_v as Dictionary
	var type_v: Variant = event_dict.get("type")
	if not (type_v is String) or str(type_v).strip_edges().is_empty():
		return {"ok": false, "error": "battle_event_missing_type"}
	return {
		"ok": true,
		"payload": {"battleId": battle_id, "seq": int(seq_v), "event": event_dict},
	}


## S->C battle.end payload: {battleId, result:"win"|"lose"|"run"|"capture", state}
static func parse_battle_end(payload: Dictionary) -> Dictionary:
	var battle_id := _nonempty_limited_string(payload.get("battleId"), BATTLE_ID_MAX_LENGTH)
	if battle_id == "":
		return {"ok": false, "error": "battle_end_missing_id"}
	var result_v: Variant = payload.get("result")
	if not (result_v is String) or not BATTLE_RESULT_VALUES.has(str(result_v)):
		return {"ok": false, "error": "battle_end_bad_result"}
	var state_v: Variant = payload.get("state", {})
	if state_v == null:
		state_v = {}
	if not (state_v is Dictionary):
		return {"ok": false, "error": "battle_end_bad_state"}
	return {
		"ok": true,
		"payload": {"battleId": battle_id, "result": str(result_v), "state": state_v as Dictionary},
	}


## C->S battle.action: only whitelisted fields are forwarded. The client never
## sends hp/damage/result fields.
static func sanitize_battle_action(payload: Dictionary) -> Dictionary:
	var battle_id := _nonempty_limited_string(payload.get("battleId"), BATTLE_ID_MAX_LENGTH)
	if battle_id == "":
		return {"ok": false, "error": "battle_action_missing_battle_id"}
	var action_v: Variant = payload.get("action")
	if not (action_v is String) or not BATTLE_ACTION_VALUES.has(str(action_v)):
		return {"ok": false, "error": "battle_action_bad_action"}
	var action := str(action_v)
	var clean := {"battleId": battle_id, "action": action}
	match action:
		"move":
			var move_id := _nonempty_limited_string(payload.get("moveId"), BATTLE_MOVE_MAX_LENGTH)
			if move_id == "":
				return {"ok": false, "error": "battle_action_missing_move"}
			clean["moveId"] = move_id
			var target := 0
			if payload.has("target") and payload.get("target") != null:
				var target_v: Variant = payload.get("target")
				if not _is_finite_number(target_v) or int(target_v) < 0:
					return {"ok": false, "error": "battle_action_bad_target"}
				target = int(target_v)
			clean["target"] = target
		"item":
			var item_id := _nonempty_limited_string(payload.get("itemId"), BATTLE_MOVE_MAX_LENGTH)
			if item_id == "":
				return {"ok": false, "error": "battle_action_missing_item"}
			clean["itemId"] = item_id
		"switch":
			if payload.has("slot") and payload.get("slot") != null:
				var slot_v: Variant = payload.get("slot")
				if not _is_finite_number(slot_v) or int(slot_v) < 0:
					return {"ok": false, "error": "battle_action_bad_slot"}
				clean["slot"] = int(slot_v)
		"run":
			pass
	return {"ok": true, "payload": clean}


## C->S battle.request: optional mapId / encounterId.
static func sanitize_battle_request(payload: Dictionary) -> Dictionary:
	var clean := {}
	for key in ["mapId", "encounterId"]:
		if payload.has(key) and payload.get(key) != null:
			var v := _nonempty_limited_string(payload.get(key), BATTLE_ID_MAX_LENGTH)
			if v == "":
				return {"ok": false, "error": "battle_request_bad_" + key}
			clean[key] = v
	return {"ok": true, "payload": clean}
