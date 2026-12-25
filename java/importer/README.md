# importer-java — USUM CCI → PokeWorld 缓存导入器（G1）

输入：用户本机已解密的 USUM CCI（只读，绝不入库）；输出：`user://usum/` 下的缓存（见 ADR-003 与规划 §4.5/§5.2）。
本目录当前状态：**G1-1 导入器核心已完成**（NCSD/NCCH/RomFS/GARC/LZ11 + CLI + 最小 manifest + 测试），真实 CCI 实测见 `docs/usum/qa/g1-importer.md`。G2（android 缓存、`user://usum/` 全量映射）与 World-Convert 的 `convert/` 包不在 G1-1 范围内。

## 目录

```
importer-java/
  build.ps1                                   # 构建 / 测试 / CLI 统一入口（无 Gradle）
  usum-core/src/main/java/pokeworld/usum/core/  # 容器 / 压缩 / GARC / RomFS / 盘点 / manifest（G1-1）
  usum-core/src/main/java/pokeworld/usum/convert/  # BG/BCH→glTF 转换（World-Convert 并行开发，本包不触碰）
  usum-core/src/test/java/pokeworld/usum/core/  # 自研断言 runner + 合成字节单测 + 真实 CCI 集成测试
  cli/src/main/java/pokeworld/usum/cli/Main.java # 命令行入口
  android/                                    # G2（AAR + SAF）
  out/                                        # gitignored（.gitignore 的 out/ 规则覆盖）
```

## 环境约束

- 本机**无 Gradle** 且 `services.gradle.org` 不可达 → 不依赖 Gradle。
- 使用 JBR（JDK 25）编译，`--release 17` 锁定源码级别：`D:\DevTool\Android\Android Studio\jbr\bin\javac.exe` / `java.exe`（可用 `-JavaHome` 覆盖）。
- 零第三方运行时依赖（纯 JDK 17 标准库；JSON 解析器为自写小实现，仅用于测试/`cache-info`）。
- `build.ps1` 为 **UTF-8 with BOM** 编码（Windows PowerShell 5.1 才能正确读取中文提示），用 PowerShell 5.1 运行最稳妥：
  `powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Task …`（pwsh 7 下也可运行）。
- 变量大小写不敏感：脚本内部产物目录叫 `$outRoot`，不要改回 `$outDir`（会覆盖参数 `$OutDir`）。

## build.ps1 用法

```powershell
cd D:\Code\pokeworld\importer-java

# 编译 core + cli（只显式编译 core 包与 cli，不会误编 convert/）
.\build.ps1 -Task build

# 合成字节单测（不依赖 CCI；集成测试打印 SKIP）
.\build.ps1 -Task test

# 追加真实 CCI 集成测试（环境变量或 -Cci）
$env:POKEWORLD_USUM_CCI = 'D:\Pokemon.onl\精灵宝可梦：究极之日.cci'
.\build.ps1 -Task test

# inventory：打印盘点并写 JSON（默认 out/inventory.json）
.\build.ps1 -Task inventory -Cci '<cci>' -JsonOut "$env:TEMP\g1-inventory.json"

# extract：GARC 摘要 / 条目表 / 条目解出 / 非 GARC 文件原样写出
.\build.ps1 -Task extract -Cci '<cci>' -Path 'a/0/8/6'
.\build.ps1 -Task extract -Cci '<cci>' -Path 'a/0/8/6' -List -Limit 6
.\build.ps1 -Task extract -Cci '<cci>' -Path 'a/0/8/6' -Entry 1 -Sub 0 -OutFile "$env:TEMP\g1-entry1.bin"
.\build.ps1 -Task extract -Cci '<cci>' -Path 'a/0/8/6' -Entry 1 -Sub 0 -Stdout > "$env:TEMP\g1-entry1.bin"
.\build.ps1 -Task extract -Cci '<cci>' -Path 'AnaiTest.cro' -OutFile "$env:TEMP\AnaiTest.cro"

# cache：写最小 manifest.json 到 -OutDir（不加 -OutDir 则 out/cache）
.\build.ps1 -Task cache -Cci '<cci>' -OutDir "$env:TEMP\usum-cache-g1" -Sha256
# cache-info：读回并校验目录下的 manifest.json
.\build.ps1 -Task cache-info -OutDir "$env:TEMP\usum-cache-g1"

# 清理编译产物与 out/inventory.json（保留 out/cache 与已提取文件）
.\build.ps1 -Task clean
```

- `-Cci` 缺省读环境变量 `POKEWORLD_USUM_CCI`。CCI 路径只读；**不要把 CCI 或解出数据写进仓库**，`-OutFile` / `-OutDir` 请指向 `%TEMP%` 或 `out/`（已 gitignore）。
- `-Task extract` 的 `-Entry` 默认 `-1`（只看摘要）；给 `-Entry <n>` 时 `-Sub` 默认 0；GARC 条目解出必须给 `-OutFile`（或 `-Stdout`）。
- 直接调 Java 亦可：
  `java -cp out/classes pokeworld.usum.cli.Main <子命令> …`，子命令 `inventory | extract | cache | cache-info | help | version`；
  `extract` 选项：`--cci <path> --path <romfs 路径> [--entry <n>] [--sub <n>] [--list] [--limit <n>] [--out <file> | --stdout]`。
- `cache-info` 也接受 `--manifest <manifest.json>`（直接给文件）而非 `--dir`。

## 模块与 API 速查（`pokeworld.usum.core`）

| 类 | 职责 |
| --- | --- |
| `UsumCci` | 打开 CCI：解析 NCSD→NCCH→RomFS；`inventory()`、`extractFile(fe)`、`extractGarcEntry(fe, entry, sub)`、`find(path)`、`listFiles()` |
| `Ncsd` | 0x100 头、分区表 0x120：`partitionOffsets()`、`firstPartitionOffset()`、`mediaUnit()`（×0x200）、`looksLikeNcsd()` |
| `Ncch` | 0x4000 NCCH 头：magic、产品码 0x150（8 字节）、flags 0x188（u64BE，bit 2 = NoCrypto）、RomFS 偏移 0x1B0 / 大小 0x1B8（媒体单元 ×0x200）；加密镜像抛 `EncryptedImageException` |
| `RomFs` | IVFC → Level3 目录/文件表：UTF-16LE 名字、兄弟指针、文件数据偏移；`lookup(path)`、`files()`、`findDir` 等 |
| `Garc` | CRAG 容器：`open(source, offset, size, path)`；版本 u16**大端** @0x0A、byteOrder 0x08（LE 0xFEFF）、FATO/OTAF/BTAF/FIMB；`entries()`、`entry(i)`、`Entry.subFiles()`、`subData(...)` |
| `Lz11` | 0x11 + 3 字节 LE 解压长度；flag 从高位起；三种回溯分支 + 扩展长度字节；越界/截断/非法 par 抛 `Lz11Exception` |
| `Bytes` | 大小端读写、hex、对齐等小工具（`hexU64` 供 titleId 用） |
| `Inventory` | 盘点：产品码 / Title ID / 顶层目录统计 / 文件表 / GARC 表；`toJson()`、`toSummary()` |
| `Manifest` | 最小 `manifest.json`：`manifestVersion=1`、`importerVersion`、`cacheVersion=1`、`productCode`、`titleId`、`source{size, sha256?}`、`importedAt`、`maps[]`；`write(dir, cci)` / `read(dir)` |
| `Json` / `JsonParser` | 自写 JSON 写出/解析（仅测试、`cache-info`、manifest 用） |
| `UsumException` 及子类 | `FormatException`、`EncryptedImageException`、`EntryNotFoundException`、`Lz11Exception`：均为带中文信息的运行时异常 |

### 实测格式要点（以真实 CCI 为准）

- NCCH flags @0x188 是 u64 大端；本 ROM 为 `0x0000000001030004`，bit 2 置位 → NoCrypto，cryptoMethod=0。
- RomFS 偏移 0x641000（相对 NCCH），大小 0xDBB8A000（即 3,686,924,288 字节，等于「分区大小 − 0x641000」）；`data_offset` 0xD420，RomFS 绝对数据基址 `0x64E420`。`Inventory` 记录 `romfsDataBase = ncchOffset + romfsOffset + dataOffset`。
- GARC：`CRAG`，`+0x04` 头长 u32LE，`+0x08` byteOrder（LE 为 `0xFEFF`），`+0x0A` 版本 u16**必为大端**，数据段偏移在 `+0x10`（u32LE）——**FATO 偏移不是固定在 `+0x10` 的**，需按头部与 OTAF/BTAF 长度推导。OTAF 头：`otaf_abs + 0x04`=len、`+0x08`=count，条目 `+0x0C + i*4`（u32LE）→ 条目起始（相对 OTAF 起点）；条目 `+0x08`=子文件数（u32LE），每个子文件 8 字节：`+0` 起始、`+4` 结束（相对 data 段起点）。BTAF 头 `+0x08`=count，条目 `+0x0C + i*4` 为 8 字节记录里的结束偏移（对多子文件条目无意义）。子文件数据若首字节 0x11 即 LZ11 压缩。
- 另：实测 FATO 首地址 = otaf_abs + otaf_len（对齐），多子文件条目 87 个（全 ROM）。这是 `docs/usum/evidence/usum-inventory.json` 里 `nonempty` 与实测不一致的根因：探针脚本读 OTAF 偏移表时用了 BTAF 的基址（详见 QA 文档）。

## 测试

- 自研断言 runner：`TestMain`（`pokeworld.usum.core`），不引 JUnit。`build.ps1 -Task test` 先编译测试，再以 `-cp out/classes;out/test-classes` 运行 `pokeworld.usum.core.TestMain`。
- 合成字节测试（始终运行）：`Lz11Test`、`NcsdNcchTest`、`RomFsTest`、`GarcTest`、`ErrorsTest`、`SyntheticCciTest`（其中含 `Manifest`/JSON 断言）。
  夹具 `SyntheticCci` 用真实容器布局（NCSD/NCCH/RomFS/GARC/LZ11）在内存中拼出完整 CCI，端到端覆盖 open→inventory→extractGarcEntry→manifest。
- 真实 CCI 集成测试（`CciIntegrationTest`）：仅当环境变量 `POKEWORLD_USUM_CCI` 设置且文件存在时执行（否则打印 `SKIP` 并计通过）。断言：747 文件 / 333 GARC（其中 268 可解析 + 65 个 0 字节别名）/ `CTR-P-A2AA` / `00040000001B5000`；`a/0/8/6` 条目 1500、mask 非零 1500、带数据 852、版本 6、子文件原始字节和 = 数据段大小；解出 entry 1 sub 0（LZ11 3584 → 14208 字节）成功；`entry 1500` 抛 `EntryNotFoundException`。
- 历史实测：无 ROM 74 通过 / 0 失败；带 CCI 76 通过 / 0 失败（`docs/usum/qa/g1-importer.md` 有完整数字与命令输出）。

## 安全 / 边界

- 不复制 CCI 进仓库；不写入 CCI；不内置 keys、不实现解密（NoCrypto 未置位直接报错并提示先用用户自己的工具解密）。
- 提取输出仅写用户指定目录 / `user://usum/`；`importer-java/out/` 由根 `.gitignore` 的 `out/` 规则忽略，不修改根 `.gitignore`。
- 不做全量 3.4 GiB 提取：按需条目（`a/0/8/6` 地图、`a/0/9/4` 模型等）。
