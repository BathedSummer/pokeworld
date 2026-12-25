package com.pokeworld.importer.core;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.FileVisitResult;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.Locale;

/**
 * Pure-Java core of the Android SAF importer: destination-name sanitising,
 * app-private path validation, chunked streaming copy with progress and
 * cancellation, and tree deletion. No Android classes are referenced here so
 * the class can be compiled and exercised on a desktop JVM.
 *
 * <p>Memory use is bounded: copies always go through a single {@link #BUFFER_SIZE}
 * (64 KiB) buffer; sources are never loaded as a whole, which matters because a
 * CCI can be 3.4 GiB or larger.
 *
 * <p>Note for Android: this class uses {@code java.nio.file}, available from
 * API 26 (Android 8.0).
 */
public final class ImportCore {

    /** Size of the copy buffer in bytes (64 KiB). */
    public static final int BUFFER_SIZE = 64 * 1024;

    /** Minimum byte distance between two progress callbacks (1 MiB). */
    public static final long PROGRESS_STEP_BYTES = 1024L * 1024L;

    /** Fallback destination file name when the provider reports nothing usable. */
    public static final String DEFAULT_FILE_NAME = "usum.cci";

    /** Maximum length of the generated destination file name (including extension). */
    public static final int MAX_FILE_NAME_LENGTH = 96;

    // ---- stable error codes (forwarded to Godot) -------------------------------------------

    /** The operation was cancelled by the caller ({@link CancelToken}). */
    public static final String E_CANCELLED = "E_CANCELLED";

    /** Destination directory (or a symlink component) is outside the app-private roots. */
    public static final String E_DEST_OUTSIDE_APP = "E_DEST_OUTSIDE_APP";

    /** Destination path exists but is not a directory. */
    public static final String E_DEST_NOT_DIR = "E_DEST_NOT_DIR";

    /** Target file already exists and overwrite was not requested. */
    public static final String E_EXISTS = "E_EXISTS";

    /** Generic I/O failure while copying. */
    public static final String E_IO = "E_IO";

    /** Range read outside the source bounds, or source size unknown. */
    public static final String E_RANGE = "E_RANGE";

    /** No open source (session closed or not picked). */
    public static final String E_NO_SOURCE = "E_NO_SOURCE";

    /** Picked URI is not a content:// document. */
    public static final String E_PICK_INVALID = "E_PICK_INVALID";

    /** No host Activity available to launch the picker. */
    public static final String E_NO_ACTIVITY = "E_NO_ACTIVITY";

    /** No system document picker activity resolved. */
    public static final String E_NO_PICKER = "E_NO_PICKER";

    private ImportCore() {
    }

    // ---- file name handling -----------------------------------------------------------------

    /**
     * Turns a provider-supplied display name into a safe, flat, {@code .cci}
     * file name: strips every directory component, replaces path separators and
     * characters invalid on common file systems with {@code _}, strips control
     * characters/trailing dots/spaces, hides leading dots, appends {@code .cci}
     * when the extension is missing and caps the length.
     *
     * <p>This is the only place a provider name becomes a local file name; the
     * result never contains a path separator, so it cannot escape the
     * destination directory.
     */
    public static String sanitizeCciFileName(String displayName) {
        if (displayName == null) {
            return DEFAULT_FILE_NAME;
        }
        String name = displayName;
        int slash = Math.max(name.lastIndexOf('/'), name.lastIndexOf('\\'));
        if (slash >= 0) {
            name = name.substring(slash + 1);
        }
        StringBuilder sb = new StringBuilder(name.length());
        for (int i = 0; i < name.length(); i++) {
            char c = name.charAt(i);
            if (c < 0x20 || c == 0x7f || c == '/' || c == '\\' || c == ':' || c == '*'
                    || c == '?' || c == '"' || c == '<' || c == '>' || c == '|') {
                sb.append('_');
            } else {
                sb.append(c);
            }
        }
        name = sb.toString().trim();
        // Trailing dots/spaces are stripped by Android's FUSE layer and are
        // invalid on Windows; drop them so the stored name is what we return.
        while (name.endsWith(".") || name.endsWith(" ")) {
            name = name.substring(0, name.length() - 1);
        }
        if (name.isEmpty() || name.equals(".") || name.equals("..")) {
            return DEFAULT_FILE_NAME;
        }
        if (name.startsWith(".")) {
            name = "usum" + name;
        }
        if (!name.toLowerCase(Locale.ROOT).endsWith(".cci")) {
            name = name + ".cci";
        }
        if (name.length() > MAX_FILE_NAME_LENGTH) {
            String ext = ".cci";
            name = name.substring(0, MAX_FILE_NAME_LENGTH - ext.length()) + ext;
            // Do not leave a trailing dot from a truncated base name.
            name = name.replaceAll("\\.+(\\.cci)$", "$1");
        }
        return name;
    }

    // ---- destination validation -------------------------------------------------------------

    /**
     * Resolves the final file inside {@code destinationDir} after validating:
     * <ul>
     *   <li>{@code appPrivateRoot} exists and is a directory;</li>
     *   <li>{@code destinationDir} (symlinks resolved, including the nearest
     *       existing ancestor) is inside {@code appPrivateRoot};</li>
     *   <li>the sanitised file name stays a direct child of the directory;</li>
     *   <li>unless {@code overwrite}, the target does not already exist.</li>
     * </ul>
     *
     * @return absolute target path (parents may not exist yet; the copy creates them)
     * @throws ImportException with {@link #E_DEST_OUTSIDE_APP}, {@link #E_DEST_NOT_DIR} or {@link #E_EXISTS}
     */
    public static Path resolveDestination(Path appPrivateRoot, Path destinationDir, String displayName,
            boolean overwrite) {
        if (appPrivateRoot == null) {
            throw new ImportException(E_DEST_OUTSIDE_APP, "应用私有根目录为空");
        }
        if (destinationDir == null) {
            throw new ImportException(E_DEST_OUTSIDE_APP, "目标目录为空");
        }
        Path rootAbs = appPrivateRoot.toAbsolutePath().normalize();
        try {
            if (!Files.isDirectory(rootAbs)) {
                throw new ImportException(E_DEST_OUTSIDE_APP, "应用私有根目录不存在: " + rootAbs);
            }
            Path rootReal = rootAbs.toRealPath();
            Path destAbs = destinationDir.toAbsolutePath().normalize();
            Path destReal = realPathOfNearestExisting(destAbs);
            if (!destReal.startsWith(rootReal)) {
                throw new ImportException(E_DEST_OUTSIDE_APP,
                        "目标目录不在应用私有目录内: " + destinationDir);
            }
            if (Files.exists(destReal) && !Files.isDirectory(destReal)) {
                throw new ImportException(E_DEST_NOT_DIR, "目标路径不是目录: " + destReal);
            }
            String safeName = sanitizeCciFileName(displayName);
            Path target = destReal.resolve(safeName).normalize();
            if (!target.startsWith(destReal) || !destReal.equals(target.getParent())) {
                throw new ImportException(E_DEST_OUTSIDE_APP, "非法目标文件名: " + safeName);
            }
            if (!overwrite && Files.exists(target)) {
                throw new ImportException(E_EXISTS, "目标文件已存在: " + target);
            }
            return target;
        } catch (IOException e) {
            throw new ImportException(E_DEST_OUTSIDE_APP, "无法解析目标路径: " + e.getMessage(), e);
        }
    }

    /**
     * Resolves {@code path} to an absolute real path: if the path does not exist
     * yet, the nearest existing ancestor is resolved with {@code toRealPath()}
     * and the remaining (not yet existing) components are appended.
     */
    public static Path realPathOfNearestExisting(Path path) throws IOException {
        Path abs = path.toAbsolutePath().normalize();
        Path cur = abs;
        while (cur != null && !Files.exists(cur)) {
            cur = cur.getParent();
        }
        if (cur == null) {
            throw new IOException("路径没有任何存在的祖先: " + path);
        }
        Path real = cur.toRealPath();
        Path rel = cur.relativize(abs);
        if (rel.toString().isEmpty()) {
            return real;
        }
        return real.resolve(rel);
    }

    // ---- copying ----------------------------------------------------------------------------

    /**
     * Streams {@code in} into {@code destination} through a 64 KiB buffer and
     * returns the number of bytes copied.
     *
     * <p>Writes go to {@code <destination>.part} in the same directory; on
     * success the temp file is atomically renamed over the target (falling back
     * to a non-atomic replace when the file system does not support it). On any
     * failure or cancellation the temp file is removed and the target is left
     * untouched.
     *
     * @param declaredTotal source size in bytes, or {@code -1} if unknown (progress reports -1)
     * @param overwrite     when false, an existing target fails with {@link #E_EXISTS}
     * @param cancel        optional cooperative cancellation token
     * @param listener      optional progress listener; called at most every {@link #PROGRESS_STEP_BYTES}
     *                      and once more with the final byte count when it differs from the last
     *                      step report (the callback therefore always ends on the final count)
     * @throws ImportException with {@link #E_CANCELLED}, {@link #E_EXISTS} or {@link #E_IO}
     */
    public static long copyToFile(InputStream in, Path destination, long declaredTotal, boolean overwrite,
            CancelToken cancel, ProgressListener listener) {
        if (in == null) {
            throw new ImportException(E_IO, "输入流为空");
        }
        if (destination == null) {
            throw new ImportException(E_DEST_OUTSIDE_APP, "目标文件为空");
        }
        Path absDest = destination.toAbsolutePath().normalize();
        Path parent = absDest.getParent();
        if (parent == null) {
            throw new ImportException(E_DEST_OUTSIDE_APP, "目标文件没有父目录: " + destination);
        }
        ChunkFeed feed = new ChunkFeed() {
            @Override
            public int read(byte[] buf, int offset, int length) throws IOException {
                return in.read(buf, offset, length);
            }
        };
        return copyFeed(feed, absDest, parent, declaredTotal, overwrite, cancel, listener);
    }

    /**
     * Copies a {@link RangeSource} into {@code destination} using the same
     * chunked, cancellable pipeline as {@link #copyToFile}. Positional range
     * reads are used (no seek); the source must report a known size.
     */
    public static long copyFromSource(RangeSource source, Path destination, boolean overwrite,
            CancelToken cancel, ProgressListener listener) {
        if (source == null) {
            throw new ImportException(E_NO_SOURCE, "range source 为空");
        }
        final long total = source.size();
        if (total < 0) {
            throw new ImportException(E_RANGE, "range source 大小未知，无法分段复制");
        }
        final long[] position = {0L};
        ChunkFeed feed = new ChunkFeed() {
            @Override
            public int read(byte[] buf, int offset, int length) {
                if (position[0] >= total) {
                    return -1;
                }
                int want = (int) Math.min(length, total - position[0]);
                source.readFully(position[0], buf, offset, want);
                position[0] += want;
                return want;
            }
        };
        if (destination == null) {
            throw new ImportException(E_DEST_OUTSIDE_APP, "目标文件为空");
        }
        Path absDest = destination.toAbsolutePath().normalize();
        Path parent = absDest.getParent();
        if (parent == null) {
            throw new ImportException(E_DEST_OUTSIDE_APP, "目标文件没有父目录: " + destination);
        }
        return copyFeed(feed, absDest, parent, total, overwrite, cancel, listener);
    }

    /** Internal chunk provider; returns -1 at EOF. */
    private interface ChunkFeed {
        int read(byte[] buf, int offset, int length) throws IOException;
    }

    private static long copyFeed(ChunkFeed feed, Path absDest, Path parent, long declaredTotal,
            boolean overwrite, CancelToken cancel, ProgressListener listener) {
        if (!overwrite && Files.exists(absDest)) {
            throw new ImportException(E_EXISTS, "目标文件已存在: " + absDest);
        }
        Path tmp = parent.resolve(absDest.getFileName().toString() + ".part");
        boolean committed = false;
        try {
            Files.createDirectories(parent);
            Files.deleteIfExists(tmp);
            long copied = 0L;
            long lastReported = 0L;
            long reportedTotal = declaredTotal >= 0 ? declaredTotal : -1L;
            try (OutputStream out = Files.newOutputStream(tmp,
                    StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE)) {
                byte[] buf = new byte[BUFFER_SIZE];
                while (true) {
                    if (cancel != null) {
                        cancel.throwIfCancelled();
                    }
                    int n = feed.read(buf, 0, buf.length);
                    if (n < 0) {
                        break;
                    }
                    if (n == 0) {
                        continue;
                    }
                    out.write(buf, 0, n);
                    copied += n;
                    if (listener != null && copied - lastReported >= PROGRESS_STEP_BYTES) {
                        lastReported = copied;
                        listener.onProgress(copied, reportedTotal);
                    }
                }
            }
            if (cancel != null) {
                cancel.throwIfCancelled();
            }
            if (!overwrite && Files.exists(absDest)) {
                throw new ImportException(E_EXISTS, "目标文件已存在: " + absDest);
            }
            try {
                Files.move(tmp, absDest, StandardCopyOption.REPLACE_EXISTING,
                        StandardCopyOption.ATOMIC_MOVE);
            } catch (AtomicMoveNotSupportedException e) {
                Files.move(tmp, absDest, StandardCopyOption.REPLACE_EXISTING);
            }
            committed = true;
            if (listener != null && copied != lastReported) {
                listener.onProgress(copied, reportedTotal);
            }
            return copied;
        } catch (IOException e) {
            throw new ImportException(E_IO, "复制失败: " + e.getMessage(), e);
        } finally {
            if (!committed) {
                try {
                    Files.deleteIfExists(tmp);
                } catch (IOException ignored) {
                    // Best effort: the temp file is left in the app-private destination dir
                    // and is removed by clear_import_staging().
                }
            }
        }
    }

    // ---- cache cleanup ----------------------------------------------------------------------

    /**
     * Recursively deletes a directory tree (files first, then directories).
     * Returns true when the path no longer exists. Missing paths are treated as
     * already clean. Used to make the generated cache (and the optional
     * fallback copy staging dir) deletable from the Godot side.
     */
    public static boolean deleteTree(Path root) {
        if (root == null) {
            return false;
        }
        Path abs = root.toAbsolutePath().normalize();
        if (!Files.exists(abs)) {
            return true;
        }
        if (!Files.isDirectory(abs)) {
            try {
                return Files.deleteIfExists(abs);
            } catch (IOException e) {
                return false;
            }
        }
        final boolean[] ok = {true};
        try {
            Files.walkFileTree(abs, new SimpleFileVisitor<Path>() {
                @Override
                public FileVisitResult visitFile(Path file, BasicFileAttributes attrs) {
                    try {
                        Files.delete(file);
                    } catch (IOException e) {
                        ok[0] = false;
                    }
                    return FileVisitResult.CONTINUE;
                }

                @Override
                public FileVisitResult visitFileFailed(Path file, IOException exc) {
                    ok[0] = false;
                    return FileVisitResult.CONTINUE;
                }

                @Override
                public FileVisitResult postVisitDirectory(Path dir, IOException exc) {
                    if (exc != null) {
                        ok[0] = false;
                    }
                    try {
                        Files.delete(dir);
                    } catch (IOException e) {
                        ok[0] = false;
                    }
                    return FileVisitResult.CONTINUE;
                }
            });
        } catch (IOException e) {
            return false;
        }
        return ok[0] && !Files.exists(abs);
    }
}
