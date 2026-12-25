package pokeworld.usum.core;

import java.io.Closeable;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;

/** 以只读 FileChannel 定位读取大文件（CCI）。 */
public final class FileChannelSource implements ByteSource, Closeable {
    private final Path path;
    private final FileChannel channel;
    private final long size;

    public FileChannelSource(Path path) {
        this.path = path;
        try {
            this.channel = FileChannel.open(path, StandardOpenOption.READ);
            this.size = channel.size();
        } catch (IOException e) {
            throw new UsumException("无法打开文件：" + path + "：" + e.getMessage(), e);
        }
    }

    public Path path() {
        return path;
    }

    @Override
    public long size() {
        return size;
    }

    @Override
    public void readFully(long position, byte[] dst, int offset, int length) {
        if (position < 0 || length < 0 || offset < 0 || length > dst.length - offset) {
            throw new UsumException("读取参数无效：偏移 " + position + " 长度 " + length);
        }
        if (position > size || position + length > size) {
            throw new UsumException("读取越界：偏移 " + position + " 长度 " + length + "，文件大小 " + size + "（" + path + "）");
        }
        ByteBuffer bb = ByteBuffer.wrap(dst, offset, length);
        long pos = position;
        try {
            while (bb.hasRemaining()) {
                int n = channel.read(bb, pos);
                if (n < 0) {
                    throw new UsumException("读取意外到达文件末尾：偏移 " + pos + "（" + path + "）");
                }
                pos += n;
            }
        } catch (IOException e) {
            throw new UsumException("读取失败：" + path + "：" + e.getMessage(), e);
        }
    }

    @Override
    public void close() {
        try {
            channel.close();
        } catch (IOException ignored) {
            // 关闭失败无可挽回，不覆盖主流程异常
        }
    }
}
