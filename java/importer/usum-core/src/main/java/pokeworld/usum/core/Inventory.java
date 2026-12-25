package pokeworld.usum.core;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/** 对 CCI 的只读盘点：文件数、GARC 数、产品码、Title ID、顶层目录统计等。 */
public final class Inventory {

    /** 顶层目录统计。name 为目录名；根目录文件记为 "(root)"。 */
    public static final class TopDir {
        public final String name;
        public final long files;
        public final long bytes;

        TopDir(String name, long files, long bytes) {
            this.name = name;
            this.files = files;
            this.bytes = bytes;
        }
    }

    /** 单个 GARC 的摘要。 */
    public static final class GarcInfo {
        public final String path;
        public final int entries;
        /** mask 非零的条目数（evidence/探针口径）。 */
        public final int nonEmpty;
        /** 至少有一个带数据子文件（end &gt; start）的条目数。 */
        public final int dataEntries;
        public final int multiSubEntries;
        public final int version;
        public final long dataOffset;
        public final long fileSize;
        public final long rawBytes;

        GarcInfo(String path, int entries, int nonEmpty, int dataEntries, int multiSubEntries, int version,
                 long dataOffset, long fileSize, long rawBytes) {
            this.path = path;
            this.entries = entries;
            this.nonEmpty = nonEmpty;
            this.dataEntries = dataEntries;
            this.multiSubEntries = multiSubEntries;
            this.version = version;
            this.dataOffset = dataOffset;
            this.fileSize = fileSize;
            this.rawBytes = rawBytes;
        }
    }

    public final String cciPath;
    public final long cciSize;
    public final long ncchOffset;
    public final long ncchPartitionSize;
    public final String productCode;
    public final String titleId;
    public final String ncchFlags;
    public final boolean noCrypto;
    public final int cryptoMethod;
    public final long romfsOffset;
    public final long romfsSize;
    public final long romfsLevel3Offset;
    public final long romfsDataOffset;
    public final long romfsDataBase;
    public final int fileCount;
    public final long fileBytes;
    public final int garcCount;
    public final long garcEntryTotal;
    public final long garcNonEmptyTotal;
    /** 至少有一个带数据子文件的条目总数。 */
    public final long garcDataEntryTotal;
    public final long garcMultiSubTotal;
    public final List<TopDir> topDirs;
    public final List<RomFs.FileEntry> files;
    /** 可按容器解析的 GARC（RomFS 声明大小 ≥ 0x24 且以 CRAG 开头）。 */
    public final List<GarcInfo> garcs;
    /** 0 字节但与随后 GARC 共用偏移的“GARC 别名”路径（计入 garcCount，不计入 garcs/条目统计）。 */
    public final List<String> garcAliasPaths;

    private Inventory(UsumCci cci, List<TopDir> topDirs, List<RomFs.FileEntry> files, List<GarcInfo> garcs,
                      List<String> garcAliasPaths,
                      int garcCount, long garcEntryTotal, long garcNonEmptyTotal, long garcDataEntryTotal,
                      long garcMultiSubTotal) {
        RomFs romfs = cci.romfs();
        Ncch ncch = cci.ncch();
        this.cciPath = cci.path().toString();
        this.cciSize = cci.size();
        this.ncchOffset = cci.ncsd().ncchOffset();
        this.ncchPartitionSize = cci.ncsd().ncchSize();
        this.productCode = ncch.productCode();
        this.titleId = ncch.titleId();
        this.ncchFlags = ncch.flagsHex();
        this.noCrypto = ncch.noCrypto();
        this.cryptoMethod = ncch.cryptoMethod();
        this.romfsOffset = romfs.romfsOffset();
        this.romfsSize = romfs.romfsSize();
        this.romfsLevel3Offset = romfs.level3Offset();
        this.romfsDataOffset = romfs.dataOffset();
        this.romfsDataBase = romfs.fileDataBase();
        this.fileCount = files.size();
        long fb = 0;
        for (RomFs.FileEntry fe : files) {
            fb += fe.size();
        }
        this.fileBytes = fb;
        this.topDirs = topDirs;
        this.files = files;
        this.garcs = garcs;
        this.garcAliasPaths = garcAliasPaths;
        this.garcCount = garcCount;
        this.garcEntryTotal = garcEntryTotal;
        this.garcNonEmptyTotal = garcNonEmptyTotal;
        this.garcDataEntryTotal = garcDataEntryTotal;
        this.garcMultiSubTotal = garcMultiSubTotal;
    }

    /** 遍历 CCI 的全部 RomFS 文件并统计。 */
    public static Inventory compute(UsumCci cci) {
        RomFs romfs = cci.romfs();
        List<RomFs.FileEntry> files = new ArrayList<>(romfs.files().values());
        TreeMap<String, long[]> topAcc = new TreeMap<>();
        List<GarcInfo> garcs = new ArrayList<>();
        List<String> garcAliasPaths = new ArrayList<>();
        int garcCount = 0;
        long garcEntryTotal = 0;
        long garcNonEmptyTotal = 0;
        long garcDataEntryTotal = 0;
        long garcMultiSubTotal = 0;
        for (RomFs.FileEntry fe : files) {
            String p = fe.path();
            int slash = p.indexOf('/');
            String key = slash < 0 ? "" : p.substring(0, slash);
            long[] acc = topAcc.get(key);
            if (acc == null) {
                acc = new long[2];
                topAcc.put(key, acc);
            }
            acc[0]++;
            acc[1] += fe.size();
            if (cci.isGarc(fe)) {
                Garc g = cci.openGarc(fe);
                garcs.add(new GarcInfo(p, g.entryCount(), g.nonEmptyEntryCount(), g.dataEntryCount(),
                        g.multiSubFileEntryCount(), g.version(), g.dataOffset(), fe.size(), g.totalRawBytes()));
                garcCount++;
                garcEntryTotal += g.entryCount();
                garcNonEmptyTotal += g.nonEmptyEntryCount();
                garcDataEntryTotal += g.dataEntryCount();
                garcMultiSubTotal += g.multiSubFileEntryCount();
            } else if (cci.isZeroSizeGarcAlias(fe)) {
                // 0 字节、偏移处却是 CRAG 头的条目：与随后 GARC 共用偏移的别名，按 evidence/探针口径计入 GARC 数
                garcAliasPaths.add(p);
                garcCount++;
            }
        }
        List<TopDir> topDirs = new ArrayList<>();
        for (Map.Entry<String, long[]> e : topAcc.entrySet()) {
            if (!e.getKey().isEmpty()) {
                topDirs.add(new TopDir(e.getKey(), e.getValue()[0], e.getValue()[1]));
            }
        }
        long[] root = topAcc.get("");
        if (root != null) {
            topDirs.add(new TopDir("(root)", root[0], root[1]));
        }
        return new Inventory(cci, topDirs, files, garcs, garcAliasPaths, garcCount, garcEntryTotal, garcNonEmptyTotal,
                garcDataEntryTotal, garcMultiSubTotal);
    }

    /** 人类可读盘点摘要（中文）。 */
    public String toSummaryText() {
        StringBuilder b = new StringBuilder();
        b.append("CCI: ").append(cciPath).append('\n');
        b.append("镜像大小: ").append(cciSize).append(" 字节\n");
        b.append("NCCH 偏移: ").append(ncchOffset).append(" (0x").append(Long.toHexString(ncchOffset))
                .append(")，分区大小 ").append(ncchPartitionSize).append(" 字节\n");
        b.append("产品码: ").append(productCode).append('\n');
        b.append("Title ID: ").append(titleId).append('\n');
        b.append("NCCH flags: ").append(ncchFlags).append("（NoCrypto=").append(noCrypto)
                .append("，cryptoMethod=").append(cryptoMethod).append("）\n");
        b.append("RomFS 偏移: ").append(romfsOffset).append(" (0x").append(Long.toHexString(romfsOffset))
                .append(")，大小 ").append(romfsSize).append(" 字节\n");
        b.append("RomFS Level3 偏移: 0x").append(Long.toHexString(romfsLevel3Offset))
                .append("，数据偏移 0x").append(Long.toHexString(romfsDataOffset))
                .append("，数据基址 ").append(romfsDataBase).append(" (0x").append(Long.toHexString(romfsDataBase))
                .append(")\n");
        b.append("文件: ").append(fileCount).append("，总字节: ").append(fileBytes).append('\n');
        b.append("GARC: ").append(garcCount).append("（可解析 ").append(garcs.size()).append("，0 字节别名 ")
                .append(garcAliasPaths.size()).append("；条目合计 ").append(garcEntryTotal)
                .append("，mask 非空 ").append(garcNonEmptyTotal)
                .append("，有数据 ").append(garcDataEntryTotal)
                .append("，含多个子文件的条目 ").append(garcMultiSubTotal).append("）\n");
        b.append("顶层目录:\n");
        for (TopDir d : topDirs) {
            b.append(String.format("  %-10s %5d 文件  %14d 字节%n", d.name, d.files, d.bytes));
        }
        return b.toString();
    }

    /** 完整盘点 JSON（字段为 snake_case，便于脚本消费）。 */
    public String toJson() {
        Json.Writer w = Json.writer();
        w.beginObject();
        w.name("tool").value("usum-importer");
        w.name("importer_version").value(UsumCci.IMPORTER_VERSION);
        w.name("cci").value(cciPath);
        w.name("size").value(cciSize);
        w.name("ncch_offset").value(ncchOffset);
        w.name("partition_size").value(ncchPartitionSize);
        w.name("product_code").value(productCode);
        w.name("title_id").value(titleId);
        w.name("ncch_flags").value(ncchFlags);
        w.name("nocrypto").value(noCrypto);
        w.name("crypto_method").value(cryptoMethod);
        w.name("romfs_offset").value(romfsOffset);
        w.name("romfs_size").value(romfsSize);
        w.name("romfs_level3_offset").value(romfsLevel3Offset);
        w.name("romfs_data_offset").value(romfsDataOffset);
        w.name("romfs_data_base").value(romfsDataBase);
        w.name("file_count").value(fileCount);
        w.name("file_bytes").value(fileBytes);
        w.name("garc_count").value(garcCount);
        w.name("garc_parsed_count").value(garcs.size());
        w.name("garc_zero_size_alias_count").value(garcAliasPaths.size());
        w.name("garc_entry_total").value(garcEntryTotal);
        w.name("garc_nonempty_total").value(garcNonEmptyTotal);
        w.name("garc_data_entry_total").value(garcDataEntryTotal);
        w.name("garc_multi_sub_entries").value(garcMultiSubTotal);

        w.name("top_dirs").beginArray();
        for (TopDir d : topDirs) {
            w.beginObject().name("name").value(d.name).name("files").value(d.files).name("bytes").value(d.bytes).endObject();
        }
        w.endArray();

        w.name("files").beginArray();
        for (RomFs.FileEntry fe : files) {
            w.beginObject().name("path").value(fe.path()).name("size").value(fe.size()).name("offset").value(fe.offset()).endObject();
        }
        w.endArray();

        w.name("garcs").beginArray();
        for (GarcInfo g : garcs) {
            w.beginObject()
                    .name("path").value(g.path)
                    .name("version").value(g.version)
                    .name("entries").value(g.entries)
                    .name("nonempty").value(g.nonEmpty)
                    .name("data_entries").value(g.dataEntries)
                    .name("multi_sub_entries").value(g.multiSubEntries)
                    .name("data_offset").value(g.dataOffset)
                    .name("file_size").value(g.fileSize)
                    .name("raw_bytes").value(g.rawBytes)
                    .endObject();
        }
        w.endArray();

        w.name("garc_alias_paths").beginArray();
        for (String p : garcAliasPaths) {
            w.value(p);
        }
        w.endArray();

        w.endObject();
        return w.finish();
    }
}
