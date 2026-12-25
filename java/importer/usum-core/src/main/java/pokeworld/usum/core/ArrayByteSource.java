package pokeworld.usum.core;

/** 内存字节数组的 ByteSource，用于单测与合成镜像。 */
public final class ArrayByteSource implements ByteSource {
    private final byte[] data;
    private final int base;
    private final int length;

    public ArrayByteSource(byte[] data) {
        this(data, 0, data.length);
    }

    public ArrayByteSource(byte[] data, int offset, int length) {
        if (offset < 0 || length < 0 || offset + length > data.length) {
            throw new UsumException("ArrayByteSource 范围无效：offset=" + offset + " length=" + length + " 数组长度=" + data.length);
        }
        this.data = data;
        this.base = offset;
        this.length = length;
    }

    @Override
    public long size() {
        return length;
    }

    @Override
    public void readFully(long position, byte[] dst, int offset, int len) {
        if (position < 0 || len < 0 || position > length || position + len > length) {
            throw new UsumException("读取越界：偏移 " + position + " 长度 " + len + "，可用字节 " + length);
        }
        System.arraycopy(data, base + (int) position, dst, offset, len);
    }
}
