@tool
extends EditorPlugin
## PokeWorld · USUM 导入层 · Godot 4.2+ Android library 插件（v2）的导出配置脚本。
##
## 安装方式：把本目录（plugin.cfg + export_plugin.gd）与构建出的 AAR 一起复制到 Godot 工程的
## `res://addons/usum_importer/` 下，目录结构见 android/README.md：
##   addons/usum_importer/plugin.cfg
##   addons/usum_importer/export_plugin.gd
##   addons/usum_importer/bin/usum-importer-debug.aar
##   addons/usum_importer/bin/usum-importer-release.aar
##
## 然后在 编辑器 → 项目 → 项目设置 → 插件 中启用 "UsumImporter"，
## 并在 Android 导出预设里勾选 Gradle Build（Use Gradle Build = true）。
## 运行时插件由 Godot 通过 AAR 清单里的 meta-data
## `org.godotengine.plugin.v2.UsumImporter` → `pokeworld.android.usum.UsumImporterPlugin` 加载，
## 对 GDScript 暴露单例 `UsumImporter`（Engine.has_singleton("UsumImporter")）。

const PLUGIN_NAME := "UsumImporter"

var export_plugin: AndroidExportPlugin


func _enter_tree() -> void:
	export_plugin = AndroidExportPlugin.new()
	add_export_plugin(export_plugin)


func _exit_tree() -> void:
	remove_export_plugin(export_plugin)
	export_plugin = null


class AndroidExportPlugin extends EditorExportPlugin:
	# 里类不继承外类的常量，这里单独持有一份。
	var _plugin_name := "UsumImporter"

	# AAR 路径相对 `addons/` 目录（Godot 文档约定）。
	var _aar_debug := "usum_importer/bin/usum-importer-debug.aar"
	var _aar_release := "usum_importer/bin/usum-importer-release.aar"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _get_android_libraries(platform: EditorExportPlatform, debug: bool) -> PackedStringArray:
		if debug:
			return PackedStringArray([_aar_debug])
		return PackedStringArray([_aar_release])

	func _get_name() -> String:
		return _plugin_name
