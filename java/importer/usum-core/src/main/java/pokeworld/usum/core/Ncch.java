package pokeworld.usum.core;

/**
 * NCCH 头解析（CCI 分区 0 的内容）。
 *
 * <p>所有字段相对 NCCH 基址（= NCSD 分区 0 偏移），小端：
 * <ul>
 *   <li>0x100："NCCH" 魔数</li>
 *   <li>0x104：内容大小（媒体单元 × 0x200）</li>
 *   <li>0x118：程序 ID（u64，即 Title ID）</li>
 *   <li>0x150：产品码（16 字节 ASCII，NUL 结尾）</li>
 *   <li>0x188：标志位 8 字节；flags[3] = 加密方式，flags[7] bit 2 (0x04) = NoCrypto</li>
 *   <li>0x1B0 / 0x1B4：RomFS 偏移 / 大小（媒体单元 × 0x200，相对 NCCH 基址）</li>
 *   <li>0x1B8 / 0x1BC：ExeFS 偏移 / 大小（媒体单元 × 0x200）</li>
 * </ul>
 * 实测 USUM（CTR-P-A2AA）：RomFS 偏移字段在 0x1B0、大小在 0x1B4（0x1B8 为 ExeFS 偏移）。
 */
public final class Ncch {
    public static final int MEDIA_UNIT = 0x200;
    private static final int HEADER_BYTES = 0xC0; // 覆盖 0x100..0x1C0

    private final long baseOffset;
    private final long contentSize;
    private final long programId;
    private final String productCode;
    private final byte[] flags;
    private final boolean noCrypto;
    private final int cryptoMethod;
    private final long romFsOffset;
    private final long romFsSize;
    private final long exeFsOffset;
    private final long exeFsSize;

    private Ncch(long baseOffset, long contentSize, long programId, String productCode, byte[] flags,
                 boolean noCrypto, int cryptoMethod, long romFsOffset, long romFsSize,
                 long exeFsOffset, long exeFsSize) {
        this.baseOffset = baseOffset;
        this.contentSize = contentSize;
        this.programId = programId;
        this.productCode = productCode;
        this.flags = flags;
        this.noCrypto = noCrypto;
        this.cryptoMethod = cryptoMethod;
        this.romFsOffset = romFsOffset;
        this.romFsSize = romFsSize;
        this.exeFsOffset = exeFsOffset;
        this.exeFsSize = exeFsSize;
    }

    /**
     * 解析 NCCH 头。base 为 NCCH 基址，base + ncchPartitionSize 为分区范围。
     *
     * @throws FormatException          魔数/字段非法
     * @throws EncryptedImageException  NoCrypto 未置位（镜像仍加密）
     */
    public static Ncch parse(ByteSource src, long base, long ncchPartitionSize) {
        if (base < 0 || ncchPartitionSize < 0x400 || base + HEADER_BYTES + 0x100 > src.size()) {
            throw new FormatException("NCCH 头超出镜像范围：基址 0x" + Long.toHexString(Math.max(0, base))
                    + "，分区大小 " + ncchPartitionSize + "，镜像大小 " + src.size() + " 字节");
        }
        byte[] h = src.readFully(base + 0x100, HEADER_BYTES);
        if (!(h[0] == 'N' && h[1] == 'C' && h[2] == 'C' && h[3] == 'H')) {
            throw new FormatException("不是 NCCH：偏移 0x" + Long.toHexString(base + 0x100)
                    + " 处魔数为 \"" + Bytes.ascii(h, 0, 4) + "\"，期望 \"NCCH\"");
        }
        long contentSize = Bytes.u32le(h, 0x04) * MEDIA_UNIT;
        if (contentSize == 0 || base + contentSize > src.size()) {
            throw new FormatException("NCCH 内容大小无效或超出镜像范围：内容大小 0x" + Long.toHexString(contentSize)
                    + "，基址 0x" + Long.toHexString(base) + "，镜像大小 " + src.size() + " 字节");
        }
        long programId = Bytes.u64le(h, 0x18);
        String productCode = readProductCode(h, 0x50);
        byte[] flags = new byte[8];
        System.arraycopy(h, 0x88, flags, 0, 8);
        int cryptoMethod = flags[3] & 0xFF;
        boolean noCrypto = (flags[7] & 0x04) != 0;
        long romFsRel = Bytes.u32le(h, 0xB0);
        long romFsSizeUnits = Bytes.u32le(h, 0xB4);
        long exeFsRel = Bytes.u32le(h, 0xB8);
        long exeFsSizeUnits = Bytes.u32le(h, 0xBC);
        if (!noCrypto) {
            throw new EncryptedImageException("该 CCI 的 NCCH 未置位 NoCrypto（flags[7] bit 0x04 为 0，cryptoMethod=" + cryptoMethod
                    + "）。本导入器不实现解密/密钥，请先提供已解密的镜像（CIA 转 CCI 时需完成解密）。");
        }
        if (romFsRel == 0 || romFsSizeUnits == 0) {
            throw new FormatException("NCCH 未包含 RomFS：偏移单元=" + romFsRel + "，大小单元=" + romFsSizeUnits);
        }
        long romFsOffset = base + romFsRel * MEDIA_UNIT;
        long romFsSize = romFsSizeUnits * MEDIA_UNIT;
        if (romFsOffset + romFsSize > src.size()) {
            throw new FormatException("RomFS 超出镜像范围：偏移 0x" + Long.toHexString(romFsOffset)
                    + "，大小 0x" + Long.toHexString(romFsSize) + "，镜像大小 " + src.size() + " 字节");
        }
        long exeFsOffset = exeFsRel == 0 ? 0 : base + exeFsRel * MEDIA_UNIT;
        long exeFsSize = exeFsSizeUnits * MEDIA_UNIT;
        return new Ncch(base, contentSize, programId, productCode, flags, noCrypto, cryptoMethod,
                romFsOffset, romFsSize, exeFsOffset, exeFsSize);
    }

    private static String readProductCode(byte[] h, int off) {
        int len = 0;
        while (len < 16 && h[off + len] != 0) {
            len++;
        }
        if (len == 0) {
            throw new FormatException("NCCH 产品码为空（0x150 处全为 NUL 或首字节为 NUL）");
        }
        StringBuilder sb = new StringBuilder(len);
        for (int i = 0; i < len; i++) {
            int c = h[off + i] & 0xFF;
            if (c < 0x20 || c > 0x7E) {
                throw new FormatException("NCCH 产品码包含不可打印字节 0x" + String.format("%02X", c) + "（0x150 起第 " + i + " 字节）");
            }
            sb.append((char) c);
        }
        // 去掉尾部空格（部分镜像以空格填充）
        int end = sb.length();
        while (end > 0 && sb.charAt(end - 1) == ' ') {
            end--;
        }
        if (end == 0) {
            throw new FormatException("NCCH 产品码为空（0x150 处均为空格）");
        }
        return sb.substring(0, end);
    }

    public long baseOffset() {
        return baseOffset;
    }

    public long contentSize() {
        return contentSize;
    }

    public long programId() {
        return programId;
    }

    /** 16 位大写十六进制 Title ID，例如 "00040000001B5000"。 */
    public String titleId() {
        return Bytes.hexU64(programId);
    }

    public String productCode() {
        return productCode;
    }

    public byte[] flags() {
        return flags.clone();
    }

    public String flagsHex() {
        return Bytes.hex(flags);
    }

    public boolean noCrypto() {
        return noCrypto;
    }

    public int cryptoMethod() {
        return cryptoMethod;
    }

    public long romFsOffset() {
        return romFsOffset;
    }

    public long romFsSize() {
        return romFsSize;
    }

    public long exeFsOffset() {
        return exeFsOffset;
    }

    public long exeFsSize() {
        return exeFsSize;
    }
}
