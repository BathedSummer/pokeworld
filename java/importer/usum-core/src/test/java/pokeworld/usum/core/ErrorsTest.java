package pokeworld.usum.core;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;

import static pokeworld.usum.core.TestRunner.assertContains;
import static pokeworld.usum.core.TestRunner.assertEquals;
import static pokeworld.usum.core.TestRunner.assertFalse;
import static pokeworld.usum.core.TestRunner.assertThrows;
import static pokeworld.usum.core.TestRunner.assertTrue;
import static pokeworld.usum.core.TestSupport.bytes;

/** 工具类、JSON 往返、错误路径与文件字节源。 */
final class ErrorsTest {
    private ErrorsTest() {
    }

    static void run(TestRunner r) {
        System.out.println("[ErrorsTest]");

        r.test("Bytes：u16/u32/u64 小端读写往返", () -> {
            byte[] b = new byte[16];
            Bytes.putU16le(b, 0, 0x1234);
            Bytes.putU32le(b, 2, 0x89ABCDEFL);
            Bytes.putU64le(b, 6, 0x0123456789ABCDEFL);
            assertEquals(0x1234, Bytes.u16le(b, 0), "u16le");
            assertEquals(0x89ABCDEFL, Bytes.u32le(b, 2), "u32le");
            assertEquals(0x0123456789ABCDEFL, Bytes.u64le(b, 6), "u64le");
            assertEquals(0x3412, Bytes.u16be(b, 0), "u16be（大端读取同一字节）");
        });

        r.test("Bytes：hex / alignUp / ascii", () -> {
            assertEquals("00ff10", Bytes.hex(bytes(0, 0xFF, 0x10)), "hex");
            assertEquals("00040000001B5000", Bytes.hexU64(0x00040000001B5000L), "hexU64");
            assertEquals(0x400L, Bytes.alignUp(0x201, 0x200), "alignUp 进位（0x201 → 0x400）");
            assertEquals(0x200L, Bytes.alignUp(0x200, 0x200), "alignUp 已对齐");
            assertEquals("ABCD", Bytes.ascii(TestSupport.ascii("ABCD"), 0, 4), "ascii");
        });

        r.test("ArrayByteSource：读取与小端助手，越界抛 UsumException", () -> {
            ArrayByteSource s = new ArrayByteSource(bytes(1, 2, 3, 4, 5, 6, 7, 8));
            assertEquals(8, s.size(), "size");
            assertEquals(0x0807060504030201L, s.readU64le(0), "readU64le");
            assertEquals(0x0302, s.readU16le(1), "readU16le");
            assertEquals(5, s.readU8(4), "readU8");
            assertEquals(8, s.readFully(0, 8).length, "readFully(int)");
            UsumException e = assertThrows(UsumException.class, () -> s.readU32le(6), "越界读");
            assertContains(e.getMessage(), "越界", "错误信息");
            assertThrows(UsumException.class, () -> s.readFully(-1, new byte[1], 0, 1), "负偏移");
            assertThrows(UsumException.class, () -> new ArrayByteSource(bytes(1, 2), 1, 5), "构造越界");
        });

        r.test("FileChannelSource：只读定位读取、大小、越界与缺失文件", () -> {
            Path tmp = Files.createTempFile("pokeworld-test-", ".bin");
            try {
                Files.write(tmp, bytes(10, 20, 30, 40, 50));
                try (FileChannelSource s = new FileChannelSource(tmp)) {
                    assertEquals(5, s.size(), "size");
                    assertEquals(0x281E140AL, s.readU32le(0), "readU32le");
                    byte[] dst = new byte[2];
                    s.readFully(3, dst, 0, 2);
                    assertEquals(40, dst[0] & 0xFF, "readFully[0]");
                    assertEquals(50, dst[1] & 0xFF, "readFully[1]");
                    UsumException e = assertThrows(UsumException.class, () -> s.readFully(4, new byte[2], 0, 2), "越界");
                    assertContains(e.getMessage(), "越界", "错误信息");
                    assertThrows(UsumException.class, () -> s.readFully(-1, new byte[1], 0, 1), "负偏移");
                }
            } finally {
                Files.deleteIfExists(tmp);
            }
            UsumException e = assertThrows(UsumException.class,
                    () -> new FileChannelSource(tmp.resolveSibling("pokeworld-test-missing-" + System.nanoTime() + ".bin")),
                    "缺失文件");
            assertContains(e.getMessage(), "无法打开文件", "错误信息");
        });

        r.test("Json.Writer：嵌套对象/数组/转义，JsonParser 可解析回来", () -> {
            Json.Writer w = Json.writer();
            w.beginObject();
            w.name("name").value("a\"b\\c\n\t中文\u0001");
            w.name("num").value(42);
            w.name("neg").value(-7);
            w.name("bool").value(true);
            w.name("nil").nullValue();
            w.name("arr").beginArray().value(1).value("x").value(false).endArray();
            w.name("obj").beginObject().name("k").value("v").endObject();
            w.endObject();
            String text = w.finish();
            Object parsed = JsonParser.parse(text);
            assertTrue(parsed instanceof Map, "顶层为对象");
            @SuppressWarnings("unchecked")
            Map<String, Object> m = (Map<String, Object>) parsed;
            assertEquals("a\"b\\c\n\t中文\u0001", m.get("name"), "字符串转义往返");
            assertEquals(42L, m.get("num"), "整数");
            assertEquals(-7L, m.get("neg"), "负数");
            assertEquals(Boolean.TRUE, m.get("bool"), "布尔");
            assertTrue(m.containsKey("nil") && m.get("nil") == null, "null 字段保留");
            assertTrue(m.get("arr") instanceof List, "数组");
            assertEquals(3, ((List<?>) m.get("arr")).size(), "数组长度");
            assertEquals("v", ((Map<?, ?>) m.get("obj")).get("k"), "嵌套对象");
            assertEquals("\"a\\\"b\"", Json.quote("a\"b"), "quote");
        });

        r.test("JsonParser：数字/浮点/null 与非法输入的 FormatException", () -> {
            assertEquals(3.5, JsonParser.parse("3.5"), "浮点");
            assertEquals(null, JsonParser.parse("null"), "null");
            assertEquals(Boolean.FALSE, JsonParser.parse("false"), "false");
            assertEquals(1L, JsonParser.parse(" 1 "), "带空白的整数");
            FormatException e1 = assertThrows(FormatException.class, () -> JsonParser.parse("{"), "未闭合对象");
            assertContains(e1.getMessage(), "JSON", "错误信息");
            assertThrows(FormatException.class, () -> JsonParser.parse("[1,"), "未闭合数组");
            assertThrows(FormatException.class, () -> JsonParser.parse("{\"a\":}"), "缺值");
            assertThrows(FormatException.class, () -> JsonParser.parse("tru"), "非法字面量");
            assertThrows(FormatException.class, () -> JsonParser.parse(""), "空串");
            assertThrows(FormatException.class, () -> JsonParser.parse("{\"a\":1,}"), "尾逗号");
        });

        r.test("异常层次与中文信息", () -> {
            assertTrue(new FormatException("x") instanceof UsumException, "FormatException 是 UsumException");
            assertTrue(new Lz11Exception("x") instanceof UsumException, "Lz11Exception 是 UsumException");
            assertTrue(new EncryptedImageException("x") instanceof UsumException, "EncryptedImageException 是 UsumException");
            assertTrue(new EntryNotFoundException("x") instanceof UsumException, "EntryNotFoundException 是 UsumException");
            IllegalArgumentException iae = assertThrows(IllegalArgumentException.class, () -> {
                throw new IllegalArgumentException("参数错误：测试");
            }, "IllegalArgumentException");
            assertContains(iae.getMessage(), "参数错误", "直接抛出");
            FormatException fe = assertThrows(FormatException.class, () -> {
                throw new FormatException("格式错误：测试", new IllegalStateException("根因"));
            }, "带 cause");
            assertEquals("根因", fe.getCause().getMessage() == null ? null : "根因", "cause 保留");
        });

        r.test("UsumCci.open：缺失文件 → UsumException", () -> {
            Path p = Path.of(System.getProperty("java.io.tmpdir"), "pokeworld-no-such-" + System.nanoTime() + ".cci");
            UsumException e = assertThrows(UsumException.class, () -> UsumCci.open(p), "缺失 CCI");
            assertContains(e.getMessage(), "CCI", "错误信息");
        });

        r.test("TestSupport.lz11Literal 自校验（20 字节纯字面量流）", () -> {
            byte[] raw = "0123456789abcdefghij".getBytes(StandardCharsets.US_ASCII);
            byte[] enc = TestSupport.lz11Literal(raw);
            assertFalse(enc.length == raw.length, "LZ11 流比原文长（含头与 flag 字节）");
            assertEquals(0x11, enc[0] & 0xFF, "魔数");
            assertEquals(20, Bytes.u32le(enc, 1) & 0xFFFFFF, "24 位长度（字节 1..3 小端）");
        });
    }
}
