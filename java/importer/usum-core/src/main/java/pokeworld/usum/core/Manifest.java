package pokeworld.usum.core;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.OffsetDateTime;
import java.time.format.DateTimeFormatter;
import java.time.temporal.ChronoUnit;

/**
 * 最小 manifest.json 的生成与写出（字段按 ADR-003，manifestVersion=1、cacheVersion=1）。
 * maps 在 G1-1 阶段为空数组（地图导入在后续阶段填充）。
 */
public final class Manifest {
    private Manifest() {
    }

    /** 当前时间的 ISO-8601（带本地时区偏移，精确到秒），例如 "2026-12-25T23:10:00+08:00"。 */
    public static String nowIso() {
        return OffsetDateTime.now().truncatedTo(ChronoUnit.SECONDS).format(DateTimeFormatter.ISO_OFFSET_DATE_TIME);
    }

    /** 构建 manifest JSON 文本（不写盘）。sha256 为 null 时不写 sha256 字段。 */
    public static String toJson(UsumCci cci, String sha256, String importedAt) {
        Json.Writer w = Json.writer();
        w.beginObject();
        w.name("manifestVersion").value(UsumCci.MANIFEST_VERSION);
        w.name("importerVersion").value(UsumCci.IMPORTER_VERSION);
        w.name("cacheVersion").value(UsumCci.CACHE_VERSION);
        w.name("productCode").value(cci.ncch().productCode());
        w.name("titleId").value(cci.ncch().titleId());
        w.name("source").beginObject();
        w.name("size").value(cci.size());
        if (sha256 != null) {
            w.name("sha256").value(sha256);
        }
        w.endObject();
        w.name("importedAt").value(importedAt);
        w.name("maps").beginArray();
        w.endArray();
        w.endObject();
        return w.finish();
    }

    /**
     * 写出 manifest.json 到 outDir（目录不存在则创建）。若已有 manifest.json 且版本不兼容会被覆盖
     * （ADR-003：不识别版本时重建缓存）。返回写出的 manifest 路径。
     */
    public static Path write(UsumCci cci, Path outDir, boolean withSha256) throws IOException {
        if (Files.exists(outDir) && !Files.isDirectory(outDir)) {
            throw new IOException("缓存输出路径已存在且不是目录：" + outDir);
        }
        Files.createDirectories(outDir);
        String sha = withSha256 ? sha256(cci.path()) : null;
        String json = toJson(cci, sha, nowIso());
        Path target = outDir.resolve("manifest.json");
        Path tmp = outDir.resolve("manifest.json.tmp");
        Files.writeString(tmp, json, StandardCharsets.UTF_8);
        try {
            Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException atomicUnsupported) {
            Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING);
        }
        return target;
    }

    /** 流式计算文件 SHA-256（1 MiB 缓冲）。 */
    public static String sha256(Path file) throws IOException {
        MessageDigest md;
        try {
            md = MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException e) {
            throw new IOException("当前 JDK 不支持 SHA-256", e);
        }
        try (InputStream in = Files.newInputStream(file)) {
            byte[] buf = new byte[1 << 20];
            int n;
            while ((n = in.read(buf)) > 0) {
                md.update(buf, 0, n);
            }
        }
        return Bytes.hex(md.digest());
    }
}
