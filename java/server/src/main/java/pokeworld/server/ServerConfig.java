package pokeworld.server;

import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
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

    // ---- battle (G3) ------------------------------------------------------
    /** 默认每走多少步触发一次野生遭遇（0 = 关闭遇敌）。 */
    public static final int DEFAULT_ENCOUNTER_STEPS = 8;
    public static final String DEFAULT_ENCOUNTER_SPECIES = "rattata";
    public static final int DEFAULT_ENCOUNTER_LEVEL = 3;
    public static final long DEFAULT_BATTLE_SEED = 20261226L;
    public static final String DEFAULT_STARTER_SPECIES = "pikachu";
    public static final int DEFAULT_STARTER_LEVEL = 5;
    public static final String DEFAULT_NODE = "node";
    /** sidecar 入口脚本相对仓库根目录的路径。 */
    public static final String SIDECAR_SCRIPT_RELATIVE = "javascript/showdown-sidecar/src/main.js";
    /** 单次 sidecar 请求超时（毫秒）。 */
    public static final long SIDECAR_TIMEOUT_MS = 5000L;
    /** 背包里的 4 种球（showdown 小写 id；items.json 顺序）。 */
    public static final List<String> BALL_IDS = List.of("pokeball", "greatball", "ultraball", "masterball");
    /** 首次登录（背包无球）时发放的精灵球数量。 */
    public static final int STARTER_BALLS = 10;
    /** 队伍上限。 */
    public static final int PARTY_MAX = 6;
    /** 物种 id：小写字母数字与连字符。 */
    public static final Pattern SPECIES_ID_PATTERN = Pattern.compile("^[a-z0-9][a-z0-9-]{0,31}$");
    /** battle.action 滑动窗口内最多请求数。 */
    public static final int BATTLE_MAX_ACTIONS = 20;
    /** battle.action 限速滑动窗口（毫秒）。 */
    public static final long BATTLE_ACTION_WINDOW_MS = 10_000L;
    public static final int MIN_LEVEL = 1;
    public static final int MAX_LEVEL = 100;

    /** CLI 解析结果中的战斗选项（可修改；默认值来自本类常量）。 */
    public static final class BattleOptions {
        public int encounterSteps = DEFAULT_ENCOUNTER_STEPS;
        public String encounterSpecies = DEFAULT_ENCOUNTER_SPECIES;
        public int encounterLevel = DEFAULT_ENCOUNTER_LEVEL;
        public long battleSeed = DEFAULT_BATTLE_SEED;
        public String starterSpecies = DEFAULT_STARTER_SPECIES;
        public int starterLevel = DEFAULT_STARTER_LEVEL;
        public String node = DEFAULT_NODE;
        public String sidecarScript = null;
    }

    /** server 目录（-Dpw.server.dir → PW_SERVER_DIR → 当前工作目录）。 */
    public static Path serverDir() {
        String dir = System.getProperty("pw.server.dir");
        if (dir == null || dir.isBlank()) {
            dir = System.getenv("PW_SERVER_DIR");
        }
        if (dir == null || dir.isBlank()) {
            dir = System.getProperty("user.dir");
        }
        return Paths.get(dir).toAbsolutePath().normalize();
    }

    /** 仓库根目录：-Dpw.repo.dir → PW_REPO_DIR → 从 server 目录 / 类路径向上查找。 */
    public static Path repoDir() {
        String override = System.getProperty("pw.repo.dir");
        if (override == null || override.isBlank()) {
            override = System.getenv("PW_REPO_DIR");
        }
        if (override != null && !override.isBlank()) {
            return Paths.get(override).toAbsolutePath().normalize();
        }
        List<Path> starts = new ArrayList<>();
        starts.add(serverDir());
        try {
            Path loc = Paths.get(ServerConfig.class.getProtectionDomain().getCodeSource().getLocation().toURI());
            starts.add(loc.toAbsolutePath().normalize());
        } catch (Exception ignored) {
            // 无法解析类路径时只用 serverDir
        }
        for (Path start : starts) {
            Path d = Files.isDirectory(start) ? start : start.getParent();
            for (int i = 0; d != null && i < 8; i++, d = d.getParent()) {
                if (Files.isDirectory(d.resolve("java").resolve("server"))
                        && Files.isDirectory(d.resolve("javascript"))) {
                    return d;
                }
            }
        }
        Path sd = serverDir();
        Path p = sd.getParent();
        if (p != null && p.getParent() != null) {
            return p.getParent().normalize();
        }
        return sd;
    }

    /** 默认 sidecar 入口脚本路径。 */
    public static Path defaultSidecarScript() {
        return repoDir().resolve(SIDECAR_SCRIPT_RELATIVE).normalize();
    }

    // ---- runtime options --------------------------------------------------
    private final int port;
    private final String dbPath;
    private final List<String> maps;
    private final Set<String> mapSet;
    private final int encounterSteps;
    private final String encounterSpecies;
    private final int encounterLevel;
    private final long battleSeed;
    private final String starterSpecies;
    private final int starterLevel;
    private final String node;
    private final String sidecarScript;

    /**
     * @param port  监听端口（0 = 临时端口，仅测试使用；CLI 限定 1..65535）
     * @param dbPath SQLite 文件路径（绝对路径）
     * @param maps   地图注册表（有序；第一张为新建角色的默认地图）
     */
    public ServerConfig(int port, String dbPath, List<String> maps) {
        this(port, dbPath, maps, new BattleOptions());
    }

    /**
     * @param port  监听端口（0 = 临时端口，仅测试使用；CLI 限定 1..65535）
     * @param dbPath SQLite 文件路径（绝对路径）
     * @param maps   地图注册表（有序；第一张为新建角色的默认地图）
     * @param battle 战斗选项（null 用默认值）
     */
    public ServerConfig(int port, String dbPath, List<String> maps, BattleOptions battle) {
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
        BattleOptions bo = battle == null ? new BattleOptions() : battle;
        if (bo.encounterSteps < 0) {
            throw new IllegalArgumentException("encounterSteps must be >= 0: " + bo.encounterSteps);
        }
        if (bo.encounterLevel < MIN_LEVEL || bo.encounterLevel > MAX_LEVEL) {
            throw new IllegalArgumentException("encounterLevel out of range: " + bo.encounterLevel);
        }
        if (bo.starterLevel < MIN_LEVEL || bo.starterLevel > MAX_LEVEL) {
            throw new IllegalArgumentException("starterLevel out of range: " + bo.starterLevel);
        }
        String encSp = bo.encounterSpecies == null ? "" : bo.encounterSpecies.trim();
        if (!SPECIES_ID_PATTERN.matcher(encSp).matches()) {
            throw new IllegalArgumentException("invalid encounterSpecies: " + bo.encounterSpecies);
        }
        String stSp = bo.starterSpecies == null ? "" : bo.starterSpecies.trim();
        if (!SPECIES_ID_PATTERN.matcher(stSp).matches()) {
            throw new IllegalArgumentException("invalid starterSpecies: " + bo.starterSpecies);
        }
        if (bo.battleSeed < 0 || bo.battleSeed > 2_000_000_000L) {
            throw new IllegalArgumentException("battleSeed out of range: " + bo.battleSeed);
        }
        String nodeVal = bo.node == null ? "" : bo.node.trim();
        if (nodeVal.isEmpty()) {
            throw new IllegalArgumentException("node program must not be blank");
        }
        String script = bo.sidecarScript == null ? "" : bo.sidecarScript.trim();
        if (script.isEmpty()) {
            script = defaultSidecarScript().toString();
        }
        this.port = port;
        this.dbPath = dbPath;
        this.maps = Collections.unmodifiableList(clean);
        this.mapSet = Collections.unmodifiableSet(seen);
        this.encounterSteps = bo.encounterSteps;
        this.encounterSpecies = encSp;
        this.encounterLevel = bo.encounterLevel;
        this.battleSeed = bo.battleSeed;
        this.starterSpecies = stSp;
        this.starterLevel = bo.starterLevel;
        this.node = nodeVal;
        this.sidecarScript = script;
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

    public int encounterSteps() {
        return encounterSteps;
    }

    public String encounterSpecies() {
        return encounterSpecies;
    }

    public int encounterLevel() {
        return encounterLevel;
    }

    public long battleSeed() {
        return battleSeed;
    }

    public String starterSpecies() {
        return starterSpecies;
    }

    public int starterLevel() {
        return starterLevel;
    }

    public String node() {
        return node;
    }

    public String sidecarScript() {
        return sidecarScript;
    }
}
