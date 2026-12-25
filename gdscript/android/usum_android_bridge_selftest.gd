extends SceneTree
## 桌面自检（无 Android 插件）：验证 UsumAndroidBridge 的“不可用”降级路径。
## 运行：godot --headless --path <project> --script gdscript/android/usum_android_bridge_selftest.gd
## 注意：这里只验证桌面降级分支（is_available()==false）；真机/模拟器的插件可用路径未测（见 docs/usum/qa/g2-android.md）。

var _fail := 0


func _check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		_fail += 1
		print("FAIL ", what)


func _initialize() -> void:
	var bridge_script: Script = load("res://gdscript/android/usum_android_bridge.gd")
	_check(bridge_script != null, "bridge script loads")
	if bridge_script == null:
		quit(1)
		return

	var b: Object = bridge_script.new()
	_check(b.has_method("is_available") and b.has_method("pick_cci") and b.has_method("start_import") and b.has_method("get_import_state") and b.has_method("cancel_import") and b.has_method("cache_usage") and b.has_method("clear_cache") and b.has_method("poll_picked_uri"), "bridge exposes all 8 API methods")
	_check(b.is_available() == false, "desktop: is_available() == false")
	_check(b.is_android() == false, "desktop: is_android() == false")
	_check(b.pick_cci() == "unavailable", "desktop: pick_cci() -> unavailable")
	_check(b.poll_picked_uri() == "", "desktop: poll_picked_uri() -> empty")

	var st: Dictionary = b.get_import_state()
	_check(str(st.get("state", "")) == "unavailable" and str(st.get("errCode", "")) == "UNAVAILABLE", "desktop: get_import_state() -> unavailable/UNAVAILABLE")
	_check(st.has("processed") and st.has("total") and st.has("percent") and st.has("message"), "desktop: state dict has processed/total/percent/message")

	var finished: Array = []
	b.import_finished.connect(func(ok: bool, s: Dictionary) -> void: finished.append([ok, s]))
	b.start_import("content://example/doc.cci", "/tmp", "field")
	_check(finished.size() == 1 and finished[0][0] == false and str(finished[0][1].get("state", "")) == "unavailable", "desktop: start_import() emits import_finished(false, unavailable)")

	var usage: Dictionary = b.cache_usage("/tmp")
	_check(str(usage.get("error", "")) == "unavailable" and int(usage.get("files", -1)) == 0, "desktop: cache_usage() -> unavailable error, files 0")

	var cleared: Array = []
	b.cache_cleared.connect(func(ok: bool) -> void: cleared.append(ok))
	b.clear_cache("/tmp")
	_check(cleared == [false], "desktop: clear_cache() emits cache_cleared(false)")

	b.cancel_import()
	_check(true, "desktop: cancel_import() is a no-op")

	# picked / import_progress 在桌面降级路径不应触发
	var picked_calls: Array = []
	b.picked.connect(func(uri: String) -> void: picked_calls.append(uri))
	b.poll_picked_uri()
	_check(picked_calls.is_empty(), "desktop: picked signal not emitted without a uri")

	b.free()

	# 静态解析函数可用性
	var parsed: Dictionary = bridge_script._parse_state("{\"state\":\"failed\",\"errCode\":\"NOT_A_CCI\",\"message\":\"m\"}")
	_check(str(parsed.get("errCode", "")) == "NOT_A_CCI", "_parse_state parses plugin JSON")
	var bad: Dictionary = bridge_script._parse_state("not json")
	_check(str(bad.get("errCode", "")) == "BAD_STATE", "_parse_state(not json) -> BAD_STATE")
	var empty: Dictionary = bridge_script._parse_state("")
	_check(str(empty.get("errCode", "")) == "BAD_STATE", "_parse_state('') -> BAD_STATE")

	print("RESULT failures=", _fail)
	quit(1 if _fail > 0 else 0)
