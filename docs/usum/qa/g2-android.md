# G2 · Android 导入插件层 QA 记录（usum-importer）

日期：2026-12-26（Asia/Shanghai）
范围：`android/**`、`gdscript/android/**`、本文件。未改动 `java/importer/**`、`project.godot`、`.gitignore`。
编码：UTF-8 无 BOM。

> 一句话：**源码完成；在本机用 javac（android-36 android.jar + 自写 GodotPlugin stub）做了编译检查，并用纯 JDK 跑了
> UsumImportJob 的 10 项单元测试（全过）、用 Godot 无头模式校验了 GDScript 并跑了 16 项桌面降级自测（全过）。
> AAR/Gradle 构建、APK 导出、真机/模拟器运行没有做（环境不具备），文档中一律标"未测/未验证"。**

---

## 1. 文件与职责

| 文件 | 职责 | 验证状态 |
|---|---|---|
| `android/settings.gradle.kts` | 根工程，`include(":usum-importer")`，仓库 google/mavenCentral/gradlePluginPortal | 未执行（无 gradle） |
| `android/build.gradle.kts` | 声明 `com.android.library` 8.11.1（apply false） | 未执行 |
| `android/gradle.properties` | `org.gradle.jvmargs`；注释示例 `org.gradle.java.home` | 未执行 |
| `android/usum-importer/build.gradle.kts` | namespace `pokeworld.android.usum`，compileSdk 36 / minSdk 26 / target 36，Java 17；`sourceSets` 把只读的 `../java/importer/usum-core/src/main/java` 一起编入；`compileOnly(files("libs/godot-lib.aar"))`（注释给了 flatDir 与 Maven `org.godotengine:godot` 两种替代） | 未执行（无 gradle/godot-lib） |
| `android/usum-importer/src/main/AndroidManifest.xml` | v2 插件 meta-data：`org.godotengine.plugin.v2.UsumImporter` → `pokeworld.android.usum.UsumImporterPlugin`；无权限 | 未执行 |
| `…/java/pokeworld/android/usum/UsumImporterPlugin.java` | `GodotPlugin` 子类：`@UsedByGodot` 方法 `pickCci/getPickedUri/startImport/cancelImport/getImportState/cacheUsage/clearCache`，`getPluginName()` 返回 `UsumImporter`；`onMainActivityResult(int,int,Intent)` 处理 SAF 结果（best-effort `takePersistableUriPermission`）；后台线程跑 job，进度写入线程安全状态对象 | javac 编译检查通过（对 stub，不是真实 godot-lib） |
| `…/java/pokeworld/android/usum/UsumImportJob.java` | 纯 Java 流式导入：校验 CCI → 分块 SHA-256 → `Inventory`/`Manifest` → 写 `manifest.json`/`inventory.json`/`maps/<mapId>/meta.json`（占位，仅当不存在） | javac 通过 + JVM 单测 10/10 |
| `…/java/pokeworld/android/usum/SafUriStreams.java` | `ContentResolver.openFileDescriptor(uri,"r")` → `FileChannel`，`Handle implements Closeable`，不含其他逻辑 | javac 通过（对 android.jar） |
| `…/src/compileStub/java/org/godotengine/godot/{Godot,plugin/GodotPlugin,plugin/UsedByGodot}.java` | **仅用于 javac 编译检查的最小 stub，不是真实 Godot 源码，不参与 Gradle 构建**（`srcDirs` 只含 `src/main/java` 与 usum-core） | 仅编译检查 |
| `…/src/test/java/pokeworld/android/usum/UsumImportJobTest.java` | 纯 JDK 单测（10 项），跑完打印 PASS/FAIL + 汇总 | 已执行，10/10 PASS |
| `…/src/test/java/pokeworld/usum/core/SyntheticCciBridge.java` | 测试辅助：用 usum-core 的 `SyntheticCci` 等测试工具合成小型 CCI / 加密标志 CCI | 已执行 |
| `android/plugin-addon/plugin.cfg`、`plugin-addon/export_plugin.gd` | Godot 4.2+ v2 addon 模板（`@tool EditorPlugin` + 内部 `EditorExportPlugin` 返回 AAR 路径，相对 `addons/`）；需复制到 `addons/usum_importer/` | `export_plugin.gd` 已通过 `godot_validate_script`（临时工程内） |
| `android/compile-check.ps1` | 离线编译检查 + 单测脚本（UTF-8 **带 BOM**，Windows PowerShell 5.1 才能正确读中文）；日志写 `android/build/compile-check.log` 并复制到 `%TEMP%\usum-compile-check.log` | 已执行，exit 0 |
| `android/README.md` | 安装/构建/单例名映射/限制说明 | — |
| `gdscript/android/usum_android_bridge.gd` | `class_name UsumAndroidBridge extends Node`：`is_available/is_android/pick_cci/poll_picked_uri/start_import/cancel_import/get_import_state/cache_usage/clear_cache` + 信号 `picked/import_progress/import_finished/cache_cleared`；桌面端 `unavailable` 安全降级；内部用 `plugin.call("pickCci")` 等 **Java 原名**（Godot 4 不做 snake↔camel 转换） | `godot_validate_script` valid，error_count 0 |
| `gdscript/android/usum_android_bridge_selftest.gd` | 桌面端（无 Android 插件）自测脚本，`extends SceneTree`，16 项断言 | `godot_run_headless` exit 0，16 PASS / 0 fail |

编译检查产物（`android/build/compile-check/…`）与 Android SDK 无关的中间物都在被 `.gitignore` 的 `/android/` 下。

## 2. 编译检查命令与真实输出

命令（在任意目录执行）：

```pwsh
powershell.exe -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\android\compile-check.ps1
```

环境：`javac` = `D:\DevTool\Android\Android Studio\jbr\bin\javac.exe`（OpenJDK 25.0.4.1）；
classpath 仅 `D:\DevTool\Android\Sdk\platforms\android-36\android.jar` + stub 输出 + core 输出 + 测试输出。

最近一次真实输出（`%TEMP%\usum-compile-check.log` 原文）：

```text
[env] javac : D:\DevTool\Android\Android Studio\jbr\bin\javac.exe
[env] android.jar : D:\DevTool\Android\Sdk\platforms\android-36\android.jar
[env] javac 25.0.4.1

== [usum-core] javac 19 source file(s) -> D:\Code\pokeworld\android\build\compile-check\core
== [usum-core] javac exit=0 expected-classes-missing=0

== [compileStub] javac 3 source file(s) -> D:\Code\pokeworld\android\build\compile-check\stub
== [compileStub] javac exit=0 expected-classes-missing=0

== [usum-importer-main] javac 3 source file(s) -> D:\Code\pokeworld\android\build\compile-check\main
== [usum-importer-main] javac exit=0 expected-classes-missing=0

== [usum-importer-test] javac 6 source file(s) -> D:\Code\pokeworld\android\build\compile-check\test
== [usum-importer-test] javac exit=0 expected-classes-missing=0

[compile] all javac steps OK in 2891 ms

== [test] java -cp <test;main;core> pokeworld.android.usum.UsumImportJobTest
[test] work dir: C:\Users\1\AppData\Local\Temp\usum-job-test-4779007928209058466
PASS garbage_rejected_not_a_cci
PASS empty_file_rejected
PASS encrypted_cci_rejected_with_fixed_message
PASS full_import_inventory_parity_and_manifest
PASS existing_converter_meta_is_not_overwritten
PASS meta_placeholder_and_mapid_sanitize
PASS cancel_during_hash_leaves_no_cache
  [stream] fileSize=33640960 chunkBytes=1048576 hashCallbacks=34 maxChannelReadRequest=1048576 totalReadCalls=46
PASS streaming_32mib_chunked_and_monotonic
PASS io_error_on_unreadable_channel
PASS cache_usage_and_clear_scope
[test] RESULT passed=10 failed=0
== [test] exit=0

COMPILE-CHECK PASSED
```

说明：`compileStub` 的 stub 文件放在 `src/compileStub/java/org/godotengine/godot/plugin/`（Godot、GodotPlugin、
UsedByGodot 三个类；`GodotPlugin` 在真实 Godot 里也是 `org.godotengine.godot.plugin.GodotPlugin`）。stub 只提供
`@UsedByGodot`、`getPluginName()`、`getActivity()`、`getGodot()`、`onMainActivityResult(int,int,Intent)` 等最小签名，
**不能证明与真实 godot-lib 的签名完全一致**。

### 2.1 单元测试覆盖（JVM，非 Android）

| 测试 | 断言要点 |
|---|---|
| `garbage_rejected_not_a_cci` | 随机垃圾流 → `state=failed`, `errCode=NOT_A_CCI`，不写缓存 |
| `empty_file_rejected` | 0 字节 → `NOT_A_CCI`（"文件为空"） |
| `encrypted_cci_rejected_with_fixed_message` | 合成"加密标志" NCCH → `errCode=ENCRYPTED_CCI`，message 精确等于 `该 CCI 已加密，请先自行解密`；**不涉及任何 key** |
| `full_import_inventory_parity_and_manifest` | 合成完整 CCI 导入成功；`inventory.json` 与 usum-core `Inventory` 直接计算结果**逐键一致**；`manifest.json` 含 productCode/titleId/size/sha256/importedAt/importerVersion/source=cci |
| `existing_converter_meta_is_not_overwritten` | `maps/<id>/meta.json` 已存在（模拟转换器产物）时导入不改写 |
| `meta_placeholder_and_mapid_sanitize` | 占位 meta 的字段（`placeholder:true`、`spawnSource:"placeholder"` 等）；非法 mapId 字符被替换为 `_`、超长截到 64、空则 `imported_map` |
| `cancel_during_hash_leaves_no_cache` | 哈希阶段取消 → `state=cancelled`, `errCode=CANCELLED`, message `已取消导入`，无缓存目录残留 |
| `streaming_32mib_chunked_and_monotonic` | 32 MiB 流式：文件 33,640,960 B、块 1,048,576 B、哈希回调 34 次、**单次读请求最大 1,048,576 B**、总读调用 46 次；进度单调不回退；结束时 processed==total |
| `io_error_on_unreadable_channel` | 通道抛 IOException → `errCode=IO_ERROR` |
| `cache_usage_and_clear_scope` | `cacheUsage` 只统计 `<userDataDir>/usum`；`clearCache` 后 usum 目录消失，**同级他人文件保留** |

## 3. 流式设计（数字）

- 块大小：`UsumImportJob.CHUNK_BYTES = 1 << 20`（**1 MiB = 1,048,576 字节**）。
- 峰值堆缓冲：哈希阶段 = 1 个 1 MiB `ByteBuffer` + `MessageDigest`（SHA-256 内部状态）——**与 CCI 大小无关**；
  之后 `Inventory`/`Manifest` 阶段由 usum-core 的 `Ncsd/Ncch/RomFs/FileChannelSource` 按需要定位读取（不复制整文件）。
- 输入：`FileChannelSource` 包装 `SafUriStreams.Handle.channel()`（`ParcelFileDescriptor` 的 `FileDescriptor` →
  `FileInputStream` → `FileChannel`）；单测里换成临时文件/受限通道。
- 验证：先读头部判断 NCCH 魔数（`Ncsd`/`Ncch`），再看 NoCrypto 标志位——**加密 → `ENCRYPTED_CCI`（`该 CCI 已加密，请先自行解密`），
  从不尝试密钥、不存储密钥**。
- 解锁点：哈希循环每读一块前检查 `cancelRequested`，取消即返回；`onProgress(processed, total, phase)` 每块回调一次。
- 写盘顺序与方式：`inventory.json`（`writeAtomic`：临时文件 + 原子替换）→ `maps/<mapId>/meta.json`（仅当不存在，
  `writeIfAbsent`，不覆盖转换器产物）→ `manifest.json`（`writeAtomic`，**最后写**，所以中途失败不会留下"看似完整"的
  manifest）；"写之前取消 → 不留缓存"由单测 `cancel_during_hash_leaves_no_cache` 覆盖。流式部分不缓存整文件。

## 4. 错误码

| errCode | 触发 | 中文 message（示例） |
|---|---|---|
| `FILE_NOT_FOUND` | 没有可读通道 / 文件不存在 | `未提供 CCI 文件通道` |
| `NOT_A_CCI` | 空文件、magic 非 NCCH/CIA、`Ncsd` 解析失败 | `不是有效的 CCI 文件：…` / `…文件为空` |
| `ENCRYPTED_CCI` | NCCH 标志显示加密（NoCrypto 未置位） | `该 CCI 已加密，请先自行解密`（固定文案） |
| `ROMFS_ERROR` | 头部合法但 RomFS/ExeFS 结构解析失败 | 来自 usum-core 的异常文本 |
| `IO_ERROR` | 通道/文件系统 IOException | `读取 CCI 失败：…` / `写入缓存失败：…` / `无法创建缓存目录：…` |
| `CANCELLED` | 用户 `cancelImport()` | `已取消导入` |
| `UNKNOWN` | 其他（如运行环境无 SHA-256） | `当前运行环境不支持 SHA-256：…` |

## 5. SAF 流程

1. GDScript：`bridge.pick_cci()` → `UsumImporterPlugin.pickCci()`：`Intent(ACTION_OPEN_DOCUMENT)`，`CATEGORY_OPENABLE`，
   type `*/*`（`EXTRA_MIME_TYPES` 含 `application/octet-stream`，部分设备对 CCI 的 MIME 识别为 octet-stream），
   `FLAG_GRANT_READ_URI_PERMISSION | FLAG_GRANT_PERSISTABLE_URI_PERMISSION`，`startActivityForResult(intent, 0x5A11)`。
2. 系统文件选择器返回 → `onMainActivityResult(0x5A11, RESULT_OK, data)`：取 `data.getData()`；
   best-effort `contentResolver.takePersistableUriPermission(uri, FLAG_GRANT_READ_URI_PERMISSION)`（失败忽略）；
   保存 uri 字符串（`pickedUri`）供 `getPickedUri()` 取走（**取后清空，只消费一次**）。
3. GDScript `_process` 轮询 `poll_picked_uri()`，得到 uri 后发 `picked(uri)` 信号；调用方再 `start_import(uri, userDataDir, mapId)`。
4. `startImport`：主线程同步把状态置 `running`（立即有可读状态），再起后台线程：`SafUriStreams.open(contentResolver, uri)`
   → `UsumImportJob.run(handle.channel(), userDataDir, mapId, listener, cancelFlag)`；线程结束写 `done/failed/cancelled` 状态；
   `try-with-resources` 关闭通道（释放 PFD / uri 引用）。
5. GDScript `get_import_state()` 每帧轮询 → 发 `import_progress(state)`；进入终态发 `import_finished(ok, state)`。
6. `cancelImport()` 只置 `AtomicBoolean`；正在读的块结束后退出并返回 `CANCELLED`。
7. `clearCache(userDataDir)` 仅在 `userDataDir` 下递归删除 `usum` 子目录（对符号链接不跟随、不删外部路径）。

## 6. 状态表（诚实版）

| 项 | 状态 |
|---|---|
| 源码完成 | **是**：`android/**`（见 §1，含 gradle 配置、manifest、Java 3 文件、stub、测试、`plugin-addon/`、`compile-check.ps1`、README）、`gdscript/android/usum_android_bridge.gd`（+ `_selftest.gd`）、`docs/usum/qa/g2-android.md` |
| javac 编译检查 | **通过**：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\android\compile-check.ps1` → exit 0，`COMPILE-CHECK PASSED`；core 19 / stub 3 / main 3 / test 6 个源文件，`expected-classes-missing=0`（stub 不是真实 godot-lib） |
| JVM 单元测试 | **通过**：`[test] RESULT passed=10 failed=0`，exit 0 |
| GDScript 校验 | **通过**：`godot_validate_script`（`project_path=D:\Code\pokeworld`）：`gdscript/android/usum_android_bridge.gd` → `valid:true, error_count:0`；`export_plugin.gd`（临时工程 `C:\Users\1\AppData\Local\Temp\usum-addon-validate`）→ `valid:true, error_count:0` |
| GDScript 桌面自测 | **通过**：`godot_run_headless(project_path="D:\\Code\\pokeworld", script="gdscript/android/usum_android_bridge_selftest.gd")` → exit 0，16 PASS / 0 fail（`RESULT failures=0`，stderr 空） |
| AAR/Gradle 构建 | **未完成（阻塞）**：本机无 `gradle`；`services.gradle.org` 不可达；无 Godot 导出模板（无 `godot-lib.aar`）与无 Maven 代理。所需步骤：装 Gradle 8.13+（或镜像）、准备 JDK 17–21、把 `godot-lib.aar` 放入 `android/usum-importer/libs/`（或改用 Maven `org.godotengine:godot`），`gradle :usum-importer:assembleDebug` |
| APK 导出 | **未测**：无导出模板（Install Android Build Template 不可用） |
| 真机/模拟器验证 | **未测**：无设备、未启动模拟器（按要求未启动） |
| 缓存写入/清理（Android 运行时） | **逻辑已实现，未在 Android 上验证**：仅 JVM 测试（`cacheUsage`/`clearCache` 范围、meta 不覆盖）与代码审查；SAF `FileChannel` 的 `position()`/大偏移读、`OS.get_user_data_dir()` 作为 `userDataDir` 传给 Java 的可行性待真机确认 |
| 与真实 `GodotPlugin` 的签名核对 | **未做**：`onMainActivityResult(int,int,Intent)`、`getActivity()/getGodot()`、`GodotPlugin` 构造器按文档与 stub 编写；首次对真实 `godot-lib.aar` 编译时可能需要微调（预期风险点：构造器 `GodotPlugin(Godot)`、`onMainActivityResult` 的可用性/签名） |
| `.gitignore` 报告 | `.gitignore` 第 3 行 `/android/` **忽略整个 `android/` 目录** → `git status` 看不到 `android/**`（`git check-ignore -v` 证实）。未修改 `.gitignore`（在禁改范围）。`gdscript/android/` 与 `docs/usum/qa/g2-android.md` 未被忽略（`git status` 显示 `?? gdscript/android/`；本文件新增后同样未跟踪）。要入库需 `git add -f android/` 或把 `.gitignore` 的 `/android/` 改成更窄规则（如仅忽略 `android/build/`、`android/.gradle/`、`android/local.properties`）——留给 lead 决定 |

## 7. 下一步所需环境清单

1. **Gradle**：Gradle 8.13+（AGP 8.11.1 的最低要求）或可用的国内镜像分发包（如腾讯云/阿里云 gradle 镜像）；
   `gradle-wrapper.properties` 里可指镜像。JDK 17–21（Gradle 自身；`gradle.properties` 里 `org.gradle.java.home` 指过去）。
2. **Godot 4.8 Android 导出模板**（`android_source.zip` / `godot-lib.*.aar`，或联网用 Maven Central
   `org.godotengine:godot:<version>.stable`）——用来 (a) 提供 `godot-lib.aar` 做真实编译，(b) 核对 `GodotPlugin` 签名，
   (c) 编辑器里 Install Android Build Template 与导出 APK。
3. **Android 设备或 AVD**（`emulator` 与 `system-images` 本机已有镜像，但按要求未启动）——用于验证 SAF 选择器、
   `takePersistableUriPermission`、3.4 GiB CCI 的 `FileChannel` 读、进度轮询、cacheUsage/clearCache。
4. 真实 USUM CCI（用户自备、不入库）用于真机端到端；JVM 测试已用合成 CCI 覆盖逻辑。
5. 可选：在 Godot 工程里建立 `addons/usum_importer/` 并复制 `android/plugin-addon/*` + AAR（README §2.1）。

## 8. 偏差与说明

- **stub 目录**：要求写的是 `src/compileStub/java/org/godotengine/godot/GodotPlugin.java`（+ UsedByGodot.java）；
  按 Godot 真实包结构放成了 `org/godotengine/godot/plugin/GodotPlugin.java`、`…/plugin/UsedByGodot.java`，并补了一个
  `org/godotengine/godot/Godot.java`（`GodotPlugin.getGodot()` 返回类型所需），共 3 个文件。均注释了
  "COMPILE STUB — not shipped"。
- **额外文件**：`android/plugin-addon/{plugin.cfg,export_plugin.gd}`（v2 插件必需的 EditorExportPlugin addon 模板；
  按硬约束未放到 `addons/usum_importer/`，由 README 说明复制）、`gdscript/android/usum_android_bridge_selftest.gd`
  （桌面自测）、`android/usum-importer/libs/README.md`、`src/test/java/pokeworld/usum/core/SyntheticCciBridge.java`（测试辅助）。
- **Manifest meta-data**：初版 manifest 只有空 `<application/>`，核对 Godot 文档后补了
  `org.godotengine.plugin.v2.UsumImporter` meta-data（v2 插件被引擎发现的必要条件）。
- **命名**：GDScript 侧必须用 Java 原名（`pickCci` 等）；桥内用 `plugin.call("pickCci")` 等，注释已改正。
- **`compile-check.ps1` 编码**：Windows PowerShell 5.1 读取无 BOM UTF-8 脚本会把中文注释/字符串读乱，脚本保存为
  **UTF-8 带 BOM**（仅该脚本；其余文件无 BOM）。
- **`android/build/`**：编译检查产物在该目录，已被 `.gitignore` 的 `/android/` 覆盖；`compile-check.ps1` 每次重建
  `android/build/compile-check`。
- **import 进度号**：`percent` 在 running 阶段上限 99.0，done 时为 100.0；`startImport` 在主线程同步把状态置 running
  （若参数非法则同步置 failed），避免 GDScript 首次轮询读到旧的 idle。
