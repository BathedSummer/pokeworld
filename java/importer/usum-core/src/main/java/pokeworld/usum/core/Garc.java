package pokeworld.usum.core;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/**
 * GARC（CRAG 容器，v6）解析：只读取表区（头、OTAF、BTAF），不把整个容器读入内存。
 *
 * <p>布局（已对真实 USUM a/0/8/6 等 GARC 验证）：
 * <pre>
 *   +0x00 "CRAG"；+0x04 u32LE 头长；+0x08 u16LE 字节序标记(0xFEFF)；+0x0A u16BE 版本(6，磁盘字节 00 06)；
 *   +0x0C u32 = 4；+0x10 u32 数据段偏移；+0x14 u32 文件大小；...
 *   headerSize 处：
 *     "OTAF" u32 长度 u16 条目数 u16 0xFFFF，随后条目数 × u32 偏移（相对 BTAF 块的条目位置）
 *     "BTAF" u32 长度 u32 条目数，随后条目数据；
 *     条目 i 的位置 = BTAF + OTAF[i] + 0x0C；内容 = u32 mask（bit k = 第 k 个子文件存在），
 *       随后每个置位 bit：u32 start, u32 end, u32 lengthHint（start/end 相对数据段起点）
 *     （实测真实 GARC 在 BTAF 后还有一个 12 字节的 "BMIF" 段，dataOffset 指向数据段）
 * </pre>
 */
public final class Garc {
    public static final int HEADER_MIN_SIZE = 0x24;
    /** USUM 使用的 GARC 版本（CRAG v6）。 */
    public static final int SUPPORTED_VERSION = 6;
    public static final int MAX_TABLE_BYTES = 64 * 1024 * 1024;

    public static final int KIND_EMPTY = 0;
    public static final int KIND_RAW = 1;
    public static final int KIND_LZ11 = 2;
    public static final int KIND_OTHER = 3;

    /** 一个子文件（GARC 条目内按 bit 序号编号）。start/end 相对 GARC 数据段起点。 */
    public static final class SubFile {
        private final int index;
        private final long start;
        private final long end;
        private final long lengthHint;

        SubFile(int index, long start, long end, long lengthHint) {
            this.index = index;
            this.start = start;
            this.end = end;
            this.lengthHint = lengthHint;
        }

        public int index() {
            return index;
        }

        public long start() {
            return start;
        }

        public long end() {
            return end;
        }

        /** 原始（可能压缩）数据字节数 = end - start。 */
        public long rawSize() {
            return end - start;
        }

        /** BTAF 中记录的第三个 u32（实测接近压缩流长度，解码不依赖它）。 */
        public long lengthHint() {
            return lengthHint;
        }

        public boolean isEmpty() {
            return end <= start;
        }
    }

    /** 一个逻辑条目，可含 0..32 个子文件。 */
    public static final class Entry {
        private final int index;
        private final int mask;
        private final List<SubFile> subFiles;

        Entry(int index, int mask, List<SubFile> subFiles) {
            this.index = index;
            this.mask = mask;
            this.subFiles = Collections.unmodifiableList(subFiles);
        }

        public int index() {
            return index;
        }

        public int mask() {
            return mask;
        }

        public List<SubFile> subFiles() {
            return subFiles;
        }

        /**
         * mask 未置位任何子文件（等价于 mask == 0）时为空。
         * 注意：与 evidence/探针口径一致——mask 置位但子文件区间为 0 长度的条目仍视为“非空条目”。
         */
        public boolean isEmpty() {
            return subFiles.isEmpty();
        }

        /** 是否至少有一个子文件带实际数据（end &gt; start）。 */
        public boolean hasPayload() {
            for (SubFile s : subFiles) {
                if (!s.isEmpty()) {
                    return true;
                }
            }
            return false;
        }

        public int nonEmptySubFiles() {
            int n = 0;
            for (SubFile s : subFiles) {
                if (!s.isEmpty()) {
                    n++;
                }
            }
            return n;
        }
    }

    /** 解出一个子文件后的结果：data 为解压/原始字节，lz11 表示是否经过 LZ11 解压。 */
    public static final class Extraction {
        public final byte[] data;
        public final boolean lz11;
        public final long rawSize;

        Extraction(byte[] data, boolean lz11, long rawSize) {
            this.data = data;
            this.lz11 = lz11;
            this.rawSize = rawSize;
        }
    }

    private final ByteSource src;
    private final long base;
    private final long containerSize;
    private final int headerSize;
    private final int byteOrder;
    private final int version;
    private final long dataOffset;
    private final long declaredFileSize;
    private final long dataSize;
    private final long otafLength;
    private final long btafLength;
    private final List<Entry> entries;

    private Garc(ByteSource src, long base, long containerSize, int headerSize, int byteOrder, int version,
                 long dataOffset, long declaredFileSize, long dataSize, long otafLength, long btafLength,
                 List<Entry> entries) {
        this.src = src;
        this.base = base;
        this.containerSize = containerSize;
        this.headerSize = headerSize;
        this.byteOrder = byteOrder;
        this.version = version;
        this.dataOffset = dataOffset;
        this.declaredFileSize = declaredFileSize;
        this.dataSize = dataSize;
        this.otafLength = otafLength;
        this.btafLength = btafLength;
        this.entries = Collections.unmodifiableList(entries);
    }

    /** 检查 file 开头的 4 字节是否为 "CRAG"（不抛异常；文件过小或读失败返回 false）。 */
    public static boolean looksLikeGarc(ByteSource src, long base, long size) {
        if (src == null || size < HEADER_MIN_SIZE || base < 0 || base > src.size() - HEADER_MIN_SIZE) {
            return false;
        }
        try {
            byte[] m = src.readFully(base, 4);
            return m[0] == 'C' && m[1] == 'R' && m[2] == 'A' && m[3] == 'G';
        } catch (UsumException e) {
            return false;
        }
    }

    /**
     * 仅探测 base 处是否存在 CRAG 头（不要求调用方提供容器大小）：供 0 字节 RomFS 文件的
     * “GARC 别名”探测使用（真实 USUM 有 65 个 0 字节条目与随后 GARC 共用偏移）。
     */
    public static boolean looksLikeGarcAt(ByteSource src, long base) {
        return looksLikeGarc(src, base, HEADER_MIN_SIZE);
    }

    /** 解析位于 base（绝对偏移）、大小 containerSize 的 GARC。 */
    public static Garc open(ByteSource src, long base, long containerSize) {
        if (base < 0 || containerSize < HEADER_MIN_SIZE || base > src.size() || containerSize > src.size() - base) {
            throw new FormatException("GARC 范围无效：偏移 " + base + "，大小 " + containerSize
                    + "，所在文件大小 " + src.size() + " 字节");
        }
        byte[] h = src.readFully(base, HEADER_MIN_SIZE);
        if (!(h[0] == 'C' && h[1] == 'R' && h[2] == 'A' && h[3] == 'G')) {
            throw new FormatException("不是 GARC：魔数为 \"" + Bytes.ascii(h, 0, 4) + "\"，期望 \"CRAG\"");
        }
        long headerSizeL = Bytes.u32le(h, 4);
        if (headerSizeL < HEADER_MIN_SIZE || headerSizeL > containerSize || headerSizeL > MAX_TABLE_BYTES) {
            throw new FormatException("GARC 头长度无效：" + headerSizeL + "（容器 " + containerSize + " 字节）");
        }
        int headerSize = (int) headerSizeL;
        int byteOrder = Bytes.u16le(h, 8);
        // 版本号在 0x0A 处按大端 16 位存储（实测真实 GARC 为 "00 06"）
        int version = ((h[0x0A] & 0xFF) << 8) | (h[0x0B] & 0xFF);
        if (byteOrder != 0xFEFF) {
            throw new FormatException("GARC 字节序标记异常：0x" + Integer.toHexString(byteOrder) + "（期望 0xFEFF，磁盘字节 FF FE）");
        }
        if (version != SUPPORTED_VERSION) {
            throw new FormatException("不支持的 GARC 版本：" + version + "（本导入器仅支持 v6 / CRAG）");
        }
        long dataOffset = Bytes.u32le(h, 0x10);
        long declaredFileSize = Bytes.u32le(h, 0x14);
        if (dataOffset < headerSizeL || dataOffset > containerSize) {
            throw new FormatException("GARC 数据段偏移无效：" + dataOffset + "（头长 " + headerSizeL
                    + "，容器 " + containerSize + " 字节）");
        }

        // OTAF
        byte[] otaf = src.readFully(base + headerSizeL, 0x0C);
        if (!(otaf[0] == 'O' && otaf[1] == 'T' && otaf[2] == 'A' && otaf[3] == 'F')) {
            throw new FormatException("GARC 缺少 OTAF 段：偏移 0x" + Long.toHexString(headerSizeL)
                    + " 处为 \"" + Bytes.ascii(otaf, 0, 4) + "\"");
        }
        long otafLength = Bytes.u32le(otaf, 4);
        int count = Bytes.u16le(otaf, 8);
        if (otafLength < 0x0C || otafLength > MAX_TABLE_BYTES || headerSizeL + otafLength > containerSize) {
            throw new FormatException("GARC OTAF 段长度无效：" + otafLength);
        }
        if (count == 0) {
            throw new FormatException("GARC OTAF 条目数为 0");
        }
        if (otafLength < 0x0C + 4L * count) {
            throw new FormatException("GARC OTAF 段过小：" + otafLength + " 字节不足以容纳 " + count + " 个偏移（需要 "
                    + (0x0C + 4L * count) + "）");
        }

        // BTAF
        long btafRel = headerSizeL + otafLength;
        if (btafRel + 0x0C > containerSize) {
            throw new FormatException("GARC 缺少 BTAF 段：BTAF 偏移 0x" + Long.toHexString(btafRel) + " 超出容器");
        }
        byte[] btafHdr = src.readFully(base + btafRel, 0x0C);
        if (!(btafHdr[0] == 'B' && btafHdr[1] == 'T' && btafHdr[2] == 'A' && btafHdr[3] == 'F')) {
            throw new FormatException("GARC 缺少 BTAF 段：偏移 0x" + Long.toHexString(btafRel)
                    + " 处为 \"" + Bytes.ascii(btafHdr, 0, 4) + "\"");
        }
        long btafLength = Bytes.u32le(btafHdr, 4);
        if (btafLength < 0x0C || btafLength > MAX_TABLE_BYTES || btafRel + btafLength > containerSize) {
            throw new FormatException("GARC BTAF 段长度无效：" + btafLength);
        }
        if (btafRel + btafLength > dataOffset) {
            throw new FormatException("GARC 表区与数据段重叠：BTAF 末尾 0x" + Long.toHexString(btafRel + btafLength)
                    + " > dataOffset 0x" + Long.toHexString(dataOffset));
        }

        // 数据段上限（fileSize 字段可能为 0 或大于容器；取较小者）
        long dataSize = containerSize - dataOffset;
        if (declaredFileSize != 0) {
            if (declaredFileSize < dataOffset) {
                throw new FormatException("GARC 文件大小字段无效：" + declaredFileSize + " 小于数据段偏移 " + dataOffset);
            }
            if (declaredFileSize <= containerSize) {
                dataSize = Math.min(dataSize, declaredFileSize - dataOffset);
            }
        }

        byte[] rels = src.readFully(base + headerSizeL + 0x0C, count * 4);
        byte[] btaf = src.readFully(base + btafRel, (int) btafLength);

        List<Entry> entries = new ArrayList<>(count);
        for (int i = 0; i < count; i++) {
            long rel = Bytes.u32le(rels, i * 4);
            long pos = rel + 0x0C;
            if (pos < 0 || pos + 4 > btafLength) {
                throw new FormatException("GARC 条目 " + i + " 的 BTAF 偏移越界：OTAF[" + i + "]=" + rel
                        + "（BTAF 长度 " + btafLength + "）");
            }
            int mask = (int) Bytes.u32le(btaf, (int) pos);
            int bits = Integer.bitCount(mask);
            if (pos + 4 + 12L * bits > btafLength) {
                throw new FormatException("GARC 条目 " + i + " 的子文件表越界：需要 " + (pos + 4 + 12L * bits)
                        + " 字节，BTAF 长度 " + btafLength);
            }
            List<SubFile> subs = new ArrayList<>(bits);
            int p = (int) pos + 4;
            int subIndex = 0;
            for (int b = 0; b < 32; b++) {
                if ((mask & (1 << b)) == 0) {
                    continue;
                }
                long start = Bytes.u32le(btaf, p);
                long end = Bytes.u32le(btaf, p + 4);
                long lenHint = Bytes.u32le(btaf, p + 8);
                p += 12;
                if (end < start) {
                    throw new FormatException("GARC 条目 " + i + " 子文件 " + subIndex + " 范围无效：start=" + start
                            + " end=" + end);
                }
                if (end > dataSize) {
                    throw new FormatException("GARC 条目 " + i + " 子文件 " + subIndex + " 超出数据段：end=" + end
                            + "，数据段大小 " + dataSize);
                }
                // 若 mask 中出现与子文件序号不一致的位，按位位次递增编号更直观：此处 subIndex 依 bit 顺序递增
                subs.add(new SubFile(subIndex, start, end, lenHint));
                subIndex++;
            }
            entries.add(new Entry(i, mask, subs));
        }
        return new Garc(src, base, containerSize, headerSize, byteOrder, version, dataOffset, declaredFileSize,
                dataSize, otafLength, btafLength, entries);
    }

    public int entryCount() {
        return entries.size();
    }

    public List<Entry> entries() {
        return entries;
    }

    public Entry entry(int index) {
        if (index < 0 || index >= entries.size()) {
            throw new EntryNotFoundException("GARC 条目索引越界：" + index + "（共 " + entries.size() + " 个条目）");
        }
        return entries.get(index);
    }

    /** mask 非零（至少声明了一个子文件）的条目数：与 evidence/探针“nonempty”口径一致。 */
    public int nonEmptyEntryCount() {
        int n = 0;
        for (Entry e : entries) {
            if (!e.isEmpty()) {
                n++;
            }
        }
        return n;
    }

    /** 至少有一个子文件带数据（end &gt; start）的条目数；其余为 0 长度占位条目。 */
    public int dataEntryCount() {
        int n = 0;
        for (Entry e : entries) {
            if (e.hasPayload()) {
                n++;
            }
        }
        return n;
    }

    /** 含 2 个及以上非空子文件的条目数。 */
    public int multiSubFileEntryCount() {
        int n = 0;
        for (Entry e : entries) {
            if (e.nonEmptySubFiles() > 1) {
                n++;
            }
        }
        return n;
    }

    /** 所有条目的原始字节总数（end-start 求和）。 */
    public long totalRawBytes() {
        long n = 0;
        for (Entry e : entries) {
            for (SubFile s : e.subFiles()) {
                n += s.rawSize();
            }
        }
        return n;
    }

    public SubFile subFile(int entryIndex, int subIndex) {
        Entry e = entry(entryIndex);
        List<SubFile> subs = e.subFiles();
        if (subIndex < 0 || subIndex >= subs.size()) {
            throw new EntryNotFoundException("GARC 条目 " + entryIndex + " 没有子文件索引 " + subIndex
                    + "（该条目有 " + subs.size() + " 个子文件）");
        }
        return subs.get(subIndex);
    }

    /** 读取子文件的原始（未解压）字节。 */
    public byte[] readRaw(int entryIndex, int subIndex) {
        SubFile s = subFile(entryIndex, subIndex);
        long n = s.rawSize();
        if (n > Integer.MAX_VALUE - 8) {
            throw new UsumException("子文件过大（" + n + " 字节），不能整体读入内存：条目 " + entryIndex + " 子文件 " + subIndex);
        }
        if (n == 0) {
            return new byte[0];
        }
        return src.readFully(base + dataOffset + s.start, (int) n);
    }

    /** 读取子文件；若以 0x11 开头则按 LZ11 解压，否则原样返回。 */
    public Extraction extract(int entryIndex, int subIndex) {
        SubFile s = subFile(entryIndex, subIndex);
        byte[] raw = readRaw(entryIndex, subIndex);
        if (Lz11.looksCompressed(raw, 0)) {
            byte[] data = Lz11.decompress(raw);
            return new Extraction(data, true, s.rawSize());
        }
        return new Extraction(raw, false, s.rawSize());
    }

    /** 子文件数据类别：EMPTY / RAW / LZ11 / OTHER（LZ10 等）。 */
    public int kind(int entryIndex, int subIndex) {
        SubFile s = subFile(entryIndex, subIndex);
        if (s.isEmpty()) {
            return KIND_EMPTY;
        }
        byte[] head = src.readFully(base + dataOffset + s.start, (int) Math.min(4, s.rawSize()));
        if (head.length >= 4 && (head[0] & 0xFF) == Lz11.MAGIC) {
            return KIND_LZ11;
        }
        if (head.length >= 1 && (head[0] & 0xFF) == 0x10) {
            return KIND_OTHER;
        }
        return KIND_RAW;
    }

    /**
     * 子文件解压后大小的提示（不完整解码）：LZ11 返回 24 位声明长度；RAW 返回原始大小；
     * EMPTY 返回 0；OTHER 返回 -1。
     */
    public long decompressedSizeHint(int entryIndex, int subIndex) {
        SubFile s = subFile(entryIndex, subIndex);
        if (s.isEmpty()) {
            return 0;
        }
        int k = kind(entryIndex, subIndex);
        if (k == KIND_LZ11) {
            return Lz11.declaredSize(readRaw(entryIndex, subIndex), 0);
        }
        if (k == KIND_RAW) {
            return s.rawSize();
        }
        return -1;
    }

    public int headerSize() {
        return headerSize;
    }

    /** 头部 0x08 处 u16 字节序标记，应为 0xFEFF（磁盘上存为 FF FE，按小端读取即 0xFEFF）。 */
    public int byteOrder() {
        return byteOrder;
    }

    public int version() {
        return version;
    }

    public long dataOffset() {
        return dataOffset;
    }

    public long declaredFileSize() {
        return declaredFileSize;
    }

    public long dataSize() {
        return dataSize;
    }

    public long otafLength() {
        return otafLength;
    }

    public long btafLength() {
        return btafLength;
    }

    public long base() {
        return base;
    }

    public long containerSize() {
        return containerSize;
    }

    @Override
    public String toString() {
        return "Garc(v" + version + ", entries=" + entries.size() + ", nonEmpty=" + nonEmptyEntryCount()
                + ", dataOffset=" + dataOffset + ", size=" + containerSize + ")";
    }
}
