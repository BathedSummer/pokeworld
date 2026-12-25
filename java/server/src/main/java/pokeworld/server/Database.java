package pokeworld.server;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;

/**
 * SQLite persistence for accounts, characters and player position.
 *
 * <p>The server populates {@code accounts}, {@code characters}, {@code player_state} and, since
 * G3, {@code battle_sessions} (active battle snapshots) and {@code battle_results} (final
 * outcomes). The tables {@code party}, {@code inventory} and {@code flags} are created with their
 * G3 semantics but stay empty for now. One JDBC connection is shared by the server; all methods
 * are synchronized, and callers in {@link GameServer} / {@link BattleManager} hold the server
 * lock as well.</p>
 */
public final class Database implements AutoCloseable {
    /** Result of a successful login (or first-time development-mode registration). */
    public record AuthResult(long accountId, long characterId, String characterName, String savedMapId, boolean created) {
    }

    /** Saved position of a character. */
    public record PlayerState(String mapId, double x, double y, double z, double yaw) {
    }

    private static final String[] DDL = {
            """
            CREATE TABLE IF NOT EXISTS accounts (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                username TEXT NOT NULL UNIQUE,
                password_hash TEXT NOT NULL,
                created_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS characters (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                account_id INTEGER NOT NULL REFERENCES accounts(id),
                name TEXT NOT NULL,
                created_at INTEGER NOT NULL
            )
            """,
            "CREATE INDEX IF NOT EXISTS idx_characters_account ON characters(account_id)",
            """
            CREATE TABLE IF NOT EXISTS player_state (
                character_id INTEGER PRIMARY KEY REFERENCES characters(id),
                map_id TEXT NOT NULL,
                x REAL NOT NULL,
                y REAL NOT NULL,
                z REAL NOT NULL,
                yaw REAL NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS party (
                character_id INTEGER NOT NULL REFERENCES characters(id),
                slot INTEGER NOT NULL,
                species_id TEXT NOT NULL,
                level INTEGER NOT NULL DEFAULT 1,
                moves_json TEXT NOT NULL DEFAULT '[]',
                hp INTEGER NOT NULL DEFAULT 0,
                status TEXT,
                PRIMARY KEY (character_id, slot)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS inventory (
                character_id INTEGER NOT NULL REFERENCES characters(id),
                item_id TEXT NOT NULL,
                count INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (character_id, item_id)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS flags (
                character_id INTEGER NOT NULL REFERENCES characters(id),
                key TEXT NOT NULL,
                value TEXT,
                PRIMARY KEY (character_id, key)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS battle_sessions (
                id TEXT PRIMARY KEY,
                character_id INTEGER NOT NULL REFERENCES characters(id),
                state_json TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS battle_results (
                battle_id TEXT PRIMARY KEY,
                character_id INTEGER NOT NULL REFERENCES characters(id),
                result TEXT NOT NULL,
                reason TEXT,
                state_json TEXT NOT NULL,
                finished_at INTEGER NOT NULL
            )
            """,
            "CREATE INDEX IF NOT EXISTS idx_battle_results_character ON battle_results(character_id)"
    };

    private final String path;
    private Connection conn;
    private boolean closed;

    public Database(String path) {
        this.path = path;
    }

    public String path() {
        return path;
    }

    /** Opens the SQLite file, enables WAL/foreign keys/busy timeout and creates missing tables. */
    public synchronized void open() throws SQLException {
        try {
            Class.forName("org.sqlite.JDBC");
        } catch (ClassNotFoundException e) {
            throw new SQLException("sqlite-jdbc driver is not on the classpath (java/server/lib)", e);
        }
        conn = DriverManager.getConnection("jdbc:sqlite:" + path);
        try (Statement st = conn.createStatement()) {
            st.execute("PRAGMA journal_mode=WAL");
            st.execute("PRAGMA foreign_keys=ON");
            st.execute("PRAGMA busy_timeout=5000");
            for (String ddl : DDL) {
                st.execute(ddl);
            }
        }
        closed = false;
    }

    public synchronized boolean isClosed() {
        return closed;
    }

    /**
     * Development-mode login: an unknown username is registered on the spot (account + one
     * character named after the username, truncated to 24 code points). An existing username must
     * match its password hash. Returns null when the password is wrong.
     */
    public synchronized AuthResult loginOrRegister(String username, String password) throws SQLException {
        ensureOpen();
        Long accountId = null;
        String storedHash = null;
        try (PreparedStatement ps = conn.prepareStatement("SELECT id, password_hash FROM accounts WHERE username = ?")) {
            ps.setString(1, username);
            try (ResultSet rs = ps.executeQuery()) {
                if (rs.next()) {
                    accountId = rs.getLong(1);
                    storedHash = rs.getString(2);
                }
            }
        }

        if (accountId != null) {
            if (!PasswordHasher.verify(password, storedHash)) {
                return null;
            }
            Long characterId = null;
            String characterName = null;
            try (PreparedStatement ps = conn.prepareStatement(
                    "SELECT id, name FROM characters WHERE account_id = ? ORDER BY id LIMIT 1")) {
                ps.setLong(1, accountId);
                try (ResultSet rs = ps.executeQuery()) {
                    if (rs.next()) {
                        characterId = rs.getLong(1);
                        characterName = rs.getString(2);
                    }
                }
            }
            if (characterId == null) {
                characterName = Protocol.truncateCodePoints(username, 24);
                characterId = insertCharacter(accountId, characterName, System.currentTimeMillis());
            }
            PlayerState state = loadPlayerState(characterId);
            String savedMapId = (state != null && state.mapId() != null && !state.mapId().isEmpty())
                    ? state.mapId() : Maps.DEFAULT_MAP;
            return new AuthResult(accountId, characterId, characterName, savedMapId, false);
        }

        // First login for this username: auto-register (development mode).
        String newHash = PasswordHasher.hash(password);
        long now = System.currentTimeMillis();
        conn.setAutoCommit(false);
        try {
            long newAccountId = insertAccount(username, newHash, now);
            String characterName = Protocol.truncateCodePoints(username, 24);
            long newCharacterId = insertCharacter(newAccountId, characterName, now);
            conn.commit();
            return new AuthResult(newAccountId, newCharacterId, characterName, Maps.DEFAULT_MAP, true);
        } catch (SQLException e) {
            conn.rollback();
            throw e;
        } finally {
            conn.setAutoCommit(true);
        }
    }

    /** Saved position, or null when the character has never entered a map. */
    public synchronized PlayerState loadPlayerState(long characterId) throws SQLException {
        ensureOpen();
        try (PreparedStatement ps = conn.prepareStatement(
                "SELECT map_id, x, y, z, yaw FROM player_state WHERE character_id = ?")) {
            ps.setLong(1, characterId);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    return null;
                }
                return new PlayerState(rs.getString(1), rs.getDouble(2), rs.getDouble(3), rs.getDouble(4), rs.getDouble(5));
            }
        }
    }

    /** Inserts or updates the character's saved position. */
    public synchronized void savePlayerState(long characterId, String mapId, double x, double y, double z, double yaw)
            throws SQLException {
        ensureOpen();
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO player_state(character_id, map_id, x, y, z, yaw, updated_at) VALUES(?,?,?,?,?,?,?) "
                        + "ON CONFLICT(character_id) DO UPDATE SET map_id=excluded.map_id, x=excluded.x, y=excluded.y, "
                        + "z=excluded.z, yaw=excluded.yaw, updated_at=excluded.updated_at")) {
            ps.setLong(1, characterId);
            ps.setString(2, mapId);
            ps.setDouble(3, x);
            ps.setDouble(4, y);
            ps.setDouble(5, z);
            ps.setDouble(6, yaw);
            ps.setLong(7, System.currentTimeMillis());
            ps.executeUpdate();
        }
    }

    // ---- G3 battle persistence -----------------------------------------------------------------

    /** Inserts or replaces the active-battle snapshot for a battle id. */
    public synchronized void saveBattleSession(String battleId, long characterId, String stateJson) throws SQLException {
        ensureOpen();
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO battle_sessions(id, character_id, state_json, updated_at) VALUES(?,?,?,?) "
                        + "ON CONFLICT(id) DO UPDATE SET character_id=excluded.character_id, "
                        + "state_json=excluded.state_json, updated_at=excluded.updated_at")) {
            ps.setString(1, battleId);
            ps.setLong(2, characterId);
            ps.setString(3, stateJson);
            ps.setLong(4, System.currentTimeMillis());
            ps.executeUpdate();
        }
    }

    /** Removes the active-battle snapshot (battle ended or was abandoned). */
    public synchronized void deleteBattleSession(String battleId) throws SQLException {
        ensureOpen();
        try (PreparedStatement ps = conn.prepareStatement("DELETE FROM battle_sessions WHERE id = ?")) {
            ps.setString(1, battleId);
            ps.executeUpdate();
        }
    }

    /**
     * Removes every active-battle snapshot left behind by a previous server process. The whole
     * table is stale after a restart: the sidecar's in-memory battles do not survive either.
     * Returns the number of removed rows.
     */
    public synchronized int clearBattleSessions() throws SQLException {
        ensureOpen();
        try (Statement st = conn.createStatement()) {
            return st.executeUpdate("DELETE FROM battle_sessions");
        }
    }

    /**
     * Records the final outcome of a battle. The battle id is the primary key and an existing row
     * is never overwritten, so a duplicate settlement attempt is a no-op.
     */
    public synchronized boolean saveBattleResult(String battleId, long characterId, String result, String reason,
                                                 String stateJson) throws SQLException {
        ensureOpen();
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO battle_results(battle_id, character_id, result, reason, state_json, finished_at) "
                        + "VALUES(?,?,?,?,?,?) ON CONFLICT(battle_id) DO NOTHING")) {
            ps.setString(1, battleId);
            ps.setLong(2, characterId);
            ps.setString(3, result);
            ps.setString(4, reason);
            ps.setString(5, stateJson);
            ps.setLong(6, System.currentTimeMillis());
            return ps.executeUpdate() > 0;
        }
    }

    private long insertAccount(String username, String passwordHash, long createdAt) throws SQLException {
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO accounts(username, password_hash, created_at) VALUES(?,?,?)",
                Statement.RETURN_GENERATED_KEYS)) {
            ps.setString(1, username);
            ps.setString(2, passwordHash);
            ps.setLong(3, createdAt);
            ps.executeUpdate();
            try (ResultSet keys = ps.getGeneratedKeys()) {
                if (!keys.next()) {
                    throw new SQLException("no generated account id");
                }
                return keys.getLong(1);
            }
        }
    }

    private long insertCharacter(long accountId, String name, long createdAt) throws SQLException {
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO characters(account_id, name, created_at) VALUES(?,?,?)",
                Statement.RETURN_GENERATED_KEYS)) {
            ps.setLong(1, accountId);
            ps.setString(2, name);
            ps.setLong(3, createdAt);
            ps.executeUpdate();
            try (ResultSet keys = ps.getGeneratedKeys()) {
                if (!keys.next()) {
                    throw new SQLException("no generated character id");
                }
                return keys.getLong(1);
            }
        }
    }

    private void ensureOpen() throws SQLException {
        if (closed || conn == null) {
            throw new SQLException("database is closed");
        }
    }

    @Override
    public synchronized void close() {
        if (closed) {
            return;
        }
        closed = true;
        if (conn != null) {
            try {
                conn.close();
            } catch (SQLException ignored) {
                // closing during shutdown: nothing useful to do
            }
            conn = null;
        }
    }
}
