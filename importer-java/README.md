# importer-java — USUM CCI → Godot 缓存导入器（G1 起，Importer / World-Convert 主写）

输入：用户本机已解密的 USUM CCI（只读，绝不入库）；输出：`user://usum/` 下的缓存（见 ADR-003 与规划 §4.5/§5.2）。

## G1 目标（Phase 1）

1. **usum-core**（零第三方依赖，Java 17 源码级别）：
   - NCSD 头（`0x100`）、分区表（`0x120`）、NCCH（`0x4000`，产品码 `0x150`、flags `0x188`、NoCrypto 检查、RomFS 定位 `0x1B0`）；
   - RomFS 目录（`data_offset 0xD420`）→ 路径索引（实测 747 文件）；
   - GARC（`CRAG` v6：`+0x04` header_size、`+0x10` data_off、OTAF 条目数、BTAF 索引、LZ11 解压）；
   - LZ11 解码（flag bit 1=压缩 / 0=字面量；三种回溯分支）；
   - 按路径取条目并解压；统计（文件数 / GARC 数 / 解压后字节）。
2. **cli**：
   - `inventory`：对 CCI 统计并输出 JSON（与 `docs/usum/evidence/usum-inventory.json` 对得上：747 文件 / 333 GARC）；
   - `extract <path>`（可选，输出到指定临时目录，**不入库**）；
   - 明确错误信息：非 CCI、NCCH 非法、NoCrypto 未置位（提示「请先自行解密」）、条目不存在。
3. **测试**：
   - 合成字节单测（不依赖 CCI）：LZ11 各分支、NCSD/NCCH 头解析、GARC 表解析、RomFS 目录解析、错误路径；
   - 真实 CCI 集成测试：标记 `requires-local-rom`，默认跳过，设置环境变量 `POKEWORLD_USUM_CCI` 后执行并断言 747 文件 / 333 GARC / 产品码 `CTR-P-A2AA` / Title ID `00040000001B5000`；
4. **缓存写入（G1 最小）**：`manifest.json`（`manifestVersion=1`、`importerVersion`、`cacheVersion=1`、`productCode`、`titleId`、`source{size}`、`importedAt`）。

## 构建（G1 环境约束）

- 本机**无 Gradle** 且 `services.gradle.org` 不可达 → G1 **不依赖 Gradle**。
- 使用 JBR 25 编译、`--release 17` 锁定源码级别：
  `D:\DevTool\Android\Android Studio\jbr\bin\javac.exe` / `java.exe`
- 统一构建脚本：`importer-java/build.ps1`（Compile / Test / Run），产物放 `importer-java/out/`（gitignored）。
- 后续若获得 Gradle，可补 `settings.gradle` 多模块（`usum-core`、`cli`、`android`），源码布局保持兼容。

## 目录约定（G1）

```
importer-java/
  build.ps1
  usum-core/src/main/java/...     # 容器/压缩/GARC/RomFS（Importer）
  usum-core/src/main/java/.../convert/   # BG/BCH→glTF 转换（World-Convert；目录边界先约定后写入）
  usum-core/src/test/java/...     # 合成字节测试 + 真实 CCI 集成测试
  cli/src/main/java/...           # 命令行入口
  android/                        # G2（AAR + SAF）
  out/                            # gitignored
```

## 安全 / 边界

- 不复制 CCI 进仓库；不写入 CCI；不内置 keys、不实现解密。
- 提取输出仅写用户指定目录 / `user://usum/`；`tools/usum/out/` 已 gitignore。
- 不做全量 3.4 GiB 提取：按需条目（`a/0/8/6` 地图、`a/0/9/4` 模型等）。
