package pokeworld.usum.core;

/**
 * 随机读取的字节源。所有方法使用绝对偏移（long），越界或 I/O 失败抛出 {@link UsumException}。
 * 导入器从不把整个镜像读入内存；对大容器只按需定位读取。
 */
public interface ByteSource {

    /** 字节总数。 */
    long size();

    /** 从 position 起读取 length 字节到 dst[offset..offset+length)。 */
    void readFully(long position, byte[] dst, int offset, int length);

    default byte[] readFully(long position, int length) {
        byte[] buf = new byte[length];
        readFully(position, buf, 0, length);
        return buf;
    }

    default int readU8(long position) {
        return readFully(position, 1)[0] & 0xFF;
    }

    default int readU16le(long position) {
        return Bytes.u16le(readFully(position, 2), 0);
    }

    default long readU32le(long position) {
        return Bytes.u32le(readFully(position, 4), 0);
    }

    default long readU64le(long position) {
        return Bytes.u64le(readFully(position, 8), 0);
    }
}
