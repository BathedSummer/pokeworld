package pokeworld.usum.core;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * 合成 RomFS 构建器（单测用）：IVFC 头 + Level 3 头 + 目录/文件元数据表 + 文件数据。
 * 目录/文件元数据表按实际格式（UTF-16LE 名字、4 字节对齐）写出；哈希表仅占位（解析器不校验哈希）。
 */
final class RomFsBuilder {
    static final long NONE = 0xFFFFFFFFL;

    static final class Dir {
        final String name;
        final Dir parent;
        final List<Dir> dirs = new ArrayList<>();
        final List<File> files = new ArrayList<>();
        int entryOffset = -1;

        Dir(String name, Dir parent) {
            this.name = name;
            this.parent = parent;
        }

        Dir addDir(String name) {
            Dir d = new Dir(name, this);
            dirs.add(d);
            return d;
        }

        File addFile(String name, byte[] data) {
            File f = new File(name, data, this);
            files.add(f);
            return f;
        }
    }

    static final class File {
        final String name;
        final byte[] data;
        final Dir dir;
        int entryOffset = -1;
        int entryIndex = -1;
        long dataOffset = -1;

        File(String name, byte[] data, Dir dir) {
            this.name = name;
            this.data = data;
            this.dir = dir;
        }
    }

    final Dir root = new Dir("", null);
    int level3Offset = 0x1000;
    int level3Length = -1;
    int dirMetaOffset = -1;
    int dirMetaLength = -1;
    int fileMetaOffset = -1;
    int fileMetaLength = -1;
    int fileDataOffset = -1;

    private static int nameBytes(String name) {
        return name.getBytes(StandardCharsets.UTF_16LE).length;
    }

    private static int align4(int n) {
        return (n + 3) & ~3;
    }

    private static int dirEntrySize(Dir d) {
        return 0x18 + align4(nameBytes(d.name));
    }

    private static int fileEntrySize(File f) {
        return 0x20 + align4(nameBytes(f.name));
    }

    private static void collectDirs(Dir d, List<Dir> out) {
        out.add(d);
        for (Dir c : d.dirs) {
            collectDirs(c, out);
        }
    }

    private static void writeName(byte[] table, int entryOff, int headerSize, String name) {
        byte[] nb = name.getBytes(StandardCharsets.UTF_16LE);
        System.arraycopy(nb, 0, table, entryOff + headerSize, nb.length);
    }

    byte[] build() {
        List<Dir> dirOrder = new ArrayList<>();
        collectDirs(root, dirOrder);
        List<File> fileOrder = new ArrayList<>();
        for (Dir d : dirOrder) {
            fileOrder.addAll(d.files);
        }

        int dirMetaLen = 0;
        for (Dir d : dirOrder) {
            d.entryOffset = dirMetaLen;
            dirMetaLen += dirEntrySize(d);
        }
        int fileMetaLen = 0;
        for (File f : fileOrder) {
            f.entryIndex = fileOrder.indexOf(f);
            f.entryOffset = fileMetaLen;
            fileMetaLen += fileEntrySize(f);
        }
        if (dirMetaLen < 0x18) {
            throw new IllegalStateException("目录元数据表过短");
        }
        long dataLen = 0;
        for (File f : fileOrder) {
            f.dataOffset = dataLen;
            dataLen += f.data.length;
        }

        int dirHashLen = 0x0C;
        int fileHashLen = 0x0C;
        dirMetaOffset = 0x28 + dirHashLen;
        int fileHashOffset = dirMetaOffset + dirMetaLen;
        fileMetaOffset = fileHashOffset + fileHashLen;
        fileDataOffset = (int) Bytes.alignUp(fileMetaOffset + fileMetaLen, 16);
        level3Length = fileDataOffset + (int) dataLen;

        byte[] l3 = new byte[level3Length];
        // Level 3 头
        Bytes.putU32le(l3, 0x00, 0x28);
        Bytes.putU32le(l3, 0x04, 0x28);                 // dir hash offset
        Bytes.putU32le(l3, 0x08, dirHashLen);
        Bytes.putU32le(l3, 0x0C, dirMetaOffset);
        Bytes.putU32le(l3, 0x10, dirMetaLen);
        Bytes.putU32le(l3, 0x14, fileHashOffset);
        Bytes.putU32le(l3, 0x18, fileHashLen);
        Bytes.putU32le(l3, 0x1C, fileMetaOffset);
        Bytes.putU32le(l3, 0x20, fileMetaLen);
        Bytes.putU32le(l3, 0x24, fileDataOffset);
        // 哈希表占位（0xFF）
        for (int i = 0x28; i < 0x28 + dirHashLen; i++) {
            l3[i] = (byte) 0xFF;
        }
        for (int i = fileHashOffset; i < fileHashOffset + fileHashLen; i++) {
            l3[i] = (byte) 0xFF;
        }

        // 目录元数据
        for (Dir d : dirOrder) {
            int p = dirMetaOffset + d.entryOffset;
            int parentOff = d.parent == null ? 0 : d.parent.entryOffset;
            int nextSibling = NONE_INT(d);
            int firstChild = d.dirs.isEmpty() ? (int) NONE : d.dirs.get(0).entryOffset;
            int firstFile = d.files.isEmpty() ? (int) NONE : d.files.get(0).entryOffset;
            Bytes.putU32le(l3, p + 0x00, parentOff);
            Bytes.putU32le(l3, p + 0x04, nextSibling);
            Bytes.putU32le(l3, p + 0x08, firstChild);
            Bytes.putU32le(l3, p + 0x0C, firstFile);
            Bytes.putU32le(l3, p + 0x10, NONE); // nextHash
            Bytes.putU32le(l3, p + 0x14, nameBytes(d.name));
            writeName(l3, p, 0x18, d.name);
        }

        // 文件元数据
        for (File f : fileOrder) {
            int p = fileMetaOffset + f.entryOffset;
            List<File> siblings = f.dir.files;
            int idx = siblings.indexOf(f);
            int nextSibling = idx + 1 < siblings.size() ? siblings.get(idx + 1).entryOffset : (int) NONE;
            Bytes.putU32le(l3, p + 0x00, f.dir.entryOffset);
            Bytes.putU32le(l3, p + 0x04, nextSibling);
            Bytes.putU64le(l3, p + 0x08, f.dataOffset);
            Bytes.putU64le(l3, p + 0x10, f.data.length);
            Bytes.putU32le(l3, p + 0x18, NONE); // nextHash
            Bytes.putU32le(l3, p + 0x1C, nameBytes(f.name));
            writeName(l3, p, 0x20, f.name);
            System.arraycopy(f.data, 0, l3, fileDataOffset + (int) f.dataOffset, f.data.length);
        }

        // RomFS 物理布局：IVFC 头 + master hash 占位 → Level 3 在 level3Offset
        byte[] romfs = new byte[level3Offset + level3Length];
        byte[] magic = TestSupport.ascii("IVFC");
        System.arraycopy(magic, 0, romfs, 0, 4);
        Bytes.putU32le(romfs, 0x04, 0x10000L);
        Bytes.putU32le(romfs, 0x08, 0x20L);            // master hash size → level3 @ alignUp(0x80, 0x1000) = 0x1000
        Bytes.putU64le(romfs, 0x0C, 0);                // L1 logical offset
        Bytes.putU64le(romfs, 0x14, 0x20L);            // L1 hashdata size
        Bytes.putU32le(romfs, 0x1C, 12);               // L1 block log2
        Bytes.putU32le(romfs, 0x20, 0);
        Bytes.putU64le(romfs, 0x24, 0x1000L);          // L2 logical offset
        Bytes.putU64le(romfs, 0x2C, 0x20L);
        Bytes.putU32le(romfs, 0x34, 12);
        Bytes.putU32le(romfs, 0x38, 0);
        Bytes.putU64le(romfs, 0x3C, 0x2000L);          // L3 logical offset
        Bytes.putU64le(romfs, 0x44, level3Length);     // L3 hashdata size
        Bytes.putU32le(romfs, 0x4C, 12);
        Bytes.putU32le(romfs, 0x50, 0);
        Bytes.putU32le(romfs, 0x54, 0);
        Bytes.putU32le(romfs, 0x58, 0);
        System.arraycopy(l3, 0, romfs, level3Offset, l3.length);
        return romfs;
    }

    private static int NONE_INT(Dir d) {
        if (d.parent == null) {
            return (int) NONE;
        }
        List<Dir> sibs = d.parent.dirs;
        int idx = sibs.indexOf(d);
        return idx + 1 < sibs.size() ? sibs.get(idx + 1).entryOffset : (int) NONE;
    }
}
