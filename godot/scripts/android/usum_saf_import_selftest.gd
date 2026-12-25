extends SceneTree
## Headless self-test for the G2-1 Android SAF importer wrapper (desktop-safe).
##
## Run: godot --headless --path godot --script res://scripts/android/usum_saf_import_selftest.gd
## On a desktop platform the plugin singleton is absent, so the test verifies the
## graceful "Android only" path: no crash, clear error codes, default directories.
## On Android with the plugin loaded it only reports availability (device/SAF
## interaction is manual; see docs/usum/qa/g2-android.md).

const SafImport := preload("res://scripts/android/usum_saf_import.gd")

var _passed := 0
var _failed := 0


func _initialize() -> void:
	var wrapper: Node = SafImport.new()

	check(wrapper.has_method("pick_and_import"), "wrapper: pick_and_import exists")
	check(wrapper.has_method("cancel_import"), "wrapper: cancel_import exists")
	check(wrapper.has_method("close_source"), "wrapper: close_source exists")
	check(wrapper.has_method("is_available"), "wrapper: is_available exists")
	check(wrapper.has_method("get_state"), "wrapper: get_state exists")
	check(wrapper.has_signal("progress"), "wrapper: progress signal exists")
	check(wrapper.has_signal("finished"), "wrapper: finished signal exists")
	check(wrapper.has_signal("failed"), "wrapper: failed signal exists")
	check(wrapper.has_signal("cancelled"), "wrapper: cancelled signal exists")
	check(wrapper.has_signal("picked"), "wrapper: picked signal exists")

	var on_android := OS.get_name() == "Android"
	check(wrapper.is_available() == on_android, "wrapper: availability matches platform (android=%s, available=%s)"
			% [on_android, wrapper.is_available()])

	if not on_android:
		# Desktop: the Android singleton cannot exist, so the wrapper must be inert and explicit.
		check(wrapper.get_state() == "unavailable", "desktop: state is unavailable")
		var result: Dictionary = wrapper.pick_and_import()
		check(typeof(result) == TYPE_DICTIONARY, "desktop: pick_and_import returns a dictionary")
		check(result.get("ok", true) == false, "desktop: pick_and_import does not pretend to start")
		check(result.get("code", "") == "E_UNAVAILABLE", "desktop: error code is E_UNAVAILABLE")
		check(not str(result.get("message", "")).is_empty(), "desktop: error message is present")
		check(SafImport.describe_error("E_UNAVAILABLE").contains("Android"), "desktop: message says Android only")
		wrapper.cancel_import()
		wrapper.close_source()
		check(not wrapper.is_source_open(), "desktop: cancel/close are safe no-ops")
		check(wrapper.get_source_size() == -1, "desktop: source size is -1")
		check(not wrapper.is_uri_permission_persisted(), "desktop: no persisted URI permission")
		check(wrapper.get_picked_info().get("size_bytes", 0) == -1, "desktop: no picked document")
		check(SafImport.describe_error("E_EXISTS").length() > 0, "desktop: E_EXISTS has a message")
		check(SafImport.describe_error("E_IO").length() > 0, "desktop: E_IO has a message")
		check(SafImport.describe_error("E_CANCELLED").length() > 0, "desktop: E_CANCELLED has a message")
		check(SafImport.describe_error("SOMETHING_NEW").contains("SOMETHING_NEW"), "desktop: unknown code falls back")
		check(wrapper.read_range(0, 16).is_empty(), "desktop: read_range returns an empty PackedByteArray")
		check(wrapper.read_range(-1, 4).is_empty(), "desktop: read_range rejects negative offset")
		check(wrapper.get_last_range_error() == "", "desktop: no range error before any read")
		check(wrapper.get_source_uri() == "", "desktop: no source URI")
		check(not wrapper.is_range_readable(), "desktop: source is not range readable")
		var open_result: Dictionary = wrapper.open_uri("content://example/doc.cci")
		check(open_result.get("code", "") == "E_UNAVAILABLE", "desktop: open_uri reports E_UNAVAILABLE")
		var bad_uri_result: Dictionary = wrapper.open_uri("file:///etc/passwd")
		check(bad_uri_result.get("code", "") == "E_UNAVAILABLE", "desktop: open_uri stays unavailable on desktop")
		check(SafImport.MAX_RANGE_READ == 16 * 1024 * 1024, "wrapper: MAX_RANGE_READ matches the plugin cap")
	else:
		print("[INFO] android: plugin available=%s state=%s" % [wrapper.is_available(), wrapper.get_state()])

	var dest := SafImport.default_destination_dir()
	check(dest.ends_with("usum/import/") or dest.ends_with("usum/import") or dest.ends_with("usum\\import\\")
			or dest.ends_with("usum\\import"), "default destination is under user://usum/import/")
	check(not dest.begins_with("res://"), "default destination is a globalized OS path")
	wrapper.free()

	print("----------------------------------------")
	print("RESULT: passed=%d failed=%d" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


func check(condition: bool, label: String) -> void:
	if condition:
		_passed += 1
		print("[PASS] " + label)
	else:
		_failed += 1
		print("[FAIL] " + label)
