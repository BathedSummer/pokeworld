package pokeworld.android.usum;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.FileVisitResult;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.concurrent.atomic.AtomicBoolean;

import pokeworld.usum.core.Bytes;
import pokeworld.usum.core.ByteSource;
import pokeworld.usum.core.EncryptedImageException;
import pokeworld.usum.core.FormatException;
import pokeworld.usum.core.Garc;
import pokeworld.usum.core.Json;
import pokeworld.usum.core.Manifest;
import pokeworld.usum.core.Ncch;
import pokeworld.usum.core.Ncsd;
import pokeworld.usum.core.RomFs;
import pokeworld.usum.core.UsumCci;
import pokeworld.usum.core.UsumException;

/**
 * G2 Android 导入任务（纯 Java，无 Android / Godot 依赖，可在 JVM 上直接单测）。
 *
 * <p>输入是一个已打开的 {@link FileChannel}（Android 端由 SAF 的 ParcelFileDescriptor 包装而来，
 * 测试端是普通文件）。任务只做“读索引 + 盘点 + 写缓存清单”，<b>不做地图转换</b>
 * （scene.glb / collision.json / walkable.json 仍由 PC 端 python 转换器生成）。
 *
 * <p>流式约束：任何阶段都不把整个 CCI 读进内存。唯一的全量数据通路是 SHA-256 阶段，
 * 它按 {@link #CHUNK_BYTES}（1 MiB）块顺序读取，峰值堆缓冲 = 1 个 1 MiB 的 ByteBuffer + 摘要器。
 * 结构解析（NCSD / NCCH / RomFS / GARC 表区）使用定位读取，只读头部与元数据表。
 *
 * <p>写出（全部在 {@code <userDataDir>/usum/} 下）：
 * <ul>
 *   <li>{@code inventory.json} —— 与 usum-core {@code Inventory#toJson()} 同字段同顺序（{@code cci} 字段写入来源标签，Android 上为 SAF uri 字符串）</li>
 *   <li>{@code maps/<mapId>/meta.json} —— 仅当不存在时写入的占位 meta（不覆盖转换器产物）</li>
 *   <li>{@code manifest.json} —— 最后写入（原子改名），是在导入完成的标志</li>
 * </ul>
 */
public final class UsumImportJob {

    /** 写入 manifest 的 producer 标记（与 PC 端 usum-importer 区分）。 */
    public static final String PRODUCER = "usum-importer-android/1";

    /** 流式读取块大小：1 MiB（峰值堆缓冲上限即此值）。 */
    public static final int CHUNK_BYTES = 1 << 20;

    public static final String FILE_NOT_FOUND = "FILE_NOT_FOUND";
    public static final String NOT_A_CCI = "NOT_A_CCI";
    public static final String ENCRYPTED_CCI = "ENCRYPTED_CCI";
    public static final String ROMFS_ERROR = "ROMFS_ERROR";
    public static final String IO_ERROR = "IO_ERROR";
    public static final String CANCELLED = "CANCELLED";
    public static final String UNKNOWN = "UNKNOWN";

    /** 加密镜像的固定提示（不提供任何密钥/解密路径）。 */
    public static final String ENCRYPTED_MESSAGE = "该 CCI 已加密，请先自行解密";

    private static final String DEFAULT_MAP_ID = "imported_map";
    private static final int MAX_MAP_ID_CHARS = 64;
    private static final ProgressListener NO_OP = (processed, total, phase) -> {
    };

    /** 进度回调（在任务线程上调用）。phase: open | validate | hash | inventory | write | done。 */
    public interface ProgressListener {
        void onProgress(long processed, long total, String phase);
    }

    /** 任务结果（不可变）。失败时 ok=false，errCode 为上面的错误码之一。 */
    public static final class Result {
        public final boolean ok;
        public final String errCode;
        public final String message;
        public final String phase;
        public final long processed;
        public final long total;
        public final String productCode;
        public final String titleId;
        public final String sha256;
        public final long fileCount;
        public final long garcCount;
        public final long garcAliasCount;
        public final String manifestPath;
        public final String inventoryPath;
        /** 占位 meta 的落盘路径；未写（已存在）时仍给出路径。 */
        public final String metaPath;
        /** 本次是否真的新建了占位 meta（false 表示已存在、未覆盖）。 */
        public final boolean metaCreated;

        private Result(boolean ok, String errCode, String message, String phase, long processed, long total,
                       String productCode, String titleId, String sha256, long fileCount, long garcCount,
                       long garcAliasCount, String manifestPath, String inventoryPath, String metaPath,
                       boolean metaCreated) {
            this.ok = ok;
            this.errCode = errCode;
            this.message = message;
            this.phase = phase;
            this.processed = processed;
            this.total = total;
            this.productCode = productCode;
            this.titleId = titleId;
            this.sha256 = sha256;
            this.fileCount = fileCount;
            this.garcCount = garcCount;
            this.garcAliasCount = garcAliasCount;
            this.manifestPath = manifestPath;
            this.inventoryPath = inventoryPath;
            this.metaPath = metaPath;
            this.metaCreated = metaCreated;
        }

        static Result failure(String errCode, String message, long processed, long total, String phase) {
            return new Result(false, errCode, message, phase, processed, total, null, null, null, 0, 0, 0,
                    null, null, null, false);
        }

        /** 供插件层（打开 SAF 流失败等前置错误）构造失败结果。 */
        public static Result failure(String errCode, String message, long processed, long total) {
            return failure(errCode, message, processed, total, "");
        }
    }

    private final AtomicBoolean cancelled = new AtomicBoolean(false);

    /** 请求取消：在块边界处生效（最迟一个 1 MiB 块）。 */
    public void cancel() {
        cancelled.set(true);
    }

    public boolean isCancelled() {
        return cancelled.get();
    }

    /**
     * 执行一次导入。channel 由调用方拥有并负责关闭（本方法不关闭它）。
     *
     * @param channel     CCI 的可定位只读通道（positional read）
     * @param sourceLabel 写入 inventory.cci / manifest.source.uri 的来源标签（Android 上为 SAF uri 字符串）
     * @param userDataDir 用户数据根目录（Android 上为 OS.get_user_data_dir()）；缓存根为 {@code <userDataDir>/usum}
     * @param mapId       占位 meta 的目录名；为空/非法时使用 {@value #DEFAULT_MAP_ID}
     * @param listener    进度回调，可为 null
     */
    public Result run(FileChannel channel, String sourceLabel, Path userDataDir, String mapId,
                      ProgressListener listener) {
        cancelled.set(false);
        ProgressListener l = listener != null ? listener : NO_OP;

        if (channel == null) {
            return Result.failure(FILE_NOT_FOUND, "未提供 CCI 文件通道", 0, 0, "open");
        }
        final long total;
        try {
            total = channel.size();
        } catch (IOException e) {
            return Result.failure(IO_ERROR, "无法读取文件大小：" + e.getMessage(), 0, 0, "open");
        }
        if (total <= 0) {
            return Result.failure(NOT_A_CCI, "不是有效的 CCI 文件：文件为空", 0, Math.max(total, 0), "validate");
        }

        // ---------- 阶段 1：校验（只读头部） ----------
        l.onProgress(0, total, "validate");
        ChannelSource src = new ChannelSource(channel, total);
        final Ncsd ncsd;
        final Ncch ncch;
        try {
            ncsd = Ncsd.parse(src);
            ncch = Ncch.parse(src, ncsd.ncchOffset(), ncsd.ncchSize());
        } catch (EncryptedImageException e) {
            // 已加密：固定提示，绝不提供密钥或解密路径
            return Result.failure(ENCRYPTED_CCI, ENCRYPTED_MESSAGE, 0, total, "validate");
        } catch (UsumException e) {
            return Result.failure(NOT_A_CCI, "不是有效的 CCI 文件：" + e.getMessage(), 0, total, "validate");
        }
        final RomFs romfs;
        try {
            romfs = RomFs.parse(src, ncch.romFsOffset(), ncch.romFsSize());
        } catch (EncryptedImageException e) {
            return Result.failure(ENCRYPTED_CCI, ENCRYPTED_MESSAGE, 0, total, "validate");
        } catch (UsumException e) {
            String code = hasIoCause(e) ? IO_ERROR : ROMFS_ERROR;
            return Result.failure(code, "RomFS 解析失败：" + e.getMessage(), 0, total, "validate");
        }

        // ---------- 阶段 2：流式 SHA-256（唯一全量读取通路，1 MiB 块） ----------
        l.onProgress(0, total, "hash");
        final String sha256;
        long processed = 0;
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            ByteBuffer buf = ByteBuffer.allocate(CHUNK_BYTES);
            long pos = 0;
            while (pos < total) {
                if (cancelled.get()) {
                    return Result.failure(CANCELLED, "已取消导入", pos, total, "hash");
                }
                int want = (int) Math.min((long) CHUNK_BYTES, total - pos);
                buf.clear();
                buf.limit(want);
                readFullyAt(channel, buf, pos);
                md.update(buf.array(), 0, want);
                pos += want;
                processed = pos;
                l.onProgress(pos, total, "hash");
            }
            sha256 = Bytes.hex(md.digest());
        } catch (IOException e) {
            return Result.failure(IO_ERROR, "读取 CCI 失败：" + e.getMessage(), processed, total, "hash");
        } catch (NoSuchAlgorithmException e) {
            return Result.failure(UNKNOWN, "当前运行环境不支持 SHA-256：" + e.getMessage(), processed, total, "hash");
        }

        // ---------- 阶段 3：盘点（与 usum-core Inventory.compute 同口径） ----------
        if (cancelled.get()) {
            return Result.failure(CANCELLED, "已取消导入", total, total, "inventory");
        }
        l.onProgress(total, total, "inventory");
        final InventoryData inv;
        try {
            inv = buildInventory(src, romfs, ncsd, ncch, total, sourceLabel);
        } catch (CancelledSignal e) {
            return Result.failure(CANCELLED, "已取消导入", total, total, "inventory");
        } catch (UsumException e) {
            String code = hasIoCause(e) ? IO_ERROR : ROMFS_ERROR;
            return Result.failure(code, "RomFS 盘点失败：" + e.getMessage(), total, total, "inventory");
        }

        // ---------- 阶段 4：写缓存（inventory → meta 占位 → manifest 最后） ----------
        if (cancelled.get()) {
            return Result.failure(CANCELLED, "已取消导入", total, total, "write");
        }
        l.onProgress(total, total, "write");
        final Path cacheRoot;
        try {
            cacheRoot = cacheRoot(userDataDir);
            Files.createDirectories(cacheRoot);
        } catch (IOException | RuntimeException e) {
            return Result.failure(IO_ERROR, "无法创建缓存目录：" + e.getMessage(), total, total, "write");
        }
        final Path inventoryPath = cacheRoot.resolve("inventory.json");
        final Path manifestPath = cacheRoot.resolve("manifest.json");
        final String safeMapId = sanitizeMapId(mapId);
        final Path metaPath = cacheRoot.resolve("maps").resolve(safeMapId).resolve("meta.json");
        boolean metaCreated = false;
        try {
            writeAtomic(inventoryPath, inventoryJson(inv));

            if (!Files.exists(metaPath)) {
                Files.createDirectories(metaPath.getParent());
                metaCreated = writeIfAbsent(metaPath, metaPlaceholderJson(safeMapId));
            }

            writeAtomic(manifestPath, manifestJson(ncch, total, sha256, sourceLabel));
        } catch (IOException e) {
            return Result.failure(IO_ERROR, "写入缓存失败：" + e.getMessage(), total, total, "write");
        }

        l.onProgress(total, total, "done");
        String msg = "导入完成：产品码 " + ncch.productCode() + "，文件 " + inv.fileCount + " 个，GARC " + inv.garcCount
                + " 个（可解析 " + inv.garcs.size() + "，0 字节别名 " + inv.aliasPaths.size() + "）";
        return new Result(true, "", msg, "done", total, total, ncch.productCode(), ncch.titleId(), sha256,
                inv.fileCount, inv.garcCount, inv.aliasPaths.size(), manifestPath.toString(), inventoryPath.toString(),
                metaPath.toString(), metaCreated);
    }

    // ------------------------------------------------------------------ 结构解析辅助

    /** 基于 FileChannel 定位读的 ByteSource（与 usum-core 的 FileChannelSource 语义一致，但不依赖 Path）。 */
    static final class ChannelSource implements ByteSource {
        private final FileChannel channel;
        private final long size;

        ChannelSource(FileChannel channel, long size) {
            this.channel = channel;
            this.size = size;
        }

        @Override
        public long size() {
            return size;
        }

        @Override
        public void readFully(long position, byte[] dst, int offset, int length) {
            if (position < 0 || length < 0 || position > size || length > size - position) {
                throw new UsumException("读取越界：position=" + position + " length=" + length + " size=" + size);
            }
            ByteBuffer buf = ByteBuffer.wrap(dst, offset, length);
            long p = position;
            try {
                while (buf.hasRemaining()) {
                    int n = channel.read(buf, p);
                    if (n < 0) {
                        throw new UsumException("读取越过文件末尾：position=" + position + " length=" + length
                                + " size=" + size);
                    }
                    p += n;
                }
            } catch (IOException e) {
                throw new UsumException("读取文件失败：" + e.getMessage(), e);
            }
        }
    }

    private static void readFullyAt(FileChannel channel, ByteBuffer buf, long position) throws IOException {
        long p = position;
        while (buf.hasRemaining()) {
            int n = channel.read(buf, p);
            if (n < 0) {
                throw new IOException("文件提前结束（偏移 " + p + "）");
            }
            p += n;
        }
    }

    /** 在块边界检测取消（RuntimeException 仅用于从盘点循环跳出）。 */
    private static final class CancelledSignal extends RuntimeException {
        private static final long serialVersionUID = 1L;

        CancelledSignal() {
            super(null, null, false, false);
        }
    }

    private static boolean hasIoCause(Throwable t) {
        int depth = 0;
        for (Throwable c = t; c != null && depth < 8; c = c.getCause(), depth++) {
            if (c instanceof IOException) {
                return true;
            }
        }
        return false;
    }

    // ------------------------------------------------------------------ 盘点（Inventory.compute 的等价实现）

    static final class TopDirData {
        final String name;
        final long files;
        final long bytes;

        TopDirData(String name, long files, long bytes) {
            this.name = name;
            this.files = files;
            this.bytes = bytes;
        }
    }

    static final class GarcData {
        final String path;
        final int version;
        final int entries;
        final int nonEmpty;
        final int dataEntries;
        final int multiSubEntries;
        final long dataOffset;
        final long fileSize;
        final long rawBytes;

        GarcData(String path, int version, int entries, int nonEmpty, int dataEntries, int multiSubEntries,
                 long dataOffset, long fileSize, long rawBytes) {
            this.path = path;
            this.version = version;
            this.entries = entries;
            this.nonEmpty = nonEmpty;
            this.dataEntries = dataEntries;
            this.multiSubEntries = multiSubEntries;
            this.dataOffset = dataOffset;
            this.fileSize = fileSize;
            this.rawBytes = rawBytes;
        }
    }

    static final class InventoryData {
        String sourceLabel = "";
        long size;
        long ncchOffset;
        long partitionSize;
        String productCode;
        String titleId;
        String ncchFlags;
        boolean noCrypto;
        int cryptoMethod;
        long romfsOffset;
        long romfsSize;
        long romfsLevel3Offset;
        long romfsDataOffset;
        long romfsDataBase;
        int fileCount;
        long fileBytes;
        int garcCount;
        long garcEntryTotal;
        long garcNonEmptyTotal;
        long garcDataEntryTotal;
        long garcMultiSubTotal;
        List<TopDirData> topDirs = new ArrayList<>();
        List<RomFs.FileEntry> files = new ArrayList<>();
        List<GarcData> garcs = new ArrayList<>();
        List<String> aliasPaths = new ArrayList<>();
    }

    private InventoryData buildInventory(ChannelSource src, RomFs romfs, Ncsd ncsd, Ncch ncch, long total,
                                         String sourceLabel) {
        InventoryData inv = new InventoryData();
        inv.sourceLabel = sourceLabel == null ? "" : sourceLabel;
        inv.size = total;
        inv.ncchOffset = ncsd.ncchOffset();
        inv.partitionSize = ncsd.ncchSize();
        inv.productCode = ncch.productCode();
        inv.titleId = ncch.titleId();
        inv.ncchFlags = ncch.flagsHex();
        inv.noCrypto = ncch.noCrypto();
        inv.cryptoMethod = ncch.cryptoMethod();
        inv.romfsOffset = romfs.romfsOffset();
        inv.romfsSize = romfs.romfsSize();
        inv.romfsLevel3Offset = romfs.level3Offset();
        inv.romfsDataOffset = romfs.dataOffset();
        inv.romfsDataBase = romfs.fileDataBase();
        inv.files = new ArrayList<>(romfs.files().values());

        TreeMap<String, long[]> topAcc = new TreeMap<>();
        long fb = 0;
        for (RomFs.FileEntry fe : inv.files) {
            if (cancelled.get()) {
                throw new CancelledSignal();
            }
            final String p = fe.path();
            fb += fe.size();
            int slash = p.indexOf('/');
            String key = slash < 0 ? "" : p.substring(0, slash);
            long[] acc = topAcc.get(key);
            if (acc == null) {
                acc = new long[2];
                topAcc.put(key, acc);
            }
            acc[0]++;
            acc[1] += fe.size();
            long base = inv.romfsDataBase + fe.offset();
            if (Garc.looksLikeGarc(src, base, fe.size())) {
                Garc g;
                try {
                    g = Garc.open(src, base, fe.size());
                } catch (FormatException e) {
                    throw new FormatException("解析 GARC 失败：" + p + "：" + e.getMessage(), e);
                }
                inv.garcs.add(new GarcData(p, g.version(), g.entryCount(), g.nonEmptyEntryCount(), g.dataEntryCount(),
                        g.multiSubFileEntryCount(), g.dataOffset(), fe.size(), g.totalRawBytes()));
                inv.garcCount++;
                inv.garcEntryTotal += g.entryCount();
                inv.garcNonEmptyTotal += g.nonEmptyEntryCount();
                inv.garcDataEntryTotal += g.dataEntryCount();
                inv.garcMultiSubTotal += g.multiSubFileEntryCount();
            } else if (fe.size() == 0 && Garc.looksLikeGarcAt(src, base)) {
                // 0 字节、但偏移处是 CRAG 头：与随后 GARC 共用偏移的别名（口径同 Inventory.compute）
                inv.aliasPaths.add(p);
                inv.garcCount++;
            }
        }
        for (Map.Entry<String, long[]> e : topAcc.entrySet()) {
            if (!e.getKey().isEmpty()) {
                inv.topDirs.add(new TopDirData(e.getKey(), e.getValue()[0], e.getValue()[1]));
            }
        }
        long[] root = topAcc.get("");
        if (root != null) {
            inv.topDirs.add(new TopDirData("(root)", root[0], root[1]));
        }
        inv.fileCount = inv.files.size();
        inv.fileBytes = fb;
        return inv;
    }

    /** 与 {@code Inventory#toJson()} 同字段、同顺序（仅 cci 字段取 sourceLabel）。 */
    private static String inventoryJson(InventoryData inv) {
        Json.Writer w = Json.writer();
        w.beginObject();
        w.name("tool").value("usum-importer");
        w.name("importer_version").value(UsumCci.IMPORTER_VERSION);
        w.name("cci").value(inv.sourceLabel);
        w.name("size").value(inv.size);
        w.name("ncch_offset").value(inv.ncchOffset);
        w.name("partition_size").value(inv.partitionSize);
        w.name("product_code").value(inv.productCode);
        w.name("title_id").value(inv.titleId);
        w.name("ncch_flags").value(inv.ncchFlags);
        w.name("nocrypto").value(inv.noCrypto);
        w.name("crypto_method").value(inv.cryptoMethod);
        w.name("romfs_offset").value(inv.romfsOffset);
        w.name("romfs_size").value(inv.romfsSize);
        w.name("romfs_level3_offset").value(inv.romfsLevel3Offset);
        w.name("romfs_data_offset").value(inv.romfsDataOffset);
        w.name("romfs_data_base").value(inv.romfsDataBase);
        w.name("file_count").value(inv.fileCount);
        w.name("file_bytes").value(inv.fileBytes);
        w.name("garc_count").value(inv.garcCount);
        w.name("garc_parsed_count").value(inv.garcs.size());
        w.name("garc_zero_size_alias_count").value(inv.aliasPaths.size());
        w.name("garc_entry_total").value(inv.garcEntryTotal);
        w.name("garc_nonempty_total").value(inv.garcNonEmptyTotal);
        w.name("garc_data_entry_total").value(inv.garcDataEntryTotal);
        w.name("garc_multi_sub_entries").value(inv.garcMultiSubTotal);

        w.name("top_dirs").beginArray();
        for (TopDirData d : inv.topDirs) {
            w.beginObject().name("name").value(d.name).name("files").value(d.files).name("bytes").value(d.bytes)
                    .endObject();
        }
        w.endArray();

        w.name("files").beginArray();
        for (RomFs.FileEntry fe : inv.files) {
            w.beginObject().name("path").value(fe.path()).name("size").value(fe.size()).name("offset")
                    .value(fe.offset()).endObject();
        }
        w.endArray();

        w.name("garcs").beginArray();
        for (GarcData g : inv.garcs) {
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
        for (String p : inv.aliasPaths) {
            w.value(p);
        }
        w.endArray();

        w.endObject();
        return w.finish();
    }

    // ------------------------------------------------------------------ manifest / meta 占位

    /**
     * manifest：与 usum-core Manifest.toJson 相同的核心字段（manifestVersion / importerVersion / cacheVersion /
     * productCode / titleId / source{size,sha256} / importedAt / maps[]），额外带 producer、source.kind="cci"、
     * source.uri。未做 sha256 之外的任何改写。
     */
    private static String manifestJson(Ncch ncch, long total, String sha256, String sourceLabel) {
        Json.Writer w = Json.writer();
        w.beginObject();
        w.name("manifestVersion").value(UsumCci.MANIFEST_VERSION);
        w.name("importerVersion").value(UsumCci.IMPORTER_VERSION);
        w.name("cacheVersion").value(UsumCci.CACHE_VERSION);
        w.name("producer").value(PRODUCER);
        w.name("productCode").value(ncch.productCode());
        w.name("titleId").value(ncch.titleId());
        w.name("source").beginObject();
        w.name("kind").value("cci");
        w.name("size").value(total);
        w.name("sha256").value(sha256);
        w.name("uri").value(sourceLabel == null ? "" : sourceLabel);
        w.endObject();
        w.name("importedAt").value(Manifest.nowIso());
        w.name("maps").beginArray().endArray();
        w.endObject();
        return w.finish();
    }

    /** 占位 meta：字段对齐 python 转换器产物里 loader 会读取的部分（displayName / spawn / neighbors / entrances）。 */
    private static String metaPlaceholderJson(String mapId) {
        Json.Writer w = Json.writer();
        w.beginObject();
        w.name("schemaVersion").value(1L);
        w.name("mapId").value(mapId);
        w.name("displayName").value(mapId);
        w.name("neighbors").beginArray().endArray();
        w.name("entrances").beginArray().endArray();
        w.name("spawn").beginObject().name("x").value(0.0).name("y").value(0.0).name("z").value(0.0).endObject();
        w.name("spawnSource").value("placeholder");
        w.name("bgm").value("");
        w.name("encounterTable").beginArray().endArray();
        w.name("units").value("meters");
        w.name("placeholder").value(true);
        w.name("note").value("Android 导入任务生成的占位 meta；scene.glb / collision.json / walkable.json 需由 PC 端 python 转换器生成");
        w.endObject();
        return w.finish();
    }

    /** mapId 只保留 [A-Za-z0-9_.-]，去掉路径分隔符，最长 64 字符；空或 "."/".." 时回退为 imported_map。 */
    static String sanitizeMapId(String mapId) {
        if (mapId == null) {
            return DEFAULT_MAP_ID;
        }
        String s = mapId.trim();
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < s.length() && b.length() < MAX_MAP_ID_CHARS; i++) {
            char c = s.charAt(i);
            boolean ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'
                    || c == '-' || c == '.';
            b.append(ok ? c : '_');
        }
        String r = b.toString();
        if (r.isEmpty() || r.equals(".") || r.equals("..")) {
            return DEFAULT_MAP_ID;
        }
        return r;
    }

    // ------------------------------------------------------------------ 缓存目录（usage / clear）

    /**
     * 解析缓存根 {@code <userDataDir>/usum}（绝对化 + 规范化的 {@code usum} 子目录）。
     * userDataDir 为空、或规范化为文件系统根目录时抛 IllegalArgumentException（防止 clearCache 误删根目录）。
     */
    public static Path cacheRoot(Path userDataDir) {
        if (userDataDir == null) {
            throw new IllegalArgumentException("userDataDir 为空");
        }
        Path root = userDataDir.toAbsolutePath().normalize();
        if (root.getNameCount() == 0) {
            throw new IllegalArgumentException("userDataDir 不能是文件系统根目录：" + userDataDir);
        }
        Path usum = root.resolve("usum").normalize();
        if (!usum.startsWith(root) || usum.equals(root)) {
            throw new IllegalArgumentException("非法 userDataDir：" + userDataDir);
        }
        return usum;
    }

    /** 统计 {@code <userDataDir>/usum} 的用量：{"exists","path","files","bytes","maps"}；出错时带 "error" 且 exists=false。 */
    public static String cacheUsageJson(Path userDataDir) {
        try {
            Path root = cacheRoot(userDataDir);
            boolean exists = Files.isDirectory(root);
            final long[] acc = new long[2];
            long maps = 0;
            if (exists) {
                Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
                    @Override
                    public FileVisitResult visitFile(Path file, BasicFileAttributes attrs) {
                        acc[0]++;
                        acc[1] += attrs.size();
                        return FileVisitResult.CONTINUE;
                    }

                    @Override
                    public FileVisitResult visitFileFailed(Path file, IOException exc) {
                        return FileVisitResult.CONTINUE;
                    }
                });
                Path mapsDir = root.resolve("maps");
                if (Files.isDirectory(mapsDir)) {
                    try (DirectoryStream<Path> ds = Files.newDirectoryStream(mapsDir)) {
                        for (Path p : ds) {
                            if (Files.isDirectory(p)) {
                                maps++;
                            }
                        }
                    }
                }
            }
            Json.Writer w = Json.writer();
            w.beginObject();
            w.name("exists").value(exists);
            w.name("path").value(root.toString());
            w.name("files").value(acc[0]);
            w.name("bytes").value(acc[1]);
            w.name("maps").value(maps);
            w.endObject();
            return w.finish();
        } catch (IOException | RuntimeException e) {
            Json.Writer w = Json.writer();
            w.beginObject();
            w.name("exists").value(false);
            w.name("files").value(0L);
            w.name("bytes").value(0L);
            w.name("maps").value(0L);
            w.name("error").value(String.valueOf(e.getMessage()));
            w.endObject();
            return w.finish();
        }
    }

    /**
     * 删除 {@code <userDataDir>/usum} 整个目录树（不跟随符号链接，只删该目录，不动 userDataDir 下其它文件）。
     * 目录本就不存在返回 true；IO 失败返回 false。
     */
    public static boolean clearCache(Path userDataDir) {
        try {
            Path root = cacheRoot(userDataDir);
            if (!Files.exists(root, java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
                return true;
            }
            Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
                @Override
                public FileVisitResult visitFile(Path file, BasicFileAttributes attrs) throws IOException {
                    Files.delete(file);
                    return FileVisitResult.CONTINUE;
                }

                @Override
                public FileVisitResult postVisitDirectory(Path dir, IOException exc) throws IOException {
                    if (exc != null) {
                        throw exc;
                    }
                    Files.delete(dir);
                    return FileVisitResult.CONTINUE;
                }
            });
            return !Files.exists(root, java.nio.file.LinkOption.NOFOLLOW_LINKS);
        } catch (IOException | RuntimeException e) {
            return false;
        }
    }

    // ------------------------------------------------------------------ 文件写出

    /** 先写 .tmp 再原子改名；不支持 ATOMIC_MOVE 时退回 REPLACE_EXISTING（同 usum-core Manifest.write）。 */
    private static void writeAtomic(Path target, String content) throws IOException {
        Path tmp = target.resolveSibling(target.getFileName().toString() + ".tmp");
        // 不用 Files.writeString（Android API 30+ 才有）；minSdk 26 用 Files.write(byte[])
        Files.write(tmp, content.getBytes(StandardCharsets.UTF_8));
        try {
            Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException atomicUnsupported) {
            Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING);
        }
    }

    /** 仅在目标不存在时写入（目标已存在则保留原文件并返回 false）。 */
    private static boolean writeIfAbsent(Path target, String content) throws IOException {
        Path tmp = target.resolveSibling(target.getFileName().toString() + ".tmp");
        // 不用 Files.writeString（Android API 30+ 才有）；minSdk 26 用 Files.write(byte[])
        Files.write(tmp, content.getBytes(StandardCharsets.UTF_8));
        try {
            Files.move(tmp, target);
            return true;
        } catch (FileAlreadyExistsException e) {
            Files.deleteIfExists(tmp);
            return false;
        }
    }
}
