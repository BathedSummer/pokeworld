package pokeworld.usum.core;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/** 单测共用的字节构造小工具。 */
final class TestSupport {
    private TestSupport() {
    }

    static byte[] ascii(String s) {
        return s.getBytes(StandardCharsets.US_ASCII);
    }

    static byte[] utf8(String s) {
        return s.getBytes(StandardCharsets.UTF_8);
    }

    /**
     * 生成仅含字面量的合法 LZ11 流（用于构造 gzip 之外的测试压缩数据）：
     * 0x11 + u24LE 长度 + 每 8 字节一个字面量组（flag=0x00）。
     */
    static byte[] lz11Literal(byte[] raw) {
        int n = raw.length;
        int groups = (n + 7) / 8;
        byte[] out = new byte[4 + groups + n];
        out[0] = 0x11;
        out[1] = (byte) n;
        out[2] = (byte) (n >>> 8);
        out[3] = (byte) (n >>> 16);
        int p = 4;
        int i = 0;
        while (i < n) {
            out[p++] = 0x00;
            int c = Math.min(8, n - i);
            System.arraycopy(raw, i, out, p, c);
            p += c;
            i += c;
        }
        return Arrays.copyOf(out, p);
    }

    static byte[] repeat(int value, int n) {
        byte[] b = new byte[n];
        Arrays.fill(b, (byte) value);
        return b;
    }

    static byte[] concat(byte[]... parts) {
        int n = 0;
        for (byte[] p : parts) {
            n += p.length;
        }
        byte[] out = new byte[n];
        int pos = 0;
        for (byte[] p : parts) {
            System.arraycopy(p, 0, out, pos, p.length);
            pos += p.length;
        }
        return out;
    }

    static byte[] bytes(int... vals) {
        byte[] b = new byte[vals.length];
        for (int i = 0; i < vals.length; i++) {
            b[i] = (byte) vals[i];
        }
        return b;
    }
}
