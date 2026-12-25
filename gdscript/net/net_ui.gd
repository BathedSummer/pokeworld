extends CanvasLayer
## Code-built online UI for G2-3: login panel, chat panel and an error /
## reconnect banner. No external art assets; uses the same system UI font as
## the G1 HUD. Purely presentational: it emits signals and never talks to the
## network itself.

const PlaceholderMaps := preload("res://gdscript/usum/usum_placeholder_maps.gd")

const PANEL_BG := Color(0.05, 0.08, 0.12, 0.86)
const PANEL_BORDER := Color(0.35, 0.5, 0.68, 0.55)
const TEXT_MAIN := Color(0.92, 0.95, 0.98, 1.0)
const TEXT_DIM := Color(0.65, 0.72, 0.8, 1.0)
const COLOR_INFO := Color(0.86, 0.92, 1.0, 1.0)
const COLOR_OK := Color(0.55, 0.92, 0.68, 1.0)
const COLOR_WARN := Color(1.0, 0.78, 0.4, 1.0)
const COLOR_ERROR := Color(1.0, 0.5, 0.45, 1.0)
const CHAT_LOG_MAX_LINES := 200
const ERROR_BANNER_SECONDS := 6.0

signal login_requested(url: String, username: String, password: String)
signal disconnect_requested
signal retry_requested
signal chat_submitted(text: String)

var _built := false
var _theme: Theme
var _root: Control
var _status_label: Label
var _url_edit: LineEdit
var _user_edit: LineEdit
var _pass_edit: LineEdit
var _connect_button: Button
var _disconnect_button: Button
var _counts_label: Label
var _character_label: Label
var _chat_log: RichTextLabel
var _chat_input: LineEdit
var _banner: PanelContainer
var _banner_label: Label
var _banner_retry: Button
var _banner_close: Button
var _banner_style_error: StyleBoxFlat
var _banner_style_warn: StyleBoxFlat
var _banner_dismissed := false
var _banner_is_error := false
var _error_banner_remaining := 0.0
var _chat_lines := 0
var _connection_state := 0
var _connected := false
var _reconnect_attempt := 0


func _ready() -> void:
	layer = 20
	_ensure_built()


func _process(delta: float) -> void:
	if _error_banner_remaining > 0.0:
		_error_banner_remaining -= delta
		if _error_banner_remaining <= 0.0 and _banner_is_error and not _banner_dismissed:
			hide_banner()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	_theme = Theme.new()
	_theme.default_font = PlaceholderMaps.make_ui_font()
	_theme.default_font_size = 16
	_root = Control.new()
	_root.name = "Root"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = _theme
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	_build_login_panel()
	_build_chat_panel()
	_build_banner()


# --- Construction helpers --------------------------------------------------------------

func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_BG
	style.border_color = PANEL_BORDER
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10)
	return style


func _make_label(text: String, color: Color = TEXT_MAIN, font_size: int = 16) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", color)
	label.add_theme_font_size_override("font_size", font_size)
	return label


func _build_login_panel() -> void:
	var panel := PanelContainer.new()
	panel.name = "LoginPanel"
	panel.add_theme_stylebox_override("panel", _panel_style())
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.0
	panel.anchor_bottom = 0.0
	panel.offset_left = -392.0
	panel.offset_right = -12.0
	panel.offset_top = 12.0
	panel.offset_bottom = 336.0
	_root.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	var title_row := HBoxContainer.new()
	box.add_child(title_row)
	var title := _make_label("PokeWorld 在线", TEXT_MAIN, 18)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)
	_status_label = _make_label("离线", TEXT_DIM, 14)
	title_row.add_child(_status_label)

	box.add_child(_make_label("服务器地址", TEXT_DIM, 13))
	_url_edit = LineEdit.new()
	_url_edit.name = "UrlEdit"
	_url_edit.text = "ws://127.0.0.1:8765"
	_url_edit.placeholder_text = "ws://127.0.0.1:8765"
	_url_edit.tooltip_text = "可用 --server-url=ws://主机:端口 覆盖默认地址"
	box.add_child(_url_edit)

	var cred_row := HBoxContainer.new()
	cred_row.add_theme_constant_override("separation", 6)
	box.add_child(cred_row)
	_user_edit = LineEdit.new()
	_user_edit.name = "UserEdit"
	_user_edit.placeholder_text = "用户名"
	_user_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cred_row.add_child(_user_edit)
	_pass_edit = LineEdit.new()
	_pass_edit.name = "PassEdit"
	_pass_edit.placeholder_text = "密码"
	_pass_edit.secret = true
	_pass_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cred_row.add_child(_pass_edit)

	var button_row := HBoxContainer.new()
	button_row.add_theme_constant_override("separation", 6)
	box.add_child(button_row)
	_connect_button = Button.new()
	_connect_button.name = "ConnectButton"
	_connect_button.text = "连接"
	_connect_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_connect_button.pressed.connect(_on_connect_pressed)
	button_row.add_child(_connect_button)
	_disconnect_button = Button.new()
	_disconnect_button.name = "DisconnectButton"
	_disconnect_button.text = "断开"
	_disconnect_button.disabled = true
	_disconnect_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_disconnect_button.pressed.connect(func() -> void: disconnect_requested.emit())
	button_row.add_child(_disconnect_button)

	_counts_label = _make_label("在线：—　同图：—", TEXT_DIM, 14)
	box.add_child(_counts_label)
	_character_label = _make_label("未登录（离线模式仍可本地游玩）", TEXT_DIM, 13)
	_character_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_character_label)

	# Enter inside the URL / credential fields submits the login form.
	_url_edit.text_submitted.connect(func(_t: String) -> void: _on_connect_pressed())
	_user_edit.text_submitted.connect(func(_t: String) -> void: _on_connect_pressed())
	_pass_edit.text_submitted.connect(func(_t: String) -> void: _on_connect_pressed())


func _build_chat_panel() -> void:
	var panel := PanelContainer.new()
	panel.name = "ChatPanel"
	panel.add_theme_stylebox_override("panel", _panel_style())
	panel.anchor_left = 0.0
	panel.anchor_right = 0.0
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = 12.0
	panel.offset_right = 452.0
	panel.offset_top = -252.0
	panel.offset_bottom = -12.0
	_root.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	box.add_child(_make_label("地图聊天（Enter 发送，Esc 取消输入）", TEXT_DIM, 13))

	_chat_log = RichTextLabel.new()
	_chat_log.name = "ChatLog"
	_chat_log.bbcode_enabled = false
	_chat_log.scroll_active = true
	_chat_log.scroll_following = true
	_chat_log.selection_enabled = false
	_chat_log.focus_mode = Control.FOCUS_NONE
	_chat_log.custom_minimum_size = Vector2(0.0, 156.0)
	_chat_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_chat_log.add_theme_font_size_override("normal_font_size", 15)
	_chat_log.add_theme_color_override("default_color", TEXT_MAIN)
	box.add_child(_chat_log)

	_chat_input = LineEdit.new()
	_chat_input.name = "ChatInput"
	_chat_input.placeholder_text = "输入聊天内容，按 Enter 发送"
	_chat_input.max_length = 200
	_chat_input.text_submitted.connect(_on_chat_submitted)
	_chat_input.gui_input.connect(_on_chat_input_gui_input)
	box.add_child(_chat_input)


func _build_banner() -> void:
	_banner = PanelContainer.new()
	_banner.name = "Banner"
	_banner.anchor_left = 0.5
	_banner.anchor_right = 0.5
	_banner.anchor_top = 0.0
	_banner.anchor_bottom = 0.0
	_banner.offset_left = -300.0
	_banner.offset_right = 300.0
	_banner.offset_top = 12.0
	_banner.offset_bottom = 64.0
	_banner_style_error = _panel_style()
	_banner_style_error.bg_color = Color(0.28, 0.07, 0.07, 0.92)
	_banner_style_error.border_color = COLOR_ERROR
	_banner_style_warn = _panel_style()
	_banner_style_warn.bg_color = Color(0.26, 0.18, 0.05, 0.92)
	_banner_style_warn.border_color = COLOR_WARN
	_banner.add_theme_stylebox_override("panel", _banner_style_warn)
	_banner.visible = false
	_root.add_child(_banner)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_banner.add_child(row)
	_banner_label = _make_label("", TEXT_MAIN, 15)
	_banner_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_banner_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_banner_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_banner_label)
	_banner_retry = Button.new()
	_banner_retry.name = "BannerRetry"
	_banner_retry.text = "重试"
	_banner_retry.pressed.connect(func() -> void: retry_requested.emit())
	row.add_child(_banner_retry)
	_banner_close = Button.new()
	_banner_close.name = "BannerClose"
	_banner_close.text = "关闭"
	_banner_close.pressed.connect(_on_banner_close_pressed)
	row.add_child(_banner_close)


# --- Public API -----------------------------------------------------------------------

func get_url() -> String:
	_ensure_built()
	return _url_edit.text.strip_edges()

func get_username() -> String:
	_ensure_built()
	return _user_edit.text.strip_edges()

func get_password() -> String:
	_ensure_built()
	return _pass_edit.text

func set_inputs(url: String, username: String = "", password: String = "") -> void:
	_ensure_built()
	if url != "":
		_url_edit.text = url
	if username != "":
		_user_edit.text = username
	if password != "":
		_pass_edit.text = password

func get_chat_input() -> LineEdit:
	_ensure_built()
	return _chat_input

func get_connect_button() -> Button:
	_ensure_built()
	return _connect_button

func get_banner() -> PanelContainer:
	_ensure_built()
	return _banner

## True while the chat input owns keyboard focus (the world must not move).
func is_typing() -> bool:
	if not _built or _chat_input == null:
		return false
	return _chat_input.has_focus()

func focus_chat() -> void:
	_ensure_built()
	if _chat_input != null:
		_chat_input.grab_focus()

func release_chat_focus() -> void:
	_ensure_built()
	if _chat_input != null and _chat_input.has_focus():
		_chat_input.release_focus()


func set_status(state: int, text: String) -> void:
	_ensure_built()
	_connection_state = state
	_status_label.text = text
	var color := TEXT_DIM
	if state == 1:
		color = COLOR_WARN
	elif state == 2:
		color = COLOR_OK
	elif state == 3:
		color = COLOR_WARN
	_status_label.add_theme_color_override("font_color", color)


func set_counts(online: int, same_map: int) -> void:
	_ensure_built()
	_counts_label.text = "在线：%s　同图：%s" % [
		"—" if online < 0 else str(online),
		"—" if same_map < 0 else str(same_map),
	]


func set_character(display_name: String, map_id: String) -> void:
	_ensure_built()
	if display_name == "":
		_character_label.text = "未登录（离线模式仍可本地游玩）"
	else:
		_character_label.text = "已登录：%s　地图：%s" % [display_name, map_id]


func set_connection_state(state: int) -> void:
	_ensure_built()
	_connected = state == 2
	_disconnect_button.disabled = state == 0
	_connect_button.disabled = state == 1 or state == 2 or state == 3
	if state == 2:
		_connect_button.text = "已连接"
	elif state == 0:
		_connect_button.text = "连接"
	else:
		_connect_button.text = "连接中…"


## Amber banner while reconnecting. Returns early when the user dismissed it
## for this outage (it is re-shown when the state changes).
func show_reconnect(attempt: int, remaining_seconds: float) -> void:
	_ensure_built()
	_banner_is_error = false
	_error_banner_remaining = 0.0
	_reconnect_attempt = attempt
	_banner_label.text = "服务器不可用，正在重连…（第 %d 次，%.0f 秒后重试）" % [attempt, maxf(0.0, remaining_seconds)]
	_banner.add_theme_stylebox_override("panel", _banner_style_warn)
	_banner_label.add_theme_color_override("font_color", COLOR_WARN)
	_banner_retry.visible = true
	if not _banner_dismissed:
		_banner.visible = true


func show_error(text: String, auto_hide: bool = true) -> void:
	_ensure_built()
	_banner_is_error = true
	_banner_dismissed = false
	_banner_label.text = text
	_banner.add_theme_stylebox_override("panel", _banner_style_error)
	_banner_label.add_theme_color_override("font_color", TEXT_MAIN)
	_banner_retry.visible = true
	_banner.visible = true
	_error_banner_remaining = ERROR_BANNER_SECONDS if auto_hide else 0.0


func hide_banner() -> void:
	_ensure_built()
	_banner.visible = false
	_banner_is_error = false
	_banner_dismissed = false
	_error_banner_remaining = 0.0

func is_banner_visible() -> bool:
	_ensure_built()
	return _banner.visible

func get_banner_text() -> String:
	_ensure_built()
	return _banner_label.text

func is_reconnect_banner() -> bool:
	return is_banner_visible() and not _banner_is_error


func append_chat(from_name: String, text: String, channel: String = "map") -> void:
	_ensure_built()
	_push_chat_line("%s：%s" % [from_name, text], COLOR_INFO)

func append_system(text: String) -> void:
	_ensure_built()
	_push_chat_line("· %s" % text, TEXT_DIM)

func clear_chat() -> void:
	_ensure_built()
	_chat_log.clear()
	_chat_lines = 0


# --- Input handlers -------------------------------------------------------------------

func _on_connect_pressed() -> void:
	login_requested.emit(_url_edit.text.strip_edges(), _user_edit.text.strip_edges(), _pass_edit.text)


func _on_chat_submitted(text: String) -> void:
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		return
	# Clear first so a refused send does not leave stale text to re-submit.
	_chat_input.clear()
	chat_submitted.emit(trimmed)


func _on_chat_input_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		if key.keycode == KEY_ESCAPE:
			_chat_input.release_focus()
			_chat_input.accept_event()


func _on_banner_close_pressed() -> void:
	# While reconnecting the amber banner stays dismissed until the connection
	# state changes or a new error arrives; show_reconnect never re-opens it.
	_banner_dismissed = true
	_banner.visible = false
	_error_banner_remaining = 0.0


func _push_chat_line(text: String, color: Color) -> void:
	_chat_log.push_color(color)
	_chat_log.add_text(text)
	_chat_log.pop()
	_chat_log.newline()
	_chat_lines += 1
	if _chat_lines > CHAT_LOG_MAX_LINES:
		# Trim the oldest half in one go instead of clearing everything.
		var lines := _chat_log.get_parsed_text().split("\n")
		var keep := lines.slice(lines.size() - CHAT_LOG_MAX_LINES / 2)
		_chat_log.clear()
		_chat_log.add_text("\n".join(keep))
		_chat_log.newline()
		_chat_lines = keep.size()
		_chat_log.scroll_to_line(_chat_lines)
