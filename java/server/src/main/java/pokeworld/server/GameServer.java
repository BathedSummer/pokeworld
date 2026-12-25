package pokeworld.server;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;

import java.security.SecureRandom;
import java.sql.SQLException;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;

import org.java_websocket.WebSocket;

/**
 * Authoritative game state for the minimal G2 server.
 *
 * <p>All state transitions (login, enter, move, chat, map change, disconnect) run under one lock.
 * Messages are sent while holding the lock; Java-WebSocket queues outgoing frames, so this keeps
 * per-map ordering deterministic without blocking on socket I/O.</p>
 */
public final class GameServer {
    // ---- tunables (documented in java/server/README.md) ----
    public static final double MAX_MOVE_SPEED_MPS = 15.0;
    public static final double MOVE_SPEED_GRACE_METERS = 0.5;
    public static final double MAX_MOVE_STEP_METERS = 20.0;
    public static final int CHAT_MAX_MESSAGES = 5;
    public static final long CHAT_WINDOW_NANOS = 2_000_000_000L;
    public static final long PERSIST_INTERVAL_NANOS = 1_000_000_000L;
    public static final long TOKEN_TTL_SECONDS = 24L * 3600L;
    public static final int MAX_WS_TEXT_BYTES = 16 * 1024;
    public static final int MAX_WS_BINARY_BYTES = 16 * 1024;
    public static final int CONNECTION_LOST_TIMEOUT_SECONDS = 30;
    public static final int CHAT_MAX_CHARS = 200;

    private final ServerConfig config;
    private final Object lock = new Object();
    private final Map<WebSocket, ClientSession> sessions = new LinkedHashMap<>();
    private final Map<String, LinkedHashSet<ClientSession>> mapMembers = new LinkedHashMap<>();
    private final AtomicLong serverMessageSeq = new AtomicLong();
    private final AtomicLong sessionSeq = new AtomicLong();
    private final AtomicBoolean stopped = new AtomicBoolean(false);
    private final SecureRandom random = new SecureRandom();

    private Map<String, GameMap> maps = Map.of();
    private Database db;
    private WsEndpoint endpoint;
    private BattleManager battles;

    public GameServer(ServerConfig config) {
        this.config = config;
    }

    // ---- lifecycle ----------------------------------------------------------------------------

    public void start() throws Exception {
        maps = Maps.builtin();
        db = new Database(config.dbPath());
        db.open();
        int staleBattles = db.clearBattleSessions();
        if (staleBattles > 0) {
            log("cleared " + staleBattles + " stale battle session(s) from a previous server run");
        }
        battles = new BattleManager(this, config, db);
        battles.start();
        endpoint = new WsEndpoint(this, config.host(), config.port());
        endpoint.setReuseAddr(true);
        endpoint.setConnectionLostTimeout(CONNECTION_LOST_TIMEOUT_SECONDS);
        endpoint.start();
    }

    /** Actual listening port (useful when the configured port was resolved by the OS). */
    public int getPort() {
        return endpoint != null ? endpoint.getPort() : config.port();
    }

    public boolean isStopped() {
        return stopped.get();
    }

    /** Stops accepting connections, persists every online character, and closes the database. */
    public void stop() {
        if (!stopped.compareAndSet(false, true)) {
            return;
        }
        try {
            if (endpoint != null) {
                endpoint.stop(1000, "server shutting down");
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
        synchronized (lock) {
            if (battles != null) {
                battles.shutdownLocked();
            }
            for (ClientSession s : new ArrayList<>(sessions.values())) {
                if (s.inWorld) {
                    persist(s, true);
                }
            }
            sessions.clear();
            mapMembers.clear();
            if (db != null) {
                db.close();
            }
        }
        // The sidecar process is stopped outside the lock: its exit dispatcher may need the lock.
        if (battles != null) {
            battles.close();
        }
        log("stopped");
    }

    // ---- WebSocket callbacks (called by WsEndpoint) -------------------------------------------

    void onEndpointStarted() {
        log("listening on " + config.host() + ":" + getPort() + " (protocol v1, db=" + config.dbPath() + ")");
    }

    void onOpen(WebSocket conn) {
        synchronized (lock) {
            ClientSession s = new ClientSession(conn, sessionSeq.incrementAndGet());
            sessions.put(conn, s);
            log("open session=" + s.sessionId + " remote=" + conn.getRemoteSocketAddress() + " online=" + sessions.size());
        }
    }

    void onError(WebSocket conn, Exception ex) {
        log("websocket error" + (conn == null ? "" : " remote=" + conn.getRemoteSocketAddress()) + ": " + ex);
    }

    /** Idempotent disconnect handling: remove from map, persist, notify the remaining players. */
    void handleDisconnect(WebSocket conn, String detail) {
        if (conn == null) {
            return;
        }
        synchronized (lock) {
            ClientSession s = sessions.remove(conn);
            if (s == null) {
                return;
            }
            if (s.inWorld) {
                String oldMap = s.mapId;
                persist(s, true);
                removeFromMap(s);
                s.inWorld = false;
                broadcastSnapshots(oldMap, null);
            }
            log("disconnect session=" + s.sessionId + " " + detail + " online=" + sessions.size());
        }
    }

    void onText(WebSocket conn, String text) {
        synchronized (lock) {
            ClientSession s = sessions.get(conn);
            if (s == null) {
                return;
            }
            // Oversized text messages are rejected and the connection is closed (close code 1009).
            // Anything up to this limit gets a normal error response and keeps the connection.
            if (text.length() * 4L > MAX_WS_TEXT_BYTES && utf8Length(text) > MAX_WS_TEXT_BYTES) {
                sendError(s, Protocol.ERR_BAD_MESSAGE, null,
                        "message too large: limit is " + MAX_WS_TEXT_BYTES + " UTF-8 bytes", null);
                log("closing session=" + s.sessionId + ": message too large (" + utf8Length(text) + " bytes)");
                conn.close(1009, "message too big");
                return;
            }
            Protocol.Incoming in = null;
            try {
                in = Protocol.parse(text);
                dispatch(s, in);
            } catch (ProtocolError e) {
                String ref = e.refId != null ? e.refId : (in != null ? in.id() : null);
                sendError(s, e.code, e.protocolCode, e.getMessage(), ref);
            } catch (SQLException | RuntimeException e) {
                log("internal error session=" + s.sessionId + " type=" + (in != null ? in.type() : "?") + ": " + e);
                e.printStackTrace(System.out);
                sendError(s, Protocol.ERR_INTERNAL, null, "internal server error", in != null ? in.id() : null);
            }
        }
    }

    void onBinary(WebSocket conn, java.nio.ByteBuffer ignored) {
        synchronized (lock) {
            ClientSession s = sessions.get(conn);
            if (s != null) {
                sendError(s, Protocol.ERR_BAD_MESSAGE, null,
                        "binary frames are not supported; protocol v1 uses UTF-8 JSON text frames", null);
            }
        }
    }

    // ---- dispatch -----------------------------------------------------------------------------

    private void dispatch(ClientSession s, Protocol.Incoming in) throws ProtocolError, SQLException {
        String type = in.type();
        JsonObject p = in.payload();
        switch (type) {
            case "ping" -> handlePing(s, p);
            case "auth.login" -> handleLogin(s, p);
            case "world.enter" -> {
                requireAuth(s);
                handleEnter(s, p);
            }
            case "player.move" -> {
                requireAuth(s);
                requireInWorld(s);
                handleMove(s, p);
            }
            case "chat.send" -> {
                requireAuth(s);
                requireInWorld(s);
                handleChat(s, p);
            }
            case "world.map_change" -> {
                requireAuth(s);
                requireInWorld(s);
                handleMapChange(s, p);
            }
            case "battle.request" -> {
                requireAuth(s);
                requireInWorld(s);
                battles.handleRequest(s, p);
            }
            case "battle.action" -> {
                requireAuth(s);
                battles.handleAction(s, p);
            }
            case "battle.start", "battle.event", "battle.end" ->
                    throw new ProtocolError(Protocol.ERR_BAD_MESSAGE, "type " + type + " is server-to-client only");
            case "auth.ok", "world.snapshot", "world.map_changed", "chat.message", "pong", "error" ->
                    throw new ProtocolError(Protocol.ERR_BAD_MESSAGE, "type " + type + " is server-to-client only");
            default -> throw new ProtocolError(Protocol.ERR_UNKNOWN_TYPE, "unknown message type: " + type,
                    Protocol.ALIAS_UNKNOWN_MESSAGE_TYPE);
        }
    }

    private static void requireAuth(ClientSession s) throws ProtocolError {
        if (!s.authenticated()) {
            throw new ProtocolError(Protocol.ERR_AUTH_REQUIRED, "authentication required: send auth.login first");
        }
    }

    private static void requireInWorld(ClientSession s) throws ProtocolError {
        if (!s.inWorld) {
            throw new ProtocolError(Protocol.ERR_NOT_IN_WORLD, "not in a world: send world.enter first");
        }
    }

    // ---- handlers -----------------------------------------------------------------------------

    private void handlePing(ClientSession s, JsonObject p) throws ProtocolError {
        JsonObject out = new JsonObject();
        if (p.has("nonce")) {
            String nonce = Protocol.requiredString(p, "nonce", 0, 64);
            out.addProperty("nonce", nonce);
        }
        send(s, "pong", out);
    }

    private void handleLogin(ClientSession s, JsonObject p) throws ProtocolError, SQLException {
        String username = Protocol.requiredString(p, "username", 1, 32);
        String password = Protocol.requiredString(p, "password", 1, 128);
        Database.AuthResult result = db.loginOrRegister(username, password);
        if (result == null) {
            throw new ProtocolError(Protocol.ERR_AUTH_FAILED, "invalid username or password");
        }
        if (s.inWorld) {
            leaveWorld(s, true);
        }
        s.accountId = result.accountId();
        s.characterId = result.characterId();
        s.characterName = result.characterName();
        s.token = newToken();
        s.tokenExpiresAt = Instant.now().plusSeconds(TOKEN_TTL_SECONDS).truncatedTo(ChronoUnit.SECONDS).toString();

        JsonObject character = new JsonObject();
        character.addProperty("id", s.characterId);
        character.addProperty("name", s.characterName);
        character.addProperty("mapId", result.savedMapId());
        JsonObject out = new JsonObject();
        out.addProperty("token", s.token);
        out.add("character", character);
        out.addProperty("expiresAt", s.tokenExpiresAt);
        send(s, "auth.ok", out);
        log("login session=" + s.sessionId + " user=" + Protocol.shorten(username, 32) + " character=" + s.characterId
                + " map=" + result.savedMapId() + (result.created() ? " (auto-registered, dev mode)" : ""));
    }

    private void handleEnter(ClientSession s, JsonObject p) throws ProtocolError, SQLException {
        String mapId = Protocol.requiredString(p, "mapId", 1, 64);
        if (p.has("entranceId")) {
            // Accepted for protocol compatibility; world.enter always restores the saved position
            // (same map) or the map's default spawn (different map / no saved state).
            Protocol.requiredString(p, "entranceId", 1, 64);
        }
        GameMap map = maps.get(mapId);
        if (map == null) {
            throw new ProtocolError(Protocol.ERR_UNKNOWN_MAP, "unknown map: " + mapId, Protocol.ALIAS_MAP_NOT_FOUND);
        }
        if (s.inWorld) {
            if (!mapId.equals(s.mapId)) {
                leaveWorld(s, true);
            } else {
                removeFromMap(s);
                s.inWorld = false;
            }
        }
        Database.PlayerState saved = db.loadPlayerState(s.characterId);
        double[] pos;
        if (saved != null && mapId.equals(saved.mapId()) && finite(saved.x(), saved.y(), saved.z(), saved.yaw())
                && map.contains(saved.x(), saved.y(), saved.z())) {
            pos = new double[]{saved.x(), saved.y(), saved.z(), saved.yaw()};
        } else {
            pos = map.defaultSpawn();
        }
        s.mapId = mapId;
        s.x = pos[0];
        s.y = pos[1];
        s.z = pos[2];
        s.yaw = pos[3];
        s.inWorld = true;
        s.lastSeq = -1L;
        s.lastMoveNanos = System.nanoTime();
        s.lastPersistNanos = 0L;
        mapMembers.computeIfAbsent(mapId, k -> new LinkedHashSet<>()).add(s);
        persist(s, true);
        broadcastSnapshots(mapId, s);
        // Reconnect: an active battle is resumed by resending battle.start from the engine's state.
        battles.onWorldEnterLocked(s);
        log("enter session=" + s.sessionId + " character=" + s.characterId + " map=" + mapId
                + " pos=(" + fmt(s.x) + "," + fmt(s.y) + "," + fmt(s.z) + ")");
    }

    private void handleMove(ClientSession s, JsonObject p) throws ProtocolError {
        long seq = Protocol.requiredLong(p, "seq");
        JsonObject pos = Protocol.requiredObject(p, "pos");
        double x = Protocol.requiredNumber(pos, "x");
        double y = Protocol.requiredNumber(pos, "y");
        double z = Protocol.requiredNumber(pos, "z");
        double yaw = Protocol.requiredNumber(p, "yaw");

        if (seq < 0) {
            throw new ProtocolError(Protocol.ERR_BAD_MOVE, "seq must be >= 0", Protocol.ALIAS_MOVE_REJECTED);
        }
        if (!Double.isFinite(x) || !Double.isFinite(y) || !Double.isFinite(z) || !Double.isFinite(yaw)) {
            throw new ProtocolError(Protocol.ERR_BAD_MOVE, "pos and yaw must be finite numbers", Protocol.ALIAS_MOVE_REJECTED);
        }
        GameMap map = maps.get(s.mapId);
        if (map == null) {
            throw new ProtocolError(Protocol.ERR_INTERNAL, "session is in an unknown map");
        }
        if (!map.contains(x, y, z)) {
            throw new ProtocolError(Protocol.ERR_BAD_MOVE, "position outside map bounds", Protocol.ALIAS_MOVE_REJECTED);
        }
        if (seq <= s.lastSeq) {
            throw new ProtocolError(Protocol.ERR_BAD_MOVE,
                    "seq must be greater than the last accepted seq (" + s.lastSeq + ")", Protocol.ALIAS_MOVE_REJECTED);
        }
        long now = System.nanoTime();
        double dt = Math.max(0.0, (now - s.lastMoveNanos) / 1_000_000_000.0);
        double dx = x - s.x;
        double dy = y - s.y;
        double dz = z - s.z;
        double dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
        double allowed = MAX_MOVE_SPEED_MPS * dt + MOVE_SPEED_GRACE_METERS;
        if (dist > MAX_MOVE_STEP_METERS || dist > allowed) {
            double limit = Math.min(allowed, MAX_MOVE_STEP_METERS);
            throw new ProtocolError(Protocol.ERR_BAD_MOVE,
                    "movement rejected: " + fmt(dist) + " m exceeds allowed " + fmt(limit) + " m",
                    Protocol.ALIAS_MOVE_REJECTED);
        }

        s.lastSeq = seq;
        s.x = x;
        s.y = y;
        s.z = z;
        s.yaw = yaw;
        s.lastMoveNanos = now;
        persist(s, false);
        broadcastMove(s);
    }

    private void handleChat(ClientSession s, JsonObject p) throws ProtocolError {
        String text = Protocol.requiredString(p, "text", 1, CHAT_MAX_CHARS);
        long now = System.nanoTime();
        ArrayDeque<Long> times = s.chatNanos;
        while (!times.isEmpty() && now - times.peekFirst() >= CHAT_WINDOW_NANOS) {
            times.pollFirst();
        }
        if (times.size() >= CHAT_MAX_MESSAGES) {
            throw new ProtocolError(Protocol.ERR_RATE_LIMITED,
                    "chat rate limit exceeded (" + CHAT_MAX_MESSAGES + " messages per "
                            + (CHAT_WINDOW_NANOS / 1_000_000_000L) + " seconds)");
        }
        times.addLast(now);

        JsonObject from = new JsonObject();
        from.addProperty("characterId", s.characterId);
        from.addProperty("name", s.characterName);
        JsonObject payload = new JsonObject();
        payload.addProperty("channel", "map");
        payload.add("from", from);
        payload.addProperty("text", text);
        payload.addProperty("serverTime", System.currentTimeMillis());

        LinkedHashSet<ClientSession> members = mapMembers.get(s.mapId);
        if (members != null) {
            for (ClientSession m : new ArrayList<>(members)) {
                if (m.inWorld) {
                    send(m, "chat.message", payload);
                }
            }
        }
    }

    private void handleMapChange(ClientSession s, JsonObject p) throws ProtocolError, SQLException {
        String toMapId = Protocol.requiredString(p, "toMapId", 1, 64);
        String entranceId = Protocol.requiredString(p, "entranceId", 1, 64);
        GameMap target = maps.get(toMapId);
        if (target == null) {
            throw new ProtocolError(Protocol.ERR_UNKNOWN_MAP, "unknown map: " + toMapId, Protocol.ALIAS_MAP_NOT_FOUND);
        }
        double[] spawn = target.spawnForEntrance(entranceId);
        String oldMap = s.mapId;
        boolean sameMap = toMapId.equals(oldMap);

        removeFromMap(s);
        s.mapId = toMapId;
        s.x = spawn[0];
        s.y = spawn[1];
        s.z = spawn[2];
        s.yaw = spawn[3];
        s.lastSeq = -1L;
        s.lastMoveNanos = System.nanoTime();
        s.lastPersistNanos = 0L;
        mapMembers.computeIfAbsent(toMapId, k -> new LinkedHashSet<>()).add(s);
        persist(s, true);

        JsonObject spawnJson = new JsonObject();
        spawnJson.addProperty("x", spawn[0]);
        spawnJson.addProperty("y", spawn[1]);
        spawnJson.addProperty("z", spawn[2]);
        spawnJson.addProperty("yaw", spawn[3]);
        JsonObject out = new JsonObject();
        out.addProperty("mapId", toMapId);
        out.addProperty("entranceId", entranceId);
        out.add("spawn", spawnJson);
        send(s, "world.map_changed", out);

        if (!sameMap) {
            broadcastSnapshots(oldMap, null);
        }
        broadcastSnapshots(toMapId, s);
        log("map_change session=" + s.sessionId + " character=" + s.characterId + " " + oldMap + " -> " + toMapId
                + " entrance=" + entranceId);
    }

    // ---- world helpers ------------------------------------------------------------------------

    /** Removes the session from the world (persisting its position) and notifies the old map. */
    private void leaveWorld(ClientSession s, boolean broadcast) {
        String oldMap = s.mapId;
        persist(s, true);
        removeFromMap(s);
        s.inWorld = false;
        if (broadcast) {
            broadcastSnapshots(oldMap, null);
        }
    }

    private void removeFromMap(ClientSession s) {
        LinkedHashSet<ClientSession> set = mapMembers.get(s.mapId);
        if (set != null) {
            set.remove(s);
        }
    }

    /**
     * Sends a fresh world.snapshot to every session in the map. Each recipient's {@code self} is
     * itself and its {@code players} lists every other online session in the map (never itself).
     * {@code first} (if non-null and present) is served before the others.
     */
    private void broadcastSnapshots(String mapId, ClientSession first) {
        LinkedHashSet<ClientSession> set = mapMembers.get(mapId);
        if (set == null || set.isEmpty()) {
            return;
        }
        List<ClientSession> members = new ArrayList<>(set);
        members.removeIf(m -> !m.inWorld || !mapId.equals(m.mapId));
        if (members.isEmpty()) {
            return;
        }
        members.sort(Comparator.comparingLong(m -> m.characterId));
        if (first != null && members.contains(first)) {
            sendSnapshot(first, mapId, members);
        }
        for (ClientSession target : members) {
            if (target != first) {
                sendSnapshot(target, mapId, members);
            }
        }
    }

    private void sendSnapshot(ClientSession target, String mapId, List<ClientSession> members) {
        JsonArray players = new JsonArray();
        for (ClientSession m : members) {
            if (m != target) {
                players.add(playerStateJson(m));
            }
        }
        JsonObject payload = new JsonObject();
        payload.addProperty("mapId", mapId);
        payload.add("self", playerStateJson(target));
        payload.add("players", players);
        payload.addProperty("serverTime", System.currentTimeMillis());
        send(target, "world.snapshot", payload);
    }

    private void broadcastMove(ClientSession mover) {
        LinkedHashSet<ClientSession> set = mapMembers.get(mover.mapId);
        if (set == null) {
            return;
        }
        JsonObject pos = new JsonObject();
        pos.addProperty("x", mover.x);
        pos.addProperty("y", mover.y);
        pos.addProperty("z", mover.z);
        JsonObject payload = new JsonObject();
        payload.addProperty("characterId", mover.characterId);
        payload.addProperty("name", mover.characterName);
        payload.add("pos", pos);
        payload.addProperty("yaw", mover.yaw);
        payload.addProperty("serverTime", System.currentTimeMillis());
        for (ClientSession m : new ArrayList<>(set)) {
            if (m != mover && m.inWorld) {
                send(m, "player.move", payload);
            }
        }
    }

    private static JsonObject playerStateJson(ClientSession s) {
        JsonObject pos = new JsonObject();
        pos.addProperty("x", s.x);
        pos.addProperty("y", s.y);
        pos.addProperty("z", s.z);
        JsonObject o = new JsonObject();
        o.addProperty("characterId", s.characterId);
        o.addProperty("name", s.characterName);
        o.add("pos", pos);
        o.addProperty("yaw", s.yaw);
        return o;
    }

    // ---- persistence --------------------------------------------------------------------------

    /** Writes the session's position to SQLite; throttled to once per second unless forced. */
    private void persist(ClientSession s, boolean force) {
        if (s.characterId <= 0 || s.mapId == null) {
            return;
        }
        long now = System.nanoTime();
        if (!force && now - s.lastPersistNanos < PERSIST_INTERVAL_NANOS) {
            return;
        }
        try {
            db.savePlayerState(s.characterId, s.mapId, s.x, s.y, s.z, s.yaw);
            s.lastPersistNanos = now;
        } catch (SQLException e) {
            log("db save failed session=" + s.sessionId + " character=" + s.characterId + ": " + e.getMessage());
        }
    }

    // ---- outbound -----------------------------------------------------------------------------

    /** The monitor guarding all game state (BattleManager runs under this lock as well). */
    Object lock() {
        return lock;
    }

    /** Sends to every online connection of one character (normally exactly one). */
    void sendToCharacter(long characterId, String type, JsonObject payload) {
        for (ClientSession s : new ArrayList<>(sessions.values())) {
            if (s.authenticated() && s.characterId == characterId) {
                send(s, type, payload);
            }
        }
    }

    void sendErrorToCharacter(long characterId, String code, String protocolCode, String message, String refId) {
        for (ClientSession s : new ArrayList<>(sessions.values())) {
            if (s.authenticated() && s.characterId == characterId) {
                sendError(s, code, protocolCode, message, refId);
            }
        }
    }

    void send(ClientSession s, String type, JsonObject payload) {
        if (!s.conn.isOpen()) {
            return;
        }
        JsonObject env = new JsonObject();
        env.addProperty("v", Protocol.VERSION);
        env.addProperty("id", "s-" + String.format(Locale.ROOT, "%06d", serverMessageSeq.incrementAndGet()));
        env.addProperty("type", type);
        env.add("payload", payload);
        try {
            s.conn.send(Protocol.GSON.toJson(env));
        } catch (RuntimeException e) {
            log("send failed session=" + s.sessionId + " type=" + type + ": " + e.getMessage());
        }
    }

    void sendError(ClientSession s, String code, String protocolCode, String message, String refId) {
        JsonObject payload = new JsonObject();
        payload.addProperty("code", code);
        payload.addProperty("message", message == null || message.isEmpty() ? code : Protocol.truncateCodePoints(message, 512));
        if (protocolCode != null) {
            payload.addProperty("protocolCode", protocolCode);
        }
        if (refId != null && !refId.isEmpty()) {
            payload.addProperty("refId", Protocol.truncateCodePoints(refId, 64));
        }
        send(s, "error", payload);
    }

    // ---- misc ---------------------------------------------------------------------------------

    private String newToken() {
        byte[] bytes = new byte[32];
        random.nextBytes(bytes);
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
    }

    private static long utf8Length(String text) {
        return text.getBytes(java.nio.charset.StandardCharsets.UTF_8).length;
    }

    private static boolean finite(double x, double y, double z, double yaw) {
        return Double.isFinite(x) && Double.isFinite(y) && Double.isFinite(z) && Double.isFinite(yaw);
    }

    private static String fmt(double v) {
        return String.format(Locale.ROOT, "%.3f", v);
    }

    static void log(String message) {
        System.out.println(Instant.now() + " [pokeworld] " + message);
    }
}
