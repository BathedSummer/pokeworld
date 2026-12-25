package pokeworld.usum.core;

import java.io.Closeable;
import java.nio.file.Files;
import java.nio.file.Path;

/**
 * USUM CCI 导入器入口：打开只读镜像，解析 NCSD → NCCH → RomFS，并提供 GARC 访问。
 * 不实现解密/密钥；要求 NCCH 已置位 NoCrypto。
 */
public final class UsumCci implements Closeable {
    /** manifest 的 importerVersion 取值（G1-1 首个版本）。 */
    public static final String IMPORTER_VERSION = "1.0.0";
    public static final int MANIFEST_VERSION = 1;
    public static final int CACHE_VERSION = 1;

    private final Path path;
    private final FileChannelSource source;
    private final Ncsd ncsd;
    private final Ncch ncch;
    private final RomFs romfs;

    private UsumCci(Path path, FileChannelSource source, Ncsd ncsd, Ncch ncch, RomFs romfs) {
        this.path = path;
        this.source = source;
        this.ncsd = ncsd;
        this.ncch = ncch;
        this.romfs = romfs;
    }

    /** 以只读方式打开 CCI 并解析头与 RomFS 索引（不读取文件内容）。 */
    public static UsumCci open(Path cci) {
        if (cci == null) {
            throw new UsumException("CCI 路径为空");
        }
        if (!Files.isRegularFile(cci)) {
            throw new UsumException("CCI 文件不存在或不是普通文件：" + cci);
        }
        FileChannelSource src = new FileChannelSource(cci);
        try {
            Ncsd ncsd = Ncsd.parse(src);
            Ncch ncch = Ncch.parse(src, ncsd.ncchOffset(), ncsd.ncchSize());
            RomFs romfs = RomFs.parse(src, ncch.romFsOffset(), ncch.romFsSize());
            return new UsumCci(cci, src, ncsd, ncch, romfs);
        } catch (RuntimeException e) {
            src.close();
            throw e;
        }
    }

    public Path path() {
        return path;
    }

    /** CCI 文件字节数。 */
    public long size() {
        return source.size();
    }

    public ByteSource source() {
        return source;
    }

    public Ncsd ncsd() {
        return ncsd;
    }

    public Ncch ncch() {
        return ncch;
    }

    public RomFs romfs() {
        return romfs;
    }

    /** 该 RomFS 文件是否以 GARC（CRAG）开头。 */
    public boolean isGarc(RomFs.FileEntry fe) {
        return Garc.looksLikeGarc(source, romfs.fileDataBase() + fe.offset(), fe.size());
    }

    /**
     * 0 字节的 RomFS 文件条目若在其偏移处读到 CRAG 头，则它是“GARC 别名”（与随后文件的 GARC 共用偏移，
     * 真实 USUM 有 65 个这样的条目）。它们计入盘点 GARC 数（与 evidence/探针口径一致），但不可按容器解析。
     */
    public boolean isZeroSizeGarcAlias(RomFs.FileEntry fe) {
        return fe.size() == 0 && Garc.looksLikeGarcAt(source, romfs.fileDataBase() + fe.offset());
    }

    /** 打开 RomFS 文件对应的 GARC（只读表区）。 */
    public Garc openGarc(RomFs.FileEntry fe) {
        try {
            return Garc.open(source, romfs.fileDataBase() + fe.offset(), fe.size());
        } catch (FormatException e) {
            throw new FormatException("解析 GARC 失败：" + fe.path() + "：" + e.getMessage(), e);
        }
    }

    /** 解出 GARC 条目（entryIndex, subIndex）；子文件以 0x11 开头则 LZ11 解压。 */
    public Garc.Extraction extractGarcEntry(RomFs.FileEntry fe, int entryIndex, int subIndex) {
        if (!isGarc(fe)) {
            throw new FormatException("文件不是 GARC（CRAG）容器，不能按条目解出：" + fe.path());
        }
        Garc g = openGarc(fe);
        try {
            return g.extract(entryIndex, subIndex);
        } catch (EntryNotFoundException e) {
            throw new EntryNotFoundException("解出 " + fe.path() + " 失败：" + e.getMessage());
        } catch (UsumException e) {
            throw new UsumException("解出 " + fe.path() + " 条目 " + entryIndex + " 子文件 " + subIndex + " 失败："
                    + e.getMessage(), e);
        }
    }

    /** 计算库存统计（遍历全部文件；读取 GARC 表区但不读数据段）。 */
    public Inventory inventory() {
        return Inventory.compute(this);
    }

    @Override
    public void close() {
        source.close();
    }
}
