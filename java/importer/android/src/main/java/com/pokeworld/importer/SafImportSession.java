package com.pokeworld.importer;

import android.content.ContentResolver;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;

import com.pokeworld.importer.core.ImportCore;
import com.pokeworld.importer.core.ImportException;
import com.pokeworld.importer.core.RangeSource;

import java.io.FileInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;

/**
 * Holds an open SAF document as a seekable, read-only file descriptor and
 * exposes it as a {@link RangeSource} (positional reads / segmented reads).
 *
 * <p>The CCI is <b>not</b> copied anywhere by this class: it keeps only the
 * {@code ParcelFileDescriptor} and its {@code FileChannel}. The caller is
 * responsible for holding the persisted URI permission
 * ({@code takePersistableUriPermission}) so the descriptor can be reopened
 * after the process restarts.
 *
 * <p>Only {@code content://} URIs are accepted. Providers that return a
 * non-seekable descriptor (for example pipes) will fail range reads with
 * {@link ImportCore#E_IO}; local/cloud document providers backed by a file
 * descriptor are seekable.
 */
public final class SafImportSession implements RangeSource {

    private final Uri uri;
    private final String displayName;
    private final ParcelFileDescriptor pfd;
    private final FileInputStream inputStream;
    private final FileChannel channel;
    private final long size;
    private volatile boolean closed;

    private SafImportSession(Uri uri, String displayName, ParcelFileDescriptor pfd,
            FileInputStream inputStream, FileChannel channel, long size) {
        this.uri = uri;
        this.displayName = displayName;
        this.pfd = pfd;
        this.inputStream = inputStream;
        this.channel = channel;
        this.size = size;
    }

    /**
     * Opens the document read-only.
     *
     * <p>Size resolution order: {@code ParcelFileDescriptor.getStatSize()}, then
     * the provider's {@code OpenableColumns.SIZE}. {@code -1} means unknown (the
     * range-read API cannot be used; only the streaming fallback can copy it).
     *
     * @throws ImportException with {@link ImportCore#E_PICK_INVALID} for a non-content
     *         URI, or {@link ImportCore#E_IO} when the descriptor cannot be opened
     */
    public static SafImportSession open(Context context, Uri uri) {
        if (context == null) {
            throw new ImportException(ImportCore.E_NO_SOURCE, "Context 为空");
        }
        if (uri == null) {
            throw new ImportException(ImportCore.E_PICK_INVALID, "未选择文件");
        }
        if (!ContentResolver.SCHEME_CONTENT.equals(uri.getScheme())) {
            throw new ImportException(ImportCore.E_PICK_INVALID,
                    "仅支持 content:// 文档 URI: " + uri);
        }
        ContentResolver resolver = context.getContentResolver();
        DocMeta meta = queryMeta(resolver, uri);
        String name = meta.name;
        if (name == null || name.trim().isEmpty()) {
            String seg = uri.getLastPathSegment();
            name = (seg == null || seg.isEmpty()) ? ImportCore.DEFAULT_FILE_NAME : seg;
        }

        ParcelFileDescriptor pfd = null;
        FileInputStream in = null;
        try {
            pfd = resolver.openFileDescriptor(uri, "r");
            if (pfd == null) {
                throw new ImportException(ImportCore.E_IO,
                        "无法打开文档（openFileDescriptor 返回 null）: " + uri);
            }
            in = new ParcelFileDescriptor.AutoCloseInputStream(pfd);
            FileChannel ch = in.getChannel();

            long size = -1L;
            try {
                size = pfd.getStatSize();
            } catch (RuntimeException ignored) {
                // Some providers do not support stat; fall through to the query size.
            }
            if (size < 0 && meta.size >= 0) {
                size = meta.size;
            }
            return new SafImportSession(uri, name, pfd, in, ch, size);
        } catch (IOException | SecurityException e) {
            closeQuietly(in, pfd);
            throw new ImportException(ImportCore.E_IO, "无法打开文档: " + e.getMessage(), e);
        } catch (RuntimeException e) {
            closeQuietly(in, pfd);
            throw e;
        }
    }

    private static void closeQuietly(FileInputStream in, ParcelFileDescriptor pfd) {
        if (in != null) {
            try {
                in.close();
            } catch (IOException ignored) {
                // pfd is owned by the AutoCloseInputStream and closed with it.
                // If in == null, close pfd below.
            }
        } else if (pfd != null) {
            try {
                pfd.close();
            } catch (IOException ignored) {
                // Nothing else to do.
            }
        }
    }

    private static final class DocMeta {
        String name;
        long size = -1L;
    }

    private static DocMeta queryMeta(ContentResolver resolver, Uri uri) {
        DocMeta meta = new DocMeta();
        try (Cursor cursor = resolver.query(uri,
                new String[] {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                    meta.name = cursor.getString(nameIdx);
                }
                int sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE);
                if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                    meta.size = cursor.getLong(sizeIdx);
                }
            }
        } catch (RuntimeException ignored) {
            // Providers may reject the projection; fall back to defaults.
        }
        return meta;
    }

    /** Provider-supplied display name (unsanitised; use {@link ImportCore#sanitizeCciFileName} for paths). */
    public String displayName() {
        return displayName;
    }

    public Uri uri() {
        return uri;
    }

    public boolean isClosed() {
        return closed;
    }

    @Override
    public long size() {
        return size;
    }

    @Override
    public void readFully(long position, byte[] dst, int offset, int length) {
        if (closed) {
            throw new ImportException(ImportCore.E_NO_SOURCE, "SAF 源已关闭");
        }
        if (size < 0) {
            throw new ImportException(ImportCore.E_RANGE, "提供方未报告文件大小，无法分段读取");
        }
        if (dst == null || offset < 0 || length < 0 || offset + length > dst.length) {
            throw new ImportException(ImportCore.E_RANGE, "非法的目标缓冲区范围");
        }
        if (position < 0 || length > size - position) {
            throw new ImportException(ImportCore.E_RANGE,
                    "读取范围越界: position=" + position + " length=" + length + " size=" + size);
        }
        if (length == 0) {
            return;
        }
        ByteBuffer buf = ByteBuffer.wrap(dst, offset, length);
        long pos = position;
        try {
            while (buf.hasRemaining()) {
                int n = channel.read(buf, pos);
                if (n < 0) {
                    throw new ImportException(ImportCore.E_IO,
                            "分段读取提前到达文件结尾: position=" + pos);
                }
                if (n == 0) {
                    continue;
                }
                pos += n;
            }
        } catch (IOException e) {
            throw new ImportException(ImportCore.E_IO, "分段读取失败: " + e.getMessage(), e);
        }
    }

    @Override
    public void close() throws IOException {
        if (closed) {
            return;
        }
        closed = true;
        // AutoCloseInputStream closes the underlying ParcelFileDescriptor.
        inputStream.close();
    }
}
