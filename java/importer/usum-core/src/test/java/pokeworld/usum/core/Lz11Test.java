package pokeworld.usum.core;

import java.nio.charset.StandardCharsets;

import static pokeworld.usum.core.TestSupport.ascii;
import static pokeworld.usum.core.TestSupport.bytes;
import static pokeworld.usum.core.TestSupport.concat;
import static pokeworld.usum.core.TestSupport.repeat;
import static pokeworld.usum.core.TestRunner.assertArrayEquals;
import static pokeworld.usum.core.TestRunner.assertContains;
import static pokeworld.usum.core.TestRunner.assertEquals;
import static pokeworld.usum.core.TestRunner.assertFalse;
import static pokeworld.usum.core.TestRunner.assertThrows;
import static pokeworld.usum.core.TestRunner.assertTrue;

/** LZ11 各分支 / 字面量 / 非法输入。 */
final class Lz11Test {
    private Lz11Test() {
    }

    static void run(TestRunner r) {
        System.out.println("[Lz11Test]");
        r.test("字面量：5 字节 hello", () -> {
            byte[] src = bytes(0x11, 5, 0, 0, 0x00, 'h', 'e', 'l', 'l', 'o');
            Lz11.Result res = Lz11.decode(src, 0, src.length);
            assertEquals("hello", new String(res.data, StandardCharsets.US_ASCII), "解压结果");
            assertEquals(10, res.consumed, "消耗字节");
        });

        r.test("字面量：多 flag 组（20 字节）", () -> {
            byte[] raw = "abcdefghijklmnopqrst".getBytes(StandardCharsets.US_ASCII);
            byte[] src = TestSupport.lz11Literal(raw);
            assertArrayEquals(raw, Lz11.decompress(src), "20 字面量解压");
        });

        r.test("分支 3（短长 2..16，位移 ≤ 0x1000）：ABABABAB", () -> {
            // flag=0b0010_0000：A、B 字面量，随后压缩块 len=6、disp=2
            byte[] src = bytes(0x11, 8, 0, 0, 0x20, 'A', 'B', 0x50, 0x01);
            Lz11.Result res = Lz11.decode(src, 0, src.length);
            assertEquals("ABABABAB", new String(res.data, StandardCharsets.US_ASCII), "短分支解压");
            assertEquals(9, res.consumed, "消耗字节");
        });

        r.test("分支 1（长度 0x11..0x110）：17 字节字面量 + 位移 17 复制 0x11", () -> {
            byte[] pat = ascii("ABCDEFGHIJKLMNOPQ"); // 17
            // 声明输出 34 = 17 字面量 + 17 字节回溯复制；三组 flag：0x00（8 字面量）、0x00（8 字面量）、
            // 0x40（1 字面量 + 1 压缩块）。压缩块 len=0x11 → L=0；disp=17 → 存储值 16 → b0=0x00,b1=0x00,b2=0x10。
            byte[] src = concat(
                    bytes(0x11, 34, 0, 0),
                    bytes(0x00), ascii("ABCDEFGH"),
                    bytes(0x00), ascii("IJKLMNOP"),
                    bytes(0x40), bytes('Q'), bytes(0x00, 0x00, 0x10));
            Lz11.Result res = Lz11.decode(src, 0, src.length);
            assertArrayEquals(concat(pat, pat), res.data, "分支 1 解压");
            assertEquals(src.length, res.consumed, "消耗字节（全部）");
        });

        r.test("分支 2（长度 0x111..0x1110）：1 字节 A + 位移 1 复制 299 → 300 个 A", () -> {
            // len=299=0x12B；val=0x12B-0x111=0x1A → b0=0x10, b1=0x01, b2=0xA0, b3=0x00
            byte[] src = bytes(0x11, 0x2C, 0x01, 0x00, 0x40, 'A', 0x10, 0x01, 0xA0, 0x00);
            Lz11.Result res = Lz11.decode(src, 0, src.length);
            assertArrayEquals(repeat('A', 300), res.data, "分支 2 解压");
            assertEquals(10, res.consumed, "消耗字节");
        });

        r.test("重叠复制（len 6 disp 3）：ABCABCABC", () -> {
            byte[] src = bytes(0x11, 9, 0, 0, 0x10, 'A', 'B', 'C', 0x50, 0x02);
            Lz11.Result res = Lz11.decode(src, 0, src.length);
            assertEquals("ABCABCABC", new String(res.data, StandardCharsets.US_ASCII), "重叠复制");
        });

        r.test("声明长度 0：空输出，仅消耗 4 字节头", () -> {
            byte[] src = bytes(0x11, 0, 0, 0);
            Lz11.Result res = Lz11.decode(src, 0, src.length);
            assertEquals(0, res.data.length, "空输出");
            assertEquals(4, res.consumed, "消耗字节");
        });

        r.test("尾部填充：解压到声明长度即停，consumed 不含填充", () -> {
            byte[] src = concat(bytes(0x11, 5, 0, 0, 0x00), ascii("hello"), bytes(0, 0, 0, 0, 0));
            Lz11.Result res = Lz11.decode(src, 0, src.length);
            assertEquals("hello", new String(res.data, StandardCharsets.US_ASCII), "解压结果");
            assertEquals(10, res.consumed, "消耗字节");
        });

        r.test("复制长度超出声明输出：按剩余输出截断", () -> {
            // 字面量 X；压缩 len=10 disp=1；声明输出 5 → 输出 XXXXX
            byte[] src = bytes(0x11, 5, 0, 0, 0x40, 'X', 0x90, 0x00);
            Lz11.Result res = Lz11.decode(src, 0, src.length);
            assertEquals(5, res.data.length, "截断到声明长度");
            assertEquals("XXXXX", new String(res.data, StandardCharsets.US_ASCII), "截断结果");
        });

        r.test("子区间解码（off/len 切片）", () -> {
            byte[] whole = concat(bytes(0xAA, 0xBB), TestSupport.lz11Literal(ascii("slice")));
            Lz11.Result res = Lz11.decode(whole, 2, whole.length - 2);
            assertEquals("slice", new String(res.data, StandardCharsets.US_ASCII), "切片解压");
        });

        r.test("looksCompressed / declaredSize", () -> {
            byte[] src = bytes(0x11, 0x34, 0x12, 0x00);
            assertTrue(Lz11.looksCompressed(src, 0), "0x11 应识别为压缩");
            assertFalse(Lz11.looksCompressed(src, 1), "非 0x11 开头不应识别");
            assertFalse(Lz11.looksCompressed(src, 99), "越界返回 false");
            assertEquals(0x1234, Lz11.declaredSize(src, 0), "24 位小端长度");
            assertEquals(-1, Lz11.declaredSize(bytes(0x10, 1, 2, 3), 0), "非 LZ11 返回 -1");
            assertEquals(-1, Lz11.declaredSize(bytes(0x11, 1), 0), "不足 4 字节返回 -1");
        });

        // ------------------------------------------------------------ 非法输入
        r.test("错误：null 输入", () -> {
            assertThrows(Lz11Exception.class, () -> Lz11.decompress(null), "null");
        });

        r.test("错误：子区间越界", () -> {
            assertThrows(Lz11Exception.class, () -> Lz11.decode(bytes(0x11, 0, 0, 0), 2, 10), "off+len 越界");
            assertThrows(Lz11Exception.class, () -> Lz11.decode(bytes(0x11, 0, 0, 0), -1, 4), "负 offset");
        });

        r.test("错误：数据过短（<4 字节）", () -> {
            Lz11Exception e = assertThrows(Lz11Exception.class, () -> Lz11.decompress(bytes(0x11, 1, 2)), "短头");
            assertContains(e.getMessage(), "过短", "错误信息");
        });

        r.test("错误：首字节不是 0x11（LZ10 的 0x10）", () -> {
            Lz11Exception e = assertThrows(Lz11Exception.class,
                    () -> Lz11.decompress(bytes(0x10, 5, 0, 0, 0x00, 'a')), "LZ10 魔数");
            assertContains(e.getMessage(), "0x11", "错误信息含期望魔数");
            assertContains(e.getMessage(), "0x10", "错误信息含实际魔数");
        });

        r.test("错误：字面量被截断", () -> {
            Lz11Exception e = assertThrows(Lz11Exception.class,
                    () -> Lz11.decompress(bytes(0x11, 5, 0, 0, 0x00, 'a')), "字面量截断");
            assertContains(e.getMessage(), "字面量", "错误信息");
        });

        r.test("错误：分支 1 压缩块被截断", () -> {
            Lz11Exception e = assertThrows(Lz11Exception.class,
                    () -> Lz11.decompress(bytes(0x11, 0x20, 0, 0, 0x80, 0x00)), "分支 1 截断");
            assertContains(e.getMessage(), "分支 1", "错误信息");
        });

        r.test("错误：分支 2 压缩块被截断", () -> {
            Lz11Exception e = assertThrows(Lz11Exception.class,
                    () -> Lz11.decompress(bytes(0x11, 0x20, 0, 0, 0x80, 0x10, 0x00, 0x00)), "分支 2 截断");
            assertContains(e.getMessage(), "分支 2", "错误信息");
        });

        r.test("错误：分支 3 压缩块被截断", () -> {
            Lz11Exception e = assertThrows(Lz11Exception.class,
                    () -> Lz11.decompress(bytes(0x11, 0x20, 0, 0, 0x80, 0x20)), "分支 3 截断");
            assertContains(e.getMessage(), "分支 3", "错误信息");
        });

        r.test("错误：压缩块在输出开头（位移越界）", () -> {
            Lz11Exception e = assertThrows(Lz11Exception.class,
                    () -> Lz11.decompress(bytes(0x11, 5, 0, 0, 0x80, 0x50, 0x05)), "disp > op");
            assertContains(e.getMessage(), "位移", "错误信息");
        });

        r.test("错误：字面量组中 flag 位用完但输出未满（缺下一个 flag 字节）", () -> {
            // 8 个字面量后输出 8，声明 9，但流结束 → 输入耗尽
            byte[] src = bytes(0x11, 9, 0, 0, 0x00, 'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h');
            Lz11Exception e = assertThrows(Lz11Exception.class, () -> Lz11.decompress(src), "缺下一组");
            assertContains(e.getMessage(), "截断", "错误信息");
        });
    }
}
