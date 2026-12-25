package com.pokeworld.importer.core;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;

/**
 * {@link RangeSource} backed by a {@link FileChannel} (positional reads, no
 * whole-file buffering). On Android the plugin wraps the {@code FileChannel}
 * obtained from {@code ParcelFileDescriptor.AutoCloseInputStream} in its own
 * source class; this implementation exists for the JVM tests and for any
 * local-file range reads.
 */
public final class FileChannelRangeSource implements RangeSource {
    private final FileChannel channel;
    private final long size;
    private final boolean closeChannel;
    private volatile boolean closed;

    /**
     * Wraps a channel without taking ownership of it.
     */
    public FileChannelRangeSource(FileChannel channel, long size) {
        this(channel, size, false);
    }

    /**
     * @param closeChannel when true, {@link #close()} also closes the underlying channel
     */
    public FileChannelRangeSource(FileChannel channel, long size, boolean closeChannel) {
        if (channel == null) {
            throw new ImportException(ImportCore.E_NO_SOURCE, "FileChannel 为空");
        }
        if (size < 0) {
            throw new ImportException(ImportCore.E_RANGE, "FileChannelRangeSource 需要已知大小");
        }
        this.channel = channel;
        this.size = size;
        this.closeChannel = closeChannel;
    }

    /** Opens a local file read-only and takes ownership of the channel. */
    public static FileChannelRangeSource open(Path path) throws IOException {
        FileChannel ch = FileChannel.open(path, StandardOpenOption.READ);
        try {
            return new FileChannelRangeSource(ch, ch.size(), true);
        } catch (RuntimeException e) {
            ch.close();
            throw e;
        }
    }

    @Override
    public long size() {
        return size;
    }

    @Override
    public void readFully(long position, byte[] dst, int offset, int length) {
        if (closed) {
            throw new ImportException(ImportCore.E_NO_SOURCE, "range source 已关闭");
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
                            "range 读取提前到达文件结尾: position=" + pos);
                }
                if (n == 0) {
                    continue;
                }
                pos += n;
            }
        } catch (IOException e) {
            throw new ImportException(ImportCore.E_IO, "range 读取失败: " + e.getMessage(), e);
        }
    }

    @Override
    public void close() throws IOException {
        if (closed) {
            return;
        }
        closed = true;
        if (closeChannel) {
            channel.close();
        }
    }
}
