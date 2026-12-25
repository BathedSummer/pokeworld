package pokeworld.server;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * PokeWorld G2 服务端配置：地图注册表、出生点表与全部数值上限（常量）。
 * 运行期参数（端口、数据库路径、地图列表）由构造函数传入。
 */
public final class ServerConfig {

    // ---- runtime defaults -------------------------------------------------
    public static final int DEFAULT_PORT = 7777;
    public static final List<String> DEFAULT_MAPS = List.of("area_3070");
    public static final String DEFAULT_DB_RELATIVE = "build/data/pokeworld.db";

    // ---- WebSocket / message limits --------------------------------------
    /** 单条消息（含分片累计）的字节上限；超过则以 1009 关闭连接。 */
    public static final int MAX_MESSAGE_BYTES = 16 * 1024;
    /** HTTP 握手请求头上限。 */
    public static final int MAX_HTTP_HEADER_BYTES = 16 * 1024;
    /** 协议 id 长度上限（schema.json）。 */
    public static final int MAX_ID_CHARS = 64;

    // ---- world ------------------------------------------------------------
    /** 坐标绝对值上限（米）；越界移动回 MOVE_REJECTED。 */
    public static final double MAX_COORD = 5000.0;
    /** 移动速度上限（米/秒）。 */
    public static final double MAX_SPEED_MPS = 12.0;
    /** 速度校验的最小时间窗（秒）：两次移动间隔小于它时按它计算。 */
    public static final double MIN_DT_SECONDS = 0.05;
    /** 速度校验的固定余量（米）。 */
    public static final double MOVE_SLACK_METERS = 1.0;
    /** player_state 写库节流间隔（毫秒）；断线 / 切图 / 进图 / 关服时强制写。 */
    public static final long PERSIST_INTERVAL_MS = 500;
    public static final int MAX_MAP_ID_CHARS = 64;
    public static final int MAX_ENTRANCE_ID_CHARS = 64;
    public static final int MAX_NONCE_CHARS = 64;
    public static final int MAX_PLAYERS_PER_MAP = 256;

    // ---- chat -------------------------------------------------------------
    /** 每连接滑动窗口内最多聊天条数。 */
    public static final int CHAT_MAX_MESSAGES = 5;
    /** 聊天限速滑动窗口（毫秒）。 */
    public static final long CHAT_WINDOW_MS = 10_000L;
    /** 聊天正文长度上限（Unicode 码点，trim 之后）。 */
    public static final int CHAT_MAX_CHARS = 200;

    // ---- auth -------------------------------------------------------------
    public static final int USERNAME_MAX_CHARS = 32;
    public static final int PASSWORD_MAX_CHARS = 128;
    public static final int CHARACTER_NAME_MAX_CHARS = 24;
    public static final int PBKDF2_ITERATIONS = 120_000;
    public static final int PBKDF2_SALT_BYTES = 16;
    public static final int PBKDF2_HASH_BYTES = 32;
    public static final int TOKEN_BYTES = 32;
    /** token 有效期（毫秒），仅存在于内存，不落库。 */
    public static final long TOKEN_TTL_MS = 24L * 60L * 60L * 1000L;

    // ---- map registry -----------------------------------------------------
    public static final Pattern MAP_ID_PATTERN = Pattern.compile("^[A-Za-z0-9_.-]{1,64}$");

    /** 已知出生点表；未登记的 mapId 使用 (0,0,0,0)。 */
    private static final Map<String, Spawn> SPAWN_TABLE;

    static {
        Map<String, Spawn> m = new LinkedHashMap<>();
        m.put("area_3070", new Spawn(0.0471, 2.55, -0.0617, 0.0));
        SPAWN_TABLE = Collections.unmodifiableMap(m);
    }

    public static final Spawn ZERO_SPAWN = new Spawn(0.0, 0.0, 0.0, 0.0);

    /** 出生点（x,y,z 米；yaw 弧度）。 */
    public record Spawn(double x, double y, double z, double yaw) {
    }

    public static Spawn spawnFor(String mapId) {
        Spawn s = SPAWN_TABLE.get(mapId);
        return s != null ? s : ZERO_SPAWN;
    }

    // ---- runtime options --------------------------------------------------
    private final int port;
    private final String dbPath;
    private final List<String> maps;
    private final Set<String> mapSet;

    /**
     * @param port  监听端口（0 = 临时端口，仅测试使用；CLI 限定 1..65535）
     * @param dbPath SQLite 文件路径（绝对路径）
     * @param maps   地图注册表（有序；第一张为新建角色的默认地图）
     */
    public ServerConfig(int port, String dbPath, List<String> maps) {
        if (port < 0 || port > 65535) {
            throw new IllegalArgumentException("port out of range: " + port);
        }
        if (dbPath == null || dbPath.isBlank()) {
            throw new IllegalArgumentException("dbPath is required");
        }
        if (maps == null || maps.isEmpty()) {
            throw new IllegalArgumentException("at least one map is required");
        }
        List<String> clean = new ArrayList<>();
        Set<String> seen = new LinkedHashSet<>();
        for (String raw : maps) {
            String m = raw == null ? "" : raw.trim();
            if (!MAP_ID_PATTERN.matcher(m).matches()) {
                throw new IllegalArgumentException("invalid map id: " + raw);
            }
            if (seen.add(m)) {
                clean.add(m);
            }
        }
        this.port = port;
        this.dbPath = dbPath;
        this.maps = Collections.unmodifiableList(clean);
        this.mapSet = Collections.unmodifiableSet(seen);
    }

    public int port() {
        return port;
    }

    public String dbPath() {
        return dbPath;
    }

    public List<String> maps() {
        return maps;
    }

    public boolean hasMap(String mapId) {
        return mapId != null && mapSet.contains(mapId);
    }

    public String firstMap() {
        return maps.get(0);
    }
}
