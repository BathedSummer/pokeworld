extends CanvasLayer
## G3 战斗界面（全屏覆盖层，纯代码构建，中文）。
##
## 只做展示与输入采集，不持有战斗逻辑：
##  - 把 BattleState 的快照渲染成双方面板 / HP 条 / 状态 / 回合 / 天气 / 日志 / 技能按钮；
##  - 玩家点击后通过信号把动作意图交给 BattleController（move_selected / item_selected /
##    run_selected / dismiss_requested）；
##  - 按钮是否可用完全由 apply_state 根据 state.can_act() 决定，发送后立即锁定。
##
## 日志来自状态机的事件队列（sync() 会 drain 队列），每条事件的 lines 追加到日志框。

signal move_selected(move_id: String)
signal item_selected(item_id: String)
signal run_selected
signal dismiss_requested

const PlaceholderMaps := preload("res://gdscript/usum/usum_placeholder_maps.gd")
const StateScript := preload("res://gdscript/battle/battle_state.gd")

const ITEM_POKEBALL := "pokeball"
const LAYER := 40

const COLOR_PANEL := Color(0.07, 0.09, 0.15, 0.96)
const COLOR_PANEL_BORDER := Color(0.5, 0.64, 0.9, 0.75)
const COLOR_BACKDROP := Color(0.02, 0.03, 0.06, 1.0)
const COLOR_TEXT := Color(0.95, 0.96, 0.98, 1.0)
const COLOR_DIM := Color(0.68, 0.75, 0.86, 1.0)
const COLOR_ACCENT := Color(0.58, 0.8, 1.0, 1.0)
const COLOR_WARN := Color(1.0, 0.55, 0.45, 1.0)
const COLOR_HP_HIGH := Color(0.24, 0.78, 0.4, 1.0)
const COLOR_HP_MID := Color(0.95, 0.76, 0.2, 1.0)
const COLOR_HP_LOW := Color(0.9, 0.27, 0.24, 1.0)
const COLOR_HP_BG := Color(0.13, 0.15, 0.2, 1.0)

const LOG_MAX_LINES := 200
const STATUS_PANEL_MIN_HEIGHT := 92.0
const LOG_MIN_HEIGHT := 150.0

var _built := false
var _root: Control
var _theme: Theme

var _turn_label: Label
var _weather_label: Label
var _opp_name_label: Label
var _opp_level_label: Label
var _opp_status_label: Label
var _opp_hp_bar: ProgressBar
var _opp_hp_text: Label
var _self_name_label: Label
var _self_level_label: Label
var _self_status_label: Label
var _self_hp_bar: ProgressBar
var _self_hp_text: Label
var _log_label: RichTextLabel
var _status_label: Label
var _moves_grid: GridContainer
var _moves_box: VBoxContainer
var _item_button: Button
var _run_button: Button
var _result_overlay: CenterContainer
var _result_label: Label
var _result_sub_label: Label
var _dismiss_button: Button
var _stage_host: Control

var _move_buttons: Dictionary = {}
var _move_order: Array[String] = []
var _moves_signature := ""
var _log_text := ""
var _log_count := 0
var _action_enabled := false
var _last_can_act := false
var _result_visible := false
var _status_override := ""


func _init() -> void:
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false


func _ready() -> void:
	_ensure_built()


# --------------------------------------------------------------------------
# UI 构建
# --------------------------------------------------------------------------

func _ensure_built() -> void:
	if _built:
		return
	_built = true
	_theme = Theme.new()
	_theme.default_font = PlaceholderMaps.make_ui_font()
	_theme.default_font_size = 18

	var root := Control.new()
	root.name = "BattleRoot"
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.theme = _theme
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root = root

	var backdrop := ColorRect.new()
	backdrop.name = "Backdrop"
	backdrop.color = COLOR_BACKDROP
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# --- 右侧 3D 战斗舞台（本地素材存在时由 BattleStage3D 填充）---
	_stage_host = Control.new()
	_stage_host.name = "StageHost"
	_stage_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_stage_host)
	_stage_host.anchor_left = 0.6
	_stage_host.anchor_top = 0.0
	_stage_host.anchor_right = 1.0
	_stage_host.anchor_bottom = 1.0
	_stage_host.offset_left = 0.0
	_stage_host.offset_top = 0.0
	_stage_host.offset_right = 0.0
	_stage_host.offset_bottom = 0.0
	var stage_bg := ColorRect.new()
	stage_bg.name = "StageBackground"
	stage_bg.color = Color(0.03, 0.05, 0.09, 0.92)
	stage_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_host.add_child(stage_bg)
	stage_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var margin := MarginContainer.new()
	margin.name = "Margin"
	margin.add_theme_constant_override("margin_left", 32)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_bottom", 24)
	root.add_child(margin)
	margin.anchor_left = 0.0
	margin.anchor_top = 0.0
	margin.anchor_right = 0.6
	margin.anchor_bottom = 1.0
	margin.offset_left = 0.0
	margin.offset_top = 0.0
	margin.offset_right = 0.0
	margin.offset_bottom = 0.0

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 12)
	margin.add_child(column)

	# --- 顶栏：回合 + 天气 ---
	var top_bar := HBoxContainer.new()
	top_bar.name = "TopBar"
	column.add_child(top_bar)
	_turn_label = _make_label("第 1 回合", 22, COLOR_ACCENT)
	_turn_label.name = "TurnLabel"
	top_bar.add_child(_turn_label)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_bar.add_child(spacer)
	_weather_label = _make_label("天气：无", 18, COLOR_DIM)
	_weather_label.name = "WeatherLabel"
	top_bar.add_child(_weather_label)

	# --- 对手面板 ---
	var opp_panel := _make_panel("OpponentPanel")
	opp_panel.custom_minimum_size = Vector2(0, STATUS_PANEL_MIN_HEIGHT)
	column.add_child(opp_panel)
	var opp_box := VBoxContainer.new()
	opp_box.add_theme_constant_override("separation", 6)
	opp_panel.add_child(opp_box)
	var opp_head := HBoxContainer.new()
	opp_head.add_theme_constant_override("separation", 12)
	opp_box.add_child(opp_head)
	_opp_name_label = _make_label("对手", 22, COLOR_TEXT)
	_opp_name_label.name = "OpponentName"
	opp_head.add_child(_opp_name_label)
	_opp_level_label = _make_label("Lv.1", 18, COLOR_DIM)
	_opp_level_label.name = "OpponentLevel"
	opp_head.add_child(_opp_level_label)
	var opp_spacer := Control.new()
	opp_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opp_head.add_child(opp_spacer)
	_opp_status_label = _make_label("", 18, COLOR_WARN)
	_opp_status_label.name = "OpponentStatus"
	opp_head.add_child(_opp_status_label)
	var opp_hp_row := HBoxContainer.new()
	opp_hp_row.add_theme_constant_override("separation", 10)
	opp_box.add_child(opp_hp_row)
	_opp_hp_bar = _make_hp_bar("OpponentHpBar")
	opp_hp_row.add_child(_opp_hp_bar)
	_opp_hp_text = _make_label("1/1", 18, COLOR_TEXT)
	_opp_hp_text.name = "OpponentHpText"
	_opp_hp_text.custom_minimum_size = Vector2(110, 0)
	_opp_hp_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	opp_hp_row.add_child(_opp_hp_text)

	# --- 战斗日志 ---
	var log_panel := _make_panel("LogPanel")
	log_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_panel.custom_minimum_size = Vector2(0, LOG_MIN_HEIGHT)
	column.add_child(log_panel)
	_log_label = RichTextLabel.new()
	_log_label.name = "LogText"
	_log_label.bbcode_enabled = false
	_log_label.fit_content = false
	_log_label.scroll_following = true
	_log_label.selection_enabled = true
	_log_label.focus_mode = Control.FOCUS_NONE
	_log_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_label.add_theme_font_size_override("normal_font_size", 18)
	log_panel.add_child(_log_label)

	# --- 我方面板 ---
	var self_panel := _make_panel("SelfPanel")
	self_panel.custom_minimum_size = Vector2(0, STATUS_PANEL_MIN_HEIGHT)
	column.add_child(self_panel)
	var self_box := VBoxContainer.new()
	self_box.add_theme_constant_override("separation", 6)
	self_panel.add_child(self_box)
	var self_head := HBoxContainer.new()
	self_head.add_theme_constant_override("separation", 12)
	self_box.add_child(self_head)
	_self_name_label = _make_label("我方", 22, COLOR_TEXT)
	_self_name_label.name = "SelfName"
	self_head.add_child(_self_name_label)
	_self_level_label = _make_label("Lv.1", 18, COLOR_DIM)
	_self_level_label.name = "SelfLevel"
	self_head.add_child(_self_level_label)
	var self_spacer := Control.new()
	self_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	self_head.add_child(self_spacer)
	_self_status_label = _make_label("", 18, COLOR_WARN)
	_self_status_label.name = "SelfStatus"
	self_head.add_child(_self_status_label)
	var self_hp_row := HBoxContainer.new()
	self_hp_row.add_theme_constant_override("separation", 10)
	self_box.add_child(self_hp_row)
	_self_hp_bar = _make_hp_bar("SelfHpBar")
	self_hp_row.add_child(_self_hp_bar)
	_self_hp_text = _make_label("1/1", 18, COLOR_TEXT)
	_self_hp_text.name = "SelfHpText"
	_self_hp_text.custom_minimum_size = Vector2(110, 0)
	_self_hp_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	self_hp_row.add_child(_self_hp_text)

	# --- 操作区 ---
	var action_panel := _make_panel("ActionPanel")
	column.add_child(action_panel)
	_moves_box = VBoxContainer.new()
	_moves_box.add_theme_constant_override("separation", 8)
	action_panel.add_child(_moves_box)
	_status_label = _make_label("", 18, COLOR_DIM)
	_status_label.name = "StatusLabel"
	_moves_box.add_child(_status_label)
	_moves_grid = GridContainer.new()
	_moves_grid.name = "MoveButtons"
	_moves_grid.columns = 2
	_moves_grid.add_theme_constant_override("h_separation", 10)
	_moves_grid.add_theme_constant_override("v_separation", 8)
	_moves_box.add_child(_moves_grid)
	var misc_row := HBoxContainer.new()
	misc_row.name = "MiscButtons"
	misc_row.add_theme_constant_override("separation", 10)
	_moves_box.add_child(misc_row)
	_item_button = _make_button("精灵球", "ItemButton")
	misc_row.add_child(_item_button)
	_run_button = _make_button("逃跑", "RunButton")
	misc_row.add_child(_run_button)
	_item_button.pressed.connect(_on_item_pressed)
	_run_button.pressed.connect(_on_run_pressed)

	# --- 结果覆盖层 ---
	_result_overlay = CenterContainer.new()
	_result_overlay.name = "ResultOverlay"
	_result_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_result_overlay.visible = false
	root.add_child(_result_overlay)
	_result_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_result_overlay.anchor_right = 0.6
	_result_overlay.offset_right = 0.0
	var result_panel := _make_panel("ResultPanel")
	result_panel.custom_minimum_size = Vector2(420, 0)
	_result_overlay.add_child(result_panel)
	var result_box := VBoxContainer.new()
	result_box.add_theme_constant_override("separation", 14)
	result_box.alignment = BoxContainer.ALIGNMENT_CENTER
	result_panel.add_child(result_box)
	_result_label = _make_label("", 32, COLOR_TEXT)
	_result_label.name = "ResultLabel"
	_result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_box.add_child(_result_label)
	_result_sub_label = _make_label("", 18, COLOR_DIM)
	_result_sub_label.name = "ResultSubLabel"
	_result_sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_box.add_child(_result_sub_label)
	_dismiss_button = _make_button("返回地图", "DismissButton")
	_dismiss_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	result_box.add_child(_dismiss_button)
	_dismiss_button.pressed.connect(_on_dismiss_pressed)


func get_stage_host() -> Control:
	_ensure_built()
	return _stage_host


func _make_label(text: String, font_size: int = 18, color: Color = COLOR_TEXT) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _make_panel(node_name: String) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = node_name
	var style := StyleBoxFlat.new()
	style.bg_color = COLOR_PANEL
	style.border_color = COLOR_PANEL_BORDER
	style.set_border_width_all(2)
	style.set_corner_radius_all(10)
	style.content_margin_left = 16
	style.content_margin_right = 16
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	panel.add_theme_stylebox_override("panel", style)
	return panel


func _make_hp_bar(node_name: String) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.name = node_name
	bar.show_percentage = false
	bar.min_value = 0
	bar.max_value = 1
	bar.value = 1
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.custom_minimum_size = Vector2(0, 18)
	var bg := StyleBoxFlat.new()
	bg.bg_color = COLOR_HP_BG
	bg.set_corner_radius_all(6)
	bar.add_theme_stylebox_override("background", bg)
	var fill := StyleBoxFlat.new()
	fill.bg_color = COLOR_HP_HIGH
	fill.set_corner_radius_all(6)
	bar.add_theme_stylebox_override("fill", fill)
	return bar


func _make_button(text: String, node_name: String = "") -> Button:
	var button := Button.new()
	if node_name != "":
		button.name = node_name
	button.text = text
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(150, 44)
	button.add_theme_font_size_override("font_size", 18)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return button


# --------------------------------------------------------------------------
# 公共接口
# --------------------------------------------------------------------------

func open() -> void:
	_ensure_built()
	visible = true


func close() -> void:
	_ensure_built()
	_release_ui_focus()
	visible = false
	_result_overlay.visible = false
	_result_visible = false
	_log_text = ""
	_log_count = 0
	_log_label.text = ""
	_status_override = ""
	_last_can_act = false
	_change_moves([])


func is_open() -> bool:
	return visible


## 消费状态机里待播放的事件队列，追加日志，然后刷新界面。
func sync(state) -> void:
	_ensure_built()
	if state == null:
		return
	for record in state.drain_queue():
		var lines: Variant = record.get("lines", [])
		if typeof(lines) == TYPE_ARRAY:
			for line in (lines as Array):
				append_log_line(str(line))
	apply_state(state)


func apply_state(state) -> void:
	_ensure_built()
	if state == null or not state.active:
		return
	_status_override = ""
	var snap: Dictionary = state.get_snapshot()
	if snap.is_empty():
		return

	_turn_label.text = "第 %d 回合" % int(snap.get("turn", 0))
	_weather_label.text = "天气：%s" % StateScript.weather_label(str(snap.get("weather", "none")))

	var opp: Dictionary = snap.get("opponent", {})
	_apply_side_view(opp, _opp_name_label, _opp_level_label, _opp_status_label, _opp_hp_bar, _opp_hp_text)
	var mine: Dictionary = snap.get("self", {})
	_apply_side_view(mine, _self_name_label, _self_level_label, _self_status_label, _self_hp_bar, _self_hp_text)

	var moves: Array = []
	var raw_moves: Variant = mine.get("moves", [])
	if typeof(raw_moves) == TYPE_ARRAY:
		for m in (raw_moves as Array):
			moves.append(str(m))
	if moves.is_empty():
		moves.append(str(StateScript.DEFAULT_MOVE_FALLBACK))
	_change_moves(moves)

	var can_act := bool(snap.get("canAct", false))
	_action_enabled = can_act
	_item_button.disabled = not can_act
	_run_button.disabled = not can_act
	for m in _move_order:
		var button: Button = _move_buttons.get(m)
		if button != null:
			button.disabled = not can_act

	var finished := bool(snap.get("finished", false))
	var offline := bool(snap.get("offline", false))
	var end_seen := bool(snap.get("endSeen", false))
	var waiting := bool(snap.get("waitingForInput", false))
	if _status_override == "":
		if finished:
			_status_label.text = "战斗结束"
		elif offline:
			_status_label.text = "连接中断，等待服务器恢复战斗……"
		elif can_act:
			_status_label.text = "请选择行动"
		elif end_seen:
			_status_label.text = "战斗结束，等待结算……"
		elif waiting:
			_status_label.text = "请选择行动"
		else:
			_status_label.text = "已发送，等待服务器结算……"

	var became_enabled := can_act and not _last_can_act
	_last_can_act = can_act
	if became_enabled:
		_focus_first_move()

	if finished:
		_result_label.text = StateScript.result_label(str(snap.get("result", "")))
		var reason := str(state.end_reason).strip_edges()
		var winner := str(state.end_winner).strip_edges()
		var detail_parts: Array[String] = []
		if winner != "":
			detail_parts.append("胜者：%s" % _winner_text(winner))
		if reason != "":
			detail_parts.append("原因：%s" % reason)
		_result_sub_label.text = " · ".join(detail_parts)
		_result_overlay.visible = true
		_result_visible = true
		_dismiss_button.grab_focus()
	else:
		_result_overlay.visible = false
		_result_visible = false
		_result_label.text = ""
		_result_sub_label.text = ""


## 在 apply_state 之后调用，覆盖状态提示（例如发送失败 / 服务端拒绝）。
func set_status(text: String) -> void:
	_ensure_built()
	_status_override = text
	_status_label.text = text


func append_log_line(line: String) -> void:
	_ensure_built()
	if line == "":
		return
	_log_text += line + "\n"
	_log_count += 1
	while _log_count > LOG_MAX_LINES:
		var idx := _log_text.find("\n")
		if idx < 0:
			break
		_log_text = _log_text.substr(idx + 1)
		_log_count -= 1
	_log_label.text = _log_text
	_log_label.scroll_to_line(max(0, _log_label.get_line_count() - 1))


func reset_log() -> void:
	_ensure_built()
	_log_text = ""
	_log_count = 0
	_log_label.text = ""


# --------------------------------------------------------------------------
# 供测试 / 调试读取状态
# --------------------------------------------------------------------------

func get_move_buttons() -> Dictionary:
	_ensure_built()
	return _move_buttons.duplicate()


func get_move_button(move_id: String) -> Button:
	_ensure_built()
	return _move_buttons.get(move_id)


func get_move_order() -> Array[String]:
	return _move_order.duplicate()


func get_item_button() -> Button:
	_ensure_built()
	return _item_button


func get_run_button() -> Button:
	_ensure_built()
	return _run_button


func get_dismiss_button() -> Button:
	_ensure_built()
	return _dismiss_button


func is_action_enabled() -> bool:
	return _action_enabled


func get_opponent_hp_bar() -> ProgressBar:
	_ensure_built()
	return _opp_hp_bar


func get_self_hp_bar() -> ProgressBar:
	_ensure_built()
	return _self_hp_bar


func get_opponent_hp_text() -> String:
	return _opp_hp_text.text


func get_self_hp_text() -> String:
	return _self_hp_text.text


func get_opponent_status_text() -> String:
	return _opp_status_label.text


func get_self_status_text() -> String:
	return _self_status_label.text


func get_opponent_name() -> String:
	return _opp_name_label.text


func get_self_name() -> String:
	return _self_name_label.text


func get_opponent_level_text() -> String:
	return _opp_level_label.text


func get_self_level_text() -> String:
	return _self_level_label.text


func get_turn_text() -> String:
	return _turn_label.text


func get_weather_text() -> String:
	return _weather_label.text


func get_status_text() -> String:
	return _status_label.text


func get_log_text() -> String:
	return _log_text


func get_result_text() -> String:
	return _result_label.text


func get_result_sub_text() -> String:
	return _result_sub_label.text


func is_result_visible() -> bool:
	return _result_visible


# --------------------------------------------------------------------------
# 内部
# --------------------------------------------------------------------------

func _apply_side_view(side: Dictionary, name_label: Label, level_label: Label, status_label: Label,
		hp_bar: ProgressBar, hp_text: Label) -> void:
	var species := str(side.get("speciesId", ""))
	name_label.text = species if species != "" else "?"
	level_label.text = "Lv.%d" % int(side.get("level", 1))
	var max_hp: int = maxi(1, int(side.get("maxHp", 1)))
	var hp := clampi(int(side.get("hp", 0)), 0, max_hp)
	hp_bar.max_value = max_hp
	hp_bar.value = hp
	hp_text.text = "%d/%d" % [hp, max_hp]
	var ratio := float(hp) / float(max_hp)
	var fill_color := COLOR_HP_HIGH
	if ratio <= 0.2:
		fill_color = COLOR_HP_LOW
	elif ratio <= 0.5:
		fill_color = COLOR_HP_MID
	var fill := StyleBoxFlat.new()
	fill.bg_color = fill_color
	fill.set_corner_radius_all(6)
	hp_bar.add_theme_stylebox_override("fill", fill)
	var status := str(side.get("status", ""))
	if status != "":
		status_label.text = "状态：%s" % StateScript.status_label(status)
	else:
		status_label.text = ""


func _change_moves(moves: Array) -> void:
	var signature := "|".join(PackedStringArray(moves))
	if signature == _moves_signature:
		return
	_moves_signature = signature
	_move_buttons.clear()
	_move_order.clear()
	for child in _moves_grid.get_children():
		_moves_grid.remove_child(child)
		child.queue_free()
	var index := 0
	for raw_move in moves:
		var move_id := str(raw_move)
		if move_id == "":
			continue
		var button := _make_button(move_id, "MoveButton_%d" % index)
		button.disabled = not _action_enabled
		button.pressed.connect(_on_move_pressed.bind(move_id))
		_moves_grid.add_child(button)
		_move_buttons[move_id] = button
		_move_order.append(move_id)
		index += 1


func _focus_first_move() -> void:
	if _move_order.is_empty():
		return
	var button: Button = _move_buttons.get(_move_order[0])
	if button != null and not button.disabled:
		button.grab_focus()


func _release_ui_focus() -> void:
	var viewport := get_viewport()
	if viewport == null:
		return
	var focus_owner := viewport.gui_get_focus_owner()
	if focus_owner != null and (focus_owner == self or is_ancestor_of(focus_owner)):
		focus_owner.release_focus()


func _winner_text(winner: String) -> String:
	match StateScript.side_key(winner):
		StateScript.SIDE_SELF:
			return "我方"
		StateScript.SIDE_OPPONENT:
			return "对手"
	if winner == "tie" or winner == "draw":
		return "平局"
	return winner


func _on_move_pressed(move_id: String) -> void:
	if not _action_enabled:
		return
	move_selected.emit(move_id)


func _on_item_pressed() -> void:
	if not _action_enabled:
		return
	item_selected.emit(ITEM_POKEBALL)


func _on_run_pressed() -> void:
	if not _action_enabled:
		return
	run_selected.emit()


func _on_dismiss_pressed() -> void:
	if not _result_visible:
		return
	dismiss_requested.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if not _result_visible:
		return
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER or key.keycode == KEY_SPACE:
		var viewport := get_viewport()
		if viewport != null:
			viewport.set_input_as_handled()
		_on_dismiss_pressed()
