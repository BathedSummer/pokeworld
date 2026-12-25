package pokeworld.usum.core;

/**
 * CCI（NCSD 容器）头解析。
 *
 * <p>布局（小端）：
 * <ul>
 *   <li>0x100："NCSD" 魔数</li>
 *   <li>0x104：媒体大小（媒体单元，1 单元 = 0x200 字节）</li>
 *   <li>0x120：分区 0 的偏移（媒体单元）与大小（媒体单元）；CCI 的 NCCH 位于分区 0</li>
 * </ul>
 */
public final class Ncsd {
    public static final int MAGIC_OFFSET = 0x100;
    public static final int PARTITION_TABLE_OFFSET = 0x120;
    public static final int MEDIA_UNIT = 0x200;
    private static final int HEADER_BYTES = 0x40; // 0x100..0x140

    private final long mediaSizeUnits;
    private final long partitionOffsetUnits;
    private final long partitionSizeUnits;

    private Ncsd(long mediaSizeUnits, long partitionOffsetUnits, long partitionSizeUnits) {
        this.mediaSizeUnits = mediaSizeUnits;
        this.partitionOffsetUnits = partitionOffsetUnits;
        this.partitionSizeUnits = partitionSizeUnits;
    }

    /** 解析 NCSD 头。src 为整个 CCI 文件（或等价的字节源）。 */
    public static Ncsd parse(ByteSource src) {
        if (src.size() < MAGIC_OFFSET + HEADER_BYTES) {
            throw new FormatException("文件过小，不是 NCSD/CCI 镜像：仅 " + src.size() + " 字节");
        }
        byte[] h = src.readFully(MAGIC_OFFSET, HEADER_BYTES);
        if (!(h[0] == 'N' && h[1] == 'C' && h[2] == 'S' && h[3] == 'D')) {
            throw new FormatException("不是 NCSD 镜像：0x100 处魔数为 \"" + Bytes.ascii(h, 0, 4) + "\"，期望 \"NCSD\"");
        }
        long mediaSizeUnits = Bytes.u32le(h, 4);
        long partOffsetUnits = Bytes.u32le(h, PARTITION_TABLE_OFFSET - MAGIC_OFFSET);
        long partSizeUnits = Bytes.u32le(h, PARTITION_TABLE_OFFSET - MAGIC_OFFSET + 4);
        if (partOffsetUnits == 0 || partSizeUnits == 0) {
            throw new FormatException("NCSD 分区 0 为空（偏移单元=" + partOffsetUnits + "，大小单元=" + partSizeUnits + "），无法定位 NCCH");
        }
        long ncchOffset = partOffsetUnits * MEDIA_UNIT;
        long ncchSize = partSizeUnits * MEDIA_UNIT;
        if (ncchOffset + ncchSize > src.size()) {
            throw new FormatException("NCSD 分区 0 超出镜像范围：偏移 0x" + Long.toHexString(ncchOffset)
                    + "，大小 0x" + Long.toHexString(ncchSize) + "，镜像大小 " + src.size() + " 字节");
        }
        return new Ncsd(mediaSizeUnits, partOffsetUnits, partSizeUnits);
    }

    /** 媒体大小（0x200 字节单元数）。 */
    public long mediaSizeUnits() {
        return mediaSizeUnits;
    }

    /** 分区 0（NCCH）在镜像中的字节偏移。 */
    public long ncchOffset() {
        return partitionOffsetUnits * MEDIA_UNIT;
    }

    /** 分区 0 的字节大小。 */
    public long ncchSize() {
        return partitionSizeUnits * MEDIA_UNIT;
    }
}
