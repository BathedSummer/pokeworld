extends RefCounted
## G3 战斗状态机（客户端）。
##
## 职责：
##  - 解析并保存 battle.start / battle.event / battle.end 携带的权威战斗状态；
##  - 按 battleId + seq 严格排序处理事件，对乱序、重复、跨战斗、结束后的消息做容错；
##  - 维护双方 hp/maxHp/status/boosts、回合、天气、我方可用招式列表；
##  - 给 UI 提供事件队列（drain_queue）与日志文本。
##
## 明确不做的事：不计算伤害、不判定胜负、不修改服务端下发的 hp。
## 只在事件缺少 hp 字段时，用 amount 对当前显示值做夹取（见 _apply_damage / _apply_heal）。
## 所有推导都只是"展示值"，任何带 hp 的事件字段都是权威值。

signal battle_started(payload: Dictionary)
signal event_queued(record: Dictionary)
signal state_changed()
signal input_changed(waiting: bool)
signal battle_ended(result: String, payload: Dictionary)
signal battle_cleared()

const SIDE_SELF := "self"
const SIDE_OPPONENT := "opponent"
const SIDES := [SIDE_SELF, SIDE_OPPONENT]

const RESULT_WIN := "win"
const RESULT_LOSE := "lose"
const RESULT_RUN := "run"
const RESULT_CAPTURE := "capture"
const RESULTS := [RESULT_WIN, RESULT_LOSE, RESULT_RUN, RESULT_CAPTURE]
const RESULT_UNKNOWN := "unknown"

const RESULT_TEXT := {
	RESULT_WIN: "战斗胜利！",
	RESULT_LOSE: "战斗失败……",
	RESULT_RUN: "成功逃走了！",
	RESULT_CAPTURE: "捕捉成功！",
	RESULT_UNKNOWN: "战斗结束",
}

const STATUS_NAMES := {
	"par": "麻痹",
	"slp": "睡眠",
	"psn": "中毒",
	"brn": "烧伤",
	"frz": "冰冻",
	"tox": "剧毒",
}

const WEATHER_NAMES := {
	"none": "无",
	"sunnyday": "大晴天",
	"raindance": "下雨",
	"sandstorm": "沙尘暴",
	"hail": "冰雹",
}

const STAT_NAMES := {
	"atk": "攻击",
	"def": "防御",
	"spa": "特攻",
	"spd": "特防",
	"spe": "速度",
	"accuracy": "命中",
	"evasion": "闪避",
}

const DEFAULT_MOVE_FALLBACK := "tackle"
const MAX_LOG_LINES := 200
const MAX_PENDING := 64
const MAX_BOOST := 6

var active := false
var battle_id := ""
var kind := ""
var turn := 0
var self_side: Dictionary = {}
var opponent_side: Dictionary = {}
var weather := "none"
var finished := false
var result := ""
var end_state: Dictionary = {}
var end_reason := ""
var end_winner := ""
var end_seen := false
var waiting_for_input := false
var offline := false

var next_seq := 1
var last_applied_seq := 0
var applied_count := 0
var duplicate_count := 0
var out_of_order_count := 0
var unknown_event_count := 0
var stale_count := 0
var last_error := ""

## 已应用、待 UI 消费的事件记录：{seq, type, event, lines}
var queue: Array[Dictionary] = []
var log_lines: Array[String] = []
var last_message_text := ""
var _pending: Dictionary = {}


# --------------------------------------------------------------------------
# 静态工具
# --------------------------------------------------------------------------

static func side_key(value: Variant) -> String:
	if value == null:
		return ""
	var s := str(value).strip_edges().to_lower()
	match s:
		"self", "p1", "player", "me":
			return SIDE_SELF
		"opponent", "p2", "enemy", "wild":
			return SIDE_OPPONENT
	return ""


static func result_label(value: String) -> String:
	return str(RESULT_TEXT.get(value, "战斗结束"))


static func status_label(status: String) -> String:
	if status == "":
		return ""
	return str(STATUS_NAMES.get(status, status))


static func weather_label(value: String) -> String:
	if value == "":
		return "无"
	return str(WEATHER_NAMES.get(value, value))


static func stat_label(stat: String) -> String:
	if stat == "":
		return ""
	return str(STAT_NAMES.get(stat, stat))


static func _str_or(value: Variant, fallback: String = "") -> String:
	if value == null:
		return fallback
	return str(value)


static func _has_number(d: Dictionary, key: String) -> bool:
	if not d.has(key):
		return false
	var v: Variant = d.get(key)
	if typeof(v) == TYPE_INT:
		return true
	if typeof(v) == TYPE_FLOAT:
		return not is_nan(v) and not is_inf(v)
	return false


static func _normalize_move_list(raw: Variant) -> Array[String]:
	var out: Array[String] = []
	if typeof(raw) == TYPE_ARRAY:
		for item in (raw as Array):
			if item == null:
				continue
			var id := str(item).strip_edges()
			if id == "" or out.has(id):
				continue
			out.append(id)
	return out


static func _normalize_side(raw: Dictionary, fallback_moves: Array = []) -> Dictionary:
	var max_hp := 1
	if _has_number(raw, "maxHp"):
		max_hp = max(1, int(raw.get("maxHp", 1)))
	var hp := max_hp
	if _has_number(raw, "hp"):
		hp = int(raw.get("hp", max_hp))
	hp = clampi(hp, 0, max_hp)
	var level := 1
	if _has_number(raw, "level"):
		level = clampi(int(raw.get("level", 1)), 1, 100)
	var status := ""
	var raw_status: Variant = raw.get("status", null)
	if raw_status != null:
		status = str(raw_status).strip_edges().to_lower()
	var moves: Array[String] = _normalize_move_list(raw.get("moves", null))
	if moves.is_empty():
		for m in _normalize_move_list(fallback_moves):
			moves.append(m)
	return {
		"speciesId": _str_or(raw.get("speciesId", ""), "").strip_edges(),
		"level": level,
		"hp": hp,
		"maxHp": max_hp,
		"status": status,
		"moves": moves,
		"boosts": {},
		"fainted": hp <= 0,
	}


# --------------------------------------------------------------------------
# 生命周期
# --------------------------------------------------------------------------

func apply_start(payload: Dictionary) -> bool:
	last_error = ""
	if typeof(payload) != TYPE_DICTIONARY:
		last_error = "battle.start 载荷不是对象"
		return false
	var new_id := _str_or(payload.get("battleId", ""), "").strip_edges()
	if new_id == "":
		last_error = "battle.start 缺少 battleId"
		return false
	var raw_self: Variant = payload.get("self", null)
	var raw_opponent: Variant = payload.get("opponent", null)
	if typeof(raw_self) != TYPE_DICTIONARY or typeof(raw_opponent) != TYPE_DICTIONARY:
		last_error = "battle.start 缺少 self/opponent"
		return false
	var self_dict: Dictionary = raw_self
	var opp_dict: Dictionary = raw_opponent
	if _str_or(self_dict.get("speciesId", ""), "").strip_edges() == "":
		last_error = "battle.start 的 self 缺少 speciesId"
		return false
	if _str_or(opp_dict.get("speciesId", ""), "").strip_edges() == "":
		last_error = "battle.start 的 opponent 缺少 speciesId"
		return false

	var self_moves: Array[String] = _normalize_move_list(self_dict.get("moves", null))
	if self_moves.is_empty():
		self_moves.append(DEFAULT_MOVE_FALLBACK)

	_reset_state()
	battle_id = new_id
	kind = _str_or(payload.get("kind", "wild"), "wild").strip_edges()
	if kind == "":
		kind = "wild"
	self_side = _normalize_side(self_dict, self_moves)
	opponent_side = _normalize_side(opp_dict, [])
	turn = 1
	if _has_number(payload, "turn"):
		turn = max(1, int(payload.get("turn", 1)))
	active = true
	finished = false
	waiting_for_input = true
	offline = false
	next_seq = 1
	last_applied_seq = 0

	_append_log("野生的 %s（Lv.%d）出现了！" % [opponent_side.speciesId, opponent_side.level])
	_append_log("去吧！%s（Lv.%d）！" % [self_side.speciesId, self_side.level])

	battle_started.emit(payload)
	state_changed.emit()
	input_changed.emit(true)
	return true


## 处理一条 battle.event 载荷。返回 true 表示被接受（已应用或暂存等待补齐缺口）。
## 返回 false 表示被忽略（重复、跨战斗、已结束、非法结构）。
func apply_event(payload: Dictionary) -> bool:
	last_error = ""
	if not active:
		stale_count += 1
		return false
	if _str_or(payload.get("battleId", ""), "").strip_edges() != battle_id:
		stale_count += 1
		return false
	if finished or end_seen:
		stale_count += 1
		return false
	if not _has_number(payload, "seq"):
		last_error = "battle.event 缺少 seq"
		return false
	var seq := int(payload.get("seq", 0))
	if seq < 0:
		last_error = "battle.event 的 seq 非法"
		return false
	var raw_event: Variant = payload.get("event", null)
	if typeof(raw_event) != TYPE_DICTIONARY:
		last_error = "battle.event 的 event 不是对象"
		return false
	var event_dict: Dictionary = raw_event
	var event_type := _str_or(event_dict.get("type", ""), "").strip_edges()
	if event_type == "":
		last_error = "battle.event 缺少 event.type"
		return false

	# 兼容性：sidecar 规定 seq 从 1 开始，但若服务端从 0 开始也接受（仅作为第一条）。
	if seq == 0 and next_seq == 1 and applied_count == 0:
		next_seq = 0
	if seq < next_seq:
		duplicate_count += 1
		return false
	if _pending.has(seq):
		duplicate_count += 1
		return false
	if seq > next_seq:
		if _pending.size() >= MAX_PENDING:
			last_error = "乱序事件缓存已满，丢弃 seq=%d" % seq
			return false
		_pending[seq] = event_dict
		out_of_order_count += 1
		return true

	_apply_seq(seq, event_dict)
	while not end_seen and _pending.has(next_seq):
		var queued_event: Dictionary = _pending[next_seq]
		_pending.erase(next_seq)
		_apply_seq(next_seq, queued_event)
	return true


func apply_end(payload: Dictionary) -> bool:
	last_error = ""
	if not active:
		stale_count += 1
		return false
	if _str_or(payload.get("battleId", ""), "").strip_edges() != battle_id:
		stale_count += 1
		return false
	if finished:
		duplicate_count += 1
		return false

	finished = true
	var raw_result := _str_or(payload.get("result", ""), "").strip_edges().to_lower()
	if not RESULTS.has(raw_result):
		raw_result = RESULT_UNKNOWN
	result = raw_result
	end_state = {}
	var raw_state: Variant = payload.get("state", {})
	if typeof(raw_state) == TYPE_DICTIONARY:
		end_state = (raw_state as Dictionary).duplicate(true)
	if end_reason == "":
		end_reason = _str_or(payload.get("reason", ""), "").strip_edges()

	var lines: Array[String] = [result_label(result)]
	var record := {
		"seq": -1,
		"type": "end",
		"event": {"battleId": battle_id, "result": result, "state": end_state.duplicate(true)},
		"lines": lines,
	}
	_append_log(lines[0])
	queue.append(record)
	state_changed.emit()
	event_queued.emit(record)

	var was_waiting := waiting_for_input
	waiting_for_input = false
	if was_waiting or not end_seen:
		input_changed.emit(false)
	battle_ended.emit(result, payload)
	return true


func clear() -> void:
	var had_state := active or finished
	_reset_state()
	state_changed.emit()
	if had_state:
		input_changed.emit(false)
	battle_cleared.emit()


# --------------------------------------------------------------------------
# 玩家输入状态
# --------------------------------------------------------------------------

func can_act() -> bool:
	return active and not finished and not offline and waiting_for_input and not end_seen


## 玩家已提交操作：立即锁定按钮（直到下一个 turn 事件或回退解锁）。
func lock_for_action() -> bool:
	if not can_act():
		return false
	waiting_for_input = false
	state_changed.emit()
	input_changed.emit(false)
	return true


## 提交失败（发送失败 / 服务端拒绝）时恢复按钮。
func unlock_for_action() -> bool:
	if not active or finished or offline or end_seen or waiting_for_input:
		return false
	waiting_for_input = true
	state_changed.emit()
	input_changed.emit(true)
	return true


func set_offline(value: bool) -> void:
	if offline == value:
		return
	offline = value
	if value:
		if waiting_for_input:
			waiting_for_input = false
			input_changed.emit(false)
	elif active and not finished and not end_seen and not waiting_for_input:
		waiting_for_input = true
		input_changed.emit(true)
	state_changed.emit()


# --------------------------------------------------------------------------
# 查询
# --------------------------------------------------------------------------

func get_side(side: String) -> Dictionary:
	match side:
		SIDE_SELF:
			return self_side
		SIDE_OPPONENT:
			return opponent_side
	return {}


func get_self_moves() -> Array[String]:
	var out: Array[String] = []
	for m in _normalize_move_list(self_side.get("moves", null)):
		out.append(m)
	if out.is_empty():
		out.append(DEFAULT_MOVE_FALLBACK)
	return out


func result_text() -> String:
	return result_label(result)


func drain_queue() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.assign(queue)
	queue.clear()
	return out


func get_snapshot() -> Dictionary:
	return {
		"active": active,
		"battleId": battle_id,
		"kind": kind,
		"turn": turn,
		"self": self_side.duplicate(true),
		"opponent": opponent_side.duplicate(true),
		"weather": weather,
		"finished": finished,
		"result": result,
		"endSeen": end_seen,
		"offline": offline,
		"waitingForInput": waiting_for_input,
		"canAct": can_act(),
	}


# --------------------------------------------------------------------------
# 内部：状态重置
# --------------------------------------------------------------------------

func _reset_state() -> void:
	active = false
	battle_id = ""
	kind = ""
	turn = 0
	self_side = {}
	opponent_side = {}
	weather = "none"
	finished = false
	result = ""
	end_state = {}
	end_reason = ""
	end_winner = ""
	end_seen = false
	waiting_for_input = false
	offline = false
	next_seq = 1
	last_applied_seq = 0
	applied_count = 0
	duplicate_count = 0
	out_of_order_count = 0
	unknown_event_count = 0
	stale_count = 0
	last_error = ""
	queue.clear()
	log_lines.clear()
	last_message_text = ""
	_pending.clear()


func _append_log(line: String) -> void:
	if line == "":
		return
	log_lines.append(line)
	while log_lines.size() > MAX_LOG_LINES:
		log_lines.pop_front()


func _who(side: String) -> String:
	var prefix := "宝可梦"
	if side == SIDE_SELF:
		prefix = "我方"
	elif side == SIDE_OPPONENT:
		prefix = "对手"
	var species := ""
	if side == SIDE_SELF or side == SIDE_OPPONENT:
		species = str(get_side(side).get("speciesId", ""))
	if species == "":
		return prefix
	return "%s %s" % [prefix, species]


# --------------------------------------------------------------------------
# 内部：事件应用
# --------------------------------------------------------------------------

func _apply_seq(seq: int, event_dict: Dictionary) -> void:
	var event: Dictionary = event_dict.duplicate(true)
	var event_type := _str_or(event.get("type", ""), "").strip_edges()
	event["type"] = event_type
	var lines: Array[String] = []
	_apply_event_fields(event_type, event, lines)
	for line in lines:
		_append_log(line)
	var record := {"seq": seq, "type": event_type, "event": event, "lines": lines}
	last_applied_seq = seq
	applied_count += 1
	next_seq = seq + 1
	queue.append(record)
	state_changed.emit()
	event_queued.emit(record)


## 更新 maxHp（若事件携带），并把 hp 夹取回 [0, maxHp]。
func _apply_bounds(side_dict: Dictionary, event: Dictionary) -> void:
	if _has_number(event, "maxHp"):
		side_dict.maxHp = max(1, int(event.get("maxHp", 1)))
	side_dict.hp = clampi(int(side_dict.get("hp", 0)), 0, int(side_dict.maxHp))


func _apply_event_fields(type: String, event: Dictionary, lines: Array[String]) -> void:
	match type:
		"turn":
			if _has_number(event, "turn"):
				turn = max(1, int(event.get("turn", turn)))
			else:
				turn += 1
			lines.append("第 %d 回合开始" % turn)
			if not finished and not offline and not end_seen and not waiting_for_input:
				waiting_for_input = true
				input_changed.emit(true)

		"move":
			var side := side_key(event.get("side", event.get("target", "")))
			var move_name := _str_or(event.get("name", ""), "").strip_edges()
			if move_name == "":
				move_name = _str_or(event.get("move", ""), "").strip_edges()
			if move_name == "":
				move_name = "?"
			lines.append("%s 使用了 %s！" % [_who(side), move_name])

		"damage":
			var side := side_key(event.get("target", event.get("side", "")))
			var amount := 0
			if _has_number(event, "amount"):
				amount = max(0, int(event.get("amount", 0)))
			if side == "":
				lines.append("未知目标受到了 %d 点伤害" % amount)
				return
			var side_dict := get_side(side)
			_apply_bounds(side_dict, event)
			if _has_number(event, "hp"):
				side_dict.hp = clampi(int(event.get("hp", 0)), 0, int(side_dict.maxHp))
			else:
				side_dict.hp = clampi(int(side_dict.hp) - amount, 0, int(side_dict.maxHp))
			if int(side_dict.hp) <= 0:
				side_dict.fainted = true
			lines.append("%s 受到了 %d 点伤害（HP %d/%d）" % [
				_who(side), amount, int(side_dict.hp), int(side_dict.maxHp)])

		"heal":
			var side := side_key(event.get("target", event.get("side", "")))
			var amount := 0
			if _has_number(event, "amount"):
				amount = max(0, int(event.get("amount", 0)))
			if side == "":
				lines.append("未知目标回复了 %d 点体力" % amount)
				return
			var side_dict := get_side(side)
			_apply_bounds(side_dict, event)
			if _has_number(event, "hp"):
				side_dict.hp = clampi(int(event.get("hp", 0)), 0, int(side_dict.maxHp))
			else:
				side_dict.hp = clampi(int(side_dict.hp) + amount, 0, int(side_dict.maxHp))
			side_dict.fainted = int(side_dict.hp) <= 0
			lines.append("%s 回复了 %d 点体力（HP %d/%d）" % [
				_who(side), amount, int(side_dict.hp), int(side_dict.maxHp)])

		"status":
			var side := side_key(event.get("target", event.get("side", "")))
			if side == "":
				lines.append("未知目标的状态发生了变化")
				return
			var side_dict := get_side(side)
			_apply_bounds(side_dict, event)
			if _has_number(event, "hp"):
				side_dict.hp = clampi(int(event.get("hp", 0)), 0, int(side_dict.maxHp))
			var new_status := _str_or(event.get("status", ""), "").strip_edges().to_lower()
			if new_status == "":
				lines.append("%s 的状态发生了变化" % _who(side))
				return
			side_dict.status = new_status
			lines.append("%s 陷入了%s状态" % [_who(side), status_label(new_status)])

		"curestatus":
			var side := side_key(event.get("target", event.get("side", "")))
			if side == "":
				lines.append("未知目标的状态恢复了")
				return
			var side_dict := get_side(side)
			_apply_bounds(side_dict, event)
			if _has_number(event, "hp"):
				side_dict.hp = clampi(int(event.get("hp", 0)), 0, int(side_dict.maxHp))
			var cleared := _str_or(event.get("status", ""), "").strip_edges().to_lower()
			var old_status := str(side_dict.get("status", ""))
			side_dict.status = ""
			var label := status_label(cleared if cleared != "" else old_status)
			if label == "":
				lines.append("%s 的状态恢复了" % _who(side))
			else:
				lines.append("%s 的%s状态解除了" % [_who(side), label])

		"boost":
			var side := side_key(event.get("target", event.get("side", "")))
			var stat := _str_or(event.get("stat", ""), "").strip_edges().to_lower()
			if side == "" or stat == "":
				return
			var side_dict := get_side(side)
			var boosts: Dictionary = side_dict.get("boosts", {})
			var amount := 0
			if _has_number(event, "amount"):
				amount = int(event.get("amount", 0))
			var prev := int(boosts.get(stat, 0))
			boosts[stat] = clampi(prev + amount, -MAX_BOOST, MAX_BOOST)
			side_dict["boosts"] = boosts
			var label := stat_label(stat)
			if amount > 0:
				lines.append("%s 的%s提高了 %d 级" % [_who(side), label, abs(amount)])
			elif amount < 0:
				lines.append("%s 的%s降低了 %d 级" % [_who(side), label, abs(amount)])
			else:
				lines.append("%s 的%s没有变化" % [_who(side), label])

		"weather":
			var new_weather := _str_or(event.get("weather", "none"), "none").strip_edges().to_lower()
			if new_weather == "":
				new_weather = "none"
			weather = new_weather
			if new_weather == "none":
				lines.append("天气恢复了正常")
			else:
				lines.append("天气变成了%s" % weather_label(new_weather))

		"faint":
			var side := side_key(event.get("target", event.get("side", "")))
			if side == "":
				return
			var side_dict := get_side(side)
			side_dict.fainted = true
			side_dict.hp = 0
			lines.append("%s 倒下了！" % _who(side))

		"switch":
			var side := side_key(event.get("side", event.get("target", "")))
			if side == "":
				return
			_switch_side(side, event, lines)

		"message":
			last_message_text = _str_or(event.get("text", ""), "")

		"end":
			var raw_winner := _str_or(event.get("winner", ""), "").strip_edges().to_lower()
			var mapped := side_key(raw_winner)
			end_winner = mapped if mapped != "" else raw_winner
			end_reason = _str_or(event.get("reason", ""), "").strip_edges()
			end_seen = true
			if not _pending.is_empty():
				stale_count += _pending.size()
				_pending.clear()
			if waiting_for_input:
				waiting_for_input = false
				input_changed.emit(false)
			lines.append("战斗结束")

		_:
			unknown_event_count += 1


func _switch_side(side: String, event: Dictionary, lines: Array[String]) -> void:
	var old: Dictionary = get_side(side)
	var old_species := str(old.get("speciesId", ""))
	var raw_new: Dictionary = {}
	for k in ["speciesId", "level", "hp", "maxHp", "status", "moves"]:
		if event.has(k):
			raw_new[k] = event.get(k)
	var new_species := _str_or(raw_new.get("speciesId", old_species), old_species).strip_edges()
	if new_species == "":
		new_species = old_species
	raw_new["speciesId"] = new_species

	# 携带招式：事件带 moves 用事件；我方同种保留原招式；换种且未带 moves 时回退 tackle。
	var carry_moves: Array = []
	if side == SIDE_SELF:
		if raw_new.get("moves", null) == null:
			if new_species == old_species:
				carry_moves = _normalize_move_list(old.get("moves", null))
			else:
				carry_moves = [DEFAULT_MOVE_FALLBACK]
	elif raw_new.get("moves", null) != null:
		carry_moves = _normalize_move_list(raw_new.get("moves", null))

	raw_new["level"] = raw_new.get("level", old.get("level", 1))
	raw_new["maxHp"] = raw_new.get("maxHp", old.get("maxHp", 1))
	if not raw_new.has("hp") or raw_new.get("hp") == null:
		raw_new["hp"] = raw_new.get("maxHp", 1)
	# 替换目标一方的活跃宝可梦时，除非事件显式给出 status，否则视为无异常。
	if not raw_new.has("status") or raw_new.get("status") == null:
		raw_new["status"] = ""
	elif typeof(raw_new.get("status")) == TYPE_STRING and str(raw_new.get("status")).strip_edges() == "":
		raw_new["status"] = ""

	var switched := _normalize_side(raw_new, carry_moves)
	switched["boosts"] = {}
	if side == SIDE_SELF:
		self_side = switched
		lines.append("我方 派出了 %s（Lv.%d）！" % [switched.speciesId, switched.level])
	else:
		opponent_side = switched
		lines.append("对手 派出了 %s（Lv.%d）！" % [switched.speciesId, switched.level])
