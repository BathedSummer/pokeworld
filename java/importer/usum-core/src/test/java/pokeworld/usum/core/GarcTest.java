package pokeworld.usum.core;

import java.nio.charset.StandardCharsets;

import static pokeworld.usum.core.TestRunner.assertArrayEquals;
import static pokeworld.usum.core.TestRunner.assertContains;
import static pokeworld.usum.core.TestRunner.assertEquals;
import static pokeworld.usum.core.TestRunner.assertFalse;
import static pokeworld.usum.core.TestRunner.assertThrows;
import static pokeworld.usum.core.TestRunner.assertTrue;

/** GARC（CRAG v6）表解析与条目读取（合成字节）。 */
final class GarcTest {
    private GarcTest() {
    }

    private static byte[] sampleLz11() {
        return TestSupport.lz11Literal("lz11-payload-0123456789".getBytes(StandardCharsets.US_ASCII));
    }

    static byte[] sampleGarc() {
        return GarcBuilder.build(
                GarcBuilder.entry(TestSupport.bytes(10, 11, 12)),                          // 0：单子文件
                GarcBuilder.entry(TestSupport.ascii("RAW-DATA")),                           // 1：单子文件
                GarcBuilder.entry(),                                                         // 2：空
                GarcBuilder.entry(new byte[0], TestSupport.bytes(0x4C, 0x5A)),               // 3：空 + 原始
                GarcBuilder.entry(sampleLz11(), sampleLz11()));                              // 4：两个 LZ11 子文件
    }

    static void run(TestRunner r) {
        System.out.println("[GarcTest]");

        r.test("CRAG 头：offset/size/version/byteOrder/OTAF/BTAF/BMIF 数据偏移", () -> {
            byte[] g = sampleGarc();
            Garc garc = Garc.open(new ArrayByteSource(g), 0, g.length);
            assertEquals(0x24, garc.headerSize(), "头大小");
            assertEquals(0xFEFF, garc.byteOrder(), "字节序标记（标记值 0xFEFF，小端存储为 FF FE）");
            assertEquals(6, garc.version(), "版本");
            assertEquals(5, garc.entryCount(), "条目数");
            int otafLen = 0x0C + 5 * 4;
            int btafLen = 0x0C + (4 + 12) * 2 + 4 + (4 + 12 * 2) * 2; // 条目0/1各1子文件，条目2无，条目3/4各2子文件
            long expectedDataOffset = 0x24 + otafLen + btafLen + 0x0C;
            assertEquals(otafLen, garc.otafLength(), "OTAF 长度");
            assertEquals(btafLen, garc.btafLength(), "BTAF 长度");
            assertEquals(expectedDataOffset, garc.dataOffset(), "数据区偏移（头 + OTAF + BTAF + BMIF）");
            assertEquals(g.length, garc.declaredFileSize(), "文件大小");
            assertEquals((long) g.length - garc.dataOffset(), garc.dataSize(), "数据区大小");
        });

        r.test("条目表：mask / 子文件数 / 非空条目统计 / totalRawBytes", () -> {
            byte[] g = sampleGarc();
            Garc garc = Garc.open(new ArrayByteSource(g), 0, g.length);
            assertEquals(0b1, garc.entry(0).mask(), "条目 0 mask");
            assertEquals(1, garc.entry(0).subFiles().size(), "条目 0 子文件数");
            assertEquals(0, garc.entry(2).mask(), "条目 2 mask");
            assertEquals(0, garc.entry(2).subFiles().size(), "条目 2 无子文件");
            assertTrue(garc.entry(2).isEmpty(), "条目 2 isEmpty");
            assertFalse(garc.entry(3).isEmpty(), "条目 3 非空（mask 置位）");
            assertEquals(2, garc.entry(3).subFiles().size(), "条目 3 两个子文件");
            assertEquals(2, garc.entry(4).subFiles().size(), "条目 4 两个子文件");
            assertTrue(garc.entry(3).subFiles().get(0).isEmpty(), "条目 3 子文件 0 为空");
            assertEquals(4, garc.nonEmptyEntryCount(), "含非空子文件的条目数（条目 2 除外）");
            assertEquals(1, garc.multiSubFileEntryCount(), "含 2 个及以上非空子文件的条目数（仅条目 4）");
            assertEquals(3L + 8L + 0L + 2L + 2 * sampleLz11().length, garc.totalRawBytes(), "原始子文件总字节");
        });

        r.test("子文件范围 / 种类 / 解压后大小提示", () -> {
            byte[] g = sampleGarc();
            Garc garc = Garc.open(new ArrayByteSource(g), 0, g.length);
            Garc.SubFile s = garc.subFile(0, 0);
            assertEquals(0L, s.start(), "条目 0 子文件 start");
            assertEquals(3L, s.end(), "条目 0 子文件 end");
            assertEquals(3L, s.rawSize(), "条目 0 子文件 rawSize");
            assertEquals(Garc.KIND_RAW, garc.kind(0, 0), "条目 0 类型 RAW");
            assertEquals(3, garc.decompressedSizeHint(0, 0), "RAW 提示 = rawSize");
            assertEquals(Garc.KIND_EMPTY, garc.kind(3, 0), "条目 3 子文件 0 EMPTY");
            assertEquals(0, garc.decompressedSizeHint(3, 0), "EMPTY 提示 0");
            assertEquals(Garc.KIND_RAW, garc.kind(3, 1), "条目 3 子文件 1 RAW");
            assertEquals(Garc.KIND_LZ11, garc.kind(4, 0), "条目 4 子文件 0 LZ11");
            assertEquals(23, garc.decompressedSizeHint(4, 0), "LZ11 提示 = 解压长度（\"lz11-payload-0123456789\" 共 23 字节）");
            assertThrows(EntryNotFoundException.class, () -> garc.kind(2, 0), "无子文件的条目没有子文件类型");
        });

        r.test("extract：RAW 子文件", () -> {
            byte[] g = sampleGarc();
            Garc garc = Garc.open(new ArrayByteSource(g), 0, g.length);
            Garc.Extraction ex = garc.extract(1, 0);
            assertArrayEquals(TestSupport.ascii("RAW-DATA"), ex.data, "RAW 数据");
            assertFalse(ex.lz11, "非 LZ11");
            assertEquals(8, ex.rawSize, "rawSize");
        });

        r.test("extract：LZ11 子文件（自动解压 + 边界校验）", () -> {
            byte[] g = sampleGarc();
            Garc garc = Garc.open(new ArrayByteSource(g), 0, g.length);
            Garc.Extraction ex = garc.extract(4, 1);
            assertEquals("lz11-payload-0123456789", new String(ex.data, StandardCharsets.US_ASCII), "解压内容");
            assertTrue(ex.lz11, "识别为 LZ11");
            assertEquals(sampleLz11().length, ex.rawSize, "rawSize = 压缩后长度");
        });

        r.test("extract：空子文件 → 空数组；空条目 → EntryNotFoundException", () -> {
            byte[] g = sampleGarc();
            Garc garc = Garc.open(new ArrayByteSource(g), 0, g.length);
            Garc.Extraction ex = garc.extract(3, 0);
            assertEquals(0, ex.data.length, "空子文件解出 0 字节");
            assertThrows(EntryNotFoundException.class, () -> garc.extract(2, 0), "空条目");
            assertThrows(EntryNotFoundException.class, () -> garc.extract(0, 1), "子文件越界");
            assertThrows(EntryNotFoundException.class, () -> garc.entry(99), "条目越界");
            assertThrows(EntryNotFoundException.class, () -> garc.entry(-1), "负条目");
        });

        r.test("子文件按 mask 位顺序编号，且忽略非 mask 位的表项", () -> {
            // 直接构造带高位掩码的表：手工 patch BTAF 里条目 0 的 mask 为 0b101（2 个子文件，bit0/bit2）
            // 用 GarcBuilder 生成的条目 4（2 个子文件）改为 mask=0b101 验证解析顺序。
            byte[] g = sampleGarc();
            int count = 5;
            int btaf = 0x24 + (0x0C + count * 4);
            int ep = btaf + 0x0C;
            // 跳过条目 0..3，找到条目 4 的 mask 位置
            int mask4 = ep;
            for (int i = 0; i < 4; i++) {
                int mask = (int) Bytes.u32le(g, mask4);
                int n = Integer.bitCount(mask);
                mask4 += 4 + 12 * n;
            }
            assertEquals(0b11, (int) Bytes.u32le(g, mask4), "条目 4 原 mask");
            Bytes.putU32le(g, mask4, 0b101);
            Garc garc = Garc.open(new ArrayByteSource(g), 0, g.length);
            assertEquals(0b101, garc.entry(4).mask(), "patch 后 mask");
            assertEquals(2, garc.entry(4).subFiles().size(), "按 mask 位数计子文件数");
            assertEquals(0, garc.entry(4).subFiles().get(0).index(), "子文件 0 逻辑序号");
            assertEquals(1, garc.entry(4).subFiles().get(1).index(), "子文件 1 逻辑序号");
        });

        r.test("looksLikeGarc：合法为 true，随机数据为 false", () -> {
            byte[] g = sampleGarc();
            assertTrue(Garc.looksLikeGarc(new ArrayByteSource(g), 0, g.length), "合法 GARC");
            assertFalse(Garc.looksLikeGarc(new ArrayByteSource(TestSupport.ascii("NOTGARC")), 0, 7), "非 GARC");
        });

        r.test("错误：CRAG 魔数错误 → FormatException（含 CRAG）", () -> {
            byte[] g = sampleGarc();
            g[0] = 'X';
            FormatException e = assertThrows(FormatException.class,
                    () -> Garc.open(new ArrayByteSource(g), 0, g.length), "CRAG 魔数");
            assertContains(e.getMessage(), "CRAG", "错误信息");
        });

        r.test("错误：版本不支持（v5）→ FormatException（含 版本）", () -> {
            byte[] g = GarcBuilder.build(5, GarcBuilder.entry(TestSupport.ascii("x")));
            FormatException e = assertThrows(FormatException.class,
                    () -> Garc.open(new ArrayByteSource(g), 0, g.length), "版本 5");
            assertContains(e.getMessage(), "版本", "错误信息");
        });

        r.test("错误：OTAF / BTAF 魔数错误", () -> {
            byte[] g = sampleGarc();
            g[0x24] = 'X';
            FormatException e1 = assertThrows(FormatException.class,
                    () -> Garc.open(new ArrayByteSource(g), 0, g.length), "OTAF 魔数");
            assertContains(e1.getMessage(), "OTAF", "错误信息");

            byte[] g2 = sampleGarc();
            int btaf = 0x24 + (0x0C + 5 * 4);
            g2[btaf] = 'X';
            FormatException e2 = assertThrows(FormatException.class,
                    () -> Garc.open(new ArrayByteSource(g2), 0, g2.length), "BTAF 魔数");
            assertContains(e2.getMessage(), "BTAF", "错误信息");
        });

        r.test("错误：容器被截断（数据区不完整）", () -> {
            byte[] g = sampleGarc();
            FormatException e = assertThrows(FormatException.class,
                    () -> Garc.open(new ArrayByteSource(g), 0, g.length - 16), "截断");
            assertTrue(e.getMessage() != null && !e.getMessage().isEmpty(), "错误信息非空");
        });

        r.test("错误：子文件 end 超出数据区", () -> {
            byte[] g = sampleGarc();
            int btaf = 0x24 + (0x0C + 5 * 4);
            int ep = btaf + 0x0C;
            // 条目 0：mask @ep，sub0 start @ep+4，end @ep+8
            Bytes.putU32le(g, ep + 8, 0x7FFFFFFFL);
            FormatException e = assertThrows(FormatException.class,
                    () -> Garc.open(new ArrayByteSource(g), 0, g.length), "子文件越界");
            assertContains(e.getMessage(), "子文件", "错误信息");
        });

        r.test("错误：LZ11 子文件损坏（解压失败时带条目信息）", () -> {
            byte[] g = GarcBuilder.build(GarcBuilder.entry(new byte[]{0x11, 0x10, 0x00, 0x00, (byte) 0x80}));
            Garc garc = Garc.open(new ArrayByteSource(g), 0, g.length);
            Lz11Exception e = assertThrows(Lz11Exception.class, () -> garc.extract(0, 0), "LZ11 截断");
            assertTrue(e.getMessage() != null && !e.getMessage().isEmpty(), "错误信息非空");
        });

        r.test("子区间容器（base/containerSize 非整文件）", () -> {
            byte[] g = sampleGarc();
            byte[] padded = new byte[0x100 + g.length + 0x100];
            System.arraycopy(g, 0, padded, 0x100, g.length);
            Garc garc = Garc.open(new ArrayByteSource(padded), 0x100, g.length);
            assertEquals(5, garc.entryCount(), "条目数");
            assertArrayEquals(TestSupport.ascii("RAW-DATA"), garc.extract(1, 0).data, "子区间数据");
        });
    }
}
