package pokeworld.usum.core;

import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * TEST BRIDGE — 仅编译进 JVM 单测（android/compile-check.ps1），不随 AAR 发布。
 *
 * <p>把 usum-core 测试目录里 package-private 的合成镜像构造器（{@code RomFsBuilder} /
 * {@code GarcBuilder} / {@code SyntheticCci}）以 public API 暴露给
 * {@code pokeworld.android.usum.UsumImportJobTest}；本类必须放在 {@code pokeworld.usum.core}
 * 包内才能访问它们。不产生任何真实 ROM 数据。
 */
public final class SyntheticCciBridge {

    private SyntheticCciBridge() {
    }

    /** 合成 RomFS 的规格：链式添加目录/文件后生成整份 CCI 字节。 */
    public static final class RomFsSpec {
        private final RomFsBuilder rb = new RomFsBuilder();
        private final Map<String, RomFsBuilder.Dir> dirs = new LinkedHashMap<>();

        private RomFsSpec() {
            dirs.put("", rb.root);
        }

        private static String strip(String path) {
            String s = path;
            while (s.startsWith("/")) {
                s = s.substring(1);
            }
            while (s.endsWith("/")) {
                s = s.substring(0, s.length() - 1);
            }
            return s;
        }

        private RomFsBuilder.Dir dirFor(String path) {
            String clean = strip(path);
            RomFsBuilder.Dir existing = dirs.get(clean);
            if (existing != null) {
                return existing;
            }
            int slash = clean.lastIndexOf('/');
            String parent = slash < 0 ? "" : clean.substring(0, slash);
            String name = slash < 0 ? clean : clean.substring(slash + 1);
            RomFsBuilder.Dir d = dirFor(parent).addDir(name);
            dirs.put(clean, d);
            return d;
        }

        /** 显式建一个（可能是空的）目录。 */
        public RomFsSpec dir(String path) {
            dirFor(path);
            return this;
        }

        /** 添加文件（路径中的父目录自动创建）。 */
        public RomFsSpec file(String path, byte[] data) {
            String s = strip(path);
            int slash = s.lastIndexOf('/');
            String parent = slash < 0 ? "" : s.substring(0, slash);
            String name = slash < 0 ? s : s.substring(slash + 1);
            dirFor(parent).addFile(name, data);
            return this;
        }

        /** 添加 ASCII 文本文件。 */
        public RomFsSpec file(String path, String ascii) {
            return file(path, ascii.getBytes(StandardCharsets.US_ASCII));
        }

        /** 生成默认产品码 / 默认程序 ID / NoCrypto=true 的合成 CCI。 */
        public byte[] cci() {
            return SyntheticCci.build(rb);
        }

        /** 生成指定产品码 / 程序 ID / 明文标志的合成 CCI。 */
        public byte[] cci(String productCode, long programId, boolean noCrypto) {
            return SyntheticCci.build(rb, productCode, programId, noCrypto);
        }
    }

    public static RomFsSpec romfs() {
        return new RomFsSpec();
    }

    /** 用 GarcBuilder 生成一个 CRAG v6 的小 GARC：每个参数是一个 entry 的子文件内容。 */
    public static byte[] garc(byte[]... subs) {
        return GarcBuilder.build(GarcBuilder.entry(subs));
    }

    public static long programId() {
        return SyntheticCci.PROGRAM_ID;
    }

    public static String productCode() {
        return SyntheticCci.PRODUCT_CODE;
    }
}
