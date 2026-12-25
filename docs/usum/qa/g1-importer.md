# G1-1 导入器核心 QA 记录（Importer）

- 日期：2026-12-25（Asia/Shanghai）
- 范围：`importer-java/usum-core/src/main/java/pokeworld/usum/core/`、`importer-java/cli/`、`importer-java/build.ps1`、`importer-java/usum-core/src/test/java/pokeworld/usum/core/`、`importer-java/README.md`
- 环境：Windows；JBR 25（`D:\DevTool\Android\Android Studio\jbr`），`javac --release 17`；无 Gradle、零第三方依赖。
- 真实 ROM：`D:\Pokemon.onl\精灵宝可梦：究极之日.cci`（只读，未复制入库，未改动）。

## 结论

| 检查项 | 结果 |
| --- | --- |
| `build.ps1 -Task build` | 通过（core+cli 20 个源文件，约 1.1 s） |
| `build.ps1 -Task test`（无 ROM） | **74 通过 / 0 失败**，CciIntegrationTest 打印 SKIP |
| `build.ps1 -Task test`（带 `POKEWORLD_USUM_CCI`） | **76 通过 / 0 失败**（74 单测 + 2 集成），约 2.3 s |
| `inventory` | 通过：747 文件 / 333 GARC / 产品码 `CTR-P-A2AA` / Title ID `00040000001B5000` |
| `extract`（GARC 列表、GARC 条目 LZ11、非 GARC 文件） | 通过：`a/0/8/6` entry 1 sub 0 解出 14208 字节；`AnaiTest.cro` 8192 字节 |
| `cache` / `cache-info` | 通过：`manifest.json` 字段完整可读回 |

## 测试明细

`build.ps1 -Task test`（带 CCI）各套件断言数（TEST 行计数）：

| 套件 | 断言数 | 覆盖 |
| --- | ---: | --- |
| Lz11Test | 21 | 字面量、三种分支（8/16 位位移、大长度扩展）、4 字节扩展长度、重叠拷贝、非法/截断/越界输入、`looksCompressed` |
| NcsdNcchTest | 10 | 0x100/0x120 分区表、媒体单元换算、NCCH magic/产品码/flags/NoCrypto 位/加密检测、RomFS 偏移大小 |
| RomFsTest | 13 | 目录树、UTF-16LE 名字、兄弟/文件指针、路径规范化、`lookup`、根目录文件 |
| GarcTest | 15 | CRAG 头（版本 u16 大端、byteOrder）、FATO/OTAF/BTAF、条目表、空条目/多子文件、LZ11 与 RAW 选择、越界 |
| ErrorsTest | 9 | 各种非法输入的可读中文异常、hexU64、对齐等 |
| SyntheticCciTest | 6 | 内存合成完整 CCI：open / inventory / extractGarcEntry / Manifest / NoCrypto 未置位 / 随机数据 |
| CciIntegrationTest | 2 | 真实 CCI 只读集成（仅 `POKEWORLD_USUM_CCI` 设置时运行） |
| 合计 | **76**（74 + 2） | 失败 0 |

无 ROM 运行时的汇总输出：`测试汇总: 通过 74，失败 0`；集成套件行为 `SKIP  未设置环境变量 POKEWORLD_USUM_CCI，跳过真实 CCI 集成测试`（SKIP 计为通过，不执行断言）。

## 真实 CCI 实测（只读）

### inventory 输出（`-Task inventory`）

```
镜像大小: 3695591424 字节
NCCH 偏移: 16384 (0x4000)，分区大小 3693465600 字节
产品码: CTR-P-A2AA
Title ID: 00040000001B5000
NCCH flags: 0000000001030004（NoCrypto=true，cryptoMethod=0）
RomFS 偏移: 6557696 (0x641000)，大小 3686924288 字节
RomFS Level3 偏移: 0x1000，数据偏移 0xd420，数据基址 6612000 (0x64e420)
文件: 747，总字节: 3658060824
GARC: 333（可解析 268，0 字节别名 65；条目合计 77994，mask 非空 77994，有数据 77346，含多个子文件的条目 87）
顶层目录:
  .crr           1 文件           32768 字节
  a            333 文件      2926517716 字节
  data         271 文件       540930440 字节
  m              9 文件       180483260 字节
  (root)       133 文件        10096640 字节
```

- 与 `docs/usum/implementation-plan-A.md` §2：文件数 747、GARC 333 一致；顶层目录大小与规划（2790.9 / 515.9 / 172.1 / 9.6 MiB）一致（a=2926517716→2791.0 MiB、data=540930440→515.9 MiB、m=180483260→172.1 MiB、root=10096640→9.63 MiB；`.crr` 为规划未单列的 32 KiB 小目录）。
- 耗时（冷）：open 4 ms，inventory 184 ms；`-Task inventory` 总耗时 263 ms（含 JVM 启动与写 JSON）。
- `inventory` JSON 顶层键：`tool, importer_version, cci, size, ncch_offset, partition_size, product_code, title_id, ncch_flags, nocrypto, crypto_method, romfs_offset, romfs_size, romfs_level3_offset, romfs_data_offset, romfs_data_base, file_count, file_bytes, garc_count, garc_parsed_count, garc_zero_size_alias_count, garc_entry_total, garc_nonempty_total, garc_data_entry_total, garc_multi_sub_entries, top_dirs, files, garcs, garc_alias_paths`。写到 `%TEMP%\g1-inventory.json`，未入库。

### a/0/8/6 GARC 与解压

```
a/0/8/6: CRAG v6，entries=1500，mask 非零=1500，带数据=852（全部 LZ11），0 长度占位=648，多子文件条目=0
dataOffset=0x7578（30072），containerSize=77505016，dataSize=77474944，sub 原始字节和=77474944（= dataSize，自洽）
entry 0: 0 长度 empty；entry 1: 0..3584 LZ11 → 解压 14208 字节；entry 2: 3584..7168 LZ11 → 13184 字节
解出 a/0/8/6 entry=1 sub=0：raw 3584 → 14208 字节，头 42470800800000008009000080090000
SHA-256(entry1.bin) = E731B49C5DA83266CC1FA01C46620A3723396C7001FF6408F0915CFD2EBBC5A8（写到 %TEMP%\g1-entry1.bin）
```

其他实测：`a/0/1/1` 为 1 条目（raw 32084，GARC size 4808）；`a/0/9/4` 为 10549 条目（10548 LZ11 + 1 RAW），sub 原始字节和 = dataSize = 1334660264。

### extract 其他输出

- `-Task extract -Path 'a/0/8/6' -List -Limit 6`：正常打印条目表（表头 `entry sub start end raw kind decompressed`），耗时 236 ms。
- `-Task extract -Path 'AnaiTest.cro' -OutFile %TEMP%\g1-anaittest.cro`：8192 字节，SHA-256 `B996787F2BF5AB6182CBD0470EA1801D5BF0EE7E15E96B49C5B53A785DC66034`，耗时 205 ms。
- 解出 GARC 条目到 `%TEMP%\g1-entry1.bin`：耗时 194 ms。

### cache / cache-info

`-Task cache -OutDir %TEMP%\usum-cache-g1 -Sha256`（耗时 5102 ms，SHA-256 读完整 3.4 GiB 约 5 s）：

```json
{
  "manifestVersion": 1,
  "importerVersion": "1.0.0",
  "cacheVersion": 1,
  "productCode": "CTR-P-A2AA",
  "titleId": "00040000001B5000",
  "source": {
    "size": 3695591424,
    "sha256": "29b477d346b5f8f67ad50efec5ee811cb3a76bbc00c1d39ae8b339eccb68ad46"
  },
  "importedAt": "2026-12-25T23:02:15+08:00",
  "maps": []
}
```

`cache-info --dir %TEMP%\usum-cache-g1` 读回并校验版本（manifestVersion 1、cacheVersion 1），maps 0 项（G1-1 只写最小 manifest，地图条目由后续阶段填充）。

## 与 evidence / 规划口径的差异（重要）

1. **`evidence/usum-inventory.json` 的 `nonempty` 偏低（1118 vs 实测 1500，a/0/8/6）**：`tools/usum/usum_probe.py` 计算 OTAF 条目偏移表时基址用了 `btaf_abs + 0xC`，正确应为 `otaf_abs + 0xC`（OTAF 与 BTAF 起点不同）；因此该字段不可用作 ground truth。本实现按正确基址解析后：`a/0/8/6` 1500 条目全部 mask 非零，其中 852 条带数据、648 条为 0 长度占位，子文件区间之和**恰等于**数据段大小 77474944（强自洽证据）。`tools/usum/` 与 evidence 文件均未改动。
2. **333 GARC 包含 65 个 0 字节「别名」文件**：RomFS 里 `a/0/0/0` … 等 65 个文件大小为 0，其偏移与某个可解析 GARC 的起点相同（如与 `a/0/1/1` 同为 10129408）；探针读到 CRAG 头也计入。本实现区分 `garc_parsed_count=268` 与 `garc_zero_size_alias_count=65`，合计 `garc_count=333`，与 evidence/规划一致，同时 `garcs[]` 只列可解析的 268 个，别名路径列在 `garc_alias_paths[]`（供后续转换阶段复用，避免重复解析）。
3. **GARC 版本字段字节序**：磁盘 `+0x0A` 为 u16 **大端**（`a/0/1/1` 字节 `00 06` → 6；按小端会读成 0x0600），已修正并以真实数据验证。
4. **条目语义**：`nonEmptyEntryCount()` = mask 非零条目（对齐 evidence 的 `nonempty` 口径）；另提供 `dataEntryCount()` = 至少有子文件 end>start 的条目（全 ROM 77346 / 77994，多子文件条目 87）。

## 遇到的问题与处理

- 环境无 Gradle、`services.gradle.org` 不可达 → 自写 `build.ps1` 直接调用 JBR `javac --release 17` / `java`，编译时显式只列 core 包与 cli 源文件，不触碰并行的 `convert/`。
- `build.ps1` 必须存为 **UTF-8 with BOM**：Windows PowerShell 5.1 读无 BOM 的 UTF-8 脚本会把中文提示当 ANSI 解码并导致语法错误（已把 BOM 写回，`powershell -NoProfile -ExecutionPolicy Bypass -File` 验证通过）。
- PowerShell 变量大小写不敏感：脚本内产物目录最初命名 `$outDir` 覆盖了参数 `$OutDir`，已改名 `$outRoot` 并复测 `cache`/`cache-info` 正确写入 `%TEMP%\usum-cache-g1`。
- 首次集成测试用规划/evidence 的 1118 断言失败，经核对为探针口径 bug（见上），改为实测自洽值 1500/852，并保留 evidence 口径说明。
- 开发中临时探针文件（`out/probe/*.java`）在 gitignored 的 `out/` 下，未入库。

## 未完成 / 后续

- 未在仓库内做 git commit / 分支操作（按约定由 Lead 阶段末统一提交）。
- `manifest.json` 的 `maps[]` 为空（G1-1 只写最小 manifest）；PokeWorld 侧缓存写入（`user://usum/`）与 `convert/` 转换由后续任务/World-Convert 负责。
- `extract` 一次只解出一个 GARC 条目/子文件到单个输出；批量导出/整棵 GARC 解包未做（不在 G1-1 验收范围）。
- 真实 CCI 分支只验证了 `a/0/8/6` 的 LZ11 解压与字段；`a/0/9/4` 等仅验证了条目统计与字节和自洽（全量解压不在本次范围）。
- `has_rom` 类离线 CI：无 ROM 环境只跑 74 项单测，集成测试自动 skip。
