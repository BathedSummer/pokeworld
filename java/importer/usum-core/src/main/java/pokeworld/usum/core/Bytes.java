package pokeworld.usum.core;

/** 字节读取/写入辅助：USUM CCI 的容器字段全部是小端；GARC 头部的字节序与版本各为 u16。 */
public final class Bytes {
    private Bytes() {
    }

    public static int u8(byte[] b, int o) {
        return b[o] & 0xFF;
    }

    public static int u16le(byte[] b, int o) {
        return (b[o] & 0xFF) | ((b[o + 1] & 0xFF) << 8);
    }

    public static int u16be(byte[] b, int o) {
        return ((b[o] & 0xFF) << 8) | (b[o + 1] & 0xFF);
    }

    public static long u32le(byte[] b, int o) {
        return (b[o] & 0xFFL)
                | ((b[o + 1] & 0xFFL) << 8)
                | ((b[o + 2] & 0xFFL) << 16)
                | ((b[o + 3] & 0xFFL) << 24);
    }

    public static long u64le(byte[] b, int o) {
        return u32le(b, o) | (u32le(b, o + 4) << 32);
    }

    public static void putU16le(byte[] b, int o, int v) {
        b[o] = (byte) v;
        b[o + 1] = (byte) (v >>> 8);
    }

    public static void putU32le(byte[] b, int o, long v) {
        b[o] = (byte) v;
        b[o + 1] = (byte) (v >>> 8);
        b[o + 2] = (byte) (v >>> 16);
        b[o + 3] = (byte) (v >>> 24);
    }

    public static void putU64le(byte[] b, int o, long v) {
        putU32le(b, o, v);
        putU32le(b, o + 4, v >>> 32);
    }

    public static long alignUp(long v, long alignment) {
        if (alignment <= 0) {
            throw new IllegalArgumentException("alignment must be positive: " + alignment);
        }
        return ((v + alignment - 1) / alignment) * alignment;
    }

    /** 小写十六进制字符串（每字节两位）。 */
    public static String hex(byte[] b) {
        return hex(b, 0, b == null ? 0 : b.length);
    }

    public static String hex(byte[] b, int off, int len) {
        StringBuilder sb = new StringBuilder(len * 2);
        for (int i = 0; i < len; i++) {
            sb.append(Character.forDigit((b[off + i] >>> 4) & 0xF, 16));
            sb.append(Character.forDigit(b[off + i] & 0xF, 16));
        }
        return sb.toString();
    }

    /** 8 位大写十六进制，用于 u32 字段。 */
    public static String hexU32(long v) {
        String s = Long.toHexString(v & 0xFFFFFFFFL).toUpperCase();
        return "00000000".substring(s.length()) + s;
    }

    /** 16 位大写十六进制，用于 u64 字段（Title ID）。 */
    public static String hexU64(long v) {
        String s = Long.toHexString(v).toUpperCase();
        return "0000000000000000".substring(s.length()) + s;
    }

    /** 将 4 字节魔数显示为可读文本（不可打印字节显示为 \xNN）。 */
    public static String ascii(byte[] b, int off, int len) {
        StringBuilder sb = new StringBuilder(len);
        for (int i = 0; i < len; i++) {
            int c = b[off + i] & 0xFF;
            if (c >= 0x20 && c < 0x7F) {
                sb.append((char) c);
            } else {
                sb.append(String.format("\\x%02X", c));
            }
        }
        return sb.toString();
    }
}
