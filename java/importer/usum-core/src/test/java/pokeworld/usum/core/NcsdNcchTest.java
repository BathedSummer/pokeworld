package pokeworld.usum.core;

import static pokeworld.usum.core.TestRunner.assertContains;
import static pokeworld.usum.core.TestRunner.assertEquals;
import static pokeworld.usum.core.TestRunner.assertFalse;
import static pokeworld.usum.core.TestRunner.assertThrows;
import static pokeworld.usum.core.TestRunner.assertTrue;

/** NCSD / NCCH 头解析（合成字节，不依赖真实 CCI）。 */
final class NcsdNcchTest {
    private NcsdNcchTest() {
    }

    private static RomFsBuilder tinyRomFs() {
        RomFsBuilder rb = new RomFsBuilder();
        rb.root.addFile("hello.txt", "hi".getBytes(java.nio.charset.StandardCharsets.US_ASCII));
        return rb;
    }

    static void run(TestRunner r) {
        System.out.println("[NcsdNcchTest]");

        r.test("合成 CCI：NCSD 头（魔数、介质大小、分区 0）", () -> {
            byte[] img = SyntheticCci.build(tinyRomFs());
            Ncsd ncsd = Ncsd.parse(new ArrayByteSource(img));
            assertEquals((long) img.length / 0x200, ncsd.mediaSizeUnits(), "介质大小（单位）");
            assertEquals(SyntheticCci.NCCH_BASE, ncsd.ncchOffset(), "分区 0 偏移（单位×0x200）");
            assertEquals((long) img.length - SyntheticCci.NCCH_BASE, ncsd.ncchSize(), "分区 0 大小（单位×0x200）");
        });

        r.test("NCSD 错魔数 → FormatException（含 NCSD）", () -> {
            byte[] img = SyntheticCci.build(tinyRomFs());
            img[0x100] = 'X';
            FormatException e = assertThrows(FormatException.class, () -> Ncsd.parse(new ArrayByteSource(img)), "NCSD 魔数");
            assertContains(e.getMessage(), "NCSD", "错误信息");
        });

        r.test("NCSD 分区 0 为空 → FormatException", () -> {
            byte[] img = SyntheticCci.build(tinyRomFs());
            Bytes.putU32le(img, 0x124, 0); // 大小 0
            FormatException e = assertThrows(FormatException.class, () -> Ncsd.parse(new ArrayByteSource(img)), "分区 0 空");
            assertContains(e.getMessage(), "分区 0", "错误信息");
        });

        r.test("NCCH：产品码 / programId / titleId / NoCrypto / RomFS 偏移与大小", () -> {
            byte[] img = SyntheticCci.build(tinyRomFs());
            ArrayByteSource src = new ArrayByteSource(img);
            Ncsd ncsd = Ncsd.parse(src);
            Ncch ncch = Ncch.parse(src, ncsd.ncchOffset(), ncsd.ncchSize());
            assertEquals("CTR-P-TST1", ncch.productCode(), "产品码");
            assertEquals(0x00040000001B5000L, ncch.programId(), "programId");
            assertEquals("00040000001B5000", ncch.titleId(), "titleId（16 位大写十六进制）");
            assertEquals("0000000001030004", ncch.flagsHex(), "flags 十六进制");
            assertTrue(ncch.noCrypto(), "NoCrypto 置位");
            assertEquals(0, ncch.cryptoMethod(), "cryptoMethod");
            assertEquals(SyntheticCci.NCCH_BASE + SyntheticCci.ROMFS_REL, ncch.romFsOffset(), "RomFS 绝对偏移 = 分区 0 基址 + 0x1B0×0x200");
            assertEquals((long) img.length - SyntheticCci.NCCH_BASE - SyntheticCci.ROMFS_REL, ncch.romFsSize(), "RomFS 区域大小");
            assertEquals(0L, ncch.exeFsOffset(), "无 ExeFS");
            assertEquals(0L, ncch.exeFsSize(), "无 ExeFS 大小");
        });

        r.test("NCCH：产品码尾部 NUL/空格修剪与 0x1B0/0x1B4 媒体单元换算", () -> {
            byte[] img = SyntheticCci.build(tinyRomFs());
            byte[] pc = new byte[16];
            System.arraycopy(TestSupport.ascii("CTR-P-ABCD"), 0, pc, 0, 10);
            pc[10] = 0;
            pc[11] = ' ';
            pc[12] = ' ';
            System.arraycopy(pc, 0, img, (int) SyntheticCci.NCCH_BASE + 0x150, 16);
            // 0x1B0 = 0x81 → 0x81 * 0x200 = 0x10200
            Bytes.putU32le(img, (int) SyntheticCci.NCCH_BASE + 0x1B0, 0x81);
            // 0x1B4 = 0x8 → 0x8 * 0x200 = 0x1000（0x10200 + 0x1000 = 0x11200 = 整个分区大小，恰好到镜像末尾）
            Bytes.putU32le(img, (int) SyntheticCci.NCCH_BASE + 0x1B4, 0x8);
            Ncch ncch = Ncch.parse(new ArrayByteSource(img), SyntheticCci.NCCH_BASE,
                    (long) img.length - SyntheticCci.NCCH_BASE);
            assertEquals("CTR-P-ABCD", ncch.productCode(), "产品码修剪尾部 NUL/空格");
            assertEquals(SyntheticCci.NCCH_BASE + 0x10200L, ncch.romFsOffset(), "0x1B0 × 0x200（加分区基址）");
            assertEquals(0x1000L, ncch.romFsSize(), "0x1B4 × 0x200");
        });

        r.test("NCCH NoCrypto 未置位 → EncryptedImageException（含 NoCrypto）", () -> {
            byte[] img = SyntheticCci.build(tinyRomFs(), "CTR-P-TST1", SyntheticCci.PROGRAM_ID, false);
            EncryptedImageException e = assertThrows(EncryptedImageException.class,
                    () -> Ncch.parse(new ArrayByteSource(img), SyntheticCci.NCCH_BASE,
                            (long) img.length - SyntheticCci.NCCH_BASE),
                    "NoCrypto 未置位");
            assertContains(e.getMessage(), "NoCrypto", "错误信息");
        });

        r.test("NCCH：cryptoMethod 非 0 但 NoCrypto 置位仍可解析（以 NoCrypto 位为准）", () -> {
            byte[] img = SyntheticCci.build(tinyRomFs());
            img[(int) SyntheticCci.NCCH_BASE + 0x188 + 7] = 0x04; // NoCrypto
            img[(int) SyntheticCci.NCCH_BASE + 0x188 + 4] = 0x01; // 其它位
            Ncch ncch = Ncch.parse(new ArrayByteSource(img), SyntheticCci.NCCH_BASE,
                    (long) img.length - SyntheticCci.NCCH_BASE);
            assertTrue(ncch.noCrypto(), "NoCrypto 置位");
        });

        r.test("NCCH 错魔数 → FormatException（含 NCCH）", () -> {
            byte[] img = SyntheticCci.build(tinyRomFs());
            img[(int) SyntheticCci.NCCH_BASE + 0x100] = 'Z';
            FormatException e = assertThrows(FormatException.class,
                    () -> Ncch.parse(new ArrayByteSource(img), SyntheticCci.NCCH_BASE,
                            (long) img.length - SyntheticCci.NCCH_BASE), "NCCH 魔数");
            assertContains(e.getMessage(), "NCCH", "错误信息");
        });

        r.test("NCCH：RomFS 偏移或大小为零 → FormatException（含 RomFS）", () -> {
            byte[] img = SyntheticCci.build(tinyRomFs());
            Bytes.putU32le(img, (int) SyntheticCci.NCCH_BASE + 0x1B4, 0);
            FormatException e = assertThrows(FormatException.class,
                    () -> Ncch.parse(new ArrayByteSource(img), SyntheticCci.NCCH_BASE,
                            (long) img.length - SyntheticCci.NCCH_BASE), "RomFS 大小 0");
            assertContains(e.getMessage(), "RomFS", "错误信息");
        });

        r.test("NCCH：分区过短 → FormatException", () -> {
            byte[] img = SyntheticCci.build(tinyRomFs());
            FormatException e = assertThrows(FormatException.class,
                    () -> Ncch.parse(new ArrayByteSource(img), SyntheticCci.NCCH_BASE, 0x40), "分区过短");
            assertContains(e.getMessage(), "NCCH", "错误信息");
        });
    }
}
