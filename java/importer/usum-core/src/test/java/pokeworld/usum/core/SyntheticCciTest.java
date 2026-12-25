package pokeworld.usum.core;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import static pokeworld.usum.core.TestRunner.assertArrayEquals;
import static pokeworld.usum.core.TestRunner.assertContains;
import static pokeworld.usum.core.TestRunner.assertEquals;
import static pokeworld.usum.core.TestRunner.assertFalse;
import static pokeworld.usum.core.TestRunner.assertThrows;
import static pokeworld.usum.core.TestRunner.assertTrue;

/** 合成完整 CCI（NCSD→NCCH→RomFS→GARC）的端到端测试，不依赖真实 ROM。 */
final class SyntheticCciTest {
    private SyntheticCciTest() {
    }

    static final class Fixture {
        final byte[] garcBytes;
        final RomFsBuilder rb = new RomFsBuilder();
        final byte[] image;
        final String sub0 = "lz11-content";
        final String sub1 = "second-lz11";

        Fixture() {
            garcBytes = GarcBuilder.build(
                    GarcBuilder.entry(TestSupport.bytes(0x11, 0x22, 0x33)),
                    GarcBuilder.entry(TestSupport.ascii("RAW!")),
                    GarcBuilder.entry(TestSupport.lz11Literal(sub0.getBytes(StandardCharsets.US_ASCII)),
                            TestSupport.lz11Literal(sub1.getBytes(StandardCharsets.US_ASCII))));
            rb.root.addFile("example.txt", "hello synthetic".getBytes(StandardCharsets.US_ASCII));
            rb.root.addFile("readme.bin", TestSupport.bytes(1, 2, 3));
            RomFsBuilder.Dir a086 = rb.root.addDir("a").addDir("0").addDir("8").addDir("6");
            a086.addFile("main.garc", garcBytes);
            RomFsBuilder.Dir archive = rb.root.addDir("archive");
            archive.addFile("b.garc", garcBytes);
            archive.addFile("not-a-garc.txt", "plain".getBytes(StandardCharsets.US_ASCII));
            image = SyntheticCci.build(rb);
        }

        private static byte[] concat(byte[] a, byte[] b) {
            return TestSupport.concat(a, b);
        }
    }

    static void run(TestRunner r) {
        System.out.println("[SyntheticCciTest]");

        r.test("端到端：UsumCci.open 解析 NCSD/NCCH/RomFS", () -> {
            Fixture f = new Fixture();
            Path tmp = Files.createTempFile("pokeworld-synth-", ".cci");
            try {
                Files.write(tmp, f.image);
                try (UsumCci cci = UsumCci.open(tmp)) {
                    assertEquals((long) f.image.length, cci.size(), "CCI 大小");
                    assertEquals("CTR-P-TST1", cci.ncch().productCode(), "产品码");
                    assertEquals("00040000001B5000", cci.ncch().titleId(), "Title ID");
                    assertEquals(5, cci.romfs().fileCount(), "RomFS 文件数");
                    assertEquals(SyntheticCci.NCCH_BASE + SyntheticCci.ROMFS_REL, cci.romfs().romfsOffset(), "RomFS 绝对偏移");
                    assertTrue(cci.isGarc(cci.romfs().requireFile("a/0/8/6/main.garc")), "main.garc 是 GARC");
                    assertFalse(cci.isGarc(cci.romfs().requireFile("example.txt")), "example.txt 不是 GARC");
                    assertFalse(cci.isGarc(cci.romfs().requireFile("archive/not-a-garc.txt")), "not-a-garc.txt 不是 GARC");
                }
            } finally {
                Files.deleteIfExists(tmp);
            }
        });

        r.test("inventory：文件数 / GARC 数 / 顶层目录统计 / 文件字节", () -> {
            Fixture f = new Fixture();
            Path tmp = Files.createTempFile("pokeworld-synth-", ".cci");
            try {
                Files.write(tmp, f.image);
                try (UsumCci cci = UsumCci.open(tmp)) {
                    Inventory inv = cci.inventory();
                    assertEquals(5, inv.fileCount, "文件数");
                    assertEquals(2, inv.garcCount, "GARC 数");
                    assertEquals("CTR-P-TST1", inv.productCode, "产品码");
                    assertEquals("00040000001B5000", inv.titleId, "Title ID");
                    assertTrue(inv.noCrypto, "noCrypto");
                    assertEquals(6, inv.garcEntryTotal, "GARC 条目总数（2 × 3）");
                    assertEquals(6, inv.garcNonEmptyTotal, "GARC 非空条目（2 个 GARC × 3 个都有数据）");
                    assertEquals(6, inv.garcDataEntryTotal, "GARC 带数据条目（合成夹具全部有数据）");
                    assertEquals(2, inv.garcMultiSubTotal, "含多个子文件的条目（2 个 GARC × 1：条目 2 有 2 个子文件）");
                    Map<String, Long> top = new HashMap<>();
                    for (Inventory.TopDir td : inv.topDirs) {
                        top.put(td.name, td.files);
                    }
                    assertEquals(2L, (long) top.get("(root)"), "根目录直接文件数");
                    assertEquals(1L, (long) top.get("a"), "a 子树文件数");
                    assertEquals(2L, (long) top.get("archive"), "archive 文件数");
                    assertEquals(3, top.size(), "顶层目录条目数（(root) + a + archive）");
                    long expectBytes = 0;
                    for (RomFs.FileEntry fe : cci.romfs().files().values()) {
                        expectBytes += fe.size();
                    }
                    assertEquals(expectBytes, inv.fileBytes, "所有文件字节数");
                    String json = inv.toJson();
                    Object parsed = JsonParser.parse(json);
                    assertTrue(parsed instanceof Map, "inventory JSON 可解析");
                    String text = inv.toSummaryText();
                    assertContains(text, "CTR-P-TST1", "摘要文本含产品码");
                }
            } finally {
                Files.deleteIfExists(tmp);
            }
        });

        r.test("extractGarcEntry：RAW 子文件与 LZ11 子文件", () -> {
            Fixture f = new Fixture();
            Path tmp = Files.createTempFile("pokeworld-synth-", ".cci");
            try {
                Files.write(tmp, f.image);
                try (UsumCci cci = UsumCci.open(tmp)) {
                    RomFs.FileEntry fe = cci.romfs().requireFile("a/0/8/6/main.garc");
                    Garc.Extraction raw = cci.extractGarcEntry(fe, 0, 0);
                    assertArrayEquals(TestSupport.bytes(0x11, 0x22, 0x33), raw.data, "条目 0 RAW 数据");
                    assertFalse(raw.lz11, "条目 0 非 LZ11");
                    Garc.Extraction lz0 = cci.extractGarcEntry(fe, 2, 0);
                    assertEquals(f.sub0, new String(lz0.data, StandardCharsets.US_ASCII), "条目 2 子文件 0 LZ11 解压");
                    assertTrue(lz0.lz11, "条目 2 子文件 0 识别为 LZ11");
                    Garc.Extraction lz1 = cci.extractGarcEntry(fe, 2, 1);
                    assertEquals(f.sub1, new String(lz1.data, StandardCharsets.US_ASCII), "条目 2 子文件 1 LZ11 解压");
                    EntryNotFoundException e = assertThrows(EntryNotFoundException.class,
                            () -> cci.extractGarcEntry(fe, 99, 0), "条目索引越界");
                    assertContains(e.getMessage(), "条目", "错误信息");
                    FormatException e2 = assertThrows(FormatException.class,
                            () -> cci.extractGarcEntry(cci.romfs().requireFile("example.txt"), 0, 0), "非 GARC 文件");
                    assertContains(e2.getMessage(), "GARC", "错误信息");
                }
            } finally {
                Files.deleteIfExists(tmp);
            }
        });

        r.test("Manifest.write：字段齐全、值正确、可被 JsonParser 解析、sha256 对应源文件", () -> {
            Fixture f = new Fixture();
            Path tmp = Files.createTempFile("pokeworld-synth-", ".cci");
            Path outDir = Files.createTempDirectory("pokeworld-manifest-");
            try {
                Files.write(tmp, f.image);
                try (UsumCci cci = UsumCci.open(tmp)) {
                    Path manifestPath = Manifest.write(cci, outDir, true);
                    assertEquals(outDir.resolve("manifest.json"), manifestPath, "manifest 路径");
                    assertFalse(Files.exists(outDir.resolve("manifest.json.tmp")), "临时文件已改名");
                    String text = Files.readString(manifestPath, StandardCharsets.UTF_8);
                    @SuppressWarnings("unchecked")
                    Map<String, Object> m = (Map<String, Object>) JsonParser.parse(text);
                    assertEquals(1L, m.get("manifestVersion"), "manifestVersion");
                    assertEquals("1.0.0", m.get("importerVersion"), "importerVersion");
                    assertEquals(1L, m.get("cacheVersion"), "cacheVersion");
                    assertEquals("CTR-P-TST1", m.get("productCode"), "productCode");
                    assertEquals("00040000001B5000", m.get("titleId"), "titleId");
                    @SuppressWarnings("unchecked")
                    Map<String, Object> source = (Map<String, Object>) m.get("source");
                    assertEquals((long) f.image.length, source.get("size"), "source.size");
                    String hexSha = Bytes.hex(MessageDigest.getInstance("SHA-256").digest(Files.readAllBytes(tmp)));
                    assertEquals(hexSha, source.get("sha256"), "source.sha256");
                    assertTrue(m.get("importedAt") instanceof String, "importedAt 为字符串");
                    assertTrue(((String) m.get("importedAt")).matches("\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}.*"),
                            "importedAt 为 ISO-8601");
                    assertTrue(m.get("maps") instanceof List, "maps 为数组");
                    assertEquals(0, ((List<?>) m.get("maps")).size(), "maps 为空数组（本阶段只写骨架）");

                    // 不带 sha256 覆盖写：字段省略
                    Manifest.write(cci, outDir, false);
                    @SuppressWarnings("unchecked")
                    Map<String, Object> m2 = (Map<String, Object>) JsonParser.parse(Files.readString(manifestPath, StandardCharsets.UTF_8));
                    assertFalse(((Map<?, ?>) m2.get("source")).containsKey("sha256"), "withSha256=false 时不含 sha256");
                }
            } finally {
                Files.deleteIfExists(tmp);
                try (var s = Files.list(outDir)) {
                    for (Path p : (Iterable<Path>) s::iterator) {
                        Files.deleteIfExists(p);
                    }
                }
                Files.deleteIfExists(outDir);
            }
        });

        r.test("错误：NoCrypto 未置位的完整镜像 → EncryptedImageException", () -> {
            Fixture f = new Fixture();
            byte[] enc = SyntheticCci.build(f.rb, "CTR-P-TST1", SyntheticCci.PROGRAM_ID, false);
            Path tmp = Files.createTempFile("pokeworld-synth-enc-", ".cci");
            try {
                Files.write(tmp, enc);
                EncryptedImageException e = assertThrows(EncryptedImageException.class, () -> UsumCci.open(tmp), "加密镜像");
                assertContains(e.getMessage(), "NoCrypto", "错误信息");
            } finally {
                Files.deleteIfExists(tmp);
            }
        });

        r.test("错误：非 CCI 随机文件 → FormatException（NCSD）", () -> {
            Path tmp = Files.createTempFile("pokeworld-synth-junk-", ".cci");
            try {
                Files.write(tmp, TestSupport.repeat((byte) 0x41, 0x400));
                FormatException e = assertThrows(FormatException.class, () -> UsumCci.open(tmp), "垃圾文件");
                assertContains(e.getMessage(), "NCSD", "错误信息");
            } finally {
                Files.deleteIfExists(tmp);
            }
        });
    }
}
