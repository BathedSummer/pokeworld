# libs/

这个目录留给 **godot-lib.aar**（构建 AAR 时的 compileOnly 依赖）。

- 本仓库 **不提交** 任何 `*.aar` / `*.jar`。
- 构建前请从与游戏工程一致的 **Godot 4.x 导出模板** 中取出 `godot-lib.*.aar`
  （在 Godot 安装目录 / 导出模板目录的 `android_source.zip` 内，或从导出模板页面下载的
  `android_source.zip`；也可以从 Maven Central 的 `org.godotengine:godot:<version>.stable` 构件获得），
  重命名为 `godot-lib.aar` 放到本目录。
- 文件不存在时，Gradle 会在编译 `UsumImporterPlugin.java` 时报
  `package org.godotengine.godot does not exist` —— 这是预期的缺失依赖提示，不是源码错误。
- 来源与版本对齐步骤见 `android/README.md`。
