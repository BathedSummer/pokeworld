package pokeworld.server;

import java.security.SecureRandom;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicLong;

/**
 * 游戏中心：认证会话、地图房间、位置同步、聊天、切图与 SQLite 存档的权威逻辑。
 * 所有状态变更都在 {@link #lock} 上串行（单进程内的粗粒度锁）；广播在锁内发送。
 * 玩家身份按连接（Session）绑定；同一账号允许多连接（互不踢下线）。
 */
public final class GameHub implements WsServer.Listener {
    /** 一条已连接会话的运行时状态。 */
    static final class Session {
        final WsServer.ClientConn conn;
        boolean authenticated;
        long characterId;
        String name;
        /** 当前所在地图；null = 已认证但尚未进图。 */
        String mapId;
        double x;
        double y;
        double z;
        double yaw;
        /** 本次会话接受的最后一个 seq（进图/切图后重置为 -1）。 */
        long lastSeq = -1;
        /** 速度校验基准：上次接受的位置与单调时钟。 */
        double baseX;
        double baseY;
        double baseZ;
        long baseNanos;
        /** 上次 player_state 落库时刻（wall clock 毫秒）。 */
        long lastPersistMillis;
        String token;
        long tokenExpiresAt;
        /** 聊天限速滑动窗口（单调时钟纳秒）。 */
        final ArrayDeque<Long> chatNanos = new ArrayDeque<>();
        /** battle.action 限速滑动窗口（单调时钟纳秒）。 */
        final ArrayDeque<Long> battleActionNanos = new ArrayDeque<>();

        Session(WsServer.ClientConn conn) {
            this.conn = conn;
        }
    }

    /** 认证结果。 */
    record AuthResult(long characterId, String characterName, String mapId, String token, long expiresAt) {
    }

    private final ServerConfig cfg;
    private final Db db;
    private final Object lock = new Object();
    private final Map<String, Session> sessions = new LinkedHashMap<>();
    private final Map<String, LinkedHashMap<String, Session>> rooms = new LinkedHashMap<>();
    private final Map<String, Session> tokens = new HashMap<>();
    private final AtomicLong msgCounter = new AtomicLong();
    private final SecureRandom random = new SecureRandom();
    private final SidecarClient sidecar;
    private final BattleService battles;
    private boolean shutDown;

    public GameHub(ServerConfig cfg, Db db) {
        this.cfg = cfg;
        this.db = db;
        this.sidecar = new SidecarClient(cfg.node(), cfg.sidecarScript(), ServerConfig.SIDECAR_TIMEOUT_MS);
        this.battles = new BattleService(this, db, cfg, sidecar);
        int abandoned = db.abandonOpenBattles(System.currentTimeMillis());
        if (abandoned > 0) {
            System.err.println("[battle] 启动时放弃 " + abandoned + " 条未结束的 battle_sessions（ended_at=now）");
        }
    }

    public ServerConfig config() {
        return cfg;
    }

    /** 测试/诊断用：战斗服务（需在外部同步外调用）。 */
    BattleService battleService() {
        return battles;
    }

    // ---- message helpers --------------------------------------------------

    String nextId() {
        return String.format("s-%06d", msgCounter.incrementAndGet());
    }

    static Map<String, Object> envelope(String id, String type, Map<String, Object> payload) {
        return Json.obj("v", 1L, "id", id, "type", type, "payload", payload);
    }

    // ---- WsServer.Listener ------------------------------------------------

    @Override
    public void onOpen(WsServer.ClientConn conn) {
        synchronized (lock) {
            sessions.put(conn.id(), new Session(conn));
        }
    }

    @Override
    public void onMessage(WsServer.ClientConn conn, String text) {
        synchronized (lock) {
            if (shutDown) {
                return;
            }
            Session s = sessions.get(conn.id());
            if (s == null) {
                return;
            }
            try {
                new ProtocolHandler(this, s).handle(text);
            } catch (RuntimeException e) {
                System.err.println("[hub] internal error: " + e);
                s.conn.sendText(Json.stringify(envelope(nextId(), "error",
                        Json.obj("code", "INTERNAL", "message", "服务器内部错误"))));
            }
        }
    }

    @Override
    public void onClose(WsServer.ClientConn conn) {
        synchronized (lock) {
            Session s = sessions.remove(conn.id());
            if (s == null) {
                return;
            }
            if (s.token != null) {
                tokens.remove(s.token);
                s.token = null;
            }
            if (s.mapId != null) {
                String oldMap = s.mapId;
                removeFromRoom(s, oldMap);
                if (!shutDown && s.authenticated) {
                    try {
                        persist(s, true);
                    } catch (RuntimeException e) {
                        System.err.println("[hub] persist on disconnect failed: " + e.getMessage());
                    }
                }
                s.mapId = null;
                if (!shutDown) {
                    broadcastSnapshots(oldMap, null);
                }
            }
        }
    }

    // ---- auth -------------------------------------------------------------

    /** 校验或注册账号并登录当前会话；密码错误返回 null。 */
    AuthResult authenticate(Session s, String username, String password, String characterName, String defaultMap) {
        if (s.authenticated) {
            detachIdentity(s);
        }
        Db.CharacterRow c = db.authenticateOrRegister(username, password, characterName, defaultMap);
        if (c == null) {
            return null;
        }
        s.authenticated = true;
        s.characterId = c.id();
        s.name = c.name();
        // 首次登录（背包无球）发放 pokeball × 10；已有球行则不动
        db.ensureStarterBalls(c.id(), ServerConfig.STARTER_BALLS);
        byte[] tb = new byte[ServerConfig.TOKEN_BYTES];
        random.nextBytes(tb);
        s.token = Db.toHex(tb);
        s.tokenExpiresAt = System.currentTimeMillis() + ServerConfig.TOKEN_TTL_MS;
        tokens.put(s.token, s);
        return new AuthResult(c.id(), c.name(), c.mapId(), s.token, s.tokenExpiresAt);
    }

    /** 已登录会话重新登录前，先退出原地图并清理旧 token。 */
    private void detachIdentity(Session s) {
        if (s.token != null) {
            tokens.remove(s.token);
            s.token = null;
        }
        if (s.mapId != null) {
            leaveMap(s, true);
        }
        s.authenticated = false;
        s.characterId = 0;
        s.name = null;
    }

    // ---- world ------------------------------------------------------------

    /** world.enter：解析落点（存档或默认出生点），入房间，回快照并通知同图其他成员。 */
    void enterMap(Session s, String mapId) {
        if (s.mapId != null) {
            leaveMap(s, true);
        }
        Db.StateRow row = db.loadState(s.characterId);
        ServerConfig.Spawn spawn = ServerConfig.spawnFor(mapId);
        if (row != null && mapId.equals(row.mapId())) {
            s.x = row.x();
            s.y = row.y();
            s.z = row.z();
            s.yaw = row.yaw();
        } else {
            s.x = spawn.x();
            s.y = spawn.y();
            s.z = spawn.z();
            s.yaw = spawn.yaw();
        }
        s.mapId = mapId;
        s.lastSeq = -1;
        s.baseX = s.x;
        s.baseY = s.y;
        s.baseZ = s.z;
        s.baseNanos = System.nanoTime();
        roomFor(mapId).put(s.conn.id(), s);
        persist(s, true);
        sendSnapshot(s, mapId);
        // 断线重连：world.snapshot 之后紧接着补发进行中的战斗（resume:true），不重发旧事件
        battles.sendResume(s);
        broadcastSnapshots(mapId, s.conn.id());
    }

    /** world.map_change：移到新图默认出生点，回 map_changed，再给旧图与新图成员发新快照。 */
    void mapChange(Session s, String toMapId, String entranceId) {
        String oldMap = s.mapId;
        if (oldMap != null) {
            removeFromRoom(s, oldMap);
        }
        ServerConfig.Spawn spawn = ServerConfig.spawnFor(toMapId);
        s.mapId = toMapId;
        s.x = spawn.x();
        s.y = spawn.y();
        s.z = spawn.z();
        s.yaw = spawn.yaw();
        s.lastSeq = -1;
        s.baseX = s.x;
        s.baseY = s.y;
        s.baseZ = s.z;
        s.baseNanos = System.nanoTime();
        persist(s, true);

        Map<String, Object> changed = Json.obj(
                "mapId", toMapId,
                "entranceId", entranceId,
                "spawn", Json.obj("x", spawn.x(), "y", spawn.y(), "z", spawn.z(), "yaw", spawn.yaw()));
        s.conn.sendText(Json.stringify(envelope(nextId(), "world.map_changed", changed)));

        roomFor(toMapId).put(s.conn.id(), s);
        if (oldMap != null && !oldMap.equals(toMapId)) {
            broadcastSnapshots(oldMap, null);
        }
        broadcastSnapshots(toMapId, null);
    }

    /**
     * player.move：校验 seq → 坐标边界 → 速度。
     * @return null 表示接受；否则为错误码 "STALE_SEQ" 或 "MOVE_REJECTED"。
     */
    String applyMove(Session s, long seq, double x, double y, double z, double yaw) {
        if (seq < s.lastSeq) {
            return "STALE_SEQ";
        }
        if (Math.abs(x) > ServerConfig.MAX_COORD || Math.abs(y) > ServerConfig.MAX_COORD || Math.abs(z) > ServerConfig.MAX_COORD) {
            return "MOVE_REJECTED";
        }
        long nowNanos = System.nanoTime();
        double dt = (nowNanos - s.baseNanos) / 1_000_000_000.0;
        if (dt < 0) {
            dt = 0;
        }
        double allowed = ServerConfig.MAX_SPEED_MPS * Math.max(dt, ServerConfig.MIN_DT_SECONDS) + ServerConfig.MOVE_SLACK_METERS;
        double dx = x - s.baseX;
        double dy = y - s.baseY;
        double dz = z - s.baseZ;
        double dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
        if (!(dist <= allowed)) {
            return "MOVE_REJECTED";
        }
        s.x = x;
        s.y = y;
        s.z = z;
        s.yaw = yaw;
        s.lastSeq = seq;
        s.baseX = x;
        s.baseY = y;
        s.baseZ = z;
        s.baseNanos = nowNanos;
        persist(s, false);

        String text = Json.stringify(envelope(nextId(), "player.move", Json.obj(
                "characterId", s.characterId,
                "name", s.name,
                "pos", posJson(x, y, z),
                "yaw", yaw,
                "serverTime", System.currentTimeMillis())));
        LinkedHashMap<String, Session> room = rooms.get(s.mapId);
        if (room != null) {
            for (Session other : new ArrayList<>(room.values())) {
                if (other != s) {
                    other.conn.sendText(text);
                }
            }
        }
        // 移动已广播之后再判定遇敌（不卡住广播）
        return battles.onMoveAccepted(s);
    }

    /** 该会话角色是否有进行中的战斗。 */
    boolean battleActive(Session s) {
        return battles.hasBattle(s.characterId);
    }

    /** battle.action 入口：交给 BattleService（已认证、已校验 payload 形状）。返回 null 或错误码。 */
    String battleAction(Session s, String battleId, String action, String moveId, String itemId) {
        return battles.action(s, battleId, action, moveId, itemId);
    }

    /** chat.send：先按滑动窗口限速，通过后广播给同图全部成员（含发送者）。 */
    String chat(Session s, String text) {
        long nowNanos = System.nanoTime();
        long windowNanos = ServerConfig.CHAT_WINDOW_MS * 1_000_000L;
        while (!s.chatNanos.isEmpty() && nowNanos - s.chatNanos.peekFirst() >= windowNanos) {
            s.chatNanos.pollFirst();
        }
        if (s.chatNanos.size() >= ServerConfig.CHAT_MAX_MESSAGES) {
            return "RATE_LIMITED";
        }
        s.chatNanos.addLast(nowNanos);
        String out = Json.stringify(envelope(nextId(), "chat.message", Json.obj(
                "channel", "map",
                "from", Json.obj("characterId", s.characterId, "name", s.name),
                "text", text,
                "serverTime", System.currentTimeMillis())));
        LinkedHashMap<String, Session> room = rooms.get(s.mapId);
        if (room != null) {
            for (Session m : new ArrayList<>(room.values())) {
                m.conn.sendText(out);
            }
        }
        return null;
    }

    // ---- lifecycle --------------------------------------------------------

    /** 关服：把所有在线角色状态强制落库，并停止后续广播。由 Main.Server.close() 在 ws.close() 之后调用。 */
    public void shutdown() {
        synchronized (lock) {
            if (shutDown) {
                return;
            }
            shutDown = true;
            for (Session s : new ArrayList<>(sessions.values())) {
                if (s.authenticated && s.mapId != null) {
                    try {
                        persist(s, true);
                    } catch (RuntimeException e) {
                        System.err.println("[hub] persist on shutdown failed: " + e.getMessage());
                    }
                }
                s.mapId = null;
            }
            rooms.clear();
        }
        battles.onShutdown();
        sidecar.close();
    }

    // ---- internals (called under lock) ------------------------------------

    private LinkedHashMap<String, Session> roomFor(String mapId) {
        return rooms.computeIfAbsent(mapId, k -> new LinkedHashMap<>());
    }

    private void removeFromRoom(Session s, String mapId) {
        LinkedHashMap<String, Session> room = rooms.get(mapId);
        if (room != null) {
            room.remove(s.conn.id());
            if (room.isEmpty()) {
                rooms.remove(mapId);
            }
        }
    }

    /** 退出当前地图：清房间成员、强制落库、通知剩余成员（旧图快照不含自己）。 */
    private void leaveMap(Session s, boolean broadcast) {
        String old = s.mapId;
        if (old == null) {
            return;
        }
        removeFromRoom(s, old);
        persist(s, true);
        s.mapId = null;
        if (broadcast) {
            broadcastSnapshots(old, null);
        }
    }

    private static Map<String, Object> posJson(double x, double y, double z) {
        return Json.obj("x", x, "y", y, "z", z);
    }

    private static Map<String, Object> playerStateJson(Session s) {
        return Json.obj(
                "characterId", s.characterId,
                "name", s.name,
                "pos", posJson(s.x, s.y, s.z),
                "yaw", s.yaw);
    }

    private Map<String, Object> snapshotPayload(Session self, String mapId) {
        List<Object> players = new ArrayList<>();
        LinkedHashMap<String, Session> room = rooms.get(mapId);
        if (room != null) {
            for (Session m : room.values()) {
                players.add(playerStateJson(m));
            }
        }
        return Json.obj(
                "mapId", mapId,
                "self", playerStateJson(self),
                "players", players,
                "serverTime", System.currentTimeMillis());
    }

    private void sendSnapshot(Session target, String mapId) {
        target.conn.sendText(Json.stringify(envelope(nextId(), "world.snapshot", snapshotPayload(target, mapId))));
    }

    /** 给某地图所有在线成员（可排除一个连接）各发一份以该成员为 self 的新鲜快照。 */
    private void broadcastSnapshots(String mapId, String excludeConnId) {
        LinkedHashMap<String, Session> room = rooms.get(mapId);
        if (room == null) {
            return;
        }
        for (Session target : new ArrayList<>(room.values())) {
            if (excludeConnId != null && excludeConnId.equals(target.conn.id())) {
                continue;
            }
            sendSnapshot(target, mapId);
        }
    }

    /** 写 player_state；非强制时按 PERSIST_INTERVAL_MS 节流。 */
    private void persist(Session s, boolean force) {
        long now = System.currentTimeMillis();
        if (!force && now - s.lastPersistMillis < ServerConfig.PERSIST_INTERVAL_MS) {
            return;
        }
        if (s.mapId == null) {
            return;
        }
        db.saveState(s.characterId, s.mapId, s.x, s.y, s.z, s.yaw, Math.max(0, s.lastSeq), now);
        s.lastPersistMillis = now;
    }

    /** 测试/诊断用：当前某地图在线人数（需在外部同步外调用，内部自行加锁）。 */
    int playerCount(String mapId) {
        synchronized (lock) {
            LinkedHashMap<String, Session> room = rooms.get(mapId);
            return room == null ? 0 : room.size();
        }
    }
}
