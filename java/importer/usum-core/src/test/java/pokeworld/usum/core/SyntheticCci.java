package pokeworld.usum.core;

/** 合成完整 CCI（NCSD + NCCH + RomFS），用于端到端单测（不依赖真实 ROM）。 */
final class SyntheticCci {
    private SyntheticCci() {
    }

    static final long NCCH_BASE = 0x4000;
    static final long ROMFS_REL = 0x10000;       // 相对 NCCH 基址
    static final long PROGRAM_ID = 0x00040000001B5000L;
    static final String PRODUCT_CODE = "CTR-P-TST1";

    static byte[] build(RomFsBuilder rb) {
        return build(rb, PRODUCT_CODE, PROGRAM_ID, true);
    }

    static byte[] build(RomFsBuilder rb, String productCode, long programId, boolean noCrypto) {
        byte[] romfs = rb.build();
        long romfsRegion = Bytes.alignUp(romfs.length, 0x200);
        long partitionSize = Bytes.alignUp(ROMFS_REL + romfsRegion, 0x200);
        long imageSize = NCCH_BASE + partitionSize;
        if (imageSize > Integer.MAX_VALUE - 8) {
            throw new IllegalArgumentException("合成镜像过大：" + imageSize);
        }
        byte[] img = new byte[(int) imageSize];

        // NCSD
        System.arraycopy(TestSupport.ascii("NCSD"), 0, img, 0x100, 4);
        Bytes.putU32le(img, 0x104, imageSize / 0x200);
        Bytes.putU32le(img, 0x120, NCCH_BASE / 0x200);
        Bytes.putU32le(img, 0x124, partitionSize / 0x200);

        // NCCH
        int nb = (int) NCCH_BASE;
        System.arraycopy(TestSupport.ascii("NCCH"), 0, img, nb + 0x100, 4);
        Bytes.putU32le(img, nb + 0x104, partitionSize / 0x200);
        Bytes.putU64le(img, nb + 0x118, programId);
        byte[] pc = TestSupport.ascii(productCode);
        if (pc.length > 16) {
            throw new IllegalArgumentException("产品码超过 16 字节：" + productCode);
        }
        System.arraycopy(pc, 0, img, nb + 0x150, pc.length);
        // flags：模仿真实 USUM 的 00 00 00 00 01 03 00 04（cryptoMethod=0；NoCrypto 由 bit 0x04 决定）
        img[nb + 0x188 + 4] = 0x01;
        img[nb + 0x188 + 5] = 0x03;
        img[nb + 0x188 + 7] = (byte) (noCrypto ? 0x04 : 0x00);
        Bytes.putU32le(img, nb + 0x1B0, ROMFS_REL / 0x200);
        Bytes.putU32le(img, nb + 0x1B4, romfsRegion / 0x200);
        Bytes.putU32le(img, nb + 0x1B8, 0);
        Bytes.putU32le(img, nb + 0x1BC, 0);

        System.arraycopy(romfs, 0, img, (int) (NCCH_BASE + ROMFS_REL), romfs.length);
        return img;
    }
}
