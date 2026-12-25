package pokeworld.usum.core;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;

import static pokeworld.usum.core.TestRunner.assertEquals;
import static pokeworld.usum.core.TestRunner.assertTrue;
import static pokeworld.usum.core.TestRunner.assertFalse;
import static pokeworld.usum.core.TestRunner.assertThrows;
import static pokeworld.usum.core.TestRunner.assertContains;

/**
 * 真实 CCI 集成测试：仅在环境变量 POKEWORLD_USUM_CCI 设置时执行；否则打印 SKIP。
 * 期望值来自 docs/usum/evidence/usum-inventory.json 与 plan-A 的实测数据。
 */
final class CciIntegrationTest {
    private CciIntegrationTest() {
    }

    static final long EXPECTED_SIZE = 3695591424L;
    static final String EXPECTED_PRODUCT_CODE = "CTR-P-A2AA";
    static final String EXPECTED_TITLE_ID = "00040000001B5000";
    static final int EXPECTED_FILES = 747;
    static final int EXPECTED_GARCS = 333;
    static final String PROBE_GARC = "a/0/8/6";

    static void run(TestRunner r) {
        System.out.println("[CciIntegrationTest]");
        String env = System.getenv("POKEWORLD_USUM_CCI");
        if (env == null || env.trim().isEmpty()) {
            System.out.println("  SKIP  未设置环境变量 POKEWORLD_USUM_CCI，跳过真实 CCI 集成测试");
            return;
        }
        Path cciPath = Path.of(env.trim());
        if (!Files.isRegularFile(cciPath)) {
            r.test("真实 CCI：环境变量 POKEWORLD_USUM_CCI 指向的文件不存在", () -> {
                throw new AssertionError("POKEWORLD_USUM_CCI=" + cciPath + " 不是存在的普通文件");
            });
            return;
        }

        r.test("真实 CCI：头字段与盘点数字（747 文件 / 333 GARC / 产品码 / Title ID）", () -> {
            long t0 = System.nanoTime();
            try (UsumCci cci = UsumCci.open(cciPath)) {
                long tOpen = System.nanoTime();
                assertEquals(EXPECTED_SIZE, cci.size(), "CCI 字节数");
                assertEquals(EXPECTED_PRODUCT_CODE, cci.ncch().productCode(), "产品码");
                assertEquals(EXPECTED_TITLE_ID, cci.ncch().titleId(), "Title ID");
                assertTrue(cci.ncch().noCrypto(), "NoCrypto 置位");
                assertEquals(0x641000L, cci.romfs().romfsOffset(), "RomFS 绝对偏移");
                assertEquals(0x64E420L, cci.romfs().fileDataBase(), "文件数据基址");
                Inventory inv = cci.inventory();
                long tInv = System.nanoTime();
                assertEquals(EXPECTED_FILES, inv.fileCount, "RomFS 文件数");
                assertEquals(EXPECTED_GARCS, inv.garcCount, "GARC 数");
                System.out.println("  真实 CCI：size=" + inv.cciSize + " productCode=" + inv.productCode + " titleId=" + inv.titleId
                        + " ncchFlags=" + inv.ncchFlags);
                System.out.println("  真实 CCI：romfsOffset=0x" + Long.toHexString(inv.romfsOffset)
                        + " romfsDataOffset=0x" + Long.toHexString(inv.romfsDataOffset)
                        + " romfsDataBase=0x" + Long.toHexString(inv.romfsDataBase)
                        + " fileBytes=" + inv.fileBytes);
                System.out.println("  真实 CCI：files=" + inv.fileCount + " garcs=" + inv.garcCount
                        + " garcEntries=" + inv.garcEntryTotal + " garcNonEmpty=" + inv.garcNonEmptyTotal
                        + " garcMultiSub=" + inv.garcMultiSubTotal);
                for (Inventory.TopDir td : inv.topDirs) {
                    System.out.println("    topDir[" + (td.name.isEmpty() ? "(root)" : td.name) + "] files=" + td.files
                            + " bytes=" + td.bytes);
                }
                System.out.println("  耗时：open=" + (tOpen - t0) / 1_000_000 + " ms，inventory=" + (tInv - tOpen) / 1_000_000 + " ms");
                assertEquals(268, inv.garcs.size(), "可按容器解析的 GARC 数（RomFS 大小 ≥ 0x24）");
                assertEquals(65, inv.garcAliasPaths.size(), "0 字节 GARC 别名条目数（与 evidence 的 333 = 268 + 65 口径一致）");
                assertEquals(inv.garcs.size() + inv.garcAliasPaths.size(), inv.garcCount, "GARC 数 = 可解析 + 别名");
                assertTrue(inv.fileCount > 0 && inv.garcCount > 0, "盘点结果非空");
                assertTrue(inv.romfsDataBase == 0x64E420L, "文件基址 = 0x641000 + 0xD420");

                // JSON 可解析
                @SuppressWarnings("unchecked")
                Map<String, Object> parsed = (Map<String, Object>) JsonParser.parse(inv.toJson());
                assertEquals((long) EXPECTED_FILES, parsed.get("file_count"), "JSON file_count");
            }
        });

        r.test("真实 CCI：a/0/8/6 的 GARC 条目解出并 LZ11 解压成功", () -> {
            try (UsumCci cci = UsumCci.open(cciPath)) {
                RomFs.FileEntry fe = cci.romfs().file(PROBE_GARC);
                if (fe == null) {
                    for (RomFs.FileEntry e : cci.romfs().files().values()) {
                        if (e.path().startsWith(PROBE_GARC + "/")) {
                            fe = e;
                            break;
                        }
                    }
                }
                assertTrue(fe != null, "找到 RomFS 路径 " + PROBE_GARC);
                assertTrue(cci.isGarc(fe), PROBE_GARC + " 以 CRAG 开头");
                Garc g = cci.openGarc(fe);
                System.out.println("  真实 CCI：" + fe.path() + " GARC version=" + g.version()
                        + " entries=" + g.entryCount() + " maskNonZero=" + g.nonEmptyEntryCount()
                        + " dataEntries=" + g.dataEntryCount()
                        + " multiSub=" + g.multiSubFileEntryCount() + " dataOffset=0x" + Long.toHexString(g.dataOffset())
                        + " size=" + g.containerSize() + " dataSize=" + g.dataSize()
                        + " totalRawBytes=" + g.totalRawBytes());
                // 期望值来自真实 ROM 实测（见 docs/usum/qa/g1-importer.md）：
                // 1500 条目全部 mask=1；其中 852 条带数据（全部为 LZ11），648 条为 0 长度占位；子文件区间之和恰等于数据段大小
                assertEquals(1500, g.entryCount(), "a/0/8/6 条目数（含空）");
                assertEquals(1500, g.nonEmptyEntryCount(), "a/0/8/6 mask 非零条目数");
                assertEquals(852, g.dataEntryCount(), "a/0/8/6 带数据条目数");
                assertEquals(g.dataSize(), g.totalRawBytes(), "子文件原始字节之和 = 数据段大小");
                assertEquals(6, g.version(), "a/0/8/6 版本（CRAG v6）");

                int foundEntry = -1;
                int foundSub = -1;
                Garc.Extraction found = null;
                int scanned = 0;
                for (Garc.Entry e : g.entries()) {
                    for (Garc.SubFile s : e.subFiles()) {
                        scanned++;
                        if (g.kind(e.index(), s.index()) == Garc.KIND_LZ11) {
                            Garc.Extraction ex = cci.extractGarcEntry(fe, e.index(), s.index());
                            if (ex.lz11 && ex.data.length > 0) {
                                foundEntry = e.index();
                                foundSub = s.index();
                                found = ex;
                                break;
                            }
                        }
                    }
                    if (found != null) {
                        break;
                    }
                }
                assertTrue(found != null, "至少存在一个可解出的 LZ11 子文件（扫描子文件数 " + scanned + "）");
                assertTrue(found.lz11, "确实经 LZ11 解压");
                assertTrue(found.data.length > 0, "解压结果非空");
                assertEquals(g.decompressedSizeHint(foundEntry, foundSub), found.data.length, "解压长度与 LZ11 声明长度一致");
                System.out.println("  真实 CCI：解出 " + fe.path() + " entry=" + foundEntry + " sub=" + foundSub
                        + " rawSize=" + found.rawSize + " -> lz11 decompressed=" + found.data.length
                        + " 字节，前 16 字节=" + Bytes.hex(found.data, 0, Math.min(16, found.data.length)));

                // 越界条目应报错
                EntryNotFoundException e = assertThrows(EntryNotFoundException.class,
                        () -> g.entry(1500), "条目 1500 越界");
                assertContains(e.getMessage(), "1500", "错误信息含越界索引");
                assertFalse(g.entries().isEmpty(), "条目列表非空");
            }
        });
    }
}
