extends Node
## G3 战斗控制器：把网络会话收到的 battle.* 消息接到 BattleState，把 UI 意图变成
## battle.action 载荷并通过注入的发送回调交给 NetSession。
##
## 不直接依赖 NetSession（解耦 + 可测试）：net_controller 调用 setup() 注入
##   send_action(payload: Dictionary) -> bool
##   send_request(payload: Dictionary) -> bool
## 并调用 handle_start / handle_event / handle_end / on_battle_error /
## on_transport_lost / on_reconnected / on_disconnected。

signal battle_begun(battle_id: String)
signal battle_finished(battle_id: String, result: String)
signal battle_closed(battle_id: String, result: String)
signal battle_aborted(reason: String)
signal error_occurred(text: String)

const StateScript := preload("res://gdscript/battle/battle_state.gd")
const UIScript := preload("res://gdscript/battle/battle_ui.gd")
const StageScript := preload("res://gdscript/battle/battle_stage_3d.gd")

var state: RefCounted
var ui: CanvasLayer
var stage_3d: SubViewportContainer
var send_action: Callable = Callable()
var send_request: Callable = Callable()
var last_error := ""

var _last_finished_battle := ""
var _last_finished_result := ""

## 动作看门狗：服务器对已提交动作长时间没有任何响应（例如满血扔球被服务端静默拒绝）时，
## 自动恢复按钮，避免界面死锁。必须大于服务端自身的动作超时（5 秒）。
const ACTION_TIMEOUT_SECS := 8.0
var action_timeout_secs := ACTION_TIMEOUT_SECS
var _awaiting_since := -1.0


func _init() -> void:
	state = StateScript.new()
	state.battle_started.connect(_on_state_battle_started)
	state.event_queued.connect(_on_state_event_queued)
	state.battle_cleared.connect(_on_state_battle_cleared)


func setup(send_action_cb: Callable, send_request_cb: Callable = Callable()) -> void:
	send_action = send_action_cb
	send_request = send_request_cb
	_ensure_ui()


func _ensure_ui() -> void:
	if ui != null and is_instance_valid(ui):
		return
	ui = UIScript.new()
	ui.name = "BattleUI"
	add_child(ui)
	ui.move_selected.connect(_on_ui_move)
	ui.item_selected.connect(_on_ui_item)
	ui.run_selected.connect(_on_ui_run)
	ui.dismiss_requested.connect(_on_ui_dismiss)
	_ensure_stage()


func _ensure_stage() -> void:
	if stage_3d != null and is_instance_valid(stage_3d):
		return
	if ui == null or not is_instance_valid(ui):
		return
	var host: Variant = ui.call("get_stage_host") if ui.has_method("get_stage_host") else null
	if not (host is Control):
		return
	stage_3d = StageScript.new()
	stage_3d.name = "BattleStage3D"
	(host as Control).add_child(stage_3d)
	stage_3d.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _on_state_battle_started(_payload: Dictionary) -> void:
	_ensure_stage()
	if stage_3d != null:
		stage_3d.call("start_battle", state)


func _on_state_event_queued(record: Dictionary) -> void:
	if stage_3d == null:
		_ensure_stage()
	if stage_3d != null:
		stage_3d.call("play_event", record)


func _on_state_battle_cleared() -> void:
	if stage_3d != null and is_instance_valid(stage_3d):
		stage_3d.call("clear_stage")


# --------------------------------------------------------------------------
# 网络消息入口
# --------------------------------------------------------------------------

func handle_start(payload: Dictionary) -> bool:
	_ensure_ui()
	last_error = ""
	_awaiting_since = -1.0
	if not state.apply_start(payload):
		last_error = state.last_error
		return false
	ui.reset_log()
	for line in state.log_lines:
		ui.append_log_line(str(line))
	ui.open()
	ui.sync(state)
	battle_begun.emit(state.battle_id)
	return true


func handle_event(payload: Dictionary) -> bool:
	if state == null or not state.active:
		return false
	var ok: bool = state.apply_event(payload)
	if ok:
		_ensure_ui()
		ui.sync(state)
	else:
		last_error = state.last_error
	return ok


func handle_end(payload: Dictionary) -> bool:
	if state == null or not state.active:
		return false
	var ok: bool = state.apply_end(payload)
	if ok:
		_ensure_ui()
		_awaiting_since = -1.0
		_last_finished_battle = state.battle_id
		_last_finished_result = state.result
		ui.sync(state)
		battle_finished.emit(state.battle_id, state.result)
	else:
		last_error = state.last_error
	return ok


# --------------------------------------------------------------------------
# 主动操作
# --------------------------------------------------------------------------

func request_battle(map_id: String = "", encounter_id: String = "") -> bool:
	if state.active:
		return false
	if not send_request.is_valid():
		return false
	var payload := {}
	var clean_map := map_id.strip_edges()
	if clean_map != "":
		payload["mapId"] = clean_map
	var clean_enc := encounter_id.strip_edges()
	if clean_enc != "":
		payload["encounterId"] = clean_enc
	return bool(send_request.call(payload))


func _on_ui_move(move_id: String) -> void:
	_submit({"action": "move", "moveId": move_id, "target": 0})


func _on_ui_item(item_id: String) -> void:
	_submit({"action": "item", "itemId": item_id})


func _on_ui_run() -> void:
	_submit({"action": "run"})


## 组装权威 battleId + 动作字段，锁定 UI 后发送；发送失败则回滚解锁。
func _submit(partial: Dictionary) -> bool:
	_ensure_ui()
	if not state.can_act():
		return false
	var payload := {"battleId": state.battle_id}
	for k in partial:
		payload[k] = partial[k]
	if not state.lock_for_action():
		return false
	ui.apply_state(state)
	var sent := false
	if send_action.is_valid():
		sent = bool(send_action.call(payload))
	if not sent:
		state.unlock_for_action()
		ui.apply_state(state)
		var text := "发送失败：未连接服务器"
		ui.set_status(text)
		error_occurred.emit(text)
		return false
	_awaiting_since = Time.get_ticks_msec() / 1000.0
	return true


# --------------------------------------------------------------------------
# 动作看门狗
# --------------------------------------------------------------------------

## 已提交动作后，如果服务器在 action_timeout_secs 内没有任何结算（battle.event / battle.end /
## 错误），恢复按钮让玩家重新选择。now_secs < 0 时用系统时钟；测试可传入假时钟。
func poll_action_timeout(now_secs: float = -1.0) -> bool:
	if _awaiting_since < 0.0:
		return false
	var now: float = (Time.get_ticks_msec() / 1000.0) if now_secs < 0.0 else now_secs
	if not state.active or state.finished or state.end_seen or state.offline or state.waiting_for_input:
		_awaiting_since = -1.0
		return false
	if now - _awaiting_since < action_timeout_secs:
		return false
	_awaiting_since = -1.0
	if not state.unlock_for_action():
		return false
	_ensure_ui()
	ui.apply_state(state)
	ui.set_status("未收到服务器结算，可重新选择行动")
	return true


func _process(_delta: float) -> void:
	poll_action_timeout()


# --------------------------------------------------------------------------
# 网络状态 / 错误
# --------------------------------------------------------------------------

func on_battle_error(code: String, message: String) -> void:
	if not state.active and not state.finished:
		return
	if code == "BATTLE_NOT_FOUND":
		_abort("战斗不存在或已失效")
		return
	if code == "BATTLE_CAPTURE_MISSED":
		# Normal battle feedback: the ball missed, the turn did not advance, pick again immediately.
		if state.active and not state.finished and not state.end_seen and not state.offline:
			if state.unlock_for_action():
				_awaiting_since = -1.0
				_ensure_ui()
				ui.apply_state(state)
				ui.set_status("野生的宝可梦挣脱了精灵球，请重新选择行动")
		return
	if state.active and not state.finished and not state.end_seen and not state.waiting_for_input and not state.offline:
		if state.unlock_for_action():
			_ensure_ui()
			ui.apply_state(state)
			var detail := message if message != "" else code
			ui.set_status("操作未被接受：%s" % detail)


func on_transport_lost() -> void:
	if state.active and not state.finished:
		state.set_offline(true)
		if ui != null and is_instance_valid(ui):
			ui.sync(state)


func on_reconnected() -> void:
	if state.active and not state.finished and state.offline:
		state.set_offline(false)
		if ui != null and is_instance_valid(ui):
			ui.sync(state)


func on_disconnected() -> void:
	if state.active or state.finished:
		_abort("已断开连接")


func _abort(reason: String) -> void:
	_awaiting_since = -1.0
	state.clear()
	if ui != null and is_instance_valid(ui):
		ui.close()
	battle_aborted.emit(reason)


# --------------------------------------------------------------------------
# 关闭（battle.end 之后由玩家点击"返回地图"）
# --------------------------------------------------------------------------

func _on_ui_dismiss() -> void:
	dismiss()


func dismiss() -> void:
	_ensure_ui()
	if not state.finished:
		return
	var battle_id: String = str(state.battle_id)
	var result: String = str(state.result)
	state.clear()
	ui.close()
	battle_closed.emit(battle_id, result)


func is_active() -> bool:
	return state != null and state.active


func is_finished() -> bool:
	return state != null and state.finished


func get_state():
	return state


func get_ui() -> CanvasLayer:
	return ui


func get_stage_3d() -> SubViewportContainer:
	return stage_3d


func get_last_finished() -> Dictionary:
	return {"battleId": _last_finished_battle, "result": _last_finished_result}
