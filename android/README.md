# PokeWorld · USUM 导入层 Android 插件（`usum-importer`）

Godot 4.2+ **Android library 插件（v2）**：用 SAF（系统文件选择器）让玩家选入 USUM 的 CCI（`.3ds`/`.cci`），
在后台线程**流式**校验并解析（不把 3.4 GiB 的整文件读进内存），把 `manifest.json` / `inventory.json` /
`maps/<mapId>/meta.json` 占位写入 `<userDataDir>/usum/`，并把进度暴露给 GDScript。

> 状态：源码完成，**纯 JDK 编译检查 + JVM 单元测试已通过**；因本机没有 gradle、`services.gradle.org` 不可达、
> 没有 Godot 导出模板（`godot-lib.aar`），**AAR / Gradle 构建、APK 导出、真机/模拟器运行均未执行**。
> 详细证据见 [`docs/usum/qa/g2-android.md`](../docs/usum/qa/g2-android.md)。

---

## 1. 目录结构

```
android/
├─ settings.gradle.kts              # 根工程：include(":usum-importer")
├─ build.gradle.kts                 # AGP 插件声明（com.android.library 8.11.1）
├─ gradle.properties                # JVM 参数；可在此写 org.gradle.java.home
├─ compile-check.ps1                # 本机离线编译检查 + JVM 单元测试（javac 直调，不走 gradle）
├─ plugin-addon/                    # Godot 侧的 addon 模板（复制到 res://addons/usum_importer/）
│  ├─ plugin.cfg
│  └─ export_plugin.gd              # @tool EditorPlugin，向 Android 导出提供 AAR 路径
└─ usum-importer/                   # 库模块
   ├─ build.gradle.kts
   ├─ libs/README.md                # 说明 godot-lib.aar 放哪（不提交二进制）
   └─ src/
      ├─ main/AndroidManifest.xml   # v2 插件 meta-data（org.godotengine.plugin.v2.UsumImporter）
      ├─ main/java/pokeworld/android/usum/
      │  ├─ UsumImporterPlugin.java  # GodotPlugin 子类，@UsedByGodot 方法（依赖 android.jar + godot-lib）
      │  ├─ UsumImportJob.java       # 纯 Java 流式导入任务（只依赖 java.* 与 usum-core）
      │  └─ SafUriStreams.java       # content:// uri → FileChannel 的小工具（android.jar）
      ├─ compileStub/java/org/godotengine/godot/…   # 仅 javac 编译检查用的 STUB，不参与真实构建
      └─ test/java/…                 # JVM 单元测试（UsumImportJobTest + SyntheticCciBridge）
```

模块 `build.gradle.kts` 通过 `sourceSets.main.java.srcDirs += rootProject.file("../java/importer/usum-core/src/main/java")`
把既有纯 Java 导入核心（`pokeworld.usum.core`，**只读复用，不复制不放 `android/` 内**）一起编进 AAR。

## 2. 与 Godot 的对接方式

Godot 4.2+ 的 Android 插件 v2 不再使用 `gdap`，而是 **Android 库（AAR）+ EditorExportPlugin addon**：

| 项 | 值 |
|---|---|
| AAR 清单 meta-data | `android:name="org.godotengine.plugin.v2.UsumImporter"` / `android:value="pokeworld.android.usum.UsumImporterPlugin"` |
| 插件入口类 | `pokeworld.android.usum.UsumImporterPlugin extends GodotPlugin` |
| `getPluginName()` | `"UsumImporter"` |
| GDScript 单例名 | **`UsumImporter`**（`Engine.has_singleton("UsumImporter")` → `Engine.get_singleton("UsumImporter")`） |
| GDScript 包装类 | `gdscript/android/usum_android_bridge.gd`（`class_name UsumAndroidBridge`） |
| 权限 | 无（完全走 SAF `ACTION_OPEN_DOCUMENT` + `takePersistableUriPermission`） |

### 2.1 安装（构建出 AAR 之后）

1. 构建得到 `usum-importer-debug.aar` / `usum-importer-release.aar`（见 §3）。
2. 在 Godot 工程里建立 `res://addons/usum_importer/`，**复制**以下文件：
   ```
   addons/usum_importer/plugin.cfg                     ← 来自 android/plugin-addon/plugin.cfg
   addons/usum_importer/export_plugin.gd               ← 来自 android/plugin-addon/export_plugin.gd
   addons/usum_importer/bin/usum-importer-debug.aar
   addons/usum_importer/bin/usum-importer-release.aar
   ```
3. 编辑器 → 项目 → 项目设置 → **插件**：启用 `UsumImporter`（`plugin.cfg` 的 `script="export_plugin.gd"`）。
   启用后编辑器会注册 `AndroidExportPlugin`，导出 Android 时 `_get_android_libraries()` 返回
   `["usum_importer/bin/usum-importer-debug.aar"]` 或 `["usum_importer/bin/usum-importer-release.aar"]`
   （路径相对 `addons/` 目录，按 Godot 文档约定）。
4. 编辑器 → 项目 → **Install Android Build Template…**（需要导出模板）。
5. 导出预设 → Android：`Gradle Build` → **Use Gradle Build = true**。
   v2 插件依赖 Gradle 构建；`android/plugin-addon/export_plugin.gd` 只负责把 AAR 登记给导出流程。

> 注意：`android/plugin-addon/` 里的两个文件是**模板**，不直接位于 `res://` 下（本仓库根目录不是 Godot 的
> `res://addons`），需要按上面第 2 步复制，或后续由脚本/CI 拷贝。

### 2.2 Java ↔ GDScript 名称对照

Godot 4.x **不做** snake_case ↔ camelCase 转换：`@UsedByGodot` 方法在 GDScript 侧必须**逐字**使用 Java 原名。
`UsumAndroidBridge` 内部用 `plugin.call("pickCci")` 等原名调用，对外再包装成 snake_case：

| Java（`@UsedByGodot`） | UsumAndroidBridge | 说明 |
|---|---|---|
| `String getPluginName()` | —（单例名 `UsumImporter`） | GodotPlugin 约定 |
| `String pickCci()` | `pick_cci() -> String` | 拉起系统文件选择器；返回 `"launching"` / `"error:…"` / `"unavailable"` |
| `String getPickedUri()` | `poll_picked_uri() -> String` | 每次只消费一次；未选到返回 `""` |
| `void startImport(String uriString, String userDataDir, String mapId)` | `start_import(uri, user_data_dir, map_id := "imported_map")` | 立刻进入 running，再起后台线程 |
| `void cancelImport()` | `cancel_import()` | 置取消标志，线程在下一个分块处退出 |
| `String getImportState()` | `get_import_state() -> Dictionary` | JSON：`{state, processed, total, percent, phase, message, errCode}`，state ∈ `idle|running|done|failed|cancelled` |
| `String cacheUsage(String userDataDir)` | `cache_usage(user_data_dir) -> Dictionary` | JSON：`{exists, path, files, bytes, maps, error?}` |
| `void clearCache(String userDataDir)` | `clear_cache(user_data_dir)` | 只删 `<userDataDir>/usum`，不碰其他目录；完成后发 `cache_cleared(ok)` |

GDScript 信号：`picked(uri)`、`import_progress(state: Dictionary)`、`import_finished(ok: bool, state: Dictionary)`、
`cache_cleared(ok: bool)`。桌面端（非 Android 或插件未加载）`is_available() == false`，所有方法安全 no-op，
`get_import_state()` 返回 `{"state":"unavailable", …}`。

### 2.3 GodotPlugin 生命周期/回传方法的不确定点

- `onMainActivityResult(int requestCode, int resultCode, Intent data)`：按 Godot 4.x 的 `GodotPlugin` 约定实现，
  用 `requestCode == 0x5A11` 匹配自己的 `pickCci()`。**尚未在真实 godot-lib 上编译验证**（本机无 `godot-lib.aar`；
  编译检查用的是 `src/compileStub` 里的最小 stub，stub 的签名是照着 `onMainActivityResult(int,int,Intent)`
  写的）。若所用 Godot 版本的 `GodotPlugin` 回传方法名/签名不同，GD 侧需要同步调整这一处与 stub。
- `onGodotSetupCompleted()` / `onGodotMainLoopStarted()`：**未重写**——本插件不依赖引擎启动时机（SAF 结果与
  导入线程都在 Activity 回调/显式调用时驱动），因此省略；若未来需要在引擎就绪时预取路径再补。
- `getPluginName()` 覆盖为 `UsumImporter`。
- `onMainActivityResult` 里对 `takePersistableUriPermission` 做 best-effort（`SecurityException` 时静默忽略），
  只读授权；导入完成后释放 uri 引用，不留大缓冲。

## 3. 构建步骤（需要 gradle + godot-lib 的环境）

本机没有这些，步骤是按 Godot 文档与本仓库的 `build.gradle.kts` 写出的**待执行**流程：

1. 环境：Gradle 8.13+（AGP 8.11.1 要求）、JDK 17–21（Gradle 自身；本机 JBR 是 25，用 `org.gradle.java.home`
   指到 JDK 17/21，或在支持 JDK 25 的 Gradle 上跑）、Android SDK Platform 36（已有）。
2. 把 Godot Android 库放到模块 libs 目录，**二选一**（都在 `usum-importer/build.gradle.kts` 里有注释示例）：
   - `libs/godot-lib.aar`：从 Godot 导出模板（`android_source.zip` 的 libs，或 Godot 下载页的
     `godot-lib.<version>.<status>.aar`，4.8）拷贝到 `android/usum-importer/libs/godot-lib.aar`；
   - 或在有网环境把依赖换成 Maven Central 的 `compileOnly("org.godotengine:godot:<version>.stable")`。
3. 构建：
   ```pwsh
   cd android
   gradle :usum-importer:assembleDebug        # 或 assembleRelease
   ```
   产物：`usum-importer/build/outputs/aar/usum-importer-debug.aar`（release 同名 `-release.aar`）。
4. 按 §2.1 复制到 `addons/usum_importer/` 并启用。

> `libs/godot-lib.aar`、`.jar`、`.aar` 一律**不提交**（见 `libs/README.md`）。
> `src/compileStub/` **不参与** Gradle 构建（`build.gradle.kts` 的 `srcDirs` 只加 `src/main/java` 与 usum-core），
> 只给 `compile-check.ps1` 做 javac 类型检查用。

## 4. 离线编译检查与单元测试（本机已执行）

```pwsh
powershell.exe -NoProfile -ExecutionPolicy Bypass -File D:\Code\pokeworld\android\compile-check.ps1
```

- 用 `D:\DevTool\Android\Android Studio\jbr\bin\javac.exe`（OpenJDK 25.0.4.1）依次编译：
  `usum-core`（19 个源文件）→ `compileStub`（3）→ 插件 3 个源文件（`-classpath android-36\android.jar` + stub + core）
  → 测试（6 个源文件）；产物在 `android/build/compile-check/`（被根 `.gitignore` 的 `build/` 规则忽略）。
- 然后 `java -cp … pokeworld.android.usum.UsumImportJobTest` 跑 JVM 单元测试（10 项）：垃圾字节/空文件 → `NOT_A_CCI`、
  加密 CCI → `ENCRYPTED_CCI` + 固定中文消息、合成完整 CCI 的端到端导入与 `inventory.json` 一致性、已存在的转换器
  `meta.json` 不被覆盖、占位 meta 与 mapId 清洗、哈希阶段取消后不留缓存、32 MiB 流式分块（单调进度、单次读请求 ≤ 1 MiB）、
  不可读通道的 `IO_ERROR`、`cacheUsage`/`clearCache` 范围。
- 最近一次输出：`[test] RESULT passed=10 failed=0`，`COMPILE-CHECK PASSED`，exit 0。

## 5. 本机未能验证 / 已知限制

| 项 | 状态 |
|---|---|
| 源码（Java 3 文件 + stub + 测试；GDScript 桥 + 自测；addon 模板） | 完成 |
| javac 编译检查（android-36 android.jar + stub） | 通过（stub 非真实 godot-lib） |
| JVM 单元测试（流式/错误码/清单/cache 清理） | 10/10 通过 |
| GDScript 校验（`godot_validate_script`） | `usum_android_bridge.gd`、`export_plugin.gd` valid |
| GDScript 桥桌面自测（16 项） | 通过 |
| Gradle/AAR 构建 | **未执行**：无 gradle、`services.gradle.org` 不可达、无 godot-lib |
| APK 导出 | **未测**：无导出模板 |
| 真机/模拟器 | **未测**：无设备/未启动模拟器 |
| 与真实 `GodotPlugin` 源码的签名核对 | **未做**：本机无 godot-lib；`onMainActivityResult` 等按文档约定实现 |
| 缓存写入/清理的 Android 运行时行为 | 逻辑已实现并经 JVM 测试（普通文件路径），**未在 Android 上验证**（`userDataDir` 是否应传 `OS.get_user_data_dir()`、SAF `FileChannel` 的 seek/position 能力） |

## 6. 它写什么、不写什么

- 本 AAR 写入 `<userDataDir>/usum/`：`manifest.json`（productCode、titleId、文件大小、sha256、importedAt、importer 版本、
  source=cci、maps 列表）、`inventory.json`（usum-core `Inventory` 的结果）、`maps/<mapId>/meta.json`（**仅当不存在时**
  写占位，不覆盖转换器输出）。
- **不写**：`scene.glb`、`textures/`、`collision.json`、`walkable.json`——这些是 PC 端 python 转换器的产物；
  占位 `meta.json` 里明确标注 `"placeholder": true`，提醒仍需跑 PC 转换器。
