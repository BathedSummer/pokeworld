# PokeWorld Android SAF 导入插件（G2-1）

Android 侧 CCI 导入的 SAF（Storage Access Framework）入口：系统文档选择器选 `.cci` →
持有持久化 URI 权限 + 只读 `ParcelFileDescriptor`/`FileChannel` →
以分段读取（range read）的方式暴露给导入核心；**不把 3.4 GiB 的 CCI 整文件复制进 app 私有目录**。
只有生成的提取缓存才写到 `user://usum/`（app 私有）。

> 规划依据：`docs/project-plan/project-plan-v3.md` 第 94 行（Android SAF；只拿文件描述符，不整文件复制）
> 与 G2-1 任务（Android AAR + SAF 导入）。

## 目录

```
java/importer/android/
  src/main/java/com/pokeworld/importer/
    core/                     纯 Java（无 Android 依赖），可 JVM 单测
      ImportCore.java         流式复制 / 目标解析（路径穿越校验）/ 文件名清洗 / 目录清理
      RangeSource.java        绝对偏移分段读取接口
      FileChannelRangeSource.java  基于 FileChannel 的 RangeSource（测试用）
      CancelToken.java        取消令牌
      ProgressListener.java   进度回调
      ImportException.java    带 [E_*] 错误码的异常
    PokeWorldSafImport.java   GodotPlugin 子类（singleton "PokeWorldSafImport"）
    SafImportSession.java     SAF 文档 -> 只读 fd -> RangeSource（不复制文件）
    SafByteSource.java        RangeSource -> G1 pokeworld.usum.core.ByteSource 适配器
    AppPrivatePaths.java      app 私有根目录白名单（files/noBackup/cache/externalFiles/externalCache）
  src/main/AndroidManifest.xml   v1/gdap 插件 meta-data；不声明任何权限/组件
  src/test/java/com/pokeworld/importer/core/ImportCoreTest.java   纯 JVM 测试（main）
  build.ps1                   无 Gradle 构建脚本（javac --release 17 + jar）
godot/android/plugins/
  pokeworld-saf-import.aar    构建产物部署位置（由 build.ps1 -Task all 复制）
  pokeworld-saf-import.gdap   Godot 4 Android 插件配置（v1/local binary）
godot/scripts/android/
  usum_saf_import.gd          Godot 侧包装（检测插件、信号转发、错误文案、默认目录）
  usum_saf_import_selftest.gd 无头自检（桌面安全降级）
```

## 构建

前置：

| 依赖 | 默认/说明 |
| --- | --- |
| JDK | `D:\DevTool\Android\Android Studio\jbr`（`JAVA_HOME` 或 `-JavaHome` 覆盖），`javac --release 17` |
| Android SDK | `ANDROID_HOME`/`ANDROID_SDK_ROOT` 或 `-AndroidSdk`（默认 `D:\DevTool\Android\Sdk`）；脚本取 `platforms\*` 中版本号最大的 `android.jar`，也可 `-AndroidJar` 指定 |
| G1 usum-core 源码 | `java/importer/usum-core/src/main/java`（`SafByteSource` 依赖 `pokeworld.usum.core.ByteSource`；源码被编译并**一起打进 AAR**） |
| godot-lib | 仅构建 `PokeWorldSafImport` 需要：`-GodotLibAar <path>` 或 `$env:GODOT_LIB_AAR`；否则从 Maven Central 下载 `org.godotengine:godot:4.8.0.stable` 的 AAR 缓存到 `build/godot-lib/`（约 96.6 MB，`build/` 已被 `.gitignore` 第 36 行忽略） |
| Gradle / AGP | **不需要**（环境无 Gradle，`services.gradle.org` 不可达） |

```powershell
# PowerShell 执行策略可能拦截 .ps1，用 Bypass 调用
powershell -NoProfile -ExecutionPolicy Bypass -File java\importer\android\build.ps1 -Task all
```

`-Task`：

| Task | 作用 |
| --- | --- |
| `test` | 编译纯 Java core + `ImportCoreTest` 并运行（不需要 Android/godot-lib） |
| `compile` | 编译 core、G1 usum-core、Android 层、`PokeWorldSafImport`（需要 godot-lib）；**缺 godot-lib 时**只编译非插件部分（`SafImportSession`/`AppPrivatePaths`/`SafByteSource` + core）并以 0 退出，打印阻塞提示 |
| `aar` | 打包 `classes.jar` + `AndroidManifest.xml` 为 AAR，校验条目/类/v1 meta-data/无权限，输出摘要并复制到 `godot/android/plugins/`；**缺 godot-lib 时**以 3 退出、不产出 AAR |
| `all` | `test` → `compile` → `aar`（默认） |
| `clean` | 删除 `build/` |

其他参数：`-NoDownload`（不联网下载 godot-lib）、`-NoDeploy`（不复制到 `godot/android/plugins/`）、`-DeployDir`、`-GodotLibVersion`（默认 `4.8.0.stable`）、`-GodotLibUrl`。

获取 godot-lib 的方式（三选一）：

1. `-GodotLibAar D:\path\godot-4.8.0.stable.aar`
2. `$env:GODOT_LIB_AAR = 'D:\path\godot-4.8.0.stable.aar'`
3. 允许脚本下载：`https://repo1.maven.org/maven2/org/godotengine/godot/4.8.0.stable/godot-4.8.0.stable.aar`
   （也可从 Godot 的 Android 导出模板 `android_source.zip` 里的 `libs/Release/godot-lib.release.aar` 取得，但那需要下载整包模板）

产物：

- `java/importer/android/build/pokeworld-saf-import.aar`（中间产物）
- `godot/android/plugins/pokeworld-saf-import.aar`（部署位置，插件实际加载的文件）
- AAR 内容：`classes.jar`（`com/pokeworld/importer/**` + 随包内嵌的 G1 `pokeworld/usum/core/**` 类）+ `AndroidManifest.xml`；无 `res/`、无权限、无组件。
- 因为 `SafByteSource` 直接实现 `pokeworld.usum.core.ByteSource`，AAR 内嵌了 G1 usum-core 的类。若后续 G2 另有一个包含 `pokeworld.usum.core.*` 的产物，需要去重（二选一：只保留一处，或给 build.ps1 加开关）。

## Android 层要点

- **选择**：`Intent.ACTION_OPEN_DOCUMENT` + `CATEGORY_OPENABLE`，`setType("*/*")` 配 `EXTRA_MIME_TYPES`（`application/octet-stream`、`application/x-nintendo-3ds-rom`、`application/cci`、`application/x-cci`）；`startActivityForResult`（requestCode `0x5043`），结果在 `GodotPlugin.onMainActivityResult` 接收。**不请求任何宽权限**（无 `READ_EXTERNAL_STORAGE`/`READ_MEDIA_*`）。
- **持久化**：`takePersistableUriPermission(uri, FLAG_GRANT_READ_URI_PERMISSION)`；提供方拒绝时不视为选文件失败，`import_picked` 的 `persisted` 参数为 false。
- **描述符**：`openFileDescriptor(uri,"r")` → `AutoCloseInputStream.getChannel()`（只读 `FileChannel`）。大小取 `pfd.getStatSize()`，再退到 `OpenableColumns.SIZE`；`-1` 表示未知（不能分段读取，只能走可选回退复制）。
- **分段读取**：`SafImportSession.readFully(position, dst, offset, length)` 用 `FileChannel.read(buf, pos)` 位置读循环，越界/提前 EOF/IOException 抛 `ImportException`（`E_RANGE`/`E_IO`/`E_NO_SOURCE`）。
- **不整文件进内存**：`readRange()` 单次上限 16 MiB；`ImportCore` 的复制缓冲为 64 KiB。
- **取消 / 错误 / 进度**：信号 `import_picked(fileName, size, persisted)`、`import_progress(copiedBytes, totalBytes)`（total 未知为 -1）、`import_finished(path, copiedBytes)`、`import_failed(code, message)`、`import_cancelled(stage)`、`import_state_changed(state)`。错误码 `E_NO_ACTIVITY` `E_NO_PICKER` `E_PICK_INVALID` `E_DEST_OUTSIDE_APP` `E_DEST_NOT_DIR` `E_EXISTS` `E_IO` `E_RANGE` `E_NO_SOURCE` `E_CANCELLED`。
- **可选回退复制（非默认）**：`setCopySource(true)` + 目标目录（必须在 app 私有根目录内，`AppPrivatePaths` + `ImportCore.resolveDestination` 校验并 `toRealPath`）时，把选中文档以 64 KiB 缓冲流式复制到目标（`ImportCore.copyFromSource` 或 `copyToFile`）。**这与规划第 94 行"不整文件复制"冲突，仅作为提供方不支持 seek/无法给 size 时的兜底**；默认 `copySource=false`，不复制 CCI。
- **路径校验**：`ImportCore.resolveDestination(appPrivateRoot, destDir, displayName, overwrite)` 拒绝 `..` 穿越、符号链接逃逸、非 app 私有根内路径；`sanitizeCciFileName` 清洗显示名（限长 96）。目标已存在默认 `E_EXISTS`，不覆盖。
- **G1 桥接**：`SafByteSource implements pokeworld.usum.core.ByteSource`（`size()`/`readFully`，异常转 `UsumException` 且保留 `[E_*]` 码）；`PokeWorldSafImport.getByteSource()` 返回当前打开的源或 null。G1 目前可用的 ByteSource 入口：`Ncsd.parse(ByteSource)`、`Ncch.parse(ByteSource, long, long)`、`RomFs.parse(ByteSource, long, long)`、`Garc.open(ByteSource, long, long)`；`UsumCci.open(Path)` 仍只接受文件路径，Android 侧从 ByteSource 打开完整 CCI 的入口是后续 G2 工作（属于 `usum-core`，本次未改）。

### Godot 可见方法（`@UsedByGodot`）

| 方法 | 说明 |
| --- | --- |
| `startPickCci(destinationDir: String)` | 打开选择器；`destinationDir` 仅供回退复制使用（默认模式传 `""`） |
| `setCopySource(enabled: boolean)` / `isCopySourceEnabled()` | 开关可选回退复制（默认关） |
| `cancelImport()` | 取消正在进行的回退复制（不关闭已打开的源） |
| `closeSource()` | 释放 fd/源（复制进行中时等同取消，等 `import_cancelled` 后再调用一次） |
| `isSourceOpen()` / `getSourceName()` / `getSourceSize()` | 当前源状态（大小未知为 -1） |
| `isUriPermissionPersisted()` | 最近一次选择是否拿到持久化权限 |
| `readRange(offset: long, length: int) -> byte[]` | 分段读取（上限 16 MiB）；失败返回空数组，不跨 JNI 抛异常 |
| `getLastRangeError()` | 上一次 `readRange` 的错误（`[E_*] 消息`），成功为空串 |
| `isSourceRangeReadable()` | 源已打开且大小已知（可分段读取） |
| `getSourceUri()` | 最近一次选择/打开的 `content://` URI |
| `openUri(uri: String)` | 按 URI 重新打开（进程重启后仍持有持久化权限时可用），成功发 `import_picked`，失败发 `import_failed` |
| `getState()` / `getVersion()` | 状态机字符串 / `1.0.0` |

信号在 Godot 侧：`import_picked`、`import_progress`、`import_finished`、`import_failed`、`import_cancelled`、`import_state_changed`。状态机：`idle → picking → source_ready → (copying →) finished | cancelled | failed`。顶层 `godot/scripts/android/usum_saf_import.gd` 负责信号连接与文案，并把 `read_range`/`open_uri`/`get_source_uri`/`get_last_range_error` 暴露给 GDScript。

## 测试

```powershell
# 纯 JVM 核心测试（不需要 Android SDK / godot-lib / 真机）
powershell -NoProfile -ExecutionPolicy Bypass -File java\importer\android\build.ps1 -Task test

# Godot 包装自检（桌面安全降级，无头）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless `
  --path godot --script res://scripts/android/usum_saf_import_selftest.gd
```

`ImportCoreTest` 只使用临时目录里随机生成的字节文件（最大 5 MiB），覆盖：文件名清洗、目标解析与路径穿越/符号链接拒绝、64 KiB 分块复制与字节一致、非整倍数大小的进度步进、未知总长（-1）、已存在目标不覆盖、复制中取消、预取消令牌、流中途 I/O 失败、空监听/空取消令牌、`FileChannelRangeSource` 位置读与越界/EOF、从 `RangeSource` 复制（含未知大小拒绝）、`deleteTree` 清理。

## 已知限制与未实机验证

- **没有 Android 真机/AVD**：`ACTION_OPEN_DOCUMENT` 回调、`takePersistableUriPermission`、真实 provider 的 fd 可 seek 性、大文件（3.4 GiB）分段读取性能均**未实机验证**；仅验证了 JVM 核心逻辑、`android.jar` + godot-lib 编译、AAR 打包。
- **没有 Godot 4.8 Android 导出模板**：AAR 没有在导出的 APK 里加载过；`.gdap` v1/local 配置是 Godot 4.2+ 仍支持但已弃用的预编译 AAR 路径（v2 需要 Gradle/AGP，本环境不可用）。若 4.8 导出器拒绝 v1 插件，需要用 Android Studio/Gradle 以 `godot-lib` 为依赖建 v2 插件（同一份源码，清单改为 `org.godotengine.plugin.v2.PokeWorldSafImport`）。
- AAR 的 `AndroidManifest.xml` 带 `minSdkVersion 26`（核心用到 `java.nio.file`），会把合并后的应用 minSdk 抬到 26。
- `services.gradle.org` 不可达，构建全程 `javac`/`jar` 手工打包，未产生 POM/Gradle 元数据。
- 真实 CCI（含 keys/ROM 的镜像）不会放进仓库，也未用于本插件测试；测试只用随机字节合成文件。

更完整的架构、安装与策略说明见 `docs/usum/android-saf.md`；实测命令与结果见 `docs/usum/qa/g2-android.md`。
