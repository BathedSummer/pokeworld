extends CanvasLayer
## G3 wild-battle UI (client side, no damage / HP math).
##
## Driven entirely by the battle protocol payloads forwarded by UsumNetSession:
##   battle.started(payload)  -> rebuild the whole battle screen (also on resume)
##   battle.event(payload)    -> append a Chinese battle-log line, update HP/status
##   battle.ended(payload)    -> show the result, close the panel, emit battle_closed
##
## The UI never computes or sends damage / HP numbers: it only forwards the
## player's choice ({moveId} / {itemId} / nothing) through
## session.send_battle_action(action, opts). The server stays authoritative.
##
## Wiring:
##   var ui := preload("res://gdscript/battle/usum_battle_ui.gd").new()
##   add_child(ui)
##   ui.setup(session)   # any object with battle_started/battle_event/battle_ended
##                       # signals and a send_battle_action(action, opts) method
##
## Headless-safe: everything is built in code with built-in Control nodes.

signal battle_closed(result: String, payload: Dictionary)
signal action_submitted(action: String, opts: Dictionary)

const BattleData := preload("res://gdscript/battle/usum_battle_data.gd")
const PlaceholderMaps := preload("res://gdscript/usum/usum_placeholder_maps.gd")

const STATUS_ZH := {
	"par": "麻痹",
	"slp": "睡眠",
	"brn": "灼伤",
	"psn": "中毒",
	"tox": "剧毒",
	"frz": "冰冻",
}

const STAT_ZH := {
	"atk": "攻击",
	"def": "防御",
	"spa": "特攻",
	"spd": "特防",
	"spe": "速度",
	"accuracy": "命中率",
	"evasion": "闪避率",
}

const WEATHER_ZH := {
	"sunnyday": "晴朗",
	"raindance": "下雨",
	"sandstorm": "沙暴",
	"hail": "冰雹",
}

const CANT_ZH := {
	"par": "麻痹",
	"slp": "睡眠",
	"frz": "冰冻",
	"flinch": "畏缩",
	"recharge": "正在蓄力",
	"attract": "着迷",
	"nopp": "没有可用招式",
}

## Ball buttons are listed in this order, then any remaining items.
const BALL_ORDER := ["pokeball", "greatball", "ultraball", "masterball", "safariball"]

## Seconds the result line stays visible after battle.end before the panel hides.
@export var result_linger_sec := 1.2
## Battle-log line pacing (seconds between queued lines).
@export var log_interval_1x := 0.22
@export var log_interval_2x := 0.08
## Safety guard: re-enable action buttons if no battle.event arrives in time.
@export var action_resend_guard_sec := 1.5

var _session = null

var _built := false
var _closed := true
var _battle_id := ""
var _state: Dictionary = {}
var _balls: Dictionary = {}
var _turn := 0
var _last_seq := -1
var _speed := 1
var _awaiting := false
var _await_timer := 0.0
var _linger_left := 0.0
var _result := ""
var _result_text := ""

var _log_lines: Array = []
var _log_queue: Array = []
var _log_text := ""
var _queue_timer := 0.0

var _root: Control = null
var _dim: ColorRect = null
var _opp_panel: PanelContainer = null
var _opp_name_label: Label = null
var _opp_level_label: Label = null
var _opp_status_label: Label = null
var _opp_hp_bar: ProgressBar = null
var _opp_hp_text: Label = null
var _self_panel: PanelContainer = null
var _self_name_label: Label = null
var _self_level_label: Label = null
var _self_status_label: Label = null
var _self_hp_bar: ProgressBar = null
var _self_hp_text: Label = null
var _turn_label: Label = null
var _log_panel: PanelContainer = null
var _log_label: RichTextLabel = null
var _result_label: Label = null
var _action_panel: PanelContainer = null
var _moves_box: GridContainer = null
var _balls_box: HBoxContainer = null
var _run_button: Button = null
var _speed_button: Button = null
var _move_buttons: Array = []
var _ball_buttons: Array = []
var _move_base_disabled: Dictionary = {}


func _ready() -> void:
	_ensure_built()
	set_process(true)


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	_build()


func _process(delta: float) -> void:
	if not _built:
		return
	if _closed:
		if _linger_left > 0.0:
			_linger_left -= delta
			if _linger_left <= 0.0:
				_hide_panel()
		return
	if _await_timer > 0.0:
		_await_timer += delta
		if _await_timer >= action_resend_guard_sec:
			_await_timer = 0.0
			_awaiting = false
			_refresh_actions_enabled()
	if _queue_timer > 0.0:
		_queue_timer -= delta
	if not _log_queue.is_empty() and _queue_timer <= 0.0:
		_append_log_now(str(_log_queue[0]))
		_log_queue.remove_at(0)
		_queue_timer = _log_pace()


# ---------------------------------------------------------------------------
# Wiring
# ---------------------------------------------------------------------------

## Connects to a session-like object exposing battle_started / battle_event /
## battle_ended signals and a send_battle_action(action, opts) method.
func setup(session) -> void:
	_ensure_built()
	if _session == session:
		return
	if _session != null and is_instance_valid(_session):
		_disconnect_session(_session)
	_session = session
	if session == null or not is_instance_valid(session):
		return
	if session.has_signal("battle_started") and not session.battle_started.is_connected(_on_battle_started):
		session.battle_started.connect(_on_battle_started)
	if session.has_signal("battle_event") and not session.battle_event.is_connected(_on_battle_event):
		session.battle_event.connect(_on_battle_event)
	if session.has_signal("battle_ended") and not session.battle_ended.is_connected(_on_battle_ended):
		session.battle_ended.connect(_on_battle_ended)


func _disconnect_session(s) -> void:
	if s.has_signal("battle_started") and s.battle_started.is_connected(_on_battle_started):
		s.battle_started.disconnect(_on_battle_started)
	if s.has_signal("battle_event") and s.battle_event.is_connected(_on_battle_event):
		s.battle_event.disconnect(_on_battle_event)
	if s.has_signal("battle_ended") and s.battle_ended.is_connected(_on_battle_ended):
		s.battle_ended.disconnect(_on_battle_ended)


# ---------------------------------------------------------------------------
# Public feed helpers (tests may call these directly instead of signals)
# ---------------------------------------------------------------------------

func feed_battle_started(payload: Dictionary) -> void:
	_on_battle_started(payload)


func feed_battle_event(payload: Dictionary) -> void:
	_on_battle_event(payload)


func feed_battle_ended(payload: Dictionary) -> void:
	_on_battle_ended(payload)


## Local server-error feedback (the session forwards BATTLE_* error codes).
func on_server_error(code: String) -> void:
	if code == "":
		return
	if not code.begins_with("BATTLE_"):
		return
	_awaiting = false
	_await_timer = 0.0
	if _closed:
		return
	match code:
		"BATTLE_ACTION_INVALID":
			_enqueue_log("这个指令现在无法使用。")
		"BATTLE_NOT_FOUND":
			_enqueue_log("战斗已经结束。")
		"BATTLE_ACTIVE":
			_enqueue_log("战斗还在进行中。")
		_:
			_enqueue_log("指令没有得到服务器的响应。")
	_refresh_actions_enabled()


## Closes the panel immediately (e.g. on disconnect / session stop).
func force_close(result: String = "abandoned") -> void:
	if not _closed:
		_on_battle_ended({"result": result})
	_linger_left = 0.0
	_hide_panel()


# ---------------------------------------------------------------------------
# State accessors
# ---------------------------------------------------------------------------

func is_battle_active() -> bool:
	return _built and not _closed


func is_battle_open() -> bool:
	return _built and _root != null and _root.visible and not _closed


func is_panel_visible() -> bool:
	return _built and _root != null and _root.visible


func get_battle_id() -> String:
	return _battle_id


func get_active_state() -> Dictionary:
	return _state


func get_balls() -> Dictionary:
	return _balls


func get_turn() -> int:
	return _turn


func get_speed() -> int:
	return _speed


func get_last_result() -> String:
	return _result


func get_result_text() -> String:
	return _result_text


func get_log_text() -> String:
	return _log_text


func get_log_line_count() -> int:
	return _log_lines.size()


func get_pending_log_count() -> int:
	return _log_queue.size()


func get_move_buttons() -> Array:
	return _move_buttons.duplicate()


func get_ball_buttons() -> Array:
	return _ball_buttons.duplicate()


func get_run_button() -> Button:
	return _run_button


func get_speed_button() -> Button:
	return _speed_button


func get_move_button_move_id(btn: Button) -> String:
	return str(btn.get_meta("move_id", ""))


func get_ball_button_item_id(btn: Button) -> String:
	return str(btn.get_meta("item_id", ""))


func get_ball_button_count(btn: Button) -> int:
	return int(btn.get_meta("ball_count", 0))


func get_active_self_name() -> String:
	return _self_name_label.text if _self_name_label != null else ""


func get_active_opponent_name() -> String:
	return _opp_name_label.text if _opp_name_label != null else ""


func get_self_hp_text() -> String:
	return _self_hp_text.text if _self_hp_text != null else ""


func get_opponent_hp_text() -> String:
	return _opp_hp_text.text if _opp_hp_text != null else ""


func get_self_hp_value() -> float:
	return _self_hp_bar.value if _self_hp_bar != null else 0.0


func get_opponent_hp_value() -> float:
	return _opp_hp_bar.value if _opp_hp_bar != null else 0.0


func get_self_status_text() -> String:
	return _self_status_label.text if _self_status_label != null else ""


func get_opponent_status_text() -> String:
	return _opp_status_label.text if _opp_status_label != null else ""


func get_turn_text() -> String:
	return _turn_label.text if _turn_label != null else ""


func get_result_label_text() -> String:
	return _result_label.text if _result_label != null else ""


func is_result_label_visible() -> bool:
	return _result_label != null and _result_label.visible


## Appends every queued battle-log line right now (tests / fast-forward).
func flush_log() -> void:
	while not _log_queue.is_empty():
		_append_log_now(str(_log_queue[0]))
		_log_queue.remove_at(0)
	_queue_timer = 0.0


# ---------------------------------------------------------------------------
# Battle handlers
# ---------------------------------------------------------------------------

func _on_battle_started(payload: Dictionary) -> void:
	_ensure_built()
	_battle_id = str(payload.get("battleId", ""))
	_state = {
		"self": _as_dict(payload.get("self")),
		"opponent": _as_dict(payload.get("opponent")),
	}
	_balls = {}
	var balls_v = payload.get("balls", null)
	if balls_v is Dictionary:
		var bd: Dictionary = balls_v
		for key in bd:
			_balls[str(key)] = int(bd[key])
	_turn = int(payload.get("turn", 1))
	_last_seq = int(payload.get("lastSeq", -1))
	var resumed := bool(payload.get("resume", false))

	_log_lines.clear()
	_log_queue.clear()
	_log_text = ""
	if _log_label != null:
		_log_label.text = ""
	_queue_timer = 0.0
	_result = ""
	_result_text = ""
	if _result_label != null:
		_result_label.text = ""
		_result_label.visible = false
	_linger_left = 0.0
	_closed = false
	_awaiting = false
	_await_timer = 0.0

	_rebuild_actions()
	_refresh_info()
	_refresh_actions_enabled()
	_root.visible = true

	var opp_name := _side_name(_side("opponent"), "野生的宝可梦")
	if resumed:
		_append_log_now("战斗继续！野生的 %s 还在面前。（第 %d 回合）" % [opp_name, _turn])
	else:
		_append_log_now("战斗开始！野生的 %s 出现了！" % opp_name)


func _on_battle_event(payload: Dictionary) -> void:
	_ensure_built()
	if _closed:
		return
	var bid := str(payload.get("battleId", ""))
	if bid != "" and _battle_id != "" and bid != _battle_id:
		return
	var event_v = payload.get("event", null)
	if not (event_v is Dictionary):
		return
	var event: Dictionary = event_v
	_last_seq = maxi(_last_seq, int(payload.get("seq", _last_seq + 1)))
	_awaiting = false
	_await_timer = 0.0

	var etype := str(event.get("type", ""))
	match etype:
		"turn":
			_turn = int(event.get("turn", _turn))
		"damage", "heal":
			_apply_hp_update(str(event.get("target", "")), event)
		"switch":
			var side := str(event.get("side", ""))
			if side == "self" or side == "opponent":
				var sd := _side(side)
				if event.has("speciesId"):
					sd["speciesId"] = str(event.get("speciesId"))
				if event.has("hp"):
					sd["hp"] = int(event.get("hp"))
				if event.has("maxHp"):
					sd["maxHp"] = int(event.get("maxHp"))
				sd["status"] = null
		"status":
			var side2 := str(event.get("target", ""))
			if side2 == "self" or side2 == "opponent":
				_side(side2)["status"] = str(event.get("status", ""))
		"curestatus":
			var side3 := str(event.get("target", ""))
			if side3 == "self" or side3 == "opponent":
				_side(side3)["status"] = null
		"ball":
			var item_id := str(event.get("itemId", ""))
			if item_id != "" and _balls.has(item_id):
				var left := maxi(0, int(_balls[item_id]) - 1)
				_balls[item_id] = left
				_sync_ball_button(item_id, left)
		_:
			pass

	_refresh_info()
	_refresh_actions_enabled()
	var line := format_event(event)
	if line != "":
		_enqueue_log(line)


func _on_battle_ended(payload: Dictionary) -> void:
	_ensure_built()
	if _closed:
		return
	var result := str(payload.get("result", ""))
	var state_v = payload.get("state", null)
	if state_v is Dictionary:
		var sd: Dictionary = state_v
		for key in ["self", "opponent"]:
			if sd.get(key) is Dictionary:
				_state[key] = (sd[key] as Dictionary).duplicate(true)
		if sd.has("turn"):
			_turn = int(sd.get("turn", _turn))
	_refresh_info()
	flush_log()
	_result = result
	_result_text = _result_text_for(result)
	_append_log_now(_result_text)
	if _result_label != null:
		_result_label.text = _result_text
		_result_label.visible = true
	_closed = true
	_awaiting = false
	_await_timer = 0.0
	_battle_id = ""
	_refresh_actions_enabled()
	battle_closed.emit(result, payload)
	if result_linger_sec <= 0.0:
		_hide_panel()


func _result_text_for(result: String) -> String:
	match result:
		"win":
			return "战斗胜利！"
		"lose":
			return "战斗失败……"
		"run":
			return "成功逃走了！"
		"capture":
			return "捕获成功！"
		"abandoned":
			return "战斗已结束。"
		_:
			return "战斗结束。"


func _apply_hp_update(side: String, event: Dictionary) -> void:
	if side != "self" and side != "opponent":
		return
	var sd := _side(side)
	if event.has("hp"):
		sd["hp"] = int(event.get("hp"))
	if event.has("maxHp"):
		sd["maxHp"] = int(event.get("maxHp"))


# ---------------------------------------------------------------------------
# Action submission
# ---------------------------------------------------------------------------

func _can_act() -> bool:
	return _built and not _closed and not _awaiting and _battle_id != ""


func _on_move_pressed(move_id: String) -> void:
	if not _can_act():
		return
	if bool(_move_base_disabled.get(move_id, true)):
		return
	if move_id == "":
		return
	_submit("move", {"moveId": move_id})


func _on_ball_pressed(item_id: String) -> void:
	if not _can_act():
		return
	if item_id == "":
		return
	if int(_balls.get(item_id, 0)) <= 0:
		return
	_submit("item", {"itemId": item_id})


func _on_run_pressed() -> void:
	if not _can_act():
		return
	_submit("run", {})


func _on_speed_pressed() -> void:
	_speed = 2 if _speed == 1 else 1
	if _speed_button != null:
		_speed_button.text = "速度 %dx" % _speed
	_queue_timer = minf(_queue_timer, _log_pace())


func _submit(action: String, opts: Dictionary) -> void:
	var sent_id := ""
	if _session != null and is_instance_valid(_session):
		if _session.has_method("send_battle_action"):
			sent_id = str(_session.send_battle_action(action, opts))
	else:
		# Injected without a session: still forward to a client if set via set_client.
		pass
	if sent_id == "":
		_enqueue_log("指令未发送：当前不在战斗中或连接不可用。")
		_refresh_actions_enabled()
		return
	action_submitted.emit(action, opts)
	_awaiting = true
	_await_timer = 0.0
	_refresh_actions_enabled()


func _refresh_actions_enabled() -> void:
	if not _built:
		return
	var can := _can_act()
	for btn in _move_buttons:
		var b: Button = btn
		var base: bool = bool(b.get_meta("disabled_base", false))
		b.disabled = (not can) or base
	for btn in _ball_buttons:
		var b2: Button = btn
		var cnt: int = int(b2.get_meta("ball_count", 0))
		b2.disabled = (not can) or cnt <= 0
	if _run_button != null:
		_run_button.disabled = not can


# ---------------------------------------------------------------------------
# State refresh
# ---------------------------------------------------------------------------

func _as_dict(v) -> Dictionary:
	if v is Dictionary:
		return (v as Dictionary).duplicate(true)
	return {}


func _side(side: String) -> Dictionary:
	return _state["self"] if side == "self" else _state["opponent"]


func _side_name(side_dict: Dictionary, fallback: String) -> String:
	return BattleData.side_display_name(side_dict, fallback)


func _level_text(side_dict: Dictionary) -> String:
	if not side_dict.has("level"):
		return ""
	return "Lv.%d" % int(side_dict.get("level", 0))


func _status_text(side_dict: Dictionary) -> String:
	var st = side_dict.get("status", null)
	if st == null:
		return ""
	var s := str(st)
	if s == "" or s == "none":
		return ""
	return str(STATUS_ZH.get(s, s))


func _refresh_info() -> void:
	if not _built:
		return
	var self_d := _side("self")
	var opp_d := _side("opponent")
	_self_name_label.text = _side_name(self_d, "我方")
	_opp_name_label.text = "野生的 %s" % _side_name(opp_d, "宝可梦")
	_self_level_label.text = _level_text(self_d)
	_opp_level_label.text = _level_text(opp_d)
	_apply_side_status(_self_status_label, self_d)
	_apply_side_status(_opp_status_label, opp_d)
	_apply_side_hp(_self_hp_bar, _self_hp_text, self_d)
	_apply_side_hp(_opp_hp_bar, _opp_hp_text, opp_d)
	_turn_label.text = ("第 %d 回合" % _turn) if _turn > 0 else "回合 -"


func _apply_side_status(label: Label, side_dict: Dictionary) -> void:
	var text := _status_text(side_dict)
	label.text = text
	label.visible = text != ""


func _apply_side_hp(bar: ProgressBar, text_label: Label, side_dict: Dictionary) -> void:
	if not side_dict.has("hp") and not side_dict.has("maxHp"):
		bar.max_value = 1.0
		bar.value = 0.0
		text_label.text = "-/-"
		_apply_bar_style(bar, 0.0)
		return
	var hp := int(side_dict.get("hp", 0))
	var max_hp := int(side_dict.get("maxHp", 0))
	if max_hp < 1:
		max_hp = 1
	bar.max_value = float(max_hp)
	bar.value = float(clampi(hp, 0, max_hp))
	text_label.text = "%d/%d" % [hp, max_hp]
	_apply_bar_style(bar, float(clampi(hp, 0, max_hp)) / float(max_hp))


func _apply_bar_style(bar: ProgressBar, ratio: float) -> void:
	var sb := StyleBoxFlat.new()
	if ratio > 0.5:
		sb.bg_color = Color(0.25, 0.75, 0.35)
	elif ratio > 0.2:
		sb.bg_color = Color(0.88, 0.65, 0.17)
	else:
		sb.bg_color = Color(0.85, 0.29, 0.29)
	sb.set_corner_radius_all(4)
	bar.add_theme_stylebox_override("fill", sb)


# ---------------------------------------------------------------------------
# Action panel building
# ---------------------------------------------------------------------------

func _rebuild_actions() -> void:
	_move_buttons.clear()
	_ball_buttons.clear()
	_move_base_disabled.clear()
	for child in _moves_box.get_children():
		_moves_box.remove_child(child)
		child.queue_free()
	for child in _balls_box.get_children():
		_balls_box.remove_child(child)
		child.queue_free()

	var self_d := _side("self")
	var moves_v = self_d.get("moves", [])
	if not (moves_v is Array):
		moves_v = []
	var idx := 0
	for row in moves_v:
		if not (row is Dictionary):
			continue
		var m: Dictionary = row
		var mid := str(m.get("id", m.get("moveId", "")))
		var mname := BattleData.move_display_name(m)
		var pp := int(m.get("pp", 0))
		var maxpp := int(m.get("maxpp", pp))
		var base_disabled: bool = bool(m.get("disabled", false)) or pp <= 0 or mid == ""
		var btn := Button.new()
		btn.name = "MoveButton%d" % idx
		btn.text = "%s  PP %d/%d" % [mname, pp, maxpp] if maxpp > 0 or m.has("maxpp") else mname
		btn.custom_minimum_size = Vector2(216, 52)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.focus_mode = Control.FOCUS_NONE
		btn.clip_text = true
		btn.set_meta("move_id", mid)
		btn.set_meta("disabled_base", base_disabled)
		btn.tooltip_text = "%s（%s / %s）" % [mname, str(m.get("type", "")), str(m.get("category", ""))]
		btn.pressed.connect(_on_move_pressed.bind(mid))
		_moves_box.add_child(btn)
		_move_buttons.append(btn)
		_move_base_disabled[mid] = base_disabled
		idx += 1

	var keys: Array = _balls.keys()
	keys.sort_custom(func(a, b) -> bool: return _ball_order_rank(str(a)) < _ball_order_rank(str(b)))
	for key in keys:
		var item_id := str(key)
		var count := int(_balls[key])
		var bname := BattleData.item_display_name(item_id)
		var bbtn := Button.new()
		bbtn.name = "BallButton_%s" % item_id
		bbtn.text = "%s ×%d" % [bname, count]
		bbtn.custom_minimum_size = Vector2(148, 44)
		bbtn.focus_mode = Control.FOCUS_NONE
		bbtn.clip_text = true
		bbtn.set_meta("item_id", item_id)
		bbtn.set_meta("ball_count", count)
		bbtn.pressed.connect(_on_ball_pressed.bind(item_id))
		_balls_box.add_child(bbtn)
		_ball_buttons.append(bbtn)


func _ball_order_rank(item_id: String) -> int:
	var i := BALL_ORDER.find(item_id)
	return i if i >= 0 else BALL_ORDER.size()


func _sync_ball_button(item_id: String, count: int) -> void:
	for btn in _ball_buttons:
		var b: Button = btn
		if str(b.get_meta("item_id", "")) != item_id:
			continue
		b.set_meta("ball_count", count)
		b.text = "%s ×%d" % [BattleData.item_display_name(item_id), count]


# ---------------------------------------------------------------------------
# Event -> Chinese log line
# ---------------------------------------------------------------------------

func _event_side_name(side: String, species_override: String = "") -> String:
	if species_override != "":
		return BattleData.species_display_name(species_override)
	var fallback := "我方" if side == "self" else "对手"
	return BattleData.side_display_name(_side(side), fallback)


func _status_zh(st: String) -> String:
	if st == "" or st == "none":
		return "异常状态"
	return str(STATUS_ZH.get(st, st))


## Turns one protocol battle event into a Chinese log line. Returns "" when the
## event should not produce text (e.g. the silent turn marker).
func format_event(event: Dictionary) -> String:
	var etype := str(event.get("type", ""))
	match etype:
		"turn":
			return ""
		"switch":
			var side := str(event.get("side", ""))
			return "%s 上场了！" % _event_side_name(side, str(event.get("speciesId", "")))
		"move":
			var side2 := str(event.get("side", ""))
			var mid := str(event.get("moveId", ""))
			var mname := BattleData.move_zh(mid)
			if mname == "":
				mname = str(event.get("moveName", ""))
			if mname == "":
				mname = mid
			if mname == "":
				mname = "招式"
			return "%s 使出了 %s！" % [_event_side_name(side2), mname]
		"damage":
			var tgt := str(event.get("target", ""))
			return "%s 受到了 %d 点伤害" % [_event_side_name(tgt), int(event.get("amount", 0))]
		"heal":
			var tgt2 := str(event.get("target", ""))
			return "%s 恢复了 %d 点体力" % [_event_side_name(tgt2), int(event.get("amount", 0))]
		"effectiveness":
			var val := float(event.get("value", 1.0))
			if val >= 2.0:
				return "效果绝佳！"
			if val <= 0.0:
				return "没有效果……"
			if val < 1.0:
				return "收效甚微……"
			return ""
		"status":
			var tgt3 := str(event.get("target", ""))
			var st := str(event.get("status", ""))
			return "%s 陷入了%s！" % [_event_side_name(tgt3), _status_zh(st)]
		"curestatus":
			var tgt4 := str(event.get("target", ""))
			return "%s 的异常状态解除了" % _event_side_name(tgt4)
		"boost":
			var tgt5 := str(event.get("target", ""))
			var stat := str(event.get("stat", ""))
			var amt := int(event.get("amount", 0))
			var stat_zh := str(STAT_ZH.get(stat, stat))
			if amt >= 0:
				return "%s 的%s提高了 %d 级！" % [_event_side_name(tgt5), stat_zh, amt]
			return "%s 的%s下降了 %d 级！" % [_event_side_name(tgt5), stat_zh, -amt]
		"faint":
			var tgt6 := str(event.get("target", ""))
			return "%s 倒下了！" % _event_side_name(tgt6)
		"weather":
			var w := str(event.get("weather", ""))
			if w == "none" or w == "":
				return "天气恢复了正常。"
			return "天气变成了%s。" % str(WEATHER_ZH.get(w, w))
		"crit":
			return "击中了要害！"
		"miss":
			var tgt7 := str(event.get("target", ""))
			if tgt7 == "":
				return "攻击没有命中……"
			return "%s 的攻击没有命中……" % _event_side_name(tgt7)
		"fail":
			var tgt8 := str(event.get("target", ""))
			if tgt8 == "":
				return "但是没有成功！"
			return "%s 的招式没有成功！" % _event_side_name(tgt8)
		"cant":
			var tgt9 := str(event.get("target", ""))
			var reason := str(event.get("reason", ""))
			return "%s 因%s无法行动！" % [_event_side_name(tgt9), str(CANT_ZH.get(reason, reason))]
		"ability":
			var tgt10 := str(event.get("target", ""))
			var aid := str(event.get("abilityId", ""))
			var azh := BattleData.ability_zh(aid)
			if azh == "":
				azh = aid
			return "%s 的特性【%s】发动了！" % [_event_side_name(tgt10), azh]
		"ball":
			var item_id := str(event.get("itemId", ""))
			var iname := BattleData.item_display_name(item_id)
			if iname == "":
				iname = "精灵球"
			var shakes := int(event.get("shakes", 0))
			var caught := bool(event.get("caught", false))
			if caught:
				return "丢出了%s……晃动了 %d 次……球停住了！" % [iname, shakes]
			if shakes <= 0:
				return "丢出了%s……球马上被弹开了！" % iname
			return "%s 晃动了 %d 次……宝可梦从球里挣脱了！" % [iname, shakes]
		"capture":
			var sid := str(event.get("speciesId", ""))
			return "野生的 %s 被收服了！" % _event_side_name("opponent", sid)
		"run":
			return "成功逃走了！" if bool(event.get("ok", false)) else "没能逃掉！"
		"end":
			return "对手倒下了！" if str(event.get("winner", "")) == "self" else "我方倒下了……"
		_:
			return ""


# ---------------------------------------------------------------------------
# Log
# ---------------------------------------------------------------------------

func _log_pace() -> float:
	return log_interval_2x if _speed >= 2 else log_interval_1x


func _enqueue_log(line: String) -> void:
	if line == "":
		return
	_log_queue.append(line)


func _append_log_now(line: String) -> void:
	if line == "":
		return
	_log_lines.append(line)
	_log_text = "\n".join(_log_lines)
	if _log_label != null:
		_log_label.text = _log_text


# ---------------------------------------------------------------------------
# Node construction
# ---------------------------------------------------------------------------

func _make_label(text: String, font_size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	return l


func _make_hp_bar() -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.max_value = 1.0
	bar.value = 0.0
	bar.custom_minimum_size = Vector2(0, 22)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.02, 0.03, 0.05, 0.9)
	bg.set_corner_radius_all(4)
	bar.add_theme_stylebox_override("background", bg)
	return bar


func _panel_style(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(14.0)
	return sb


func _set_rect(node: Control, preset: int, left: float, top: float, right: float, bottom: float) -> void:
	node.set_anchors_preset(preset, false)
	node.offset_left = left
	node.offset_top = top
	node.offset_right = right
	node.offset_bottom = bottom


func _build() -> void:
	if _root != null:
		return
	layer = 30
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.visible = false
	add_child(_root)

	var ui_theme := Theme.new()
	ui_theme.default_font = PlaceholderMaps.make_ui_font()
	ui_theme.default_font_size = 16
	_root.theme = ui_theme

	_dim = ColorRect.new()
	_dim.name = "Dim"
	_dim.color = Color(0.02, 0.03, 0.06, 0.45)
	_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(_dim)

	# --- opponent panel (top-left) -------------------------------------
	_opp_panel = PanelContainer.new()
	_opp_panel.name = "OpponentPanel"
	_opp_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.08, 0.12, 0.2, 0.94), Color(0.35, 0.55, 0.85, 0.9)))
	_root.add_child(_opp_panel)
	_set_rect(_opp_panel, Control.PRESET_TOP_LEFT, 36.0, 28.0, 520.0, 150.0)
	var opp_box := VBoxContainer.new()
	opp_box.name = "OpponentBox"
	opp_box.add_theme_constant_override("separation", 6)
	_opp_panel.add_child(opp_box)
	var opp_row := HBoxContainer.new()
	opp_row.add_theme_constant_override("separation", 10)
	opp_box.add_child(opp_row)
	_opp_name_label = _make_label("野生的 宝可梦", 24)
	_opp_name_label.name = "OpponentName"
	_opp_name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opp_row.add_child(_opp_name_label)
	_opp_level_label = _make_label("", 16)
	_opp_level_label.name = "OpponentLevel"
	opp_row.add_child(_opp_level_label)
	_opp_status_label = _make_label("", 16)
	_opp_status_label.name = "OpponentStatus"
	_opp_status_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.3))
	opp_row.add_child(_opp_status_label)
	_opp_hp_bar = _make_hp_bar()
	_opp_hp_bar.name = "OpponentHpBar"
	opp_box.add_child(_opp_hp_bar)
	_opp_hp_text = _make_label("-/-", 16)
	_opp_hp_text.name = "OpponentHpText"
	opp_box.add_child(_opp_hp_text)

	# --- self panel (bottom-left) --------------------------------------
	_self_panel = PanelContainer.new()
	_self_panel.name = "SelfPanel"
	_self_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.08, 0.14, 0.12, 0.94), Color(0.4, 0.75, 0.55, 0.9)))
	_root.add_child(_self_panel)
	_set_rect(_self_panel, Control.PRESET_BOTTOM_LEFT, 36.0, -190.0, 520.0, -28.0)
	var self_box := VBoxContainer.new()
	self_box.name = "SelfBox"
	self_box.add_theme_constant_override("separation", 6)
	_self_panel.add_child(self_box)
	var self_row := HBoxContainer.new()
	self_row.add_theme_constant_override("separation", 10)
	self_box.add_child(self_row)
	_self_name_label = _make_label("我方", 24)
	_self_name_label.name = "SelfName"
	_self_name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	self_row.add_child(_self_name_label)
	_self_level_label = _make_label("", 16)
	_self_level_label.name = "SelfLevel"
	self_row.add_child(_self_level_label)
	_self_status_label = _make_label("", 16)
	_self_status_label.name = "SelfStatus"
	_self_status_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.3))
	self_row.add_child(_self_status_label)
	_self_hp_bar = _make_hp_bar()
	_self_hp_bar.name = "SelfHpBar"
	self_box.add_child(_self_hp_bar)
	var self_bottom := HBoxContainer.new()
	self_bottom.add_theme_constant_override("separation", 10)
	self_box.add_child(self_bottom)
	_self_hp_text = _make_label("-/-", 16)
	_self_hp_text.name = "SelfHpText"
	self_bottom.add_child(_self_hp_text)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	self_bottom.add_child(spacer)
	_turn_label = _make_label("回合 -", 16)
	_turn_label.name = "TurnLabel"
	_turn_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	self_bottom.add_child(_turn_label)

	# --- battle log panel (top-right) ----------------------------------
	_log_panel = PanelContainer.new()
	_log_panel.name = "LogPanel"
	_log_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.06, 0.08, 0.14, 0.92), Color(0.3, 0.4, 0.6, 0.8)))
	_root.add_child(_log_panel)
	_set_rect(_log_panel, Control.PRESET_TOP_RIGHT, -520.0, 28.0, -36.0, 330.0)
	var log_box := VBoxContainer.new()
	log_box.name = "LogBox"
	log_box.add_theme_constant_override("separation", 6)
	_log_panel.add_child(log_box)
	var log_title := _make_label("战报", 18)
	log_box.add_child(log_title)
	_log_label = RichTextLabel.new()
	_log_label.name = "BattleLog"
	_log_label.bbcode_enabled = false
	_log_label.scroll_following = true
	_log_label.selection_enabled = false
	_log_label.focus_mode = Control.FOCUS_NONE
	_log_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_label.custom_minimum_size = Vector2(0, 120)
	log_box.add_child(_log_label)
	_result_label = _make_label("", 24)
	_result_label.name = "ResultLabel"
	_result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_result_label.visible = false
	log_box.add_child(_result_label)

	# --- action panel (bottom-right) -----------------------------------
	_action_panel = PanelContainer.new()
	_action_panel.name = "ActionPanel"
	_action_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.07, 0.09, 0.15, 0.94), Color(0.32, 0.45, 0.7, 0.85)))
	_root.add_child(_action_panel)
	_set_rect(_action_panel, Control.PRESET_BOTTOM_RIGHT, -520.0, -380.0, -36.0, -28.0)
	var act_box := VBoxContainer.new()
	act_box.name = "ActionBox"
	act_box.add_theme_constant_override("separation", 8)
	_action_panel.add_child(act_box)
	var hint := _make_label("选择招式（不可用或 PP 耗尽时禁用）", 13)
	hint.modulate = Color(0.75, 0.8, 0.9)
	act_box.add_child(hint)
	_moves_box = GridContainer.new()
	_moves_box.name = "MovesBox"
	_moves_box.columns = 2
	_moves_box.add_theme_constant_override("h_separation", 8)
	_moves_box.add_theme_constant_override("v_separation", 8)
	act_box.add_child(_moves_box)
	_balls_box = HBoxContainer.new()
	_balls_box.name = "BallsBox"
	_balls_box.add_theme_constant_override("separation", 8)
	act_box.add_child(_balls_box)
	var bottom_row := HBoxContainer.new()
	bottom_row.name = "BottomRow"
	bottom_row.add_theme_constant_override("separation", 8)
	act_box.add_child(bottom_row)
	_run_button = Button.new()
	_run_button.name = "RunButton"
	_run_button.text = "逃跑"
	_run_button.custom_minimum_size = Vector2(140, 44)
	_run_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_run_button.focus_mode = Control.FOCUS_NONE
	_run_button.pressed.connect(_on_run_pressed)
	bottom_row.add_child(_run_button)
	_speed_button = Button.new()
	_speed_button.name = "SpeedButton"
	_speed_button.text = "速度 1x"
	_speed_button.custom_minimum_size = Vector2(120, 44)
	_speed_button.focus_mode = Control.FOCUS_NONE
	_speed_button.pressed.connect(_on_speed_pressed)
	bottom_row.add_child(_speed_button)


func _hide_panel() -> void:
	if _root != null:
		_root.visible = false
