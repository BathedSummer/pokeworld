package pokeworld.usum.core;

import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.SortedMap;
import java.util.TreeMap;

/**
 * RomFS 解析（USUM CCI 内的 RomFS）。
 *
 * <p>结构（已对真实 USUM 验证）：
 * <ul>
 *   <li>0x00："IVFC" 头；+4 版本 0x10000；+8 master hash 大小；+0x1C/+0x34/+0x4C 各层 block log2；
 *       +0x44 Level 3 数据（逻辑）大小</li>
 *   <li>Level 3 头（物理偏移 = alignUp(0x60 + masterHashSize, 1 &lt;&lt; L1blockLog2)，USUM 为 0x1000）：
 *       +0x00 头长；+0x04 目录哈希表偏移/长度；+0x0C 目录元数据偏移/长度；+0x14 文件哈希表；
 *       +0x1C 文件元数据偏移/长度；+0x24 文件数据偏移</li>
 *   <li>目录元数据条目：u32 parent, nextSibling, firstChild, firstFile, nextHash, nameLen；随后 UTF-16LE 名字；
 *       文件元数据条目：u32 containingDir, nextSibling, u64 dataOffset, u64 size, u32 nextHash, u32 nameLen；UTF-16LE 名字</li>
 *   <li>根目录在目录元数据偏移 0，名字长度 0；nextSibling/firstChild/firstFile 的 0xFFFFFFFF 表示空</li>
 *   <li>文件数据基址（绝对）= romfsOffset + level3Offset + fileDataOffset</li>
 * </ul>
 */
public final class RomFs {
    /** 链表结束/无子项哨兵。 */
    public static final long NONE = 0xFFFFFFFFL;

    /** 一个 RomFS 文件：path 为相对 RomFS 根的 "/" 分隔路径，offset 相对文件数据基址。 */
    public static final class FileEntry {
        private final String path;
        private final long offset;
        private final long size;

        FileEntry(String path, long offset, long size) {
            this.path = path;
            this.offset = offset;
            this.size = size;
        }

        public String path() {
            return path;
        }

        /** 相对 RomFS 文件数据基址的偏移。 */
        public long offset() {
            return offset;
        }

        public long size() {
            return size;
        }

        @Override
        public String toString() {
            return path + " (" + size + " 字节 @+" + offset + ")";
        }
    }

    private final ByteSource src;
    private final long romfsOffset;
    private final long romfsSize;
    private final long level3Offset;
    private final long dataOffset;
    private final long fileDataBase;
    private final long fileDataSize;
    private final SortedMap<String, FileEntry> files;

    private RomFs(ByteSource src, long romfsOffset, long romfsSize, long level3Offset, long dataOffset,
                  long fileDataBase, long fileDataSize, SortedMap<String, FileEntry> files) {
        this.src = src;
        this.romfsOffset = romfsOffset;
        this.romfsSize = romfsSize;
        this.level3Offset = level3Offset;
        this.dataOffset = dataOffset;
        this.fileDataBase = fileDataBase;
        this.fileDataSize = fileDataSize;
        this.files = files;
    }

    /** 解析位于 romfsOffset（绝对偏移）、大小 romfsSize 的 RomFS 区域。 */
    public static RomFs parse(ByteSource src, long romfsOffset, long romfsSize) {
        if (romfsOffset < 0 || romfsSize < 0x100 || romfsOffset > src.size() || romfsSize > src.size() - romfsOffset) {
            throw new FormatException("RomFS 范围无效：偏移 0x" + Long.toHexString(Math.max(0, romfsOffset))
                    + "，大小 " + romfsSize + "，镜像大小 " + src.size() + " 字节");
        }
        byte[] ivfc = src.readFully(romfsOffset, 0x60);
        if (!(ivfc[0] == 'I' && ivfc[1] == 'V' && ivfc[2] == 'F' && ivfc[3] == 'C')) {
            throw new FormatException("不是 RomFS：偏移 0x" + Long.toHexString(romfsOffset) + " 处魔数为 \""
                    + Bytes.ascii(ivfc, 0, 4) + "\"，期望 \"IVFC\"");
        }
        long version = Bytes.u32le(ivfc, 4);
        if (version != 0x10000L) {
            throw new FormatException("不支持的 RomFS IVFC 版本：0x" + Long.toHexString(version) + "（期望 0x10000）");
        }
        long masterHashSize = Bytes.u32le(ivfc, 8);
        int l1BlockLog2 = (int) Bytes.u32le(ivfc, 0x1C);
        int l3BlockLog2 = (int) Bytes.u32le(ivfc, 0x4C);
        long level3Size = Bytes.u64le(ivfc, 0x44);
        int blockLog2 = (l1BlockLog2 >= 9 && l1BlockLog2 <= 20) ? l1BlockLog2 : 12;
        long level3Offset = Bytes.alignUp(0x60 + masterHashSize, 1L << blockLog2);
        if (level3Size < 0x28 || level3Offset > romfsSize || level3Size > romfsSize - level3Offset) {
            throw new FormatException("RomFS 的 Level 3 区域超出 RomFS 范围：Level3 偏移 0x" + Long.toHexString(level3Offset)
                    + "，Level3 大小 0x" + Long.toHexString(level3Size) + "，RomFS 大小 0x" + Long.toHexString(romfsSize)
                    + "（blockLog2=" + l3BlockLog2 + "）");
        }
        byte[] l3 = src.readFully(romfsOffset + level3Offset, 0x28);
        long headerLen = Bytes.u32le(l3, 0);
        if (headerLen < 0x28) {
            throw new FormatException("RomFS Level 3 头长度无效：" + headerLen + "（至少 0x28）");
        }
        long dirMetaOff = Bytes.u32le(l3, 0x0C);
        long dirMetaLen = Bytes.u32le(l3, 0x10);
        long fileMetaOff = Bytes.u32le(l3, 0x1C);
        long fileMetaLen = Bytes.u32le(l3, 0x20);
        long fileDataOff = Bytes.u32le(l3, 0x24);
        requireRange(dirMetaOff, dirMetaLen, level3Size, "RomFS 目录元数据表");
        requireRange(fileMetaOff, fileMetaLen, level3Size, "RomFS 文件元数据表");
        if (fileDataOff > level3Size) {
            throw new FormatException("RomFS 文件数据偏移超出 Level 3：0x" + Long.toHexString(fileDataOff)
                    + " > 0x" + Long.toHexString(level3Size));
        }
        if (dirMetaLen > Integer.MAX_VALUE - 8 || fileMetaLen > Integer.MAX_VALUE - 8) {
            throw new FormatException("RomFS 元数据表过大：目录 " + dirMetaLen + " 字节，文件 " + fileMetaLen + " 字节");
        }
        byte[] dirMeta = src.readFully(romfsOffset + level3Offset + dirMetaOff, (int) dirMetaLen);
        byte[] fileMeta = src.readFully(romfsOffset + level3Offset + fileMetaOff, (int) fileMetaLen);
        if (dirMeta.length < 0x18) {
            throw new FormatException("RomFS 目录元数据表过短：至少需要根目录条目（0x18 字节），实际 " + dirMeta.length + " 字节");
        }

        Walker walker = new Walker(dirMeta, fileMeta, level3Size, fileDataOff);
        walker.walk(0, "", 0);

        long dataOffset = level3Offset + fileDataOff;
        long fileDataBase = romfsOffset + dataOffset;
        long fileDataSize = level3Size - fileDataOff;
        return new RomFs(src, romfsOffset, romfsSize, level3Offset, dataOffset, fileDataBase, fileDataSize,
                Collections.unmodifiableSortedMap(walker.files));
    }

    private static void requireRange(long off, long len, long limit, String what) {
        if (off < 0 || len < 0 || off > limit || len > limit - off) {
            throw new FormatException(what + " 超出 Level 3 区域：偏移 0x" + Long.toHexString(off)
                    + "，长度 0x" + Long.toHexString(len) + "，上限 0x" + Long.toHexString(limit));
        }
    }

    private static String readName(byte[] table, long nameOff, long nameLen, String what, long entryOffset) {
        if (nameLen < 0 || nameLen > 0x1000) {
            throw new FormatException("RomFS " + what + "名长度无效：" + nameLen + "（条目偏移 " + entryOffset + "）");
        }
        if ((nameLen & 1) != 0) {
            throw new FormatException("RomFS " + what + "名的 UTF-16 字节长度不是偶数：" + nameLen + "（条目偏移 " + entryOffset + "）");
        }
        if (nameOff < 0 || nameOff > table.length || nameLen > table.length - nameOff) {
            throw new FormatException("RomFS " + what + "名超出元数据表：偏移 " + nameOff + " 长度 " + nameLen
                    + "（条目偏移 " + entryOffset + "，表长 " + table.length + "）");
        }
        String s = new String(table, (int) nameOff, (int) nameLen, StandardCharsets.UTF_16LE);
        if (s.indexOf('\0') >= 0) {
            throw new FormatException("RomFS " + what + "名包含 NUL 字符（条目偏移 " + entryOffset + "）");
        }
        if (s.indexOf('/') >= 0 || s.indexOf('\\') >= 0) {
            throw new FormatException("RomFS " + what + "名包含路径分隔符：\"" + s + "\"（条目偏移 " + entryOffset + "）");
        }
        return s;
    }

    private static final class Walker {
        private final byte[] dirMeta;
        private final byte[] fileMeta;
        private final long level3Size;
        private final long fileDataOff;
        private final SortedMap<String, FileEntry> files = new TreeMap<>();
        private final Set<Long> dirVisited = new HashSet<>();
        private final Set<Long> fileVisited = new HashSet<>();

        Walker(byte[] dirMeta, byte[] fileMeta, long level3Size, long fileDataOff) {
            this.dirMeta = dirMeta;
            this.fileMeta = fileMeta;
            this.level3Size = level3Size;
            this.fileDataOff = fileDataOff;
        }

        void walk(long dirOffset, String prefix, int depth) {
            if (depth > 64) {
                throw new FormatException("RomFS 目录层级过深（>64），疑似目录树存在环：目录偏移 " + dirOffset);
            }
            if (!dirVisited.add(dirOffset)) {
                throw new FormatException("RomFS 目录树存在环或重复引用：目录偏移 " + dirOffset);
            }
            if (dirOffset < 0 || dirOffset > dirMeta.length - 0x18) {
                throw new FormatException("RomFS 目录条目偏移越界：" + dirOffset + "（目录元数据表 " + dirMeta.length + " 字节）");
            }
            int p = (int) dirOffset;
            long firstChild = Bytes.u32le(dirMeta, p + 8);
            long firstFile = Bytes.u32le(dirMeta, p + 0x0C);
            long nameLen = Bytes.u32le(dirMeta, p + 0x14);
            String own = readName(dirMeta, dirOffset + 0x18, nameLen, "目录", dirOffset);
            String path;
            if (dirOffset == 0) {
                path = prefix;
            } else {
                if (own.isEmpty()) {
                    throw new FormatException("RomFS 非根目录名为空（目录偏移 " + dirOffset + "）");
                }
                path = prefix.isEmpty() ? own : prefix + "/" + own;
            }

            long f = firstFile;
            while (f != NONE) {
                if (f < 0 || f > fileMeta.length - 0x20) {
                    throw new FormatException("RomFS 文件条目偏移越界：" + f + "（文件元数据表 " + fileMeta.length + " 字节）");
                }
                if (!fileVisited.add(f)) {
                    throw new FormatException("RomFS 文件链表存在环或重复引用：文件条目偏移 " + f);
                }
                int fp = (int) f;
                long next = Bytes.u32le(fileMeta, fp + 4);
                long dataOff = Bytes.u64le(fileMeta, fp + 8);
                long size = Bytes.u64le(fileMeta, fp + 0x10);
                long flen = Bytes.u32le(fileMeta, fp + 0x1C);
                String fn = readName(fileMeta, f + 0x20, flen, "文件", f);
                if (fn.isEmpty()) {
                    throw new FormatException("RomFS 文件名为空（文件条目偏移 " + f + "）");
                }
                String full = path.isEmpty() ? fn : path + "/" + fn;
                long avail = level3Size - fileDataOff;
                if (dataOff < 0 || size < 0 || dataOff > avail || size > avail - dataOff) {
                    throw new FormatException("RomFS 文件数据超出 Level 3 数据区：" + full + "（偏移 " + dataOff
                            + "，大小 " + size + "，数据区 " + avail + " 字节）");
                }
                FileEntry prev = files.put(full, new FileEntry(full, dataOff, size));
                if (prev != null) {
                    throw new FormatException("RomFS 路径重复：\"" + full + "\"（文件条目偏移 " + f + "）");
                }
                f = next;
            }

            long c = firstChild;
            while (c != NONE) {
                if (c < 0 || c > dirMeta.length - 0x18) {
                    throw new FormatException("RomFS 目录条目偏移越界：" + c + "（目录元数据表 " + dirMeta.length + " 字节）");
                }
                long cNext = Bytes.u32le(dirMeta, (int) c + 4);
                walk(c, path, depth + 1);
                c = cNext;
            }
        }
    }

    /**
     * 将用户给的路径规范化为 RomFS 相对路径：反斜杠转 /、去掉开头结尾的 /、合并连续的 /。
     * 例："\a//0\8/6/" → "a/0/8/6"；"/" 或 "" → ""（根）。
     */
    public static String normalizePath(String path) {
        if (path == null) {
            return "";
        }
        String p = path.replace('\\', '/');
        StringBuilder sb = new StringBuilder(p.length());
        int start = 0;
        for (int i = 0; i <= p.length(); i++) {
            if (i == p.length() || p.charAt(i) == '/') {
                if (i > start) {
                    if (sb.length() > 0) {
                        sb.append('/');
                    }
                    sb.append(p, start, i);
                }
                start = i + 1;
            }
        }
        return sb.toString();
    }

    /** 全部文件（按路径自然排序，路径形如 "a/0/8/6"；根目录文件没有前缀）。 */
    public SortedMap<String, FileEntry> files() {
        return files;
    }

    public int fileCount() {
        return files.size();
    }

    /** 按路径查找；不存在返回 null。 */
    public FileEntry file(String path) {
        return files.get(normalizePath(path));
    }

    /** 按路径查找；不存在抛 {@link EntryNotFoundException}。 */
    public FileEntry requireFile(String path) {
        String p = normalizePath(path);
        FileEntry e = files.get(p);
        if (e == null) {
            throw new EntryNotFoundException("RomFS 中不存在路径：\"" + path + "\"（共 " + files.size() + " 个文件）");
        }
        return e;
    }

    /** 读取文件内容（有 int 上限：超大文件请用 copyTo）。 */
    public byte[] read(FileEntry e) {
        if (e.size > Integer.MAX_VALUE - 8) {
            throw new UsumException("文件过大（" + e.size + " 字节），不能整体读入内存：" + e.path + "；请使用 copyTo 流式写出");
        }
        byte[] data = new byte[(int) e.size];
        if (e.size > 0) {
            src.readFully(fileDataBase + e.offset, data, 0, (int) e.size);
        }
        return data;
    }

    /** 流式写出文件内容（1 MiB 缓冲）。 */
    public void copyTo(FileEntry e, OutputStream out) throws IOException {
        long remaining = e.size;
        long pos = fileDataBase + e.offset;
        byte[] buf = new byte[1 << 20];
        while (remaining > 0) {
            int n = (int) Math.min(buf.length, remaining);
            src.readFully(pos, buf, 0, n);
            out.write(buf, 0, n);
            pos += n;
            remaining -= n;
        }
    }

    public long romfsOffset() {
        return romfsOffset;
    }

    public long romfsSize() {
        return romfsSize;
    }

    /** Level 3 头在 RomFS 内的物理偏移（USUM = 0x1000）。 */
    public long level3Offset() {
        return level3Offset;
    }

    /** 文件数据基址相对 RomFS 起点的偏移（USUM = 0xD420）。 */
    public long dataOffset() {
        return dataOffset;
    }

    /** 文件数据基址的绝对偏移（USUM = 0x64E420）。 */
    public long fileDataBase() {
        return fileDataBase;
    }

    public long fileDataSize() {
        return fileDataSize;
    }

    /** 供内部诊断：源字节源。 */
    ByteSource source() {
        return src;
    }

    @Override
    public String toString() {
        return "RomFs(offset=0x" + Long.toHexString(romfsOffset) + ", size=" + romfsSize
                + ", files=" + files.size() + ", dataOffset=0x" + Long.toHexString(dataOffset) + ")";
    }
}
