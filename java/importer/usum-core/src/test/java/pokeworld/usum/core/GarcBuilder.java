package pokeworld.usum.core;

import java.util.ArrayList;
import java.util.List;

/** 合成 GARC（CRAG v6）构建器（单测用）：CRAG 头 + OTAF + BTAF + BMIF + 数据段。 */
final class GarcBuilder {
    private GarcBuilder() {
    }

    static final class EntrySpec {
        final List<byte[]> subs = new ArrayList<>();

        EntrySpec sub(byte[] data) {
            subs.add(data);
            return this;
        }
    }

    static EntrySpec entry(byte[]... subs) {
        EntrySpec e = new EntrySpec();
        for (byte[] s : subs) {
            e.sub(s);
        }
        return e;
    }

    static byte[] build(EntrySpec... entries) {
        return build(6, entries);
    }

    static byte[] build(int version, EntrySpec... entries) {
        int count = entries.length;
        int[] mask = new int[count];
        int[] rel = new int[count];
        int btafDataSize = 0;
        for (int i = 0; i < count; i++) {
            int n = entries[i].subs.size();
            if (n > 32) {
                throw new IllegalArgumentException("子文件数超过 32：" + n);
            }
            mask[i] = n == 0 ? 0 : (n == 32 ? -1 : (1 << n) - 1);
            rel[i] = btafDataSize;
            btafDataSize += 4 + 12 * n;
        }
        int headerSize = 0x24;
        int otafLen = 0x0C + 4 * count;
        int btafLen = 0x0C + btafDataSize;
        int bmifLen = 0x0C;
        int dataOffset = headerSize + otafLen + btafLen + bmifLen;

        // 数据段布局（16 字节对齐）
        long[][] ranges = new long[count][];
        long pos = 0;
        for (int i = 0; i < count; i++) {
            EntrySpec e = entries[i];
            ranges[i] = new long[e.subs.size() * 2];
            for (int k = 0; k < e.subs.size(); k++) {
                long start = pos;
                long end = pos + e.subs.get(k).length;
                ranges[i][k * 2] = start;
                ranges[i][k * 2 + 1] = end;
                pos = Bytes.alignUp(end, 16);
            }
        }
        int dataLen = (int) pos;
        int fileSize = dataOffset + dataLen;
        byte[] out = new byte[fileSize];

        // CRAG 头
        System.arraycopy(TestSupport.ascii("CRAG"), 0, out, 0, 4);
        Bytes.putU32le(out, 0x04, headerSize);
        Bytes.putU16le(out, 0x08, 0xFEFF);
        out[0x0A] = (byte) (version >>> 8); // 版本号按大端 16 位存储（真实 GARC：00 06）
        out[0x0B] = (byte) version;
        Bytes.putU32le(out, 0x0C, 4);
        Bytes.putU32le(out, 0x10, dataOffset);
        Bytes.putU32le(out, 0x14, fileSize);
        Bytes.putU32le(out, 0x18, 0x98a80L);
        Bytes.putU32le(out, 0x1C, 0x98a71L);
        Bytes.putU32le(out, 0x20, 0x80L);

        // OTAF
        int otafPos = headerSize;
        System.arraycopy(TestSupport.ascii("OTAF"), 0, out, otafPos, 4);
        Bytes.putU32le(out, otafPos + 4, otafLen);
        Bytes.putU16le(out, otafPos + 8, count);
        Bytes.putU16le(out, otafPos + 10, 0xFFFF);
        for (int i = 0; i < count; i++) {
            Bytes.putU32le(out, otafPos + 0x0C + i * 4, rel[i]);
        }

        // BTAF
        int btafPos = otafPos + otafLen;
        System.arraycopy(TestSupport.ascii("BTAF"), 0, out, btafPos, 4);
        Bytes.putU32le(out, btafPos + 4, btafLen);
        Bytes.putU32le(out, btafPos + 8, count);
        int ep = btafPos + 0x0C;
        for (int i = 0; i < count; i++) {
            Bytes.putU32le(out, ep, mask[i]);
            ep += 4;
            for (int k = 0; k < entries[i].subs.size(); k++) {
                Bytes.putU32le(out, ep, ranges[i][k * 2]);
                Bytes.putU32le(out, ep + 4, ranges[i][k * 2 + 1]);
                Bytes.putU32le(out, ep + 8, entries[i].subs.get(k).length);
                ep += 12;
            }
        }

        // BMIF（占位 12 字节，解析器不读）
        int bmifPos = btafPos + btafLen;
        System.arraycopy(TestSupport.ascii("BMIF"), 0, out, bmifPos, 4);
        Bytes.putU32le(out, bmifPos + 4, bmifLen);
        Bytes.putU32le(out, bmifPos + 8, 0x049e2c80L);

        // 数据
        for (int i = 0; i < count; i++) {
            for (int k = 0; k < entries[i].subs.size(); k++) {
                byte[] data = entries[i].subs.get(k);
                System.arraycopy(data, 0, out, dataOffset + (int) ranges[i][k * 2], data.length);
            }
        }
        return out;
    }
}
