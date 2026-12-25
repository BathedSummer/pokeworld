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
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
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

    /** party 行（species_id 列是 INTEGER 亲和性，实际存小写物种 id 文本）。 */
    public record PartyRow(int slot, String speciesId, int level, int hp, int maxHp) {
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
            "CREATE TABLE IF NOT EXISTS battle_log ("
                + "battle_id TEXT NOT NULL, seq INTEGER NOT NULL, at INTEGER NOT NULL, event TEXT NOT NULL, "
                + "PRIMARY KEY(battle_id, seq))",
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

    // ---- party / inventory / battle (G3) ----------------------------------

    /** 角色队伍，按 slot 升序。 */
    public synchronized List<PartyRow> listParty(long characterId) {
        List<PartyRow> out = new ArrayList<>();
        try (PreparedStatement ps = conn.prepareStatement(
                "SELECT slot, species_id, level, hp, max_hp FROM party WHERE character_id = ? ORDER BY slot")) {
            ps.setLong(1, characterId);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    out.add(new PartyRow(rs.getInt(1), rs.getString(2), rs.getInt(3), rs.getInt(4), rs.getInt(5)));
                }
            }
            return out;
        } catch (SQLException e) {
            throw new IllegalStateException("db listParty failed: " + e.getMessage(), e);
        }
    }

    /** 队伍槽 0（首发）；不存在返回 null。 */
    public synchronized PartyRow partySlot0(long characterId) {
        try (PreparedStatement ps = conn.prepareStatement(
                "SELECT slot, species_id, level, hp, max_hp FROM party WHERE character_id = ? AND slot = 0")) {
            ps.setLong(1, characterId);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    return null;
                }
                return new PartyRow(rs.getInt(1), rs.getString(2), rs.getInt(3), rs.getInt(4), rs.getInt(5));
            }
        } catch (SQLException e) {
            throw new IllegalStateException("db partySlot0 failed: " + e.getMessage(), e);
        }
    }

    public synchronized int partyCount(long characterId) {
        try (PreparedStatement ps = conn.prepareStatement("SELECT COUNT(*) FROM party WHERE character_id = ?")) {
            ps.setLong(1, characterId);
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                return rs.getInt(1);
            }
        } catch (SQLException e) {
            throw new IllegalStateException("db partyCount failed: " + e.getMessage(), e);
        }
    }

    /**
     * 把一只宝可梦放进队伍第一个空槽（0..5）；队伍已满 6 只时返回 false。
     */
    public synchronized boolean addPartyMember(long characterId, String speciesId, int level, int hp, int maxHp) {
        List<PartyRow> party = listParty(characterId);
        if (party.size() >= ServerConfig.PARTY_MAX) {
            return false;
        }
        boolean[] used = new boolean[ServerConfig.PARTY_MAX];
        for (PartyRow r : party) {
            if (r.slot() >= 0 && r.slot() < ServerConfig.PARTY_MAX) {
                used[r.slot()] = true;
            }
        }
        int slot = -1;
        for (int i = 0; i < ServerConfig.PARTY_MAX; i++) {
            if (!used[i]) {
                slot = i;
                break;
            }
        }
        if (slot < 0) {
            return false;
        }
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO party(character_id, slot, species_id, level, hp, max_hp) VALUES(?,?,?,?,?,?)")) {
            ps.setLong(1, characterId);
            ps.setInt(2, slot);
            ps.setString(3, speciesId);
            ps.setInt(4, level);
            ps.setInt(5, hp);
            ps.setInt(6, maxHp);
            ps.executeUpdate();
            return true;
        } catch (SQLException e) {
            throw new IllegalStateException("db addPartyMember failed: " + e.getMessage(), e);
        }
    }

    /** 开战前把槽 0 回满（hp = max_hp）。 */
    public synchronized void healPartySlot0(long characterId) {
        try (PreparedStatement ps = conn.prepareStatement(
                "UPDATE party SET hp = max_hp WHERE character_id = ? AND slot = 0")) {
            ps.setLong(1, characterId);
            ps.executeUpdate();
        } catch (SQLException e) {
            throw new IllegalStateException("db healPartySlot0 failed: " + e.getMessage(), e);
        }
    }

    /** 战斗结束后写回槽 0 的 hp（允许 0）。 */
    public synchronized void updatePartySlot0Hp(long characterId, int hp) {
        try (PreparedStatement ps = conn.prepareStatement(
                "UPDATE party SET hp = ? WHERE character_id = ? AND slot = 0")) {
            ps.setInt(1, hp);
            ps.setLong(2, characterId);
            ps.executeUpdate();
        } catch (SQLException e) {
            throw new IllegalStateException("db updatePartySlot0Hp failed: " + e.getMessage(), e);
        }
    }

    /** 背包里 4 种球的数量（按 BALL_IDS 顺序，仅包含 count > 0 的条目）。 */
    public synchronized Map<String, Integer> ballCounts(long characterId) {
        Map<String, Integer> found = new HashMap<>();
        try (PreparedStatement ps = conn.prepareStatement(
                "SELECT item_id, count FROM inventory WHERE character_id = ?")) {
            ps.setLong(1, characterId);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    found.put(rs.getString(1), rs.getInt(2));
                }
            }
        } catch (SQLException e) {
            throw new IllegalStateException("db ballCounts failed: " + e.getMessage(), e);
        }
        LinkedHashMap<String, Integer> out = new LinkedHashMap<>();
        for (String id : ServerConfig.BALL_IDS) {
            Integer n = found.get(id);
            if (n != null && n > 0) {
                out.put(id, n);
            }
        }
        return out;
    }

    public synchronized int ballCount(long characterId, String itemId) {
        try (PreparedStatement ps = conn.prepareStatement(
                "SELECT count FROM inventory WHERE character_id = ? AND item_id = ?")) {
            ps.setLong(1, characterId);
            ps.setString(2, itemId);
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? rs.getInt(1) : 0;
            }
        } catch (SQLException e) {
            throw new IllegalStateException("db ballCount failed: " + e.getMessage(), e);
        }
    }

    /** 首次登录发放：背包里没有任何球行时插入 pokeball × count；已有任意球行则不动。 */
    public synchronized void ensureStarterBalls(long characterId, int count) {
        try {
            try (PreparedStatement ps = conn.prepareStatement(
                    "SELECT COUNT(*) FROM inventory WHERE character_id = ? AND item_id IN (?,?,?,?)")) {
                ps.setLong(1, characterId);
                ps.setString(2, ServerConfig.BALL_IDS.get(0));
                ps.setString(3, ServerConfig.BALL_IDS.get(1));
                ps.setString(4, ServerConfig.BALL_IDS.get(2));
                ps.setString(5, ServerConfig.BALL_IDS.get(3));
                try (ResultSet rs = ps.executeQuery()) {
                    rs.next();
                    if (rs.getInt(1) > 0) {
                        return;
                    }
                }
            }
            try (PreparedStatement ps = conn.prepareStatement(
                    "INSERT OR IGNORE INTO inventory(character_id, item_id, count) VALUES(?,?,?)")) {
                ps.setLong(1, characterId);
                ps.setString(2, "pokeball");
                ps.setInt(3, count);
                ps.executeUpdate();
            }
        } catch (SQLException e) {
            throw new IllegalStateException("db ensureStarterBalls failed: " + e.getMessage(), e);
        }
    }

    /** 扣 1 个球（最低 0；保留数量为 0 的行，避免下次登录被当成「无球」重新发放）。 */
    public synchronized boolean consumeBall(long characterId, String itemId) {
        try (PreparedStatement ps = conn.prepareStatement(
                "UPDATE inventory SET count = count - 1 WHERE character_id = ? AND item_id = ? AND count > 0")) {
            ps.setLong(1, characterId);
            ps.setString(2, itemId);
            return ps.executeUpdate() > 0;
        } catch (SQLException e) {
            throw new IllegalStateException("db consumeBall failed: " + e.getMessage(), e);
        }
    }

    public synchronized void insertBattleSession(String id, long characterId, String state, long startedAt) {
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO battle_sessions(id, character_id, state, started_at, ended_at) VALUES(?,?,?,?,NULL)")) {
            ps.setString(1, id);
            ps.setLong(2, characterId);
            ps.setString(3, state);
            ps.setLong(4, startedAt);
            ps.executeUpdate();
        } catch (SQLException e) {
            throw new IllegalStateException("db insertBattleSession failed: " + e.getMessage(), e);
        }
    }

    public synchronized void updateBattleSessionState(String id, String state) {
        try (PreparedStatement ps = conn.prepareStatement("UPDATE battle_sessions SET state = ? WHERE id = ?")) {
            ps.setString(1, state);
            ps.setString(2, id);
            ps.executeUpdate();
        } catch (SQLException e) {
            throw new IllegalStateException("db updateBattleSessionState failed: " + e.getMessage(), e);
        }
    }

    public synchronized void endBattleSession(String id, String state, long endedAt) {
        try (PreparedStatement ps = conn.prepareStatement(
                "UPDATE battle_sessions SET state = ?, ended_at = ? WHERE id = ?")) {
            ps.setString(1, state);
            ps.setLong(2, endedAt);
            ps.setString(3, id);
            ps.executeUpdate();
        } catch (SQLException e) {
            throw new IllegalStateException("db endBattleSession failed: " + e.getMessage(), e);
        }
    }

    public synchronized void insertBattleLog(String battleId, long seq, long at, String event) {
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT OR REPLACE INTO battle_log(battle_id, seq, at, event) VALUES(?,?,?,?)")) {
            ps.setString(1, battleId);
            ps.setLong(2, seq);
            ps.setLong(3, at);
            ps.setString(4, event);
            ps.executeUpdate();
        } catch (SQLException e) {
            throw new IllegalStateException("db insertBattleLog failed: " + e.getMessage(), e);
        }
    }

    /** 启动时放弃遗留的未结束战斗：把 ended_at IS NULL 的行标成 now。返回受影响行数。 */
    public synchronized int abandonOpenBattles(long now) {
        try (PreparedStatement ps = conn.prepareStatement(
                "UPDATE battle_sessions SET ended_at = ? WHERE ended_at IS NULL")) {
            ps.setLong(1, now);
            return ps.executeUpdate();
        } catch (SQLException e) {
            throw new IllegalStateException("db abandonOpenBattles failed: " + e.getMessage(), e);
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
