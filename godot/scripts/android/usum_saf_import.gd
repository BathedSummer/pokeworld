extends Node
## G2-1 Android SAF CCI importer — Godot-side wrapper around the PokeWorldSafImport Android plugin.
##
## The Android plugin (godot/android/plugins/pokeworld-saf-import.aar, singleton
## "PokeWorldSafImport") opens the system document picker (Intent.ACTION_OPEN_DOCUMENT),
## keeps a persistable read permission for the picked .cci URI and opens a read-only
## FileChannel/ParcelFileDescriptor. The default (and planned) mode never copies the
## CCI: the import core reads it in segments through the persistent descriptor, and
## only derived extraction caches are written under user://usum/ (app-private).
##
## Copying a picked document into an app-private directory is an optional fallback
## (copy_source = true); it is NOT the default and is not used by the game flow.
##
## Usage (from any scene):
##   const SafImport := preload("res://scripts/android/usum_saf_import.gd")
##   var importer := SafImport.new()
##   add_child(importer)
##   importer.failed.connect(func(code, msg): _show_error(code, msg))
##   var r := importer.pick_and_import("", false)
##   if not r.ok: _show_error(r.code, r.message)
##
## On desktop, or on Android when the plugin is not in the export, is_available()
## returns false and pick_and_import() returns {ok=false, code="E_UNAVAILABLE"} —
## callers show "仅 Android 可用" and nothing crashes.

signal state_changed(state: String)
signal picked(file_name: String, size_bytes: int, persisted: bool)
signal progress(copied_bytes: int, total_bytes: int)
signal finished(path: String, size_bytes: int)
signal failed(code: String, message: String)
signal cancelled(stage: String)

const SINGLETON_NAME := "PokeWorldSafImport"
const STATE_UNAVAILABLE := "unavailable"
## Largest byte count accepted by one read_range() call (mirrors PokeWorldSafImport.MAX_RANGE_READ).
const MAX_RANGE_READ := 16 * 1024 * 1024

const ERROR_MESSAGES := {
	"E_UNAVAILABLE": "此功能仅 Android 可用（未加载 SAF 导入插件）。",
	"E_NO_ACTIVITY": "无法取得当前 Android Activity，导入不可用。",
	"E_NO_PICKER": "设备上没有可用的文件选择器。",
	"E_PICK_INVALID": "选中的不是可读取的文档（仅支持 content:// 文档 URI）。",
	"E_DEST_OUTSIDE_APP": "目标目录必须是应用私有目录（user:// 下）。",
	"E_DEST_NOT_DIR": "目标路径不是目录。",
	"E_EXISTS": "目标位置已存在同名文件，未覆盖。",
	"E_RANGE": "读取范围或文件大小无效。",
	"E_NO_SOURCE": "CCI 文件描述符已关闭，请重新选择文件。",
	"E_CANCELLED": "导入已取消。",
	"E_IO": "读取/写入失败，请重试。",
	"E_MKDIR": "无法创建目标目录。",
}

var _plugin: Object = null
var _state := STATE_UNAVAILABLE
var _picked_name := ""
var _picked_size := -1
var _last_error_code := ""
var _last_error_message := ""


func _init() -> void:
	_plugin = _resolve_plugin()


## True when the Android plugin singleton is present in this build.
func is_available() -> bool:
	return _plugin != null


## Translate a plugin error code into a user-facing message.
static func describe_error(code: String) -> String:
	if ERROR_MESSAGES.has(code):
		return ERROR_MESSAGES[code]
	return "导入失败（%s）。" % code


## Default destination for the optional copy fallback: user://usum/import/.
static func default_destination_dir() -> String:
	var dir := ProjectSettings.globalize_path("user://usum/import/")
	DirAccess.make_dir_recursive_absolute(dir)
	return dir


func get_state() -> String:
	if _plugin != null and _plugin.has_method("getState"):
		_state = str(_plugin.call("getState"))
	return _state


func get_last_error() -> Dictionary:
	return {"code": _last_error_code, "message": _last_error_message}


## Picked document metadata, or empty when nothing has been picked yet.
func get_picked_info() -> Dictionary:
	return {"file_name": _picked_name, "size_bytes": _picked_size}


## Start the SAF picker.
##   destination_dir: only used when copy_source is true; must live under an
##                    app-private directory. Empty selects user://usum/import/.
##   copy_source:     false (default): keep the persistent URI + file descriptor
##                    and expose segmented range reads; the CCI is not copied.
##                    true: fallback that streams the document into destination_dir.
## Returns {ok: bool, code: String, message: String}.
func pick_and_import(destination_dir: String = "", copy_source: bool = false) -> Dictionary:
	if _plugin == null:
		return _unavailable_result()
	if not _plugin.has_method("startPickCci"):
		return _unavailable_result()

	var dest := ""
	if copy_source:
		dest = destination_dir
		if dest.strip_edges().is_empty():
			dest = default_destination_dir()
		elif dest.begins_with("user://") or dest.begins_with("res://"):
			dest = ProjectSettings.globalize_path(dest)
		var mk := DirAccess.make_dir_recursive_absolute(dest)
		if mk != OK and mk != ERR_ALREADY_EXISTS:
			return {
				"ok": false,
				"code": "E_MKDIR",
				"message": "无法创建目标目录：%s" % dest,
			}

	_last_error_code = ""
	_last_error_message = ""
	if _plugin.has_method("setCopySource"):
		_plugin.call("setCopySource", copy_source)
	_plugin.call("startPickCci", dest)
	return {"ok": true, "code": "ok", "message": ""}


## Ask the plugin to abort a running copy (no-op when not copying).
func cancel_import() -> void:
	if _plugin != null and _plugin.has_method("cancelImport"):
		_plugin.call("cancelImport")


## Release the URI/file descriptor held for segmented reads.
func close_source() -> void:
	if _plugin != null and _plugin.has_method("closeSource"):
		_plugin.call("closeSource")


func is_source_open() -> bool:
	return _plugin != null and _plugin.has_method("isSourceOpen") and bool(_plugin.call("isSourceOpen"))


func get_source_name() -> String:
	if _plugin != null and _plugin.has_method("getSourceName"):
		return str(_plugin.call("getSourceName"))
	return ""


func get_source_size() -> int:
	if _plugin != null and _plugin.has_method("getSourceSize"):
		return int(_plugin.call("getSourceSize"))
	return -1


func is_uri_permission_persisted() -> bool:
	if _plugin != null and _plugin.has_method("isUriPermissionPersisted"):
		return bool(_plugin.call("isUriPermissionPersisted"))
	return false


## True when the open SAF descriptor can be read in segments (open + known size).
func is_range_readable() -> bool:
	if _plugin != null and _plugin.has_method("isSourceRangeReadable"):
		return bool(_plugin.call("isSourceRangeReadable"))
	return false


## Read up to MAX_RANGE_READ bytes at an absolute offset from the open SAF descriptor
## (positional read through the held FileChannel; nothing is copied to app storage).
## Returns a PackedByteArray. On failure it is empty — check get_last_range_error().
func read_range(offset: int, length: int) -> PackedByteArray:
	if _plugin == null or not _plugin.has_method("readRange"):
		return PackedByteArray()
	if offset < 0 or length < 0 or length > MAX_RANGE_READ:
		return PackedByteArray()
	var data: PackedByteArray = _plugin.call("readRange", offset, length)
	return data


## Error ("[E_*] message") of the last read_range() call; empty when it succeeded.
func get_last_range_error() -> String:
	if _plugin != null and _plugin.has_method("getLastRangeError"):
		return str(_plugin.call("getLastRangeError"))
	return ""


## URI ("content://...") of the last picked/opened document; "" when none.
func get_source_uri() -> String:
	if _plugin != null and _plugin.has_method("getSourceUri"):
		return str(_plugin.call("getSourceUri"))
	return ""


## Re-open a previously picked document by URI (the app must still hold the persisted
## read permission, e.g. after a restart). The plugin emits `picked` or `failed`.
## Returns {ok, code, message}; ok=false only when the plugin is missing or the
## argument is obviously not a content:// URI.
func open_uri(uri: String) -> Dictionary:
	if _plugin == null:
		return _unavailable_result()
	if not _plugin.has_method("openUri"):
		return _unavailable_result()
	var trimmed := uri.strip_edges()
	if trimmed.is_empty() or not trimmed.begins_with("content://"):
		return {"ok": false, "code": "E_PICK_INVALID", "message": describe_error("E_PICK_INVALID")}
	_plugin.call("openUri", trimmed)
	return {"ok": true, "code": "ok", "message": ""}


# ---- internals -----------------------------------------------------------------------------

func _resolve_plugin() -> Object:
	if OS.get_name() != "Android":
		return null
	if not Engine.has_singleton(SINGLETON_NAME):
		return null
	var plugin: Object = Engine.get_singleton(SINGLETON_NAME)
	if plugin == null:
		return null
	_connect_plugin(plugin)
	if plugin.has_method("getState"):
		_state = str(plugin.call("getState"))
	return plugin


func _connect_plugin(plugin: Object) -> void:
	var hooks := {
		"import_state_changed": _on_import_state_changed,
		"import_picked": _on_import_picked,
		"import_progress": _on_import_progress,
		"import_finished": _on_import_finished,
		"import_failed": _on_import_failed,
		"import_cancelled": _on_import_cancelled,
	}
	for signal_name in hooks:
		if plugin.has_signal(signal_name) and not plugin.is_connected(signal_name, hooks[signal_name]):
			plugin.connect(signal_name, hooks[signal_name])


func _unavailable_result() -> Dictionary:
	var message := describe_error("E_UNAVAILABLE")
	return {"ok": false, "code": "E_UNAVAILABLE", "message": message}


func _on_import_state_changed(state: String) -> void:
	_state = state
	state_changed.emit(state)


func _on_import_picked(file_name: String, size_bytes: int, persisted: bool) -> void:
	_picked_name = file_name
	_picked_size = size_bytes
	picked.emit(file_name, size_bytes, persisted)


func _on_import_progress(copied_bytes: int, total_bytes: int) -> void:
	progress.emit(copied_bytes, total_bytes)


func _on_import_finished(path: String, size_bytes: int) -> void:
	finished.emit(path, size_bytes)


func _on_import_failed(code: String, message: String) -> void:
	_last_error_code = code
	_last_error_message = message
	failed.emit(code, message)


func _on_import_cancelled(stage: String) -> void:
	cancelled.emit(stage)
