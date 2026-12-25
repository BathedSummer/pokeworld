class_name UsumAndroidBridge
extends Node
## Android 侧 USUM 导入桥（G2）。
##
## 用途：包装 Android library 插件 `UsumImporter`（android/usum-importer，Godot 4.x GodotPlugin v2），
## 提供 SAF 选 CCI → 轮询 uri → 后台导入 → 轮询进度的完整 GDScript 接口。
## 桌面端 / 插件未加载时所有方法安全降级：is_available() == false，get_import_state() 返回
## {"state":"unavailable", ...}，不会崩溃。
##
## 典型用法（Android）：
## [codeblock]
## var bridge := UsumAndroidBridge.new()
## add_child(bridge)
## bridge.picked.connect(func(uri): bridge.start_import(uri, OS.get_user_data_dir(), "field"))
## bridge.import_progress.connect(func(st): progress_bar.value = st.percent)
## bridge.import_finished.connect(func(ok, st): print(ok, st.state, st.errCode, st.message))
## bridge.pick_cci()
## [/codeblock]
##
## 线程模型：Godot 侧只在主线程调用（_process 轮询）；Java 侧导入线程只写自己的状态对象。
## 缓存位置：<userDataDir>/usum/ —— manifest.json / inventory.json / maps/<mapId>/meta.json
## 由 Java 侧写入；scene.glb、textures/、collision.json、walkable.json 仍由 PC 端 python 转换器生成
## （Android 上本桥不负责完整地图转换，详见 docs/usum/qa/g2-android.md）。
##
## 说明：插件实例通过 Engine.get_singleton("UsumImporter") 取得（见 android/README.md 的单例名映射）。
## @UsedByGodot 方法名在 GDScript 侧必须与 Java 方法名逐字一致（Godot 4.x 不做 snake_case ↔ camelCase 转换）：
## 本桥用 plugin.call("pickCci" / "getPickedUri" / "startImport" / "cancelImport" / "getImportState" /
## "cacheUsage" / "clearCache") 按 Java 原名调用，对外再包装成 snake_case 方法。

## 最近一次 SAF 选择到的 content:// uri（每次只消费一次，读取后插件侧清空）。
signal picked(uri: String)
## 导入进行中：state 字典与 get_import_state() 同结构（state/processed/total/percent/phase/message/errCode）。
signal import_progress(state: Dictionary)
## 导入结束：ok == (state == "done")；失败/取消时 state 内带 errCode 与中文 message。
signal import_finished(ok: bool, state: Dictionary)
## clear_cache 之后的清空结果（true = 文件数归零）。
signal cache_cleared(ok: bool)

## Java 侧插件单例名（UsumImporterPlugin.getPluginName() 的返回值）。
const PLUGIN_NAME := "UsumImporter"

var _want_pick := false
var _want_import := false
var _last_percent := -1.0
var _last_phase := ""


func _ready() -> void:
	set_process(false)


## 当前平台是否为 Android。
func is_android() -> bool:
	return OS.has_feature("android")


## Godot Android 插件单例是否可用（真机/模拟器上 AAR 已加载并完成注册）。
## 桌面端恒为 false。
func is_available() -> bool:
	return Engine.has_singleton(PLUGIN_NAME)


## 拉起系统文件选择器（SAF ACTION_OPEN_DOCUMENT）。立即返回，"launching" 表示已拉起；
## 之后每帧自动轮询，选中时发出 picked(uri)。其它返回值："error:no_activity" / "error:no_picker" / "unavailable"。
func pick_cci() -> String:
	var plugin := _plugin()
	if plugin == null:
		return "unavailable"
	var result := str(plugin.call("pickCci"))
	if result == "launching":
		_want_pick = true
		set_process(true)
	return result


## 读取插件侧暂存的已选 uri（读取即清空）。有值则发出 picked 信号；没有时返回 ""。
func poll_picked_uri() -> String:
	var plugin := _plugin()
	if plugin == null:
		return ""
	var uri := str(plugin.call("getPickedUri"))
	if uri != "":
		_want_pick = false
		picked.emit(uri)
		_maybe_stop_process()
	return uri


## 启动后台导入（立即返回，进度/结果用 get_import_state() 轮询或等信号）。
## @param uri          pick_cci 得到的 content:// uri 或文档提供方的 uri 字符串
## @param user_data_dir OS.get_user_data_dir()；写入 <user_data_dir>/usum/
## @param map_id       占位 meta 的目录名（仅当 maps/<mapId>/meta.json 不存在时写入占位）
func start_import(uri: String, user_data_dir: String, map_id: String = "imported_map") -> void:
	var plugin := _plugin()
	if plugin == null:
		import_finished.emit(false, _unavailable_state())
		return
	_last_percent = -1.0
	_last_phase = ""
	_want_import = true
	plugin.call("startImport", uri, user_data_dir, map_id)
	set_process(true)


## 请求取消当前导入（在下一个 1 MiB 块边界生效：state → "cancelled"，errCode → "CANCELLED"）。
func cancel_import() -> void:
	var plugin := _plugin()
	if plugin != null:
		plugin.call("cancelImport")


## 解析后的插件状态：{state:"idle|running|done|failed|cancelled", processed, total, percent, phase,
## message, errCode, ...}。插件不可用时返回 {"state":"unavailable", ..., "errCode":"UNAVAILABLE"}。
func get_import_state() -> Dictionary:
	var plugin := _plugin()
	if plugin == null:
		return _unavailable_state()
	return _parse_state(str(plugin.call("getImportState")))


## 统计 <user_data_dir>/usum 的占用：{exists, path, files, bytes, maps}；失败时带 "error"。
## 插件不可用时返回 {exists:false, files:0, bytes:0, maps:0, error:"unavailable"}。
func cache_usage(user_data_dir: String) -> Dictionary:
	var plugin := _plugin()
	if plugin == null:
		return {"exists": false, "path": "", "files": 0, "bytes": 0, "maps": 0, "error": "unavailable"}
	return _parse_state(str(plugin.call("cacheUsage", user_data_dir)))


## 删除 <user_data_dir>/usum 整个目录树（只删这一处），完成后发出 cache_cleared(ok)。
func clear_cache(user_data_dir: String) -> void:
	var plugin := _plugin()
	if plugin == null:
		cache_cleared.emit(false)
		return
	plugin.call("clearCache", user_data_dir)
	var usage := cache_usage(user_data_dir)
	var ok := int(usage.get("files", -1)) == 0 and not usage.has("error")
	cache_cleared.emit(ok)


func _process(_delta: float) -> void:
	var plugin := _plugin()
	if plugin == null:
		# 运行途中插件消失（理论上不会发生）：按不可用收尾
		if _want_import:
			_want_import = false
			import_finished.emit(false, _unavailable_state())
		_want_pick = false
		set_process(false)
		return

	if _want_pick:
		poll_picked_uri()

	if _want_import:
		var st := get_import_state()
		var state := str(st.get("state", "unknown"))
		if state == "running":
			var percent := float(st.get("percent", 0.0))
			var phase := str(st.get("phase", ""))
			if percent != _last_percent or phase != _last_phase:
				_last_percent = percent
				_last_phase = phase
				import_progress.emit(st)
		elif state == "idle":
			# startImport 在 Java 侧同步把状态置为 running（或直接 failed），正常不会观察到 idle；
			# 若极端情况下观察到，静默跳过本帧，避免把“尚未开始”误报为结束。
			pass
		else:
			_want_import = false
			_last_percent = -1.0
			_last_phase = ""
			import_finished.emit(state == "done", st)

	_maybe_stop_process()


func _maybe_stop_process() -> void:
	if not _want_pick and not _want_import:
		set_process(false)


func _plugin() -> Object:
	if Engine.has_singleton(PLUGIN_NAME):
		return Engine.get_singleton(PLUGIN_NAME)
	return null


static func _unavailable_state() -> Dictionary:
	return {
		"state": "unavailable",
		"processed": 0,
		"total": 0,
		"percent": 0.0,
		"phase": "",
		"message": "UsumImporter 插件不可用（非 Android 或 AAR 未加载）",
		"errCode": "UNAVAILABLE",
	}


static func _parse_state(text: String) -> Dictionary:
	if text == "":
		return {"state": "failed", "processed": 0, "total": 0, "percent": 0.0, "phase": "",
			"message": "插件返回了空状态", "errCode": "BAD_STATE"}
	# 用 JSON 实例而不是 JSON.parse_string：坏输入只返回错误码，不往引擎 stderr 打解析错误
	var json := JSON.new()
	if json.parse(text) != OK:
		return {"state": "failed", "processed": 0, "total": 0, "percent": 0.0, "phase": "",
			"message": "无法解析插件状态 JSON：" + json.get_error_message(), "errCode": "BAD_STATE"}
	var parsed: Variant = json.data
	if parsed is Dictionary:
		return parsed as Dictionary
	return {"state": "failed", "processed": 0, "total": 0, "percent": 0.0, "phase": "",
		"message": "插件状态 JSON 不是对象", "errCode": "BAD_STATE"}
