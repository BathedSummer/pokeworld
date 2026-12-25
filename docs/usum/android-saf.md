# G2-1 Android SAF CCI 导入

- 日期：2026-12-25（Asia/Shanghai）
- 状态：**编译 + JVM 单测 + Godot 包装自检通过；AAR 已产出；未实机验证（无 Android 真机/AVD，无 Godot 4.8 Android 导出模板）**
- 相关文件：`java/importer/android/**`（源码、`build.ps1`、`README.md`）、`godot/android/plugins/pokeworld-saf-import.{aar,gdap}`、`godot/scripts/android/usum_saf_import*.gd`、`docs/usum/qa/g2-android.md`
- 规划依据：`docs/project-plan/project-plan-v3.md` 第 94 行「Android SAF；只拿文件描述符，不把 3.4 GiB 整个复制进 App 目录」；G2-1 任务表「Android AAR + SAF 导入｜Importer｜真机选 CCI、生成缓存、可清理、无 keys」

## 1. 架构

```
Godot 场景 / HUD
   │  preload("res://scripts/android/usum_saf_import.gd") → pick_and_import() / read_range() / open_uri()
   ▼
usum_saf_import.gd（Node 包装；桌面/无插件时 is_available()=false，返回 E_UNAVAILABLE，不崩溃）
   │  Engine.get_singleton("PokeWorldSafImport")（仅 Android）
   ▼
PokeWorldSafImport（GodotPlugin 子类，@UsedByGodot 方法 + 6 个信号）
   │  startPickCci() → Activity.startActivityForResult(ACTION_OPEN_DOCUMENT, 0x5043)
   │  onMainActivityResult() → takePersistableUriPermission() → SafImportSession.open()
   ▼
SafImportSession  ←—— 只读文件描述符（ParcelFileDescriptor / AutoCloseInputStream → FileChannel）
   │  不复制 CCI；提供 RangeSource.readFully(position, dst, off, len)
   ├──────────────► PokeWorldSafImport.readRange(offset, len)  → GDScript PackedByteArray（单次 ≤ 16 MiB）
   └──────────────► SafByteSource implements pokeworld.usum.core.ByteSource → G1 核心（Ncsd/Ncch/RomFs/Garc）

可选回退（非默认，setCopySource(true)）：ImportCore.copyFromSource/copyToFile（64 KiB 缓冲）
   → 目标必须在 AppPrivatePaths 白名单 + resolveDestination 校验 → user://usum/import/<清洗后的名字>
提取缓存（G2 后续）：写到 user://usum/ 下（app 私有）
```

设计要点：

- **fd-only 是默认路径**：选中的 `content://` 文档只打开只读 fd 并保留 URI 权限，原 CCI 不落盘复制。Godot 拿 `read_range(offset, length)` 分段读，或 Java 侧用 `getByteSource()` 拿 `ByteSource` 喂给 G1 核心。
- **回退复制是显式开关**：`setCopySource(true)` 才启用，且目标目录要过 app 私有目录校验。它与规划第 94 行「不整文件复制」冲突，只在 provider 拒绝 seek 或 `getStatSize()` 返回 -1 时作为最后手段；默认关。
- **不请求宽权限**：清单里没有 `uses-permission`，没有 `READ_EXTERNAL_STORAGE` / `READ_MEDIA_*`，没有 Activity/Service/Receiver/Provider 组件；选择器是系统 DocumentsUI。
- **不整文件进内存**：Native 侧 `ImportCore.BUFFER_SIZE = 64 KiB`；JNI 侧 `readRange` 单次上限 16 MiB；`SafImportSession` 用 `FileChannel.read(ByteBuffer, position)` 位置读。
- **大小未知（-1）**：不能分段读（`readRange` 会给出 `E_RANGE`），只能走回退复制流式复制。

## 2. 构建前条件

| 项 | 事实 / 选择 |
| --- | --- |
| Android SDK | `D:\DevTool\Android\Sdk`；platforms `android-36`/`android-37.2`；build-tools 36/37；脚本取版本号最大的 `android.jar`（本次用 `android-37.2`） |
| JDK | Android Studio 自带 JBR：`D:\DevTool\Android\Android Studio\jbr`，`javac --release 17` |
| Gradle / AGP | **不使用**：本机无 Gradle，`services.gradle.org` 不可达；`build.ps1` 只用 `javac`/`jar`（JDK 自带的 `jar --create`） |
| godot-lib | 从 Maven Central 下载 `org.godotengine:godot:4.8.0.stable` 的跨平台 AAR（约 96.6 MB，缓存于 `java/importer/android/build/godot-lib/`，`build/` 被 `.gitignore` 忽略）；也支持 `-GodotLibAar` 或 `$env:GODOT_LIB_AAR`。**不需要**下载 Godot Android 导出模板整包 |
| G1 usum-core | 直接编译 `java/importer/usum-core/src/main/java` 的 19 个源文件并内嵌进 AAR（`SafByteSource` 实现 `pokeworld.usum.core.ByteSource` 需要） |
| 真机 / 导出模板 | **均无**，因此没有 APK 级验证 |

`godot-lib` 如果未来 Maven 不可达：可用 Godot 编辑器「管理导出模板」或官网下载 `Android` 导出模板，解包 `android_source.zip`，取 `libs/Release/godot-lib.release.aar` 作为 `-GodotLibAar`；或把 Godot 编辑器同版本的 `godot-<version>.aar` 放在 `java/importer/android/build/godot-lib/` 下。

## 3. 构建与安装步骤

```powershell
# 1) 构建 + 测试 + 部署 AAR 到 godot/android/plugins/
powershell -NoProfile -ExecutionPolicy Bypass -File java\importer\android\build.ps1 -Task all

# 2) 只跑纯 JVM 核心测试（不需要 SDK/godot-lib）
powershell -NoProfile -ExecutionPolicy Bypass -File java\importer\android\build.ps1 -Task test

# 3) 只编译不打包（-Task compile；缺 godot-lib 时只编译非插件部分并给出阻塞提示）
powershell -NoProfile -ExecutionPolicy Bypass -File java\importer\android\build.ps1 -Task compile
```

产物与校验（`-Task all` / `aar` 自动做）：

- `java/importer/android/build/pokeworld-saf-import.aar` → 复制到 `godot/android/plugins/pokeworld-saf-import.aar`
- 脚本校验 AAR 条目只有 `classes.jar` + `AndroidManifest.xml`；`classes.jar` 必须含 `PokeWorldSafImport.class`、`SafImportSession.class`、`AppPrivatePaths.class`、`SafByteSource.class`、`core/ImportCore.class`、`core/FileChannelRangeSource.class`、`core/RangeSource.class`、`pokeworld/usum/core/ByteSource.class`、`Ncsd.class`、`UsumException.class`；清单必须有 `org.godotengine.plugin.v1.PokeWorldSafImport` 且**不得**含 `uses-permission`；最后打印大小与 SHA-256。
- 最近一次结果：**69,649 字节（68.0 KB）**，SHA-256 `fb8f2ebec4bf4f18fc82f0fe50eb41dd6515dfb86bd953f28434da6a99b071ea`（`build/` 与 `godot/android/plugins/` 两份一致；AAR 的 zip 时间戳会让每次重建的大小/SHA-256 略有变化，以脚本输出为准）。

安装 / 启用（Godot 编辑器，本环境未做，见第 9 节限制）：

1. 仓库里 `godot/` 是 Godot 工程根；`godot/android/plugins/` 即 `res://android/plugins/`，`.gdap` 与 AAR 已就位。
2. 重启 Godot 编辑器（或重新打开工程），Android 导出预设的 **Plugins** 小节应出现 `PokeWorldSafImport` 并勾选。
3. 导出预设保持 `Use Gradle Build` **不勾选**（v1 预编译 AAR 走预构建模板打包；v2 Gradle 插件路径本环境不可用）。
4. 导出 APK / 真机运行；插件单例在 GDScript 里是 `Engine.get_singleton("PokeWorldSafImport")`（`Engine.has_singleton` 先判）。

## 4. 权限与存储策略

- **权限**：不声明任何 Android 权限。读取权限由 SAF 按 URI 授予（`ACTION_OPEN_DOCUMENT` + `FLAG_GRANT_READ_URI_PERMISSION`），并用 `takePersistableUriPermission(uri, FLAG_GRANT_READ_URI_PERMISSION)` 持久化；提供方拒绝持久化时 `import_picked` 的 `persisted=false`，当前进程仍可读，重启后需重新选择。
- **不复制 keys/ROM**：AAR / APK 里只有代码与清单；仓库不提交任何 ROM/KEY/CCI；测试只用临时随机字节文件；`build/` 被忽略，`godot/android/plugins/pokeworld-saf-import.aar` 是 68 KB 的纯代码包。
- **app 私有目录**：回退复制的目标必须落在 `AppPrivatePaths` 列出的根（`files` / `noBackupFiles` / `cache` / `externalFiles` / `externalCache`）之内，并经 `ImportCore.resolveDestination` 的 `toRealPath` 规范化、拒绝 `..` 与符号链接逃逸；`user://` 在 Godot Android 上位于 `files` 或 `externalFiles` 下，因此 `ProjectSettings.globalize_path("user://usum/import/")` 合法。
- **提取缓存位置**：`user://usum/`（G2 后续的提取核心写入 `.bin` 等缓存）；插件本身只会在回退复制时写 `user://usum/import/<显示名>`，默认模式不写任何 CCI 数据。
- **minSdk**：清单为 26（核心用了 `java.nio.file`），合并后应用最低 API 变为 26（Android 8.0）。

## 5. 缓存清理

- 缓存全部在 app 私有目录（`user://usum/`），卸载应用即全部清除；Android 设置 → 应用 → PokeWorld → 存储 → 清除缓存/清除数据也可清。
- 游戏内清理（GDScript 示例，供后续 HUD 接入）：

```gdscript
func clear_usum_cache() -> void:
    var saf := preload("res://scripts/android/usum_saf_import.gd")
    # 先释放 SAF 文件描述符；CCI 本身不在 user:// 下，不会被删
    var wrapper: Node = get_node_or_null("SafImport")
    if wrapper:
        wrapper.close_source()
    _rm_tree(ProjectSettings.globalize_path("user://usum/"))

func _rm_tree(abs_path: String) -> void:
    var d := DirAccess.open(abs_path)
    if d == null:
        return
    for name in d.get_files():
        d.remove(name)
    for sub in d.get_directories():
        var sub_abs := abs_path.path_join(sub)
        _rm_tree(sub_abs)
        DirAccess.remove_absolute(sub_abs)
```

- Java 侧已有 `ImportCore.deleteTree(Path root)` 可直接删整棵目录（JVM 测试覆盖）。
- 清理前确认没有正在进行的导入（`get_state()` 不是 `copying`/`picking`）；`close_source()` 可随时释放描述符。
- 持久化 URI 授权的回收（`ContentResolver.releasePersistableUriPermission`）当前插件**未暴露**，系统会在卸载/换机时自动清；如需「忘记文件」按钮，G2 后续可在插件里加 `forgetUriPermission()`。

## 6. Godot 插件配置

`godot/android/plugins/pokeworld-saf-import.gdap`（v1/local 预编译 AAR）：

```ini
[config]
name="PokeWorldSafImport"
binary_type="local"
binary="pokeworld-saf-import.aar"

[dependencies]
local=[]
remote=[]
custom_maven_repos=[]
```

- AAR 清单：`<meta-data android:name="org.godotengine.plugin.v1.PokeWorldSafImport" android:value="com.pokeworld.importer.PokeWorldSafImport"/>`；单例名 `PokeWorldSafImport`（v1 取 meta-data 名的后缀）。
- **v2 说明**：Godot 4.2+ 把 v1/gdap 标记为弃用但保留支持。v2 插件是以 Gradle 构建的 Android 库工程（依赖 `org.godotengine:godot`，清单写 `org.godotengine.plugin.v2.PokeWorldSafImport`），需要 AGP + 可访问的 Gradle 分发。本机不可达 `services.gradle.org`，所以选了 v1；若 Godot 4.8 导出器不再识别 v1，用同一份 `src/main/java` 建 Gradle 库工程、把清单 meta-data 改为 v2 即可，源码无需改动（仅 `PokeWorldSafImport` 构造器与 `getPluginName` 已是标准 `GodotPlugin` 形态）。

## 7. Godot 侧调用（包装 API）

`godot/scripts/android/usum_saf_import.gd`（`extends Node`，preload 当类用，无 `class_name`）：

| 成员 | 说明 |
| --- | --- |
| 信号 | `state_changed(state)`、`picked(file_name, size_bytes, persisted)`、`progress(copied_bytes, total_bytes)`、`finished(path, size_bytes)`、`failed(code, message)`、`cancelled(stage)` |
| 常量 | `SINGLETON_NAME="PokeWorldSafImport"`、`STATE_UNAVAILABLE="unavailable"`、`MAX_RANGE_READ=16 MiB`、`ERROR_MESSAGES`（错误码→中文文案） |
| `is_available()` / `get_state()` | 插件是否加载 / 插件状态机 |
| `pick_and_import(destination_dir := "", copy_source := false) -> {ok, code, message}` | 桌面或插件缺失返回 `E_UNAVAILABLE`；`copy_source=false` 为默认 fd-only 模式（`destination_dir` 忽略）；`copy_source=true` 时先建目标目录（默认 `user://usum/import/`）再调用 `startPickCci` |
| `cancel_import()` / `close_source()` | 取消回退复制 / 释放描述符（桌面安全空操作） |
| `is_source_open()`、`get_source_size()`（未知 -1）、`get_source_name()`、`is_uri_permission_persisted()` | 源状态查询 |
| `is_range_readable()`、`read_range(offset, length) -> PackedByteArray`、`get_last_range_error()` | 分段读取；失败返回空数组并给出 `[E_*] 消息` |
| `get_source_uri()` / `open_uri(uri) -> {ok, code, message}` | 取最近 URI / 进程重启后按 URI 重开（持久化权限仍在时） |
| 静态 `describe_error(code)`、`default_destination_dir()` | 错误码文案 / `user://usum/import/` 绝对路径 |
| `get_last_error()`、`get_picked_info()` | 最近错误 / 选中文档元数据 |

调用示例：

```gdscript
const SafImport := preload("res://scripts/android/usum_saf_import.gd")
var importer: Node

func _ready() -> void:
    importer = SafImport.new()
    add_child(importer)
    importer.picked.connect(func(file_name, size_bytes, persisted):
        print("picked ", file_name, " size=", size_bytes, " persisted=", persisted))
    importer.failed.connect(func(code, msg):
        print("import failed: ", code, " — ", SafImport.describe_error(code), " (", msg, ")"))

func _on_choose_cci_pressed() -> void:
    var r: Dictionary = importer.pick_and_import()   # 默认 fd-only：不复制 CCI
    if not r.ok:
        print(r.message)   # 桌面：E_UNAVAILABLE → “此功能仅 Android 可用…”

# 选完文件后分段读取（示意；真实导入核心在 G2 后续接入）
func read_head(n: int) -> PackedByteArray:
    var data := importer.read_range(0, n)
    if data.is_empty() and importer.get_last_range_error() != "":
        push_error(importer.get_last_range_error())
    return data
```

## 8. 测试方法

| 层面 | 命令 / 方法 | 结果 |
| --- | --- | --- |
| JVM 核心单测 | `build.ps1 -Task test` | 104 通过 / 0 失败（约 0.2 s） |
| Godot 包装自检（桌面） | `Godot_v4.8-stable_win64_console.exe --headless --path godot --script res://scripts/android/usum_saf_import_selftest.gd` | 35 通过 / 0 失败（Android=false 时全部走安全降级分支） |
| 编译 | `build.ps1 -Task all`（javac --release 17，android.jar + godot-classes.jar + usum-core 类） | 通过，仅有 godot-classes.jar 的若干「missing kotlin.Metadata/SourceDebugExtension」类文件警告 |
| AAR 打包 | 同上，`jar --create` + 校验 | 通过（68.0 KB） |
| 真机 | 需要 Android 真机/AVD + 导出的 APK | **未执行**（见第 9 节） |

真机接入后的手动验收清单（等 lead 提供设备/模板后执行）：

1. 导出 APK 装上后，`Engine.has_singleton("PokeWorldSafImport")` 为 true，`is_available()` 为 true。
2. 点「选 CCI」弹出系统 DocumentsUI；取消 → `cancelled("pick")`，状态回 `cancelled`。
3. 选一个本地文件（或云 provider 的 `.cci`）→ `picked(name, size, persisted)`；`is_range_readable()` true（size 已知）；`read_range(0, 64)` 与桌面 `FileChannelRangeSource` 读到的头 64 字节一致。
4. 杀掉进程重启 → `open_uri(get_source_uri())` 仍能打开（验证持久化权限）。
5. 选一个 `getStatSize()` 为 -1 的 provider 文件 → `is_range_readable()` false；`setCopySource(true)` 后回退复制到 `user://usum/import/`，`progress` 递增至 100%。
6. 旋转屏幕/切后台再回来 → `onMainActivityResult` 仍送达；`closeSource()` 后 `readRange` 返回空数组并给出 `E_NO_SOURCE`。
7. 清单确认无 `READ_EXTERNAL_STORAGE`/`READ_MEDIA_*`；APK 里不含 keys/ROM/CCI。

## 9. 已知限制（诚实记录）

- **未实机验证**：没有 Android 真机/AVD，`ACTION_OPEN_DOCUMENT` 回调、持久化 URI 权限、真实 provider 的 fd seek 行为、3.4 GiB 分段读取性能都没在 Android 上跑过；通过的是 JVM 逻辑单测 + `android.jar`/godot-lib 编译 + AAR 结构校验 + 桌面自检。
- **未用 Godot 4.8 Android 导出模板**：没有产出过 APK，`.gdap` 是否能被 4.8 导出器识别未验证；v1 路径在 4.2+ 已弃用。
- **`UsumCci.open(Path)` 只接受文件路径**：G1 入口尚未提供 `open(ByteSource)` 重载（属于 `java/importer/usum-core`，不在本次可写范围）。目前可用的 ByteSource 入口是 `Ncsd.parse` / `Ncch.parse` / `RomFs.parse` / `Garc.open`；要让 G2 的完整导入在 Android 上直接用 SAF 描述符，需要在 `usum-core` 增加 `UsumCci.open(ByteSource)`（或由 G2-2 决定在插件内组合这些 parse 调用）。
- **AAR 内嵌 G1 usum-core 类**：`classes.jar` 里有 `pokeworld/usum/core/*`（约 19 类）。如果后续另一个产物（例如独立的 usum-core AAR）也带这些类，会重复；需要二选一或加构建开关去重。
- **回退复制与规划冲突**：`setCopySource(true)` 会把整个 CCI 复制进 app 私有目录，与规划第 94 行不符；它默认关闭且不与 `usum_saf_import.gd` 的 `pick_and_import(..., copy_source=false)` 默认路径绑定，只作无法 seek 时的兜底。
- **错误码文案**：`E_*` 的中文文案集中在 `usum_saf_import.gd` 的 `ERROR_MESSAGES`；`E_MKDIR` 只在 GDScript 侧产生。
- `readRange` 不抛异常：失败返回空数组 + `getLastRangeError()`，调用方必须查错误串才能区分「合法的 0 字节读取」和「越界/未开源」。
- 持久化 URI 授权未提供主动释放接口（见第 5 节）。

## 10. 下一步需要 lead 决定 / 提供

1. **真机或 AVD**：装一版用预构建模板 + 本插件导出的 APK 做第 8 节清单（或直接给一台 Android 设备 + 安装权限）。
2. **Godot 4.8 Android 导出模板**：安装后确认 `.gdap` v1 插件在导出预设 Plugins 里可见；若 4.8 拒绝 v1，需要 lead 决定是否引入 Gradle/AGP 建 v2 模块（本机 Gradle 分发不可达，需要镜像或离线 Gradle）。
3. **`usum-core` 的 ByteSource 入口**：在 `java/importer/usum-core` 增加 `UsumCci.open(ByteSource)`（或等价的工厂），并把 `getByteSource()` 接上；这是 G2 后续「Android 上真正导入 CCI 并生成 `user://usum/` 缓存」的关键一步。
4. 是否保留 AAR 内嵌的 `pokeworld.usum.core.*`，以及 `.gitignore` 是否需要为 `godot/android/plugins/*.aar` 增加例外/忽略规则（当前 `build/` 已忽略，AAR 小文件可入库）。
