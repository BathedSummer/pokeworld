# G2-1 Android SAF 导入 QA 记录（Importer）

- 日期：2026-12-25（Asia/Shanghai）
- 分支：`feature/g2-android-online`
- 环境：Windows；JBR `D:\DevTool\Android\Android Studio\jbr`（`javac --release 17`）；Android SDK `D:\DevTool\Android\Sdk`（取到 `platforms\android-37.2\android.jar`）；Godot 4.8.stable（`D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`）；**无 Gradle、无真机/AVD、无 Godot 4.8 Android 导出模板**。
- godot-lib：从 Maven Central 下载 `https://repo1.maven.org/maven2/org/godotengine/godot/4.8.0.stable/godot-4.8.0.stable.aar`（96.6 MB，缓存 `java/importer/android/build/godot-lib/`，`build/` 已被 `.gitignore:36` 忽略）；解出 `classes.jar` 供 javac 编译。
- 所有测试只使用临时目录内随机生成的字节文件（≤5 MiB），不含任何 ROM/KEY/CCI。

## 结论

| 检查项 | 结果 |
| --- | --- |
| `build.ps1 -Task all`（test → compile → aar → deploy） | **通过**，exit 0（日志 `java/importer/android/build/all-log.txt`） |
| `ImportCoreTest`（纯 JVM） | **passed=104 failed=0**，elapsedMs≈213 |
| Godot 包装无头自检（桌面） | **passed=35 failed=0**，exit 0（日志 `java/importer/android/build/gd-selftest-log.txt`） |
| javac 编译（core + G1 usum-core + Android 层 + GodotPlugin + SafByteSource） | 通过；仅 godot-classes.jar 的「missing kotlin.Metadata / SourceDebugExtension」类文件警告（godot-lib 自带 Kotlin 元数据、javac 不识别，无害） |
| AAR 打包 + 校验 | 通过；条目仅 `classes.jar`、`AndroidManifest.xml`；无 `uses-permission`；v1 meta-data 在 |
| 产物 | `godot/android/plugins/pokeworld-saf-import.aar` **69,649 字节（68.0 KB）**，SHA-256 `fb8f2ebec4bf4f18fc82f0fe50eb41dd6515dfb86bd953f28434da6a99b071ea`（与 `build/` 副本一致；zip 时间戳会让重建后的数值变化） |
| 真机 / APK 导出 | **未验证**（无真机/AVD、无 4.8 导出模板） |

## 实测命令与结果

### 1) 构建 + 测试 + 打包

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File java\importer\android\build.ps1 -Task all
# EXIT=0；日志：java/importer/android/build/all-log.txt
```

关键输出（节选）：

```
RESULT: passed=104 failed=0 elapsedMs=213
== compile: G1 usum-core (ByteSource adapter dependency, bundled into the AAR) ==
[compile] usum-core: 19 sources -> ...\java\importer\android\build\usum-core-classes
[compile] core + Android layer + GodotPlugin + SafByteSource compiled against android.jar, godot-lib and G1 usum-core
== aar: package classes.jar + AndroidManifest.xml ==
== verify: AAR contents ==
  aar: classes.jar
  aar: AndroidManifest.xml
[verify] AAR entries, required classes (incl. SafByteSource + bundled G1 usum-core) and v1 plugin meta-data OK (no permissions declared)
  file:   D:\Code\pokeworld-new\java\importer\android\build\pokeworld-saf-import.aar
  size:   69649 bytes (68.0 KB)
  sha256: fb8f2ebec4bf4f18fc82f0fe50eb41dd6515dfb86bd953f28434da6a99b071ea
  file:   D:\Code\pokeworld-new\godot\android\plugins\pokeworld-saf-import.aar
  size:   69649 bytes (68.0 KB)
  sha256: fb8f2ebec4bf4f18fc82f0fe50eb41dd6515dfb86bd953f28434da6a99b071ea
```

`jar --list`（AAR）：`classes.jar`、`AndroidManifest.xml`。`classes.jar` 内类条目 53 条，包含：

- `com/pokeworld/importer/PokeWorldSafImport.class`（+ `$1` `$2` `$3` 匿名类）、`SafImportSession.class`、`SafByteSource.class`、`AppPrivatePaths.class`
- `com/pokeworld/importer/core/*`：`ImportCore`、`ImportCore$ChunkFeed`、`ImportCore$1..3`、`ImportException`、`CancelToken`、`ProgressListener`、`RangeSource`、`FileChannelRangeSource`
- `pokeworld/usum/core/*`（随包内嵌的 G1 类，19 个源文件编译）：`ByteSource`、`Ncsd`、`Ncch`、`RomFs`、`Garc`、`UsumCci`、`UsumException` … 

> 注：`java/importer/android/build/usum-core-classes` 产出 19 个 class（含内部类/枚举）还是更多以 `jar --list` 为准；`classes.jar` 总计 53 个条目是最终打包结果。

### 2) JVM 核心测试明细（`ImportCoreTest`）

`build.ps1 -Task test` 编译 `src/main/java/com/pokeworld/importer/core/*` 与 `src/test/java/.../ImportCoreTest.java`，用 `java -Dfile.encoding=UTF-8 -cp ... com.pokeworld.importer.core.ImportCoreTest` 运行。覆盖（测试方法名）：

| 方法 | 覆盖点 |
| --- | --- |
| `testSanitize` | 显示名清洗（路径分隔符、`..`、非法字符、超长 96 截断） |
| `testResolveDestination` | app 私有根内合法目标；`..` 穿越、根外路径、符号链接逃逸被拒（`E_DEST_OUTSIDE_APP`）；非目录（`E_DEST_NOT_DIR`）；已存在不覆盖（`E_EXISTS`） |
| `testCopyChunked` | 5 MiB 随机文件分块复制：最大单次读请求 = 64 KiB（`ImportCore.BUFFER_SIZE`），字节逐一比对一致 |
| `testProgressStep` | 非整倍数大小下的进度步进（约每 1 MiB 一次，最终必到 total） |
| `testUnknownTotal` | 总长未知（-1）时进度回调 total=-1、复制仍完成 |
| `testOverwrite` | `overwrite=false` 拒绝已存在目标；`overwrite=true` 覆盖 |
| `testCancel` / `testCancelPreCancelled` | 复制中取消（`E_CANCELLED`，目标不完整）；预取消令牌立即抛 `E_CANCELLED` |
| `testIoFailure` | 流中途 I/O 失败 → `E_IO`，不留下“成功”状态 |
| `testNullListener` / `testNullListener`（null cancel） | 空监听/空令牌不 NPE |
| `testRangeSource` | `FileChannelRangeSource` 位置读（跨块、偏移读、与整文件一致） |
| `testRangeErrors` | 越界、长度 0、负偏移、提前 EOF 的错误码 |
| `testCopyFromSource` / `testCopyFromSourceUnknownSize` | 从 `RangeSource` 复制；大小未知拒绝分段复制 |
| `testDeleteTree` | 目录树递归清理（缓存清理原语） |

汇总：`RESULT: passed=104 failed=0 elapsedMs=213`。

### 3) Godot 包装自检（桌面安全降级）

```powershell
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' `
  --headless --path D:\Code\pokeworld-new\godot --script res://scripts/android/usum_saf_import_selftest.gd
# EXIT=0
```

输出 `RESULT: passed=35 failed=0`。覆盖：包装方法/信号存在；`is_available()` 与平台一致（桌面 false）；桌面下 `get_state()=="unavailable"`、`pick_and_import()` 返回 `{ok=false, code="E_UNAVAILABLE"}` 且文案含 “Android”；`cancel_import()`/`close_source()` 安全空操作；`get_source_size()==-1`；无持久化权限；无 picked 文档；`describe_error` 已知/未知码；`default_destination_dir()` 位于 `user://usum/import/` 且是 globalize 后的绝对路径；`read_range` 返回空 `PackedByteArray`（含负偏移拒绝）；`get_last_range_error()` 初始为空；`get_source_uri()` 为空；`is_range_readable()` false；`open_uri()` 在桌面返回 `E_UNAVAILABLE`；`MAX_RANGE_READ == 16 MiB`。

## 关键实现核对（对照 G2-1 验收）

| 验收点 | 实现位置 | 状态 |
| --- | --- | --- |
| SAF 选 CCI（`ACTION_OPEN_DOCUMENT`） | `PokeWorldSafImport.buildOpenIntent()` + `onMainActivityResult()` | 已实现，未实机 |
| 不请求宽权限、走 SAF 授权 | `AndroidManifest.xml` 无权限；`takePersistableUriPermission`（只读） | 已实现，清单级校验通过 |
| 只拿 fd、不整文件复制（规划第 94 行） | `SafImportSession.open()` → `openFileDescriptor("r")` → `FileChannel`；默认 `copySource=false` | 已实现，未实机 |
| 分段读取（FileChannel/位置读、不整文件进内存） | `SafImportSession.readFully`；`PokeWorldSafImport.readRange`（≤16 MiB）；64 KiB 复制缓冲；`SafByteSource` 接 G1 `ByteSource` | 已实现，JVM 侧位置读/复制单测通过；SAF 路径未实机 |
| 回退复制（可选、非默认） | `setCopySource(true)` + `ImportCore.copyFromSource/copyToFile` + `AppPrivatePaths` + `resolveDestination` | 已实现，JVM 单测覆盖（路径拒绝、分块、进度、取消、I/O 失败） |
| 进度 / 完成 / 失败 / 取消信号 | `import_progress`（total 可为 -1）、`import_finished`、`import_failed`、`import_cancelled`、`import_picked`、`import_state_changed` | 已实现，桌面信号连接路径由自检覆盖，Android 触发未实机 |
| 错误处理 | `E_NO_ACTIVITY/E_NO_PICKER/E_PICK_INVALID/E_DEST_OUTSIDE_APP/E_DEST_NOT_DIR/E_EXISTS/E_IO/E_RANGE/E_NO_SOURCE/E_CANCELLED`；GDScript `ERROR_MESSAGES` | 已实现 |
| 目标目录为 app 私有（`user://usum/`） | 默认 `user://usum/import/`；`AppPrivatePaths` 白名单 + `toRealPath` 校验 | 已实现，JVM 单测覆盖 |
| 提取缓存写 `user://usum/` | 本插件只提供目标目录/校验原语；提取核心（写缓存）属 G2 后续 | 待接（见阻塞） |
| APK 不含 keys/ROM；缓存可清理 | 清单无权限/组件；AAR 仅代码；测试仅临时随机字节；`ImportCore.deleteTree` + 文档清理片段 | 已满足（仓库层）；APK 层待导出验证 |
| 构建（无 Gradle） | `build.ps1`（javac --release 17 + jar） | 通过 |
| `.gdap` 配置 | `godot/android/plugins/pokeworld-saf-import.gdap`（v1/local） | 已产出，未在导出器验证 |
| AAR 产物 | `godot/android/plugins/pokeworld-saf-import.aar`（69,649 B，sha256 见上） | **已产出** |

## 阻塞项

1. **无 Android 真机 / AVD**：SAF 选择器回调、`takePersistableUriPermission`、真实 provider 的 fd seek 性、3.4 GiB 分段读取性能均无法实测。→ 需要 lead 提供设备/模拟器，或接受“仅编译+JVM 单测”的验收口径。
2. **无 Godot 4.8 Android 导出模板**：无法导出 APK，`.gdap` v1 是否被 4.8 导出器识别、插件是否随 APK 打包未验证。→ 需安装导出模板或提供模板包；若 4.8 拒绝 v1，需 Gradle/AGP 建 v2 模块（本机 `services.gradle.org` 不可达）。
3. **`UsumCci.open(Path)` 仍只接受文件路径**（位于 `java/importer/usum-core`，不在本次可写范围）：目前 Android 侧能用 `SafByteSource` 直接调 `Ncsd.parse` / `Ncch.parse` / `RomFs.parse` / `Garc.open`，但完整导入入口需要 `usum-core` 增加 `open(ByteSource)`（G2-2）。→ lead 决定在 `usum-core` 加重载或在插件内组合。
4. **AAR 内嵌 G1 usum-core 类**：`classes.jar` 含 `pokeworld/usum/core/*`；若后续另有 usum-core 产物会重复类。→ lead 决定归属（保留内嵌 / 拆独立 AAR 并加构建开关）。

## 本轮踩到的坑

- PowerShell 执行策略拦截 `.ps1` 直接调用：必须 `powershell -NoProfile -ExecutionPolicy Bypass -File ...`。
- `ImportCoreTest` 曾有一处把参数写反（`check(String, boolean)` 顺序错），已修正为 `check(condition, label)`。
- `godot4` 控制台 exe 路径是目录名带 `.exe` 的 `D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`。
- godot-lib 4.8 的 `classes.jar` 带 Kotlin 编译产物（`kotlin.Metadata`），javac 报「从未读取的类文件」类警告，不影响编译。

## 下一步（需要 lead）

1. 提供 Android 真机/AVD + 导出模板（或确认验收口径为编译+JVM 单测）。
2. 在 `usum-core` 加 `UsumCci.open(ByteSource)`（或确认由插件内部组合 `Ncsd/Ncch/RomFs/Garc` 的 parse）。
3. 决定 AAR 是否继续内嵌 `pokeworld.usum.core.*`、以及是否把 `godot/android/plugins/pokeworld-saf-import.aar`（68 KB）纳入版本库（目前未忽略、未提交；`build/` 已忽略）。
4. 若将来有 `usum_saf_import.gd` 的 HUD 接入：先在真机按 `docs/usum/android-saf.md` 第 8 节清单跑一遍，再改主场景。
