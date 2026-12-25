package pokeworld.usum.cli;

import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

import pokeworld.usum.core.EntryNotFoundException;
import pokeworld.usum.core.FormatException;
import pokeworld.usum.core.Garc;
import pokeworld.usum.core.Inventory;
import pokeworld.usum.core.JsonParser;
import pokeworld.usum.core.Manifest;
import pokeworld.usum.core.RomFs;
import pokeworld.usum.core.UsumCci;
import pokeworld.usum.core.UsumException;

/** USUM CCI 导入器 CLI（G1-1）。子命令：inventory / extract / cache / cache-info / version / help。 */
public final class Main {
    private static final String USAGE = String.join("\n",
            "usum-importer " + UsumCci.IMPORTER_VERSION + " — USUM CCI 只读导入器（G1-1）",
            "",
            "用法:",
            "  inventory --cci <path> [--json <out>]",
            "      盘点文件数 / GARC 数 / 产品码 / Title ID / 顶层目录；--json 写出完整 JSON。",
            "  extract --cci <path> --path <romfs 路径> [--entry <n>] [--sub <n>] [--list] [--limit <n>] [--out <file> | --stdout]",
            "      非 GARC 文件：原样写出（--out / --stdout），否则只打印文件信息。",
            "      GARC 容器：无 --entry 时打印摘要；--list 列出条目表；--entry <n> 解出条目（子文件默认 0，",
            "      数据以 0x11 开头则按 LZ11 解压）；解出需要 --out <file> 或 --stdout。",
            "  cache --cci <path> --out <dir> [--sha256]",
            "      写出最小 manifest.json（manifestVersion=1、cacheVersion=1、maps=[]）。",
            "  cache-info --dir <dir>",
            "      读取并校验 <dir>/manifest.json 的版本字段与基本信息。",
            "  version | help",
            "",
            "未给 --cci 时读取环境变量 POKEWORLD_USUM_CCI。",
            "退出码：0 成功；1 运行/格式错误；2 用法错误。");

    private static final PrintStream TEXT_OUT =
            new PrintStream(new FileOutputStream(FileDescriptor.out), true, StandardCharsets.UTF_8);
    private static final PrintStream TEXT_ERR =
            new PrintStream(new FileOutputStream(FileDescriptor.err), true, StandardCharsets.UTF_8);

    private Main() {
    }

    /** 用法错误（退出码 2）。 */
    static final class UsageException extends RuntimeException {
        private static final long serialVersionUID = 1L;

        UsageException(String message) {
            super(message);
        }
    }

    public static void main(String[] args) {
        int code = run(args);
        System.exit(code);
    }

    /** 供测试直接调用（不调用 System.exit）。返回退出码。 */
    public static int run(String[] args) {
        if (args == null || args.length == 0) {
            err("缺少子命令（使用 help 查看用法）");
            print(USAGE);
            return 2;
        }
        String cmd = args[0];
        try {
            switch (cmd) {
                case "help":
                case "--help":
                case "-h":
                    print(USAGE);
                    return 0;
                case "version":
                    print("usum-importer " + UsumCci.IMPORTER_VERSION);
                    return 0;
                case "inventory":
                    return cmdInventory(parseOptions(args, 1));
                case "extract":
                    return cmdExtract(parseOptions(args, 1));
                case "cache":
                    return cmdCache(parseOptions(args, 1));
                case "cache-info":
                    return cmdCacheInfo(parseOptions(args, 1));
                default:
                    err("未知子命令：" + cmd);
                    print(USAGE);
                    return 2;
            }
        } catch (UsageException e) {
            err("用法错误：" + e.getMessage());
            return 2;
        } catch (UsumException e) {
            err("错误：" + e.getMessage());
            return 1;
        } catch (IOException e) {
            err("I/O 错误：" + e.getMessage());
            return 1;
        }
    }

    private static void print(String s) {
        TEXT_OUT.println(s);
    }

    private static void err(String s) {
        TEXT_ERR.println(s);
    }

    private static final Set<String> VALUE_OPTIONS = Set.of("cci", "json", "path", "entry", "sub", "out", "dir", "limit");
    private static final Set<String> FLAG_OPTIONS = Set.of("stdout", "list", "sha256");

    private static final class Options {
        final Map<String, String> values = new HashMap<>();
        final Set<String> flags = new HashSet<>();

        boolean has(String name) {
            return values.containsKey(name);
        }

        String get(String name) {
            return values.get(name);
        }

        boolean flag(String name) {
            return flags.contains(name);
        }

        String require(String name) {
            String v = values.get(name);
            if (v == null || v.isEmpty()) {
                throw new UsageException("缺少必需选项 --" + name);
            }
            return v;
        }

        Integer getInt(String name) {
            String v = values.get(name);
            if (v == null) {
                return null;
            }
            try {
                int n = Integer.parseInt(v);
                if (n < 0) {
                    throw new UsageException("选项 --" + name + " 必须是非负整数，实际为：" + v);
                }
                return n;
            } catch (NumberFormatException e) {
                throw new UsageException("选项 --" + name + " 需要非负整数，实际为：" + v);
            }
        }
    }

    private static Options parseOptions(String[] args, int from) {
        Options o = new Options();
        for (int i = from; i < args.length; i++) {
            String a = args[i];
            if (!a.startsWith("--") || a.length() == 2) {
                throw new UsageException("无法识别的参数：" + a);
            }
            String name = a.substring(2);
            String val = null;
            int eq = name.indexOf('=');
            if (eq >= 0) {
                val = name.substring(eq + 1);
                name = name.substring(0, eq);
            }
            if (FLAG_OPTIONS.contains(name)) {
                if (val != null) {
                    throw new UsageException("开关选项 --" + name + " 不接受参数值");
                }
                o.flags.add(name);
                continue;
            }
            if (!VALUE_OPTIONS.contains(name)) {
                throw new UsageException("未知选项：--" + name);
            }
            if (val == null) {
                if (i + 1 >= args.length || args[i + 1].startsWith("--")) {
                    throw new UsageException("选项 --" + name + " 缺少参数值");
                }
                val = args[++i];
            }
            if (o.values.put(name, val) != null) {
                throw new UsageException("选项 --" + name + " 重复出现");
            }
        }
        return o;
    }

    private static Path requireCci(Options o) {
        String cci = o.get("cci");
        if (cci == null) {
            String env = System.getenv("POKEWORLD_USUM_CCI");
            if (env != null && !env.isBlank()) {
                cci = env;
            }
        }
        if (cci == null || cci.isEmpty()) {
            throw new UsageException("缺少 --cci <path>（或设置环境变量 POKEWORLD_USUM_CCI）");
        }
        return Path.of(cci);
    }

    // ---------------------------------------------------------------- inventory

    private static int cmdInventory(Options o) throws IOException {
        Path cci = requireCci(o);
        try (UsumCci img = UsumCci.open(cci)) {
            Inventory inv = img.inventory();
            print(inv.toSummaryText());
            if (o.has("json")) {
                Path out = Path.of(o.require("json"));
                if (out.getParent() != null) {
                    Files.createDirectories(out.getParent());
                }
                Files.writeString(out, inv.toJson(), StandardCharsets.UTF_8);
                print("已写出 inventory JSON: " + out + "（" + inv.fileCount + " 文件，" + inv.garcCount + " GARC）");
            }
        }
        return 0;
    }

    // ---------------------------------------------------------------- extract

    private static int cmdExtract(Options o) throws IOException {
        Path cci = requireCci(o);
        String path = o.require("path");
        Integer entry = o.getInt("entry");
        Integer sub = o.getInt("sub");
        Integer limit = o.getInt("limit");
        boolean list = o.flag("list");
        boolean toStdout = o.flag("stdout");
        String outFile = o.get("out");
        boolean hasOut = outFile != null;

        if (sub != null && entry == null) {
            throw new UsageException("--sub 必须与 --entry 一起使用");
        }
        if (toStdout && hasOut) {
            throw new UsageException("--stdout 与 --out 不能同时使用");
        }
        if (entry != null && list) {
            throw new UsageException("--entry 与 --list 不能同时使用");
        }
        if (toStdout && list) {
            throw new UsageException("--stdout 与 --list 不能同时使用");
        }
        if (limit != null && !list && entry == null) {
            throw new UsageException("--limit 只能与 --list 一起使用");
        }

        try (UsumCci img = UsumCci.open(cci)) {
            RomFs.FileEntry fe = img.romfs().requireFile(path);
            boolean garc = img.isGarc(fe);

            if (garc) {
                Garc g = img.openGarc(fe);
                if (entry != null) {
                    int s = sub == null ? 0 : sub;
                    Garc.Extraction x = img.extractGarcEntry(fe, entry, s);
                    String note = x.lz11
                            ? "LZ11 解压后 " + x.data.length + " 字节（原始 " + x.rawSize + " 字节）"
                            : "原始 " + x.data.length + " 字节（未压缩）";
                    if (toStdout) {
                        writeBinary(x.data);
                        err("已解出 " + fe.path() + " 条目 " + entry + " 子文件 " + s + "：" + note + " → stdout");
                        return 0;
                    }
                    if (hasOut) {
                        Path out = Path.of(outFile);
                        if (out.getParent() != null) {
                            Files.createDirectories(out.getParent());
                        }
                        Files.write(out, x.data);
                        print("已解出 " + fe.path() + " 条目 " + entry + " 子文件 " + s + "：" + note + " → " + out);
                        return 0;
                    }
                    throw new UsageException("解出 GARC 条目需要 --out <file> 或 --stdout");
                }
                if (list) {
                    printGarcList(g, limit);
                    return 0;
                }
                print(describeFile(fe, true));
                print(describeGarc(g));
                print("提示：--list 查看条目表；--entry <n> [--sub <n>] --out <file>|--stdout 解出条目。");
                return 0;
            }

            // 非 GARC 文件
            if (entry != null) {
                throw new FormatException("文件不是 GARC（CRAG）容器，不能按条目解出：" + fe.path());
            }
            if (list) {
                throw new FormatException("文件不是 GARC（CRAG）容器，不能使用 --list：" + fe.path());
            }
            if (toStdout) {
                OutputStream out = new FileOutputStream(FileDescriptor.out);
                img.romfs().copyTo(fe, out);
                out.flush();
                err("已写出 " + fe.path() + "（" + fe.size() + " 字节）→ stdout");
                return 0;
            }
            if (hasOut) {
                Path out = Path.of(outFile);
                if (out.getParent() != null) {
                    Files.createDirectories(out.getParent());
                }
                try (OutputStream os = Files.newOutputStream(out)) {
                    img.romfs().copyTo(fe, os);
                }
                print("已写出 " + fe.path() + "（" + fe.size() + " 字节）→ " + out);
                return 0;
            }
            print(describeFile(fe, false));
            return 0;
        }
    }

    private static void writeBinary(byte[] data) throws IOException {
        OutputStream out = new FileOutputStream(FileDescriptor.out);
        out.write(data);
        out.flush();
    }

    private static String describeFile(RomFs.FileEntry fe, boolean garc) {
        return "文件: " + fe.path() + "\n"
                + "  大小: " + fe.size() + " 字节\n"
                + "  RomFS 数据偏移: " + fe.offset() + "\n"
                + "  类型: " + (garc ? "GARC (CRAG)" : "非 GARC（原始文件）");
    }

    private static String describeGarc(Garc g) {
        return "GARC: v" + g.version() + "，条目 " + g.entryCount()
                + "（有数据 " + g.nonEmptyEntryCount() + "，含多个子文件的条目 " + g.multiSubFileEntryCount() + "）\n"
                + "  表区: 头 " + g.headerSize() + " + OTAF " + g.otafLength() + " + BTAF " + g.btafLength()
                + "，数据段偏移 " + g.dataOffset() + "，文件大小字段 " + g.declaredFileSize()
                + "，数据段大小 " + g.dataSize() + "，原始子文件字节合计 " + g.totalRawBytes();
    }

    private static void printGarcList(Garc g, Integer limit) {
        print("条目数: " + g.entryCount() + "（有数据 " + g.nonEmptyEntryCount() + "，含多个子文件的条目 "
                + g.multiSubFileEntryCount() + "），GARC v" + g.version() + "，数据段偏移 " + g.dataOffset());
        print("entry\tsub\tstart\tend\traw\tkind\tdecompressed");
        int printed = 0;
        for (Garc.Entry e : g.entries()) {
            if (limit != null && printed >= limit) {
                break;
            }
            if (e.subFiles().isEmpty()) {
                print(e.index() + "\t-\t0\t0\t0\tempty\t0");
            } else {
                for (Garc.SubFile s : e.subFiles()) {
                    int k = g.kind(e.index(), s.index());
                    String kind = k == Garc.KIND_EMPTY ? "empty"
                            : k == Garc.KIND_LZ11 ? "lz11"
                            : k == Garc.KIND_RAW ? "raw" : "other";
                    long dec = g.decompressedSizeHint(e.index(), s.index());
                    print(e.index() + "\t" + s.index() + "\t" + s.start() + "\t" + s.end() + "\t" + s.rawSize()
                            + "\t" + kind + "\t" + dec);
                }
            }
            printed++;
        }
        if (limit != null && printed < g.entryCount()) {
            print("（--limit " + limit + "，其余 " + (g.entryCount() - printed) + " 个条目未列出）");
        }
    }

    // ---------------------------------------------------------------- cache

    private static int cmdCache(Options o) throws IOException {
        Path cci = requireCci(o);
        Path dir = Path.of(o.require("out"));
        try (UsumCci img = UsumCci.open(cci)) {
            Path mf = Manifest.write(img, dir, o.flag("sha256"));
            print("已写出 manifest: " + mf);
            print(Files.readString(mf, StandardCharsets.UTF_8).stripTrailing());
        }
        return 0;
    }

    private static int cmdCacheInfo(Options o) throws IOException {
        Path dir = Path.of(o.require("dir"));
        Path mf = dir.resolve("manifest.json");
        if (!Files.isRegularFile(mf)) {
            throw new UsumException("缺少 manifest.json：" + mf + "（请先执行 cache 重新导入）");
        }
        Object parsed;
        try {
            parsed = JsonParser.parse(Files.readString(mf, StandardCharsets.UTF_8));
        } catch (FormatException e) {
            throw new UsumException("manifest.json 损坏：" + mf + "：" + e.getMessage(), e);
        }
        if (!(parsed instanceof Map)) {
            throw new UsumException("manifest.json 顶层不是 JSON 对象：" + mf);
        }
        @SuppressWarnings("unchecked")
        Map<String, Object> m = (Map<String, Object>) parsed;
        long manifestVersion = requireLong(m, "manifestVersion", mf);
        if (manifestVersion != UsumCci.MANIFEST_VERSION) {
            throw new UsumException("不识别 manifestVersion=" + manifestVersion + "（本导入器支持 "
                    + UsumCci.MANIFEST_VERSION + "）；请删除缓存并重新导入：" + mf);
        }
        long cacheVersion = requireLong(m, "cacheVersion", mf);
        if (cacheVersion != UsumCci.CACHE_VERSION) {
            throw new UsumException("不识别 cacheVersion=" + cacheVersion + "（本导入器支持 "
                    + UsumCci.CACHE_VERSION + "）；请删除缓存并重新导入：" + mf);
        }
        String productCode = requireString(m, "productCode", mf);
        String titleId = requireString(m, "titleId", mf);
        String importerVersion = optString(m, "importerVersion");
        String importedAt = optString(m, "importedAt");
        long sourceSize = -1;
        Object src = m.get("source");
        if (!(src instanceof Map)) {
            throw new UsumException("manifest.json 缺少 source 对象：" + mf);
        }
        Object size = ((Map<?, ?>) src).get("size");
        if (!(size instanceof Number)) {
            throw new UsumException("manifest.json 缺少 source.size：" + mf);
        }
        sourceSize = ((Number) size).longValue();
        int mapCount = -1;
        Object maps = m.get("maps");
        if (maps instanceof java.util.List) {
            mapCount = ((java.util.List<?>) maps).size();
        } else {
            throw new UsumException("manifest.json 缺少 maps 数组：" + mf);
        }
        print("manifest: " + mf);
        print("  manifestVersion: " + manifestVersion + "（支持）");
        print("  cacheVersion: " + cacheVersion + "（支持）");
        print("  importerVersion: " + (importerVersion == null ? "(未写)" : importerVersion));
        print("  productCode: " + productCode);
        print("  titleId: " + titleId);
        print("  source.size: " + sourceSize + " 字节");
        print("  importedAt: " + (importedAt == null ? "(未写)" : importedAt));
        print("  maps: " + mapCount + " 项");
        return 0;
    }

    private static long requireLong(Map<String, Object> m, String key, Path mf) {
        Object v = m.get(key);
        if (!(v instanceof Number)) {
            throw new UsumException("manifest.json 缺少数值字段 \"" + key + "\"：" + mf);
        }
        return ((Number) v).longValue();
    }

    private static String requireString(Map<String, Object> m, String key, Path mf) {
        Object v = m.get(key);
        if (!(v instanceof String)) {
            throw new UsumException("manifest.json 缺少字符串字段 \"" + key + "\"：" + mf);
        }
        return (String) v;
    }

    private static String optString(Map<String, Object> m, String key) {
        Object v = m.get(key);
        return v instanceof String ? (String) v : null;
    }
}
