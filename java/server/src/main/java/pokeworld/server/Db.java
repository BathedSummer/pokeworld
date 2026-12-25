package pokeworld.server;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.security.spec.InvalidKeySpecException;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;

/**
 * SQLite 存档层（sqlite-jdbc，单连接 + 方法级同步）。
 * 表：accounts / characters / player_state / party / inventory / flags / battle_sessions。
 * 密码：PBKDF2WithHmacSHA256，16 字节随机盐，120000 轮，32 字节哈希，十六进制存储；不存明文。
 * 所有 SQLException 包装为 IllegalStateException。SQLite 错误信息写入日志。
 */
public final class Db implements AutoCloseable {
    /** 角色摘要。 */
    public record CharacterRow(long id, String name, String mapId) {
    }

    /** player_state 行。 */
    public record StateRow(String mapId, double x, double y, double z, double yaw, long seq, long updatedAt) {
    }

    private static final SecureRandom RANDOM = new SecureRandom();
    private static final char[] HEX = "0123456789abcdef".toCharArray();
    private static final int MAX_ITERATIONS = 10_000_000;

    private final Connection conn;
    private final String path;

    public Db(String path) {
        this.path = path;
        try {
            Path abs = Paths.get(path).toAbsolutePath();
            if (abs.getParent() != null) {
                Files.createDirectories(abs.getParent());
            }
        } catch (IOException e) {
            throw new IllegalStateException("cannot create db directory for " + path, e);
        }
        try {
            Class.forName("org.sqlite.JDBC");
            this.conn = DriverManager.getConnection("jdbc:sqlite:" + path);
            try (Statement st = conn.createStatement()) {
                st.execute("PRAGMA busy_timeout = 5000");
            }
        } catch (ClassNotFoundException e) {
            throw new IllegalStateException("sqlite-jdbc driver not on classpath (expect java/server/libs/sqlite-jdbc-3.46.1.3.jar)", e);
        } catch (SQLException e) {
            throw new IllegalStateException("cannot open sqlite db " + path + ": " + e.getMessage(), e);
        }
    }

    public String path() {
        return path;
    }

    /** 建表（幂等）。 */
    public synchronized void init() {
        String[] ddl = {
            "CREATE TABLE IF NOT EXISTS accounts ("
                + "username TEXT PRIMARY KEY, password_hash TEXT NOT NULL, salt TEXT NOT NULL, "
                + "iterations INTEGER NOT NULL, created_at INTEGER NOT NULL)",
            "CREATE TABLE IF NOT EXISTS characters ("
                + "id INTEGER PRIMARY KEY AUTOINCREMENT, account TEXT NOT NULL, name TEXT NOT NULL, "
                + "map_id TEXT NOT NULL, created_at INTEGER NOT NULL)",
            "CREATE TABLE IF NOT EXISTS player_state ("
                + "character_id INTEGER PRIMARY KEY, map_id TEXT NOT NULL, x REAL NOT NULL, y REAL NOT NULL, "
                + "z REAL NOT NULL, yaw REAL NOT NULL, seq INTEGER NOT NULL, updated_at INTEGER NOT NULL)",
            "CREATE TABLE IF NOT EXISTS party ("
                + "id INTEGER PRIMARY KEY AUTOINCREMENT, character_id INTEGER NOT NULL, slot INTEGER NOT NULL, "
                + "species_id INTEGER NOT NULL, level INTEGER NOT NULL, hp INTEGER NOT NULL, max_hp INTEGER NOT NULL, "
                + "UNIQUE(character_id, slot))",
            "CREATE TABLE IF NOT EXISTS inventory ("
                + "id INTEGER PRIMARY KEY AUTOINCREMENT, character_id INTEGER NOT NULL, item_id TEXT NOT NULL, "
                + "count INTEGER NOT NULL, UNIQUE(character_id, item_id))",
            "CREATE TABLE IF NOT EXISTS flags ("
                + "character_id INTEGER NOT NULL, flag TEXT NOT NULL, value TEXT NOT NULL, "
                + "PRIMARY KEY(character_id, flag))",
            "CREATE TABLE IF NOT EXISTS battle_sessions ("
                + "id TEXT PRIMARY KEY, character_id INTEGER NOT NULL, state TEXT NOT NULL, "
                + "started_at INTEGER NOT NULL, ended_at INTEGER)",
            "CREATE INDEX IF NOT EXISTS idx_characters_account ON characters(account)"
        };
        try (Statement st = conn.createStatement()) {
            for (String sql : ddl) {
                st.executeUpdate(sql);
            }
        } catch (SQLException e) {
            throw new IllegalStateException("db init failed: " + e.getMessage(), e);
        }
    }

    /**
     * 校验或注册账号。
     * 用户名不存在 → 创建账号（PBKDF2 哈希）+ 一个角色（name、默认地图）。
     * 用户名存在 → 校验密码（常量时间比较）；失败返回 null（AUTH_FAILED），成功返回其角色。
     */
    public synchronized CharacterRow authenticateOrRegister(String username, String password, String characterName, String defaultMap) {
        try {
            boolean exists = false;
            String storedHash = null;
            String storedSalt = null;
            int iterations = 0;
            try (PreparedStatement ps = conn.prepareStatement("SELECT password_hash, salt, iterations FROM accounts WHERE username = ?")) {
                ps.setString(1, username);
                try (ResultSet rs = ps.executeQuery()) {
                    if (rs.next()) {
                        exists = true;
                        storedHash = rs.getString(1);
                        storedSalt = rs.getString(2);
                        iterations = rs.getInt(3);
                    }
                }
            }
            if (exists) {
                byte[] expected;
                byte[] salt;
                try {
                    expected = fromHex(storedHash);
                    salt = fromHex(storedSalt);
                } catch (IllegalArgumentException e) {
                    return null;
                }
                if (expected == null || salt == null || expected.length == 0 || iterations < 1 || iterations > MAX_ITERATIONS) {
                    return null;
                }
                byte[] actual = pbkdf2(password.toCharArray(), salt, iterations, expected.length);
                if (!MessageDigest.isEqual(expected, actual)) {
                    return null;
                }
                CharacterRow existing = findCharacter(username);
                if (existing != null) {
                    return existing;
                }
                return createCharacter(username, characterName, defaultMap, System.currentTimeMillis());
            }

            // 新账号
            byte[] salt = new byte[ServerConfig.PBKDF2_SALT_BYTES];
            RANDOM.nextBytes(salt);
            byte[] hash = pbkdf2(password.toCharArray(), salt, ServerConfig.PBKDF2_ITERATIONS, ServerConfig.PBKDF2_HASH_BYTES);
            long now = System.currentTimeMillis();
            boolean prevAuto = conn.getAutoCommit();
            conn.setAutoCommit(false);
            try {
                try (PreparedStatement ps = conn.prepareStatement(
                        "INSERT INTO accounts(username, password_hash, salt, iterations, created_at) VALUES(?,?,?,?,?)")) {
                    ps.setString(1, username);
                    ps.setString(2, toHex(hash));
                    ps.setString(3, toHex(salt));
                    ps.setInt(4, ServerConfig.PBKDF2_ITERATIONS);
                    ps.setLong(5, now);
                    ps.executeUpdate();
                }
                CharacterRow c = createCharacter(username, characterName, defaultMap, now);
                conn.commit();
                return c;
            } catch (SQLException e) {
                conn.rollback();
                throw e;
            } finally {
                conn.setAutoCommit(prevAuto);
            }
        } catch (SQLException e) {
            throw new IllegalStateException("db authenticate failed: " + e.getMessage(), e);
        }
    }

    public synchronized CharacterRow loadCharacter(long characterId) {
        try (PreparedStatement ps = conn.prepareStatement("SELECT id, name, map_id FROM characters WHERE id = ?")) {
            ps.setLong(1, characterId);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    return null;
                }
                return new CharacterRow(rs.getLong(1), rs.getString(2), rs.getString(3));
            }
        } catch (SQLException e) {
            throw new IllegalStateException("db loadCharacter failed: " + e.getMessage(), e);
        }
    }

    /** 读取角色存档位置；不存在返回 null。 */
    public synchronized StateRow loadState(long characterId) {
        try (PreparedStatement ps = conn.prepareStatement(
                "SELECT map_id, x, y, z, yaw, seq, updated_at FROM player_state WHERE character_id = ?")) {
            ps.setLong(1, characterId);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    return null;
                }
                return new StateRow(rs.getString(1), rs.getDouble(2), rs.getDouble(3), rs.getDouble(4),
                        rs.getDouble(5), rs.getLong(6), rs.getLong(7));
            }
        } catch (SQLException e) {
            throw new IllegalStateException("db loadState failed: " + e.getMessage(), e);
        }
    }

    /** 写入/更新 player_state，并同步 characters.map_id（当前所在地图）。 */
    public synchronized void saveState(long characterId, String mapId, double x, double y, double z, double yaw, long seq, long now) {
        boolean prevAuto = true;
        boolean autoKnown = false;
        try {
            prevAuto = conn.getAutoCommit();
            autoKnown = true;
            conn.setAutoCommit(false);
            try (PreparedStatement ps = conn.prepareStatement(
                    "INSERT INTO player_state(character_id, map_id, x, y, z, yaw, seq, updated_at) VALUES(?,?,?,?,?,?,?,?) "
                        + "ON CONFLICT(character_id) DO UPDATE SET map_id = excluded.map_id, x = excluded.x, y = excluded.y, "
                        + "z = excluded.z, yaw = excluded.yaw, seq = excluded.seq, updated_at = excluded.updated_at")) {
                ps.setLong(1, characterId);
                ps.setString(2, mapId);
                ps.setDouble(3, x);
                ps.setDouble(4, y);
                ps.setDouble(5, z);
                ps.setDouble(6, yaw);
                ps.setLong(7, seq);
                ps.setLong(8, now);
                ps.executeUpdate();
            }
            try (PreparedStatement ps = conn.prepareStatement("UPDATE characters SET map_id = ? WHERE id = ?")) {
                ps.setString(1, mapId);
                ps.setLong(2, characterId);
                ps.executeUpdate();
            }
            conn.commit();
        } catch (SQLException e) {
            try {
                conn.rollback();
            } catch (SQLException ignored) {
                // 回滚失败时保留原始异常
            }
            throw new IllegalStateException("db saveState failed: " + e.getMessage(), e);
        } finally {
            if (autoKnown) {
                try {
                    conn.setAutoCommit(prevAuto);
                } catch (SQLException ignored) {
                    // 连接已坏时由后续调用报错
                }
            }
        }
    }

    @Override
    public synchronized void close() {
        try {
            conn.close();
        } catch (SQLException ignored) {
            // 关闭失败不抛出
        }
    }

    // ---- internals --------------------------------------------------------

    private CharacterRow findCharacter(String account) throws SQLException {
        try (PreparedStatement ps = conn.prepareStatement("SELECT id, name, map_id FROM characters WHERE account = ? ORDER BY id LIMIT 1")) {
            ps.setString(1, account);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    return null;
                }
                return new CharacterRow(rs.getLong(1), rs.getString(2), rs.getString(3));
            }
        }
    }

    private CharacterRow createCharacter(String account, String name, String mapId, long now) throws SQLException {
        try (PreparedStatement ps = conn.prepareStatement("INSERT INTO characters(account, name, map_id, created_at) VALUES(?,?,?,?)")) {
            ps.setString(1, account);
            ps.setString(2, name);
            ps.setString(3, mapId);
            ps.setLong(4, now);
            ps.executeUpdate();
        }
        try (Statement st = conn.createStatement(); ResultSet rs = st.executeQuery("SELECT last_insert_rowid()")) {
            rs.next();
            return new CharacterRow(rs.getLong(1), name, mapId);
        }
    }

    /** PBKDF2WithHmacSHA256。 */
    public static byte[] pbkdf2(char[] password, byte[] salt, int iterations, int hashBytes) {
        PBEKeySpec spec = new PBEKeySpec(password, salt, iterations, hashBytes * 8);
        try {
            return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded();
        } catch (NoSuchAlgorithmException | InvalidKeySpecException e) {
            throw new IllegalStateException("PBKDF2WithHmacSHA256 unavailable", e);
        } finally {
            spec.clearPassword();
        }
    }

    public static String toHex(byte[] bytes) {
        char[] out = new char[bytes.length * 2];
        for (int i = 0; i < bytes.length; i++) {
            int v = bytes[i] & 0xFF;
            out[i * 2] = HEX[v >>> 4];
            out[i * 2 + 1] = HEX[v & 0x0F];
        }
        return new String(out);
    }

    public static byte[] fromHex(String hex) {
        if (hex == null || (hex.length() % 2) != 0) {
            throw new IllegalArgumentException("bad hex");
        }
        byte[] out = new byte[hex.length() / 2];
        for (int i = 0; i < out.length; i++) {
            int hi = Character.digit(hex.charAt(i * 2), 16);
            int lo = Character.digit(hex.charAt(i * 2 + 1), 16);
            if (hi < 0 || lo < 0) {
                throw new IllegalArgumentException("bad hex");
            }
            out[i] = (byte) ((hi << 4) | lo);
        }
        return out;
    }
}
