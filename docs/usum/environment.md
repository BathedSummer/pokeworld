# USUM 环境基线（本机 · 2026-12-25）

> 目的：G0-3 的「环境与构建矩阵确认」。本文件记录实测事实、缺口与处置，G1 开工前按「缺口」列补齐或走替代方案。
> 本机为 Windows 11 Pro（工作目录 `D:\Code\pokeworld`，Godot 工程根 = 仓库根）。

## 已确认

| 项目 | 现状 |
|---|---|
| Godot | `D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`，Godot **4.8.stable.official.6b1d9928d**；渲染 Mobile，Windows D3D12，物理 Jolt |
| Godot 插件 | `addons/godot_ai`（Godot AI **4.6.2**，AI-MCP 插件；autoload `_mcp_game_helper`）；不动 |
| Godot 启动通道 | **必须**通过会话的 `godot_*` 工具（`godot_run_project` / `godot_run_headless`）。shell 直接 `godot --headless` 会因 user:// 写入被沙箱拦截 → signal 11 |
| Git | git 2.56.1.windows.2（`C:\Users\1\.local\bin\git.exe`）；仓库本地 identity `BathedSummer <BathedSummer@users.noreply.github.com>` |
| GitHub | 账号 `BathedSummer`；目标仓库 `pokeworld` **尚未创建**；当前连接 token 对 `POST /user/repos` 返回 403（无权建仓）→ 推送需用户先建空仓 |
| Java（JBR） | PATH 无 `java`/`javac`；Android Studio 自带 **JBR 25.0.4.1**：`D:\DevTool\Android\Android Studio\jbr\bin\{java.exe,javac.exe}`；`javac 25.0.4.1` 可 `--release 17` |
| Android SDK | `D:\DevTool\Android\Sdk`；platforms **android-36 / android-37.2**；build-tools **36.0.0 / 37.0.0**；platform-tools **37.0.3**（`adb` 可用）；NDK **30.0.16248370**；CMake **3.31.6** |
| Android Studio | 2026.2.3.7（`D:\DevTool\Android\Android Studio`） |
| Android 设备/模拟器 | **无**：`adb devices` 无设备；无 AVD（`C:\Users\1\.android\avd` 不存在） |
| Node.js | **v26.15.1**（nvm 管理：`C:\Users\1\AppData\Local\Author Software\nvm\.nodejs\node.exe`）；npm 11.21.3 |
| Python | 无可用解释器（`python` 是 Windows Store 别名）；可用 `uv`（`C:\Users\1\.local\bin\uv.exe`）→ `uv run --with pyctr python tools/usum/usum_probe.py ...` |
| 网络 | `repo.maven.apache.org` 200；`github.com` 200；`api.adoptium.net` 200；`registry.npmjs.org` 200；**`services.gradle.org` 连接被关闭** |
| Godot 导出模板 | `C:\Users\1\AppData\Roaming\Godot\export_templates` **为空**（未安装） |
| 本地 ROM | `D:\Pokemon.onl\精灵宝可梦：究极之日.cci`，**3,695,591,424** 字节；产品码 `CTR-P-A2AA`；Title ID `00040000001B5000`；NoCrypto 已置位；RomFS 绝对偏移 `0x641000`，`data_offset=0xD420`，文件基址 `0x64E420`；747 文件 / 333 GARC（CRYAG v6）。**只读，绝不入库** |
| 旧工程归档 | `D:\Code\pokemworld`（无 git，保留作归档）；旧 `.godot` 导入缓存已复制到本工程 `.godot/`（其中 `.godot/` 被 `.gitignore` 忽略） |
| 重复脚手架 | `D:\Code\pokeworld\pokeworld-godot`：Godot 项目管理器生成的空工程（仅 `project.godot` + `addons/godot_ai`，与主工程逐文件一致）；**当前编辑器进程仍打开该路径**；已写入 `.git/info/exclude`，待编辑器关闭后删除 |

## 缺口与处置（G1 前必须决定）

| 缺口 | 影响 | 处置（G0 决定） |
|---|---|---|
| 无 JDK 17/21（仅 JBR 25） | 规划建议 JDK 21 LTS | G1 用 **JBR 25 + `javac --release 17`** 编译（源码级别锁定 17）；`importer-java/README.md` 记录 JDK 路径与校验方式。若后续 Gradle/AGP 需要可另装 Temurin 21（`api.adoptium.net` 可达） |
| 无 Gradle；`services.gradle.org` 不可达 | wrapper 不能直接下载 | G1 **不依赖 Gradle**：导入器用 `javac`/`java` + `importer-java/build.ps1`（或 `.sh`）脚本，零第三方运行时依赖；测试用自带的极简断言 runner（不引 JUnit 依赖），需要时再引入 JUnit standalone jar（Maven Central 可达）。G2/G3 若需 Gradle，从 GitHub `gradle-distributions` release 或镜像获取 |
| Node 26 非 LTS 20 | Showdown 兼容性未知 | G1 不涉及；G3 先在 Node 26 上做 Showdown Gen7 最小加载实验，若失败用 nvm 切 20 LTS（nvm 已装） |
| 无 Godot Android 导出模板 | G2 无法导出 APK | G1 结束后、G2 前安装与 4.8 匹配的导出模板（或记录阻塞）；G1 不处理 |
| 无 AVD / 真机 | G2 设备验收缺环境 | G2 前建 AVD 或用真机；现在记录为 G2 阻塞 |
| `python` 不可用 | `usum_probe.py` 不能直接跑 | 用 `uv run --with pyctr python ...`；或由 G1 的 Java 工具替代清单统计 |
| 编辑器打开旧脚手架路径 | 主工程改在 `D:\Code\pokeworld` | 用户需关闭旧窗口/新路径打开 `D:\Code\pokeworld`；随后删除 `pokeworld-godot/` |
| GitHub 仓库不存在 + token 403 | 无法推送 | 用户创建空仓库 `BathedSummer/pokeworld` 或补 token 权限；本地提交与 tag 先备好 |

## 复现命令（无副作用）

```powershell
# 版本
& 'D:\DevTool\Android\Android Studio\jbr\bin\javac.exe' -version
node -v; npm -v
git --version

# legacy 测试（在 Godot 侧通过 godot_run_headless 工具执行，勿用 shell 直接跑 godot）
# project_path = D:\Code\pokeworld
#   scene = tests/world_tools_smoke.tscn   → 14/14
#   scene = tests/littleroot_smoke.tscn    → 35/35
#   scene = tests/m1_smoke.tscn            → 48/49（1 项已知失败，见 docs/usum/qa/g0-baseline.md）

# 研究探针（需 pyctr，经 uv 临时环境；输出只写本地、不入库）
uv run --with pyctr python tools/usum/usum_probe.py "D:\Pokemon.onl\精灵宝可梦：究极之日.cci" "$env:TEMP\usum-inventory.json"
```

## 环境变更记录

| 日期 | 变更 |
|---|---|
| 2026-12-25 | 初始记录（G0）；仓库迁移到 `D:\Code\pokeworld`，`.godot` 缓存从 `D:\Code\pokemworld` 复制 |
