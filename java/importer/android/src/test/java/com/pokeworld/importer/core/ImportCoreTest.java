package com.pokeworld.importer.core;

import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Random;

/**
 * Standalone JVM test for the pure-Java part of the Android importer.
 * No test framework, no Android classes: compile with the core sources and run
 * {@code com.pokeworld.importer.core.ImportCoreTest}. Uses only temporary files
 * of random bytes (1–5 MiB) created under the system temp directory.
 *
 * <p>Exit code 0 when all checks pass, 1 otherwise.
 */
public final class ImportCoreTest {

    private static final int MIB = 1024 * 1024;

    private static int passed;
    private static int failed;
    private static final List<String> failures = new ArrayList<>();

    private ImportCoreTest() {
    }

    public static void main(String[] args) throws Exception {
        long startNanos = System.nanoTime();
        Path tmp = Files.createTempDirectory("pokeworld-import-test-");
        try {
            testSanitize();
            testResolveDestination(tmp);
            testCopyChunked(tmp);
            testProgressStep(tmp);
            testUnknownTotal(tmp);
            testOverwrite(tmp);
            testCancel(tmp);
            testCancelPreCancelled(tmp);
            testIoFailure(tmp);
            testNullListener(tmp);
            testRangeSource(tmp);
            testRangeErrors(tmp);
            testCopyFromSource(tmp);
            testCopyFromSourceUnknownSize(tmp);
            testDeleteTree(tmp);
        } finally {
            boolean cleaned = ImportCore.deleteTree(tmp);
            check(cleaned && !Files.exists(tmp), "cleanup: temp directory removed");
        }
        long elapsedMs = (System.nanoTime() - startNanos) / 1_000_000L;
        System.out.println("----------------------------------------");
        System.out.println("RESULT: passed=" + passed + " failed=" + failed + " elapsedMs=" + elapsedMs);
        if (failed > 0) {
            System.out.println("FAILURES:");
            for (String f : failures) {
                System.out.println("  - " + f);
            }
            System.exit(1);
        }
    }

    // ---- checks ---------------------------------------------------------------------------

    private static void check(boolean condition, String name) {
        if (condition) {
            passed++;
            System.out.println("[PASS] " + name);
        } else {
            failed++;
            failures.add(name);
            System.out.println("[FAIL] " + name);
        }
    }

    private static void checkEq(Object expected, Object actual, String name) {
        boolean ok = (expected == null) ? actual == null : expected.equals(actual);
        if (ok) {
            check(true, name);
        } else {
            check(false, name + " (expected=" + expected + ", actual=" + actual + ")");
        }
    }

    private interface ThrowingRunnable {
        void run() throws Exception;
    }

    private static void expectCode(String expectedCode, ThrowingRunnable action, String name) {
        try {
            action.run();
            failed++;
            failures.add(name + " — no exception thrown");
            System.out.println("[FAIL] " + name + " — expected " + expectedCode + " but nothing was thrown");
        } catch (ImportException e) {
            if (expectedCode.equals(e.getCode())) {
                passed++;
                System.out.println("[PASS] " + name + " (code=" + e.getCode() + ")");
            } else {
                failed++;
                failures.add(name + " — code=" + e.getCode() + " expected=" + expectedCode);
                System.out.println("[FAIL] " + name + " — code=" + e.getCode() + " expected=" + expectedCode);
            }
        } catch (Exception e) {
            failed++;
            failures.add(name + " — unexpected " + e);
            System.out.println("[FAIL] " + name + " — unexpected " + e);
        }
    }

    // ---- fixtures -------------------------------------------------------------------------

    private static final class ProgressRecorder implements ProgressListener {
        final List<Long> copied = new ArrayList<>();
        final List<Long> totals = new ArrayList<>();

        @Override
        public void onProgress(long copiedBytes, long totalBytes) {
            copied.add(copiedBytes);
            totals.add(totalBytes);
        }

        long lastCopied() {
            return copied.isEmpty() ? -1L : copied.get(copied.size() - 1);
        }

        long lastTotal() {
            return totals.isEmpty() ? -2L : totals.get(totals.size() - 1);
        }

        boolean monotonic() {
            for (int i = 1; i < copied.size(); i++) {
                if (copied.get(i) < copied.get(i - 1)) {
                    return false;
                }
            }
            return true;
        }
    }

    /** Records the largest read request and the number of positive reads. */
    private static final class CountingInputStream extends FilterInputStream {
        int maxRequest;
        int chunks;
        long bytes;

        CountingInputStream(InputStream in) {
            super(in);
        }

        @Override
        public int read(byte[] b, int off, int len) throws IOException {
            if (len > maxRequest) {
                maxRequest = len;
            }
            int n = super.read(b, off, len);
            if (n > 0) {
                chunks++;
                bytes += n;
            }
            return n;
        }

        @Override
        public int read() {
            throw new UnsupportedOperationException("chunked reads only");
        }
    }

    private static Path writeRandom(Path path, int size, long seed) throws IOException {
        byte[] buf = new byte[64 * 1024];
        Random random = new Random(seed);
        try (OutputStream out = Files.newOutputStream(path,
                StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE)) {
            int remaining = size;
            while (remaining > 0) {
                int n = Math.min(buf.length, remaining);
                random.nextBytes(buf);
                out.write(buf, 0, n);
                remaining -= n;
            }
        }
        return path;
    }

    // ---- tests ----------------------------------------------------------------------------

    private static void testSanitize() {
        System.out.println("== sanitizeCciFileName ==");
        checkEq(ImportCore.DEFAULT_FILE_NAME, ImportCore.sanitizeCciFileName(null), "sanitize: null");
        checkEq("usum.cci", ImportCore.sanitizeCciFileName(""), "sanitize: empty");
        checkEq("usum.cci", ImportCore.sanitizeCciFileName("   "), "sanitize: blank");
        checkEq("usum.cci", ImportCore.sanitizeCciFileName("."), "sanitize: dot");
        checkEq("usum.cci", ImportCore.sanitizeCciFileName(".."), "sanitize: dotdot");
        checkEq("usum.cci", ImportCore.sanitizeCciFileName("..."), "sanitize: dots");
        checkEq("evil.cci", ImportCore.sanitizeCciFileName("../evil.cci"), "sanitize: ../ stripped");
        checkEq("evil.cci", ImportCore.sanitizeCciFileName("..\\..\\evil.cci"), "sanitize: ..\\ stripped");
        checkEq("evil.cci", ImportCore.sanitizeCciFileName("dir/../evil.cci"), "sanitize: dir/../ stripped");
        checkEq("game.cci", ImportCore.sanitizeCciFileName("game"), "sanitize: extension appended");
        checkEq("game.cci", ImportCore.sanitizeCciFileName("game.cci"), "sanitize: extension kept");
        checkEq("GAME.CCI", ImportCore.sanitizeCciFileName("GAME.CCI"), "sanitize: case kept");
        checkEq("a_b_c_.cci", ImportCore.sanitizeCciFileName("a:b*c?.cci"), "sanitize: invalid chars replaced");
        checkEq("a_b.cci", ImportCore.sanitizeCciFileName("a\nb.cci"), "sanitize: control char replaced");
        checkEq("usum.hidden.cci", ImportCore.sanitizeCciFileName(".hidden.cci"), "sanitize: leading dot hidden");
        checkEq("game.cci", ImportCore.sanitizeCciFileName("game.cci "), "sanitize: trailing space stripped");
        checkEq("game.cci", ImportCore.sanitizeCciFileName("game.cci..."), "sanitize: trailing dots stripped");

        String longName = ImportCore.sanitizeCciFileName("x".repeat(300) + ".cci");
        check(longName.length() <= ImportCore.MAX_FILE_NAME_LENGTH && longName.endsWith(".cci"),
                "sanitize: long name capped to " + ImportCore.MAX_FILE_NAME_LENGTH + " (len=" + longName.length() + ")");
        String dotty = ImportCore.sanitizeCciFileName("a" + ".".repeat(200) + ".cci");
        check(dotty.length() <= ImportCore.MAX_FILE_NAME_LENGTH && dotty.endsWith(".cci") && !dotty.contains(".."),
                "sanitize: truncated dot run cleaned (" + dotty + ")");

        String[] inputs = {"../a.cci", "..\\b.cci", "x/y/z.cci", "a:b|c.cci", "con", ".x"};
        boolean allFlat = true;
        for (String in : inputs) {
            String out = ImportCore.sanitizeCciFileName(in);
            if (out.contains("/") || out.contains("\\") || out.contains("..") || out.startsWith(".")
                    || !out.endsWith(".cci")) {
                allFlat = false;
                System.out.println("  bad sanitize result for " + in + " -> " + out);
            }
        }
        check(allFlat, "sanitize: every result is flat, relative-free and ends with .cci");
    }

    private static void testResolveDestination(Path tmp) throws IOException {
        System.out.println("== resolveDestination ==");
        Path root = Files.createDirectories(tmp.resolve("approot"));
        Path dest = root.resolve("usum/import"); // not created yet
        Path target = ImportCore.resolveDestination(root, dest, "../evil.cci", false);
        checkEq(root.toRealPath().resolve("usum/import/evil.cci").normalize(),
                target.normalize(), "resolve: sanitised name stays inside destination");
        check(target.startsWith(root.toRealPath()), "resolve: result is inside the private root");
        checkEq("evil.cci", target.getFileName().toString(), "resolve: file name sanitised");

        expectCode(ImportCore.E_DEST_OUTSIDE_APP,
                () -> ImportCore.resolveDestination(root, tmp.resolve("outside"), "x.cci", false),
                "resolve: sibling dir rejected");
        expectCode(ImportCore.E_DEST_OUTSIDE_APP,
                () -> ImportCore.resolveDestination(root, root.resolve("../outside"), "x.cci", false),
                "resolve: .. escape rejected");
        expectCode(ImportCore.E_DEST_OUTSIDE_APP,
                () -> ImportCore.resolveDestination(tmp.resolve("missing-root"), dest, "x.cci", false),
                "resolve: missing root rejected");

        Path fileNotDir = Files.writeString(root.resolve("notadir"), "x");
        expectCode(ImportCore.E_DEST_NOT_DIR,
                () -> ImportCore.resolveDestination(root, fileNotDir, "x.cci", false),
                "resolve: destination that is a file rejected");

        Files.createDirectories(dest);
        Path existing = Files.writeString(dest.resolve("existing.cci"), "old");
        expectCode(ImportCore.E_EXISTS,
                () -> ImportCore.resolveDestination(root, dest, "existing.cci", false),
                "resolve: existing target rejected without overwrite");
        checkEq(existing.toAbsolutePath(), ImportCore.resolveDestination(root, dest, "existing.cci", true),
                "resolve: existing target allowed with overwrite");

        expectCode(ImportCore.E_DEST_OUTSIDE_APP,
                () -> ImportCore.resolveDestination(null, dest, "x.cci", false),
                "resolve: null root rejected");
        expectCode(ImportCore.E_DEST_OUTSIDE_APP,
                () -> ImportCore.resolveDestination(root, null, "x.cci", false),
                "resolve: null destination rejected");
        Path targetDefault = ImportCore.resolveDestination(root, dest, null, false);
        checkEq("usum.cci", targetDefault.getFileName().toString(), "resolve: null display name -> usum.cci");
    }

    private static void testCopyChunked(Path tmp) throws IOException {
        System.out.println("== copyToFile: 5 MiB chunked copy ==");
        Path dir = Files.createDirectories(tmp.resolve("copy1"));
        Path root = Files.createDirectories(tmp.resolve("appcopy"));
        Path src = writeRandom(dir.resolve("src.bin"), 5 * MIB, 42L);
        Path destDir = root.resolve("usum/import");
        Path target = ImportCore.resolveDestination(root, destDir, "big-game.cci", false);

        ProgressRecorder rec = new ProgressRecorder();
        long copied;
        try (CountingInputStream in = new CountingInputStream(Files.newInputStream(src))) {
            copied = ImportCore.copyToFile(in, target, Files.size(src), false, new CancelToken(), rec);
            checkEq(ImportCore.BUFFER_SIZE, in.maxRequest, "copy: largest read request is 64 KiB");
            checkEq(80, in.chunks, "copy: 80 chunk reads for 5 MiB");
            checkEq(Files.size(src), in.bytes, "copy: stream read exactly the file size");
        }
        checkEq(Files.size(src), copied, "copy: return value equals source size");
        check(Files.mismatch(src, target) == -1, "copy: destination bytes identical (Files.mismatch == -1)");
        check(!Files.exists(destDir.resolve("big-game.cci.part")), "copy: no .part file left behind");

        checkEq(5, rec.copied.size(), "copy: 5 progress reports (1..5 MiB, 1 MiB step)");
        checkEq((long) MIB, rec.copied.get(0), "copy: first progress at 1 MiB");
        checkEq(5L * MIB, rec.lastCopied(), "copy: last progress equals copied bytes");
        checkEq(5L * MIB, rec.lastTotal(), "copy: total reported as 5 MiB");
        check(rec.monotonic(), "copy: progress is monotonic");
        boolean totalsOk = true;
        for (Long t : rec.totals) {
            totalsOk &= Long.valueOf(5L * MIB).equals(t);
        }
        check(totalsOk, "copy: every report carries the declared total");
    }

    private static void testProgressStep(Path tmp) throws IOException {
        System.out.println("== copyToFile: progress on a non-multiple size ==");
        Path dir = Files.createDirectories(tmp.resolve("copy2"));
        Path src = writeRandom(dir.resolve("src.bin"), 3 * MIB + 123, 3L);
        Path target = dir.resolve("out.cci");
        ProgressRecorder rec = new ProgressRecorder();
        long copied;
        try (InputStream in = Files.newInputStream(src)) {
            copied = ImportCore.copyToFile(in, target, Files.size(src), false, null, rec);
        }
        checkEq(Files.size(src), copied, "progress: copied size matches");
        check(Files.mismatch(src, target) == -1, "progress: bytes identical");
        checkEq(4, rec.copied.size(), "progress: 3 step reports + 1 final report");
        checkEq(3 * MIB + 123L, rec.lastCopied(), "progress: final report has the exact byte count");
        checkEq(3 * MIB + 123L, rec.lastTotal(), "progress: total matches declared size");
    }

    private static void testUnknownTotal(Path tmp) throws IOException {
        System.out.println("== copyToFile: unknown total (-1) ==");
        Path dir = Files.createDirectories(tmp.resolve("copy3"));
        Path src = writeRandom(dir.resolve("src.bin"), MIB + MIB / 2, 9L);
        Path target = dir.resolve("out.cci");
        ProgressRecorder rec = new ProgressRecorder();
        long copied;
        try (InputStream in = Files.newInputStream(src)) {
            copied = ImportCore.copyToFile(in, target, -1L, false, null, rec);
        }
        checkEq(Files.size(src), copied, "unknown-total: copied size matches");
        check(Files.mismatch(src, target) == -1, "unknown-total: bytes identical");
        boolean allMinusOne = true;
        for (Long t : rec.totals) {
            allMinusOne &= Long.valueOf(-1L).equals(t);
        }
        check(allMinusOne, "unknown-total: every report carries total=-1");
        checkEq(MIB + MIB / 2L, rec.lastCopied(), "unknown-total: final report has the exact byte count");
    }

    private static void testOverwrite(Path tmp) throws IOException {
        System.out.println("== copyToFile: existing target handling ==");
        Path dir = Files.createDirectories(tmp.resolve("overwrite"));
        Path target = Files.writeString(dir.resolve("target.bin"), "OLD-CONTENT");
        Path src = writeRandom(dir.resolve("src.bin"), 4096, 7L);

        expectCode(ImportCore.E_EXISTS, () -> {
            try (InputStream in = Files.newInputStream(src)) {
                ImportCore.copyToFile(in, target, 4096, false, null, null);
            }
        }, "overwrite: existing target rejected when overwrite=false");
        checkEq("OLD-CONTENT", Files.readString(target), "overwrite: existing target left untouched");
        check(!Files.exists(dir.resolve("target.bin.part")), "overwrite: no .part after rejected copy");

        long n;
        try (InputStream in = Files.newInputStream(src)) {
            n = ImportCore.copyToFile(in, target, 4096, true, null, null);
        }
        checkEq(4096L, n, "overwrite: copied size with overwrite=true");
        check(Files.mismatch(src, target) == -1, "overwrite: content replaced");
    }

    private static void testCancel(Path tmp) throws IOException {
        System.out.println("== copyToFile: cancel during copy ==");
        Path dir = Files.createDirectories(tmp.resolve("cancel"));
        Path src = writeRandom(dir.resolve("src.bin"), 5 * MIB, 11L);
        Path target = dir.resolve("out.cci");
        CancelToken token = new CancelToken();
        ProgressRecorder rec = new ProgressRecorder();
        ProgressListener cancelling = new ProgressListener() {
            @Override
            public void onProgress(long copiedBytes, long totalBytes) {
                rec.onProgress(copiedBytes, totalBytes);
                token.cancel();
            }
        };
        expectCode(ImportCore.E_CANCELLED, () -> {
            try (InputStream in = Files.newInputStream(src)) {
                ImportCore.copyToFile(in, target, Files.size(src), false, token, cancelling);
            }
        }, "cancel: copy aborted after first progress callback");
        check(!Files.exists(target), "cancel: destination not created");
        check(!Files.exists(dir.resolve("out.cci.part")), "cancel: .part file removed");
        checkEq(1, rec.copied.size(), "cancel: stopped after the first (1 MiB) report");
        checkEq((long) MIB, rec.lastCopied(), "cancel: cancellation point was 1 MiB");

        // A partial existing target must survive an aborted overwrite.
        Files.writeString(target, "KEEP");
        CancelToken token2 = new CancelToken();
        token2.cancel();
        expectCode(ImportCore.E_CANCELLED, () -> {
            try (InputStream in = Files.newInputStream(src)) {
                ImportCore.copyToFile(in, target, Files.size(src), true, token2, null);
            }
        }, "cancel: pre-cancelled overwrite aborted");
        checkEq("KEEP", Files.readString(target), "cancel: previous target survives an aborted overwrite");
        check(!Files.exists(dir.resolve("out.cci.part")), "cancel: no .part after aborted overwrite");
    }

    private static void testCancelPreCancelled(Path tmp) throws IOException {
        System.out.println("== copyToFile: pre-cancelled token ==");
        Path dir = Files.createDirectories(tmp.resolve("cancel2"));
        Path src = writeRandom(dir.resolve("src.bin"), 1024, 13L);
        Path target = dir.resolve("out.cci");
        CancelToken token = new CancelToken();
        token.cancel();
        expectCode(ImportCore.E_CANCELLED, () -> {
            try (InputStream in = Files.newInputStream(src)) {
                ImportCore.copyToFile(in, target, 1024, false, token, null);
            }
        }, "pre-cancel: abort before any byte is written");
        check(!Files.exists(target), "pre-cancel: destination not created");
    }

    private static void testIoFailure(Path tmp) throws IOException {
        System.out.println("== copyToFile: I/O failure mid-stream ==");
        Path dir = Files.createDirectories(tmp.resolve("iofail"));
        Path target = dir.resolve("out.cci");
        InputStream failing = new InputStream() {
            private int remaining = 100 * 1024;

            @Override
            public int read() {
                throw new UnsupportedOperationException("chunked reads only");
            }

            @Override
            public int read(byte[] b, int off, int len) throws IOException {
                if (remaining <= 0) {
                    throw new IOException("simulated read failure");
                }
                int n = Math.min(len, remaining);
                remaining -= n;
                return n;
            }
        };
        expectCode(ImportCore.E_IO, () -> {
            ImportCore.copyToFile(failing, target, 200 * 1024, false, null, null);
        }, "io-failure: wrapped as E_IO");
        check(!Files.exists(target), "io-failure: destination not created");
        check(!Files.exists(dir.resolve("out.cci.part")), "io-failure: .part file removed");
    }

    private static void testNullListener(Path tmp) throws IOException {
        System.out.println("== copyToFile: null listener / null cancel ==");
        Path dir = Files.createDirectories(tmp.resolve("nulllistener"));
        Path src = writeRandom(dir.resolve("src.bin"), 2 * MIB, 21L);
        Path target = dir.resolve("out.cci");
        long copied;
        try (InputStream in = Files.newInputStream(src)) {
            copied = ImportCore.copyToFile(in, target, 2 * MIB, false, null, null);
        }
        checkEq(2L * MIB, copied, "null-listener: copy succeeds");
        check(Files.mismatch(src, target) == -1, "null-listener: bytes identical");
    }

    private static void testRangeSource(Path tmp) throws IOException {
        System.out.println("== FileChannelRangeSource: positional reads ==");
        Path dir = Files.createDirectories(tmp.resolve("range"));
        Path src = writeRandom(dir.resolve("src.bin"), 3 * MIB + 123, 5L);
        byte[] full = Files.readAllBytes(src);
        long size = full.length;

        try (FileChannelRangeSource source = FileChannelRangeSource.open(src)) {
            checkEq(size, source.size(), "range: size matches file size");

            byte[] head = new byte[1000];
            source.readFully(0, head, 0, 1000);
            check(Arrays.equals(Arrays.copyOfRange(full, 0, 1000), head), "range: read at offset 0");

            byte[] mid = new byte[70_000];
            source.readFully(1_000_000, mid, 0, mid.length);
            check(Arrays.equals(Arrays.copyOfRange(full, 1_000_000, 1_070_000), mid),
                    "range: read crossing the 64 KiB buffer boundary");

            byte[] tail = new byte[123];
            source.readFully(size - 123, tail, 0, 123);
            check(Arrays.equals(Arrays.copyOfRange(full, (int) size - 123, (int) size), tail),
                    "range: read of the last 123 bytes");

            byte[] shifted = new byte[1100];
            source.readFully(500, shifted, 100, 1000);
            check(Arrays.equals(Arrays.copyOfRange(full, 500, 1500),
                    Arrays.copyOfRange(shifted, 100, 1100)), "range: honours dst offset");

            source.readFully(size, new byte[1], 0, 0); // zero-length read at EOF is legal
            check(true, "range: zero-length read at EOF allowed");

            source.close();
            source.close(); // idempotent
            expectCode(ImportCore.E_NO_SOURCE, () -> source.readFully(0, new byte[1], 0, 1),
                    "range: read after close rejected");
        }
    }

    private static void testRangeErrors(Path tmp) throws IOException {
        System.out.println("== FileChannelRangeSource: range validation ==");
        Path dir = Files.createDirectories(tmp.resolve("rangeerr"));
        Path src = writeRandom(dir.resolve("src.bin"), 64, 6L);
        try (FileChannelRangeSource source = FileChannelRangeSource.open(src)) {
            long size = source.size();
            expectCode(ImportCore.E_RANGE, () -> source.readFully(-1, new byte[10], 0, 10),
                    "range: negative position rejected");
            expectCode(ImportCore.E_RANGE, () -> source.readFully(size - 5, new byte[10], 0, 10),
                    "range: read past EOF rejected");
            expectCode(ImportCore.E_RANGE, () -> source.readFully(0, new byte[10], 5, 10),
                    "range: dst offset+length past buffer rejected");
            expectCode(ImportCore.E_RANGE, () -> source.readFully(0, null, 0, 1),
                    "range: null dst rejected");
            expectCode(ImportCore.E_RANGE, () -> source.readFully(size + 1, new byte[1], 0, 0),
                    "range: zero-length read past EOF rejected");
            expectCode(ImportCore.E_RANGE, () -> source.readFully(0, new byte[10], 0, -1),
                    "range: negative length rejected");
        }
    }

    private static void testCopyFromSource(Path tmp) throws IOException {
        System.out.println("== copyFromSource: segmented copy via RangeSource ==");
        Path dir = Files.createDirectories(tmp.resolve("copysource"));
        Path src = writeRandom(dir.resolve("src.bin"), 3 * MIB + 123, 31L);
        Path target = dir.resolve("out.cci");
        ProgressRecorder rec = new ProgressRecorder();
        long copied;
        try (FileChannelRangeSource source = FileChannelRangeSource.open(src)) {
            copied = ImportCore.copyFromSource(source, target, false, new CancelToken(), rec);
        }
        checkEq(Files.size(src), copied, "copyFromSource: return value equals source size");
        check(Files.mismatch(src, target) == -1, "copyFromSource: bytes identical");
        checkEq(Files.size(src), rec.lastCopied(), "copyFromSource: final progress equals size");
        checkEq(Files.size(src), rec.lastTotal(), "copyFromSource: total equals source size");
        check(rec.monotonic(), "copyFromSource: progress is monotonic");
        checkEq(4, rec.copied.size(), "copyFromSource: 3 step reports + final report");

        // Cancellation also works on the range path.
        Path target2 = dir.resolve("out2.cci");
        CancelToken token = new CancelToken();
        ProgressListener cancelling = new ProgressListener() {
            @Override
            public void onProgress(long copiedBytes, long totalBytes) {
                token.cancel();
            }
        };
        try (FileChannelRangeSource source = FileChannelRangeSource.open(src)) {
            expectCode(ImportCore.E_CANCELLED,
                    () -> ImportCore.copyFromSource(source, target2, false, token, cancelling),
                    "copyFromSource: cancelled copy aborted");
        }
        check(!Files.exists(target2), "copyFromSource: cancelled copy leaves no destination");
        check(!Files.exists(dir.resolve("out2.cci.part")), "copyFromSource: cancelled copy leaves no .part");
    }

    private static void testCopyFromSourceUnknownSize(Path tmp) {
        System.out.println("== copyFromSource: unknown source size ==");
        Path target = tmp.resolve("unknown-size.cci");
        RangeSource unknown = new RangeSource() {
            @Override
            public long size() {
                return -1L;
            }

            @Override
            public void readFully(long position, byte[] dst, int offset, int length) {
                throw new UnsupportedOperationException("not readable without a size");
            }

            @Override
            public void close() {
            }
        };
        expectCode(ImportCore.E_RANGE,
                () -> ImportCore.copyFromSource(unknown, target, false, null, null),
                "copyFromSource: size=-1 rejected with E_RANGE");
        expectCode(ImportCore.E_NO_SOURCE,
                () -> ImportCore.copyFromSource(null, target, false, null, null),
                "copyFromSource: null source rejected with E_NO_SOURCE");
        expectCode(ImportCore.E_IO,
                () -> ImportCore.copyToFile(null, target, 0, false, null, null),
                "copyToFile: null stream rejected with E_IO");
    }

    private static void testDeleteTree(Path tmp) throws IOException {
        System.out.println("== deleteTree ==");
        Path tree = tmp.resolve("deltree/a/b");
        Files.createDirectories(tree);
        Files.writeString(tree.resolve("x.txt"), "x");
        Files.writeString(tmp.resolve("deltree/a/y.txt"), "y");
        check(ImportCore.deleteTree(tmp.resolve("deltree")), "deleteTree: returns true on success");
        check(!Files.exists(tmp.resolve("deltree")), "deleteTree: nested tree removed");
        check(ImportCore.deleteTree(tmp.resolve("deltree")), "deleteTree: missing path treated as clean");
        Path single = Files.writeString(tmp.resolve("single.txt"), "s");
        check(ImportCore.deleteTree(single) && !Files.exists(single), "deleteTree: single file removed");
        check(!ImportCore.deleteTree(null), "deleteTree: null returns false");
    }
}
