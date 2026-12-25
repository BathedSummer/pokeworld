package pokeworld.android.usum;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.MappedByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.channels.NonWritableChannelException;
import java.nio.channels.ReadableByteChannel;
import java.nio.channels.WritableByteChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.FileVisitResult;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.Objects;

import pokeworld.usum.core.Manifest;
import pokeworld.usum.core.SyntheticCciBridge;
import pokeworld.usum.core.UsumCci;

/**
 * UsumImportJob 的纯 JDK 单测（无 JUnit / 无 Android）：由 android/compile-check.ps1 编译并运行。
 *
 * <p>用 usum-core 的测试构造器（经 SyntheticCciBridge）生成小型合成 CCI，不涉及任何真实 ROM/密钥。
 * 输出每项 PASS/FAIL 行；全部通过时退出码 0，否则 1。
 */
public final class UsumImportJobTest {

    private static int passed = 0;
    private static int failed = 0;

    private UsumImportJobTest() {
    }

    @FunctionalInterface
    private interface TestCase {
        void run(Path dir) throws Exception;
    }

    public static void main(String[] args) throws Exception {
        Path root = Files.createTempDirectory("usum-job-test-");
        System.out.println("[test] work dir: " + root);
        try {
            run("garbage_rejected_not_a_cci", UsumImportJobTest::testGarbageRejected, root);
            run("empty_file_rejected", UsumImportJobTest::testEmptyFile, root);
            run("encrypted_cci_rejected_with_fixed_message", UsumImportJobTest::testEncryptedRejected, root);
            run("full_import_inventory_parity_and_manifest", UsumImportJobTest::testFullImportParity, root);
            run("existing_converter_meta_is_not_overwritten", UsumImportJobTest::testExistingMetaPreserved, root);
            run("meta_placeholder_and_mapid_sanitize", UsumImportJobTest::testMetaPlaceholderAndSanitize, root);
            run("cancel_during_hash_leaves_no_cache", UsumImportJobTest::testCancelDuringHash, root);
            run("streaming_32mib_chunked_and_monotonic", UsumImportJobTest::testStreaming32MiB, root);
            run("io_error_on_unreadable_channel", UsumImportJobTest::testIoError, root);
            run("cache_usage_and_clear_scope", UsumImportJobTest::testCacheUsageAndClear, root);
        } finally {
            deleteQuietly(root);
        }
        System.out.println("[test] RESULT passed=" + passed + " failed=" + failed);
        if (failed > 0) {
            System.exit(1);
        }
    }

    private static void run(String name, TestCase tc, Path root) {
        Path dir = root.resolve(name);
        try {
            Files.createDirectories(dir);
            tc.run(dir);
            passed++;
            System.out.println("PASS " + name);
        } catch (Throwable t) {
            failed++;
            System.out.println("FAIL " + name + " : " + t);
        }
    }

    // ------------------------------------------------------------------ tests

    private static void testGarbageRejected(Path dir) throws Exception {
        Path cci = dir.resolve("garbage.cci");
        byte[] g = new byte[64 * 1024];
        Arrays.fill(g, (byte) 0xAB);
        Files.write(cci, g);
        Path user = dir.resolve("user");
        List<String> phases = new ArrayList<>();
        UsumImportJob.Result r = runJob(cci, user, null, "content://test/garbage",
                (p, t, ph) -> phases.add(ph));
        check(!r.ok, "garbage must not import");
        eq(r.errCode, UsumImportJob.NOT_A_CCI, "errCode");
        check(r.message != null && r.message.startsWith("不是有效的 CCI 文件"), "message=" + r.message);
        eq(r.total, (long) g.length, "total");
        check(phases.contains("validate"), "validate phase reported");
        check(!Files.exists(user.resolve("usum")), "failed import must not create cache dir");
    }

    private static void testEmptyFile(Path dir) throws Exception {
        Path cci = dir.resolve("empty.cci");
        Files.write(cci, new byte[0]);
        Path user = dir.resolve("user");
        UsumImportJob.Result r = runJob(cci, user, null, "content://test/empty", null);
        check(!r.ok, "empty must not import");
        eq(r.errCode, UsumImportJob.NOT_A_CCI, "errCode");
        check(r.message != null && r.message.contains("文件为空"), "message=" + r.message);
        check(!Files.exists(user.resolve("usum")), "no cache dir");
    }

    private static void testEncryptedRejected(Path dir) throws Exception {
        byte[] img = SyntheticCciBridge.romfs()
                .file("a.txt", "secret")
                .cci(SyntheticCciBridge.productCode(), SyntheticCciBridge.programId(), false);
        Path cci = dir.resolve("enc.cci");
        Files.write(cci, img);
        Path user = dir.resolve("user");
        UsumImportJob.Result r = runJob(cci, user, null, "content://test/enc", null);
        check(!r.ok, "encrypted must not import");
        eq(r.errCode, UsumImportJob.ENCRYPTED_CCI, "errCode");
        eq(r.message, UsumImportJob.ENCRYPTED_MESSAGE, "message must be the fixed sentence");
        eq(r.message, "该 CCI 已加密，请先自行解密", "literal message");
        eq(r.phase, "validate", "phase");
        check(!Files.exists(user.resolve("usum")), "encrypted import must not create cache dir");
    }

    private static void testFullImportParity(Path dir) throws Exception {
        byte[] garc = SyntheticCciBridge.garc(
                "sub0".getBytes(StandardCharsets.US_ASCII),
                "sub1".getBytes(StandardCharsets.US_ASCII));
        byte[] img = SyntheticCciBridge.romfs()
                .file("example.txt", "hello synthetic")
                .file("a/0/8/6/main.garc", garc)
                .file("archive/b.garc", garc)
                .file("archive/not-a-garc.txt", "plain")
                .file("readme.bin", new byte[] {1, 2, 3})
                .dir("empty")
                .cci();
        Path cci = dir.resolve("synthetic.cci");
        Files.write(cci, img);
        Path user = dir.resolve("user");

        List<long[]> events = new ArrayList<>();
        List<String> phaseSeq = new ArrayList<>();
        UsumImportJob.Result r = runJob(cci, user, "route_1", cci.toString(), (p, t, ph) -> {
            events.add(new long[] {p, t});
            if (phaseSeq.isEmpty() || !phaseSeq.get(phaseSeq.size() - 1).equals(ph)) {
                phaseSeq.add(ph);
            }
        });

        check(r.ok, "import must succeed, got errCode=" + r.errCode + " message=" + r.message);
        eq(r.errCode, "", "errCode on success");
        eq(r.phase, "done", "final phase");
        eq(r.total, (long) img.length, "total");
        eq(r.processed, (long) img.length, "processed");
        eq(r.productCode, SyntheticCciBridge.productCode(), "productCode");
        eq(r.metaCreated, Boolean.TRUE, "placeholder meta created");
        eq(r.fileCount, 5L, "fileCount");
        eq(r.garcCount, 2L, "garcCount");

        // progress: total constant, processed non-decreasing, final event is done at 100%
        long lastP = -1;
        for (long[] e : events) {
            eq(e[1], (long) img.length, "event total constant");
            check(e[0] >= lastP, "processed must be non-decreasing (" + lastP + " -> " + e[0] + ")");
            lastP = e[0];
        }
        eq(events.get(events.size() - 1)[0], (long) img.length, "last processed == total");
        eq(phaseSeq.get(0), "validate", "first phase");
        eq(phaseSeq.get(phaseSeq.size() - 1), "done", "last phase");
        check(phaseSeq.indexOf("hash") > phaseSeq.indexOf("validate"), "hash after validate: " + phaseSeq);
        check(phaseSeq.indexOf("inventory") > phaseSeq.indexOf("hash"), "inventory after hash: " + phaseSeq);
        check(phaseSeq.indexOf("write") > phaseSeq.indexOf("inventory"), "write after inventory: " + phaseSeq);
        eq(phaseSeq.size(), 5, "distinct phase sequence = " + phaseSeq);

        int hashEvents = 0;
        for (long[] e : events) {
            // 无法从事件直接看到 phase；用 phaseSeq 计数即可
            hashEvents++;
        }
        check(hashEvents >= 5, "events recorded: " + hashEvents);

        Path usum = user.resolve("usum");
        Path invFile = usum.resolve("inventory.json");
        Path manFile = usum.resolve("manifest.json");
        Path metaFile = usum.resolve("maps").resolve("route_1").resolve("meta.json");
        check(Files.isRegularFile(invFile), "inventory.json exists");
        check(Files.isRegularFile(manFile), "manifest.json exists");
        check(Files.isRegularFile(metaFile), "maps/route_1/meta.json exists");
        eq(r.inventoryPath, invFile.toString(), "result.inventoryPath");
        eq(r.manifestPath, manFile.toString(), "result.manifestPath");
        eq(r.metaPath, metaFile.toString(), "result.metaPath");
        check(!Files.exists(usum.resolve("inventory.json.tmp")), "no leftover inventory tmp");
        check(!Files.exists(usum.resolve("manifest.json.tmp")), "no leftover manifest tmp");
        check(!Files.exists(metaFile.resolveSibling("meta.json.tmp")), "no leftover meta tmp");

        String inventory = readUtf8(invFile);
        String manifest = readUtf8(manFile);
        String meta = readUtf8(metaFile);

        // ---- 与 usum-core 对同一 CCI 的产物对比 ----
        try (UsumCci c = UsumCci.open(cci)) {
            eq(inventory, c.inventory().toJson(), "inventory.json must equal usum-core Inventory.toJson()");
            eq(r.titleId, c.ncch().titleId(), "titleId parity");
            eq(r.sha256, Manifest.sha256(cci), "sha256 parity with Manifest.sha256(Path)");
            eq(r.sha256.length(), 64, "sha256 hex length");
            check(r.sha256.toLowerCase(Locale.ROOT).equals(r.sha256), "sha256 lowercase hex");
        }

        String titleId = r.titleId;
        containsJson(manifest, "\"manifestVersion\":1", "manifest manifestVersion");
        containsJson(manifest, "\"importerVersion\":\"1.0.0\"", "manifest importerVersion");
        containsJson(manifest, "\"cacheVersion\":1", "manifest cacheVersion");
        containsJson(manifest, "\"producer\":\"usum-importer-android/1\"", "manifest producer");
        containsJson(manifest, "\"productCode\":\"" + SyntheticCciBridge.productCode() + "\"", "manifest productCode");
        containsJson(manifest, "\"titleId\":\"" + titleId + "\"", "manifest titleId");
        containsJson(manifest, "\"kind\":\"cci\"", "manifest source.kind");
        containsJson(manifest, "\"size\":" + img.length, "manifest source.size");
        containsJson(manifest, "\"sha256\":\"" + r.sha256 + "\"", "manifest sha256");
        containsJson(manifest, "\"uri\":", "manifest source.uri");
        containsJson(manifest, "\"importedAt\":\"20", "manifest importedAt");
        containsJson(manifest, "\"maps\":[]", "manifest maps");

        containsJson(meta, "\"schemaVersion\":1", "meta schemaVersion");
        containsJson(meta, "\"mapId\":\"route_1\"", "meta mapId");
        containsJson(meta, "\"displayName\":\"route_1\"", "meta displayName");
        containsJson(meta, "\"spawnSource\":\"placeholder\"", "meta spawnSource");
        containsJson(meta, "\"placeholder\":true", "meta placeholder");
    }

    private static void testExistingMetaPreserved(Path dir) throws Exception {
        byte[] img = SyntheticCciBridge.romfs().file("x.txt", "x").cci();
        Path cci = dir.resolve("s.cci");
        Files.write(cci, img);
        Path user = dir.resolve("user");
        Path mapDir = user.resolve("usum").resolve("maps").resolve("route_1");
        Files.createDirectories(mapDir);
        String converterMeta = "{\"schemaVersion\":1,\"mapId\":\"route_1\",\"converter\":\"pc-python\",\"spawn\":{\"x\":1.5}}";
        Files.write(mapDir.resolve("meta.json"), converterMeta.getBytes(StandardCharsets.UTF_8));
        // 模拟转换器产物：这些文件都不应被动
        Files.write(mapDir.resolve("scene.glb"), new byte[] {0x67, 0x6C, 0x54, 0x46});
        Files.write(mapDir.resolve("collision.json"), "{}".getBytes(StandardCharsets.UTF_8));

        UsumImportJob.Result r = runJob(cci, user, "route_1", "content://test/s", null);
        check(r.ok, "import ok, err=" + r.errCode + " " + r.message);
        eq(r.metaCreated, Boolean.FALSE, "must not report meta created");
        eq(readUtf8(mapDir.resolve("meta.json")), converterMeta, "converter meta untouched");
        check(Arrays.equals(Files.readAllBytes(mapDir.resolve("scene.glb")), new byte[] {0x67, 0x6C, 0x54, 0x46}),
                "scene.glb untouched");
        check(Files.isRegularFile(user.resolve("usum").resolve("manifest.json")), "manifest still written");
    }

    private static void testMetaPlaceholderAndSanitize(Path dir) throws Exception {
        byte[] img = SyntheticCciBridge.romfs().file("x.txt", "x").cci();
        Path cci = dir.resolve("s.cci");
        Files.write(cci, img);

        eq(UsumImportJob.sanitizeMapId(null), "imported_map", "null -> imported_map");
        eq(UsumImportJob.sanitizeMapId(""), "imported_map", "empty -> imported_map");
        eq(UsumImportJob.sanitizeMapId("  "), "imported_map", "blank -> imported_map");
        eq(UsumImportJob.sanitizeMapId("."), "imported_map", "dot -> imported_map");
        eq(UsumImportJob.sanitizeMapId(".."), "imported_map", "dotdot -> imported_map");
        eq(UsumImportJob.sanitizeMapId("a/b"), "a_b", "slash sanitized");
        eq(UsumImportJob.sanitizeMapId("route 1"), "route_1", "space sanitized");
        eq(UsumImportJob.sanitizeMapId("Route-1_x.good"), "Route-1_x.good", "allowed chars kept");
        String longId = "abcdefghij".repeat(10);
        eq(UsumImportJob.sanitizeMapId(longId).length(), 64, "max 64 chars");

        // 空 mapId -> imported_map
        UsumImportJob.Result r1 = runJob(cci, dir.resolve("u1"), "", "content://test/1", null);
        check(r1.ok, "import ok");
        eq(r1.metaCreated, Boolean.TRUE, "meta created");
        check(r1.metaPath.endsWith("imported_map" + java.io.File.separator + "meta.json"), "meta path=" + r1.metaPath);
        containsJson(readUtf8(Paths.get(r1.metaPath)), "\"mapId\":\"imported_map\"", "meta mapId");

        // 路径穿越式 mapId 不得逃出 maps 目录
        UsumImportJob.Result r2 = runJob(cci, dir.resolve("u2"), "../../evil", "content://test/2", null);
        check(r2.ok, "import ok");
        Path mapsDir = dir.resolve("u2").resolve("usum").resolve("maps").toAbsolutePath().normalize();
        check(Paths.get(r2.metaPath).toAbsolutePath().normalize().startsWith(mapsDir), "meta must stay in maps/: " + r2.metaPath);
        check(!Files.exists(dir.resolve("u2").resolve("evil")), "no escape dir");
        check(!Files.exists(dir.resolve("evil")), "no escape dir outside user dir");
        containsJson(readUtf8(Paths.get(r2.metaPath)), "\"mapId\":\".._.._evil\"", "sanitized mapId in meta content");
    }

    private static void testCancelDuringHash(Path dir) throws Exception {
        byte[] big = new byte[3 * 1024 * 1024];
        for (int i = 0; i < big.length; i++) {
            big[i] = (byte) (i * 31);
        }
        byte[] img = SyntheticCciBridge.romfs().file("big.bin", big).cci();
        Path cci = dir.resolve("big.cci");
        Files.write(cci, img);
        Path user = dir.resolve("user");

        UsumImportJob job = new UsumImportJob();
        UsumImportJob.Result r;
        int[] hashCallbacks = {0};
        try (FileChannel ch = FileChannel.open(cci, StandardOpenOption.READ)) {
            r = job.run(ch, "content://test/cancel", user, null, (p, t, ph) -> {
                if ("hash".equals(ph) && p > 0) {
                    hashCallbacks[0]++;
                    job.cancel();
                }
            });
        }
        check(!r.ok, "cancel must fail the job");
        eq(r.errCode, UsumImportJob.CANCELLED, "errCode");
        eq(r.message, "已取消导入", "message");
        check(r.processed < r.total, "cancelled before full read: " + r.processed + "/" + r.total);
        check(hashCallbacks[0] >= 1, "hash callback fired");
        check(!Files.exists(user.resolve("usum")), "cancelled job must not create cache dir");
    }

    private static void testStreaming32MiB(Path dir) throws Exception {
        final int bigSize = 32 * 1024 * 1024;
        byte[] big = new byte[bigSize];
        for (int i = 0; i < bigSize; i += 4096) {
            big[i] = (byte) (i ^ 0x5A);
        }
        byte[] garc = SyntheticCciBridge.garc(new byte[] {7, 8, 9});
        byte[] img = SyntheticCciBridge.romfs()
                .file("big.bin", big)
                .file("a/0/8/6/m.garc", garc)
                .file("note.txt", "streaming")
                .cci();
        big = null; // 释放测试侧 32 MiB 数组
        Path cci = dir.resolve("big32.cci");
        Files.write(cci, img);
        long fileSize = Files.size(cci);
        check(fileSize >= bigSize, "file size >= 32 MiB");
        Path user = dir.resolve("user");

        List<long[]> hashEvents = new ArrayList<>();
        long[] maxDelta = {0};
        long[] lastSeen = {0};
        FileChannel real = FileChannel.open(cci, StandardOpenOption.READ);
        RecordingChannel rec = new RecordingChannel(real);
        UsumImportJob.Result r;
        try {
            UsumImportJob job = new UsumImportJob();
            r = job.run(rec, "content://test/big32", user, "bigmap", (p, t, ph) -> {
                eq(t, fileSize, "total constant in callback");
                if ("hash".equals(ph)) {
                    hashEvents.add(new long[] {p, t});
                    long delta = p - lastSeen[0];
                    if (delta > maxDelta[0]) {
                        maxDelta[0] = delta;
                    }
                    lastSeen[0] = p;
                }
            });
        } finally {
            rec.close();
        }
        check(r.ok, "32 MiB import must succeed, err=" + r.errCode + " " + r.message);
        eq(r.total, fileSize, "total == file size");
        eq(r.processed, fileSize, "processed == file size");
        eq(r.sha256, Manifest.sha256(cci), "sha256 parity on 32 MiB");
        eq(r.fileCount, 3L, "fileCount");
        eq(r.garcCount, 1L, "garcCount");

        long expectedChunks = (fileSize + UsumImportJob.CHUNK_BYTES - 1) / UsumImportJob.CHUNK_BYTES;
        check(hashEvents.size() >= expectedChunks, "hash callbacks=" + hashEvents.size() + " expected>=" + expectedChunks);
        eq(maxDelta[0], (long) UsumImportJob.CHUNK_BYTES, "max progress delta per hash chunk == CHUNK_BYTES");
        check(rec.maxRequest > 0 && rec.maxRequest <= UsumImportJob.CHUNK_BYTES,
                "largest single channel read request = " + rec.maxRequest + " (must be <= " + UsumImportJob.CHUNK_BYTES + ")");
        System.out.println("  [stream] fileSize=" + fileSize + " chunkBytes=" + UsumImportJob.CHUNK_BYTES
                + " hashCallbacks=" + hashEvents.size() + " maxChannelReadRequest=" + rec.maxRequest
                + " totalReadCalls=" + rec.readCalls);
        check(Files.isRegularFile(user.resolve("usum").resolve("manifest.json")), "manifest written");
    }

    private static void testIoError(Path dir) throws Exception {
        Path user = dir.resolve("user");
        UsumImportJob job = new UsumImportJob();
        try (FailingSizeChannel ch = new FailingSizeChannel()) {
            UsumImportJob.Result r = job.run(ch, "content://test/io", user, null, null);
            check(!r.ok, "must fail");
            eq(r.errCode, UsumImportJob.IO_ERROR, "errCode");
            check(r.message != null && r.message.startsWith("无法读取文件大小"), "message=" + r.message);
        }
        check(!Files.exists(user.resolve("usum")), "no cache dir on IO error");
    }

    private static void testCacheUsageAndClear(Path dir) throws Exception {
        Path user = dir.resolve("user");
        Path usum = user.resolve("usum");
        Files.createDirectories(usum.resolve("maps").resolve("m1"));
        Files.createDirectories(usum.resolve("maps").resolve("m2"));
        Files.write(usum.resolve("inventory.json"), "{\"a\":1}".getBytes(StandardCharsets.UTF_8));
        Files.write(usum.resolve("maps").resolve("m1").resolve("meta.json"), "{}".getBytes(StandardCharsets.UTF_8));
        Files.write(usum.resolve("maps").resolve("m2").resolve("meta.json"), "{}".getBytes(StandardCharsets.UTF_8));
        Files.createDirectories(user);
        Files.write(user.resolve("other.txt"), "keep me".getBytes(StandardCharsets.UTF_8));
        Files.createDirectories(user.resolve("saves"));
        Files.write(user.resolve("saves").resolve("save.dat"), new byte[] {1, 2, 3});

        String usage = UsumImportJob.cacheUsageJson(user);
        containsJson(usage, "\"exists\":true", "usage exists");
        containsJson(usage, "\"files\":3", "usage files=3: " + usage);
        containsJson(usage, "\"maps\":2", "usage maps=2: " + usage);
        containsJson(usage, "\"path\":", "usage path");
        check(!usage.contains("\"error\""), "no error in usage: " + usage);

        // 清理: 只删 <user>/usum
        check(UsumImportJob.clearCache(user), "clearCache must return true");
        check(!Files.exists(usum), "usum dir removed");
        check(Files.exists(user.resolve("other.txt")), "sibling file kept");
        check(Files.exists(user.resolve("saves").resolve("save.dat")), "sibling dir kept");
        String after = UsumImportJob.cacheUsageJson(user);
        containsJson(after, "\"exists\":false", "usage after clear");
        containsJson(after, "\"files\":0", "usage files after clear");
        check(UsumImportJob.clearCache(user), "clearCache on missing dir returns true");
        check(UsumImportJob.clearCache(user.resolve("never-existed")), "clearCache missing user dir returns true");

        // 拒绝根目录 / 空路径
        Path fsRoot = user.toAbsolutePath().getRoot();
        check(!UsumImportJob.clearCache(fsRoot), "clearCache(filesystem root) must refuse (false)");
        check(Files.exists(fsRoot), "filesystem root still exists");
        boolean threw = false;
        try {
            UsumImportJob.cacheRoot(fsRoot);
        } catch (IllegalArgumentException e) {
            threw = true;
        }
        check(threw, "cacheRoot(filesystem root) must throw");
        threw = false;
        try {
            UsumImportJob.cacheRoot(null);
        } catch (IllegalArgumentException e) {
            threw = true;
        }
        check(threw, "cacheRoot(null) must throw");
        String errUsage = UsumImportJob.cacheUsageJson(fsRoot);
        containsJson(errUsage, "\"error\":", "usage on root reports error");
        containsJson(errUsage, "\"exists\":false", "usage on root exists=false");
    }

    // ------------------------------------------------------------------ helpers

    private static UsumImportJob.Result runJob(Path cciFile, Path userData, String mapId, String label,
                                               UsumImportJob.ProgressListener listener) throws IOException {
        try (FileChannel ch = FileChannel.open(cciFile, StandardOpenOption.READ)) {
            return new UsumImportJob().run(ch, label, userData, mapId, listener);
        }
    }

    private static String readUtf8(Path p) throws IOException {
        return new String(Files.readAllBytes(p), StandardCharsets.UTF_8);
    }

    private static void check(boolean cond, String message) {
        if (!cond) {
            throw new AssertionError(message);
        }
    }

    private static void eq(Object actual, Object expected, String what) {
        if (!Objects.equals(actual, expected)) {
            throw new AssertionError(what + ": expected <" + expected + "> but was <" + actual + ">");
        }
    }

    private static void contains(String haystack, String needle, String what) {
        if (haystack == null || !haystack.contains(needle)) {
            throw new AssertionError(what + ": missing <" + needle + "> in <" + shorten(haystack) + ">");
        }
    }

    /** 对 pretty-print 的 JSON 先去掉字符串字面量之外的空白，再按紧凑形式做包含判断。 */
    private static void containsJson(String json, String compactNeedle, String what) {
        contains(minify(json), compactNeedle, what);
    }

    private static String minify(String json) {
        if (json == null) {
            return null;
        }
        StringBuilder b = new StringBuilder(json.length());
        boolean inStr = false;
        boolean esc = false;
        for (int i = 0; i < json.length(); i++) {
            char c = json.charAt(i);
            if (inStr) {
                b.append(c);
                if (esc) {
                    esc = false;
                } else if (c == '\\') {
                    esc = true;
                } else if (c == '"') {
                    inStr = false;
                }
            } else if (c == '"') {
                inStr = true;
                b.append(c);
            } else if (c != ' ' && c != '\n' && c != '\r' && c != '\t') {
                b.append(c);
            }
        }
        return b.toString();
    }

    private static String shorten(String s) {
        if (s == null) {
            return "null";
        }
        return s.length() <= 600 ? s : s.substring(0, 600) + "…";
    }

    private static void deleteQuietly(Path root) {
        try {
            if (root == null || !Files.exists(root)) {
                return;
            }
            Files.walkFileTree(root, new SimpleFileVisitor<Path>() {
                @Override
                public FileVisitResult visitFile(Path file, BasicFileAttributes attrs) throws IOException {
                    Files.deleteIfExists(file);
                    return FileVisitResult.CONTINUE;
                }

                @Override
                public FileVisitResult postVisitDirectory(Path dir, IOException exc) throws IOException {
                    Files.deleteIfExists(dir);
                    return FileVisitResult.CONTINUE;
                }
            });
        } catch (IOException ignored) {
            // 临时目录清理失败不影响测试结论
        }
    }

    /**
     * 只读 FileChannel 包装：记录单次 read 请求的最大字节数与 read 调用次数，用来证明
     * 全量读取走的是有界块（≤ CHUNK_BYTES），而不是一次性把整份文件读进内存。
     */
    private static class RecordingChannel extends FileChannel {
        private final FileChannel delegate;
        long maxRequest = 0;
        long readCalls = 0;

        RecordingChannel(FileChannel delegate) {
            this.delegate = delegate;
        }

        @Override
        public int read(ByteBuffer dst, long position) throws IOException {
            long req = dst.limit() - dst.position();
            if (req > maxRequest) {
                maxRequest = req;
            }
            readCalls++;
            return delegate.read(dst, position);
        }

        @Override
        public int read(ByteBuffer dst) throws IOException {
            long req = dst.remaining();
            if (req > maxRequest) {
                maxRequest = req;
            }
            readCalls++;
            return delegate.read(dst);
        }

        @Override
        public long read(ByteBuffer[] dsts, int offset, int length) throws IOException {
            readCalls++;
            return delegate.read(dsts, offset, length);
        }

        @Override
        public int write(ByteBuffer src) {
            throw new NonWritableChannelException();
        }

        @Override
        public int write(ByteBuffer src, long position) {
            throw new NonWritableChannelException();
        }

        @Override
        public long write(ByteBuffer[] srcs, int offset, int length) {
            throw new NonWritableChannelException();
        }

        @Override
        public long position() throws IOException {
            return delegate.position();
        }

        @Override
        public FileChannel position(long newPosition) throws IOException {
            delegate.position(newPosition);
            return this;
        }

        @Override
        public long size() throws IOException {
            return delegate.size();
        }

        @Override
        public FileChannel truncate(long size) {
            throw new NonWritableChannelException();
        }

        @Override
        public void force(boolean metaData) throws IOException {
            delegate.force(metaData);
        }

        @Override
        public long transferTo(long position, long count, WritableByteChannel target) throws IOException {
            return delegate.transferTo(position, count, target);
        }

        @Override
        public long transferFrom(ReadableByteChannel src, long position, long count) {
            throw new NonWritableChannelException();
        }

        @Override
        public MappedByteBuffer map(MapMode mode, long position, long size) throws IOException {
            throw new IOException("map() not supported by RecordingChannel");
        }

        @Override
        public FileLock lock(long position, long size, boolean shared) {
            throw new UnsupportedOperationException("lock() not supported by RecordingChannel");
        }

        @Override
        public FileLock tryLock(long position, long size, boolean shared) {
            throw new UnsupportedOperationException("tryLock() not supported by RecordingChannel");
        }

        @Override
        protected void implCloseChannel() throws IOException {
            if (delegate != null) {
                delegate.close();
            }
        }
    }

    /** size() 抛 IOException 的通道：模拟 SAF 提供方中途失败。 */
    private static final class FailingSizeChannel extends RecordingChannel {
        FailingSizeChannel() {
            super(null);
        }

        @Override
        public long size() throws IOException {
            throw new IOException("simulated channel failure");
        }
    }
}
