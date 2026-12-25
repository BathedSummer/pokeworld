package pokeworld.usum.core;

/**
 * LZ11（Nintendo 3DS/GBA 系 LZ 变体）解压。
 *
 * <p>格式（已对真实 USUM CCI 数据验证）：
 * <pre>
 *   4 字节头：0x11 + 24 位小端解压后长度（0 表示空）
 *   随后是若干组：1 字节 flag（从最高位 bit7 起逐位处理），
 *     bit=0：字面量，读 1 字节原样输出
 *     bit=1：压缩块，读控制字节 b0，按 b0 高 4 位分三种分支：
 *       b0&gt;&gt;4 == 0：再读 b1,b2；len = (((b0&amp;0xF)&lt;&lt;4)|(b1&gt;&gt;4)) + 0x11；disp = (((b1&amp;0xF)&lt;&lt;8)|b2) + 1
 *       b0&gt;&gt;4 == 1：再读 b1,b2,b3；len = (((b0&amp;0xF)&lt;&lt;12)|(b1&lt;&lt;4)|(b2&gt;&gt;4)) + 0x111；disp = (((b2&amp;0xF)&lt;&lt;8)|b3) + 1
 *       其他：      再读 b1；len = (b0&gt;&gt;4) + 1；disp = (((b0&amp;0xF)&lt;&lt;8)|b1) + 1
 *     从输出缓冲区向前 disp 字节复制 len 字节（允许重叠，逐字节复制）。
 * </pre>
 * 解压到声明的输出长度即停止；流尾允许有填充字节（GARC 的 end 为对齐填充）。
 */
public final class Lz11 {
    public static final int MAGIC = 0x11;
    /** 24 位长度字段的最大值 = 16 MiB - 1。 */
    public static final int MAX_DECOMPRESSED_SIZE = 0xFFFFFF;

    private Lz11() {
    }

    /** 解码结果：data 为解压后的数据，consumed 为从输入起点实际消耗的字节数。 */
    public static final class Result {
        public final byte[] data;
        public final int consumed;

        Result(byte[] data, int consumed) {
            this.data = data;
            this.consumed = consumed;
        }
    }

    /** 解压整个数组（从下标 0 开始）。 */
    public static byte[] decompress(byte[] src) {
        if (src == null) {
            throw new Lz11Exception("LZ11 输入为 null");
        }
        return decode(src, 0, src.length).data;
    }

    /** 解压 src[off..off+len)。 */
    public static byte[] decompress(byte[] src, int off, int len) {
        return decode(src, off, len).data;
    }

    /**
     * 若 src 从 off 起是 LZ11 压缩流的开头则返回 true：首字节为魔数 0x11 且至少有 4 字节头；
     * 越界或数据不足 4 字节时返回 false（3 字节的 0x11 开头数据按原样处理，不当作 LZ11）。
     */
    public static boolean looksCompressed(byte[] src, int off) {
        return src != null && off >= 0 && off <= src.length - 4 && (src[off] & 0xFF) == MAGIC;
    }

    /** 从 src[off..off+len) 解压；返回解码数据与消耗字节数。非法输入抛 {@link Lz11Exception}。 */
    public static Result decode(byte[] src, int off, int len) {
        if (src == null) {
            throw new Lz11Exception("LZ11 输入为 null");
        }
        if (off < 0 || len < 0 || off > src.length - len) {
            throw new Lz11Exception("LZ11 输入范围无效：off=" + off + " len=" + len + " 数组长度=" + src.length);
        }
        if (len < 4) {
            throw new Lz11Exception("LZ11 数据过短：至少需要 4 字节头，实际只有 " + len + " 字节");
        }
        int magic = src[off] & 0xFF;
        if (magic != MAGIC) {
            throw new Lz11Exception(String.format("不是 LZ11 压缩流：首字节应为 0x11，实际为 0x%02X", magic));
        }
        int size = (src[off + 1] & 0xFF) | ((src[off + 2] & 0xFF) << 8) | ((src[off + 3] & 0xFF) << 16);
        int in = off + 4;
        int end = off + len;
        byte[] out = new byte[size];
        int op = 0;

        while (op < size) {
            if (in >= end) {
                throw new Lz11Exception("LZ11 数据被截断：已解压 " + op + " / " + size + " 字节时输入耗尽");
            }
            int flags = src[in++] & 0xFF;
            for (int bit = 7; bit >= 0 && op < size; bit--) {
                if ((flags & (1 << bit)) == 0) {
                    // 字面量
                    if (in >= end) {
                        throw new Lz11Exception("LZ11 字面量被截断：已解压 " + op + " / " + size + " 字节");
                    }
                    out[op++] = src[in++];
                } else {
                    // 压缩块
                    if (in >= end) {
                        throw new Lz11Exception("LZ11 压缩块被截断（缺少控制字节）：已解压 " + op + " / " + size + " 字节");
                    }
                    int b0 = src[in++] & 0xFF;
                    int length;
                    int disp;
                    int top = b0 >> 4;
                    if (top == 0) {
                        if (end - in < 2) {
                            throw new Lz11Exception("LZ11 压缩块（分支 1）被截断：需要 2 个后续字节，剩余 " + (end - in) + " 字节");
                        }
                        int b1 = src[in++] & 0xFF;
                        int b2 = src[in++] & 0xFF;
                        length = (((b0 & 0x0F) << 4) | (b1 >> 4)) + 0x11;
                        disp = (((b1 & 0x0F) << 8) | b2) + 1;
                    } else if (top == 1) {
                        if (end - in < 3) {
                            throw new Lz11Exception("LZ11 压缩块（分支 2）被截断：需要 3 个后续字节，剩余 " + (end - in) + " 字节");
                        }
                        int b1 = src[in++] & 0xFF;
                        int b2 = src[in++] & 0xFF;
                        int b3 = src[in++] & 0xFF;
                        length = (((b0 & 0x0F) << 12) | (b1 << 4) | (b2 >> 4)) + 0x111;
                        disp = (((b2 & 0x0F) << 8) | b3) + 1;
                    } else {
                        if (in >= end) {
                            throw new Lz11Exception("LZ11 压缩块（分支 3）被截断：需要 1 个后续字节");
                        }
                        int b1 = src[in++] & 0xFF;
                        length = top + 1;
                        disp = (((b0 & 0x0F) << 8) | b1) + 1;
                    }
                    if (disp > op) {
                        throw new Lz11Exception("LZ11 回溯位移越界：位移 " + disp + " 超过已解压的 " + op + " 字节（输出位置 " + op + "）");
                    }
                    // 容错：若编码器给出的复制长度超出声明输出，按剩余长度截断。
                    int n = Math.min(length, size - op);
                    for (int i = 0; i < n; i++) {
                        out[op] = out[op - disp];
                        op++;
                    }
                }
            }
        }
        return new Result(out, in - off);
    }

    /**
     * 读取压缩流声明的解压长度（不校验完整流）。若数据不是 LZ11 或不足 4 字节返回 -1。
     */
    public static int declaredSize(byte[] src, int off) {
        if (src == null || off < 0 || off + 4 > src.length || (src[off] & 0xFF) != MAGIC) {
            return -1;
        }
        return (src[off + 1] & 0xFF) | ((src[off + 2] & 0xFF) << 8) | ((src[off + 3] & 0xFF) << 16);
    }
}
