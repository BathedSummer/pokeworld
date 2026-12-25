package pokeworld.server;

import java.time.Instant;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * 协议 v1 消息校验与分发（服务端方向）。
 * 客户端可发送：auth.login / world.enter / player.move / world.map_change / chat.send / battle.action / ping；
 * 其余类型（含服务端专用类型 world.snapshot、auth.ok、battle.start/event/end 等）一律回 UNKNOWN_TYPE 且不断开连接。
 * 错误码（本实现）：BAD_JSON / BAD_ENVELOPE / UNKNOWN_TYPE / BAD_REQUEST / AUTH_FAILED /
 * NOT_AUTHENTICATED / NOT_IN_MAP / UNKNOWN_MAP / STALE_SEQ / MOVE_REJECTED / RATE_LIMITED / INTERNAL /
 * BATTLE_NOT_FOUND / BATTLE_ACTION_INVALID / BATTLE_ACTIVE / SIDECAR_UNAVAILABLE。
 *
 * <p>G3 battle.action：只读取 battleId / action / moveId / itemId，payload 里其它字段（hp、damage 等数值）
 * 一律忽略，永不转发给 sidecar；数值结果只以 sidecar 为准。
 */
final class ProtocolHandler {
    private static final Pattern ID_PATTERN = Pattern.compile("^[cs]-[A-Za-z0-9_.-]+$");
    private static final int MAX_TYPE_ECHO_CHARS = 128;

    private final GameHub hub;
    private final GameHub.Session session;

    ProtocolHandler(GameHub hub, GameHub.Session session) {
        this.hub = hub;
        this.session = session;
    }

    void handle(String text) {
        Object parsed;
        try {
            parsed = Json.parse(text);
        } catch (Json.ParseException e) {
            sendError("BAD_JSON", "JSON 解析失败", null);
            return;
        }
        Map<String, Object> env = asMap(parsed);
        if (env == null) {
            sendError("BAD_ENVELOPE", "消息必须是 JSON 对象", null);
            return;
        }
        Object idObj = env.get("id");
        String refId = (idObj instanceof String idStr && idStr.length() <= ServerConfig.MAX_ID_CHARS
                && ID_PATTERN.matcher(idStr).matches()) ? idStr : null;

        Long v = asLong(env.get("v"));
        if (v == null || v.longValue() != 1L) {
            sendError("BAD_ENVELOPE", "协议版本 v 必须为 1", refId);
            return;
        }
        if (refId == null) {
            sendError("BAD_ENVELOPE", "缺少或非法 id（应为 c- 或 s- 开头）", null);
            return;
        }
        Object typeObj = env.get("type");
        if (!(typeObj instanceof String type) || type.isEmpty()) {
            sendError("BAD_ENVELOPE", "缺少或非法 type", refId);
            return;
        }
        Map<String, Object> payload = asMap(env.get("payload"));
        if (payload == null) {
            sendError("BAD_ENVELOPE", "payload 必须是 JSON 对象", refId);
            return;
        }

        try {
            switch (type) {
                case "ping":
                    handlePing(refId, payload);
                    break;
                case "auth.login":
                    handleLogin(refId, payload);
                    break;
                case "world.enter":
                    handleEnter(refId, payload);
                    break;
                case "player.move":
                    handleMove(refId, payload);
                    break;
                case "world.map_change":
                    handleMapChange(refId, payload);
                    break;
                case "chat.send":
                    handleChat(refId, payload);
                    break;
                case "battle.action":
                    handleBattleAction(refId, payload);
                    break;
                default:
                    sendError("UNKNOWN_TYPE", "未知消息类型: " + truncate(type, MAX_TYPE_ECHO_CHARS), refId);
                    break;
            }
        } catch (RuntimeException e) {
            System.err.println("[proto] internal error for type " + type + ": " + e);
            sendError("INTERNAL", "服务器内部错误", refId);
        }
    }

    // ---- handlers ---------------------------------------------------------

    private void handlePing(String refId, Map<String, Object> payload) {
        Map<String, Object> out = Json.obj();
        Object n = payload.get("nonce");
        if (n != null) {
            if (!(n instanceof String nonce) || codePoints(nonce) > ServerConfig.MAX_NONCE_CHARS) {
                badRequest(refId, "nonce 必须是不超过 64 字符的字符串");
                return;
            }
            out.put("nonce", nonce);
        }
        send("pong", out);
    }

    private void handleLogin(String refId, Map<String, Object> payload) {
        Object u = payload.get("username");
        Object p = payload.get("password");
        if (!(u instanceof String username) || !(p instanceof String password)) {
            badRequest(refId, "username/password 缺失或类型错误");
            return;
        }
        if (!inRange(username, 1, ServerConfig.USERNAME_MAX_CHARS)
                || !inRange(password, 1, ServerConfig.PASSWORD_MAX_CHARS)) {
            badRequest(refId, "username 长度须为 1..32，password 长度须为 1..128");
            return;
        }
        String characterName = truncate(username, ServerConfig.CHARACTER_NAME_MAX_CHARS);
        GameHub.AuthResult res = hub.authenticate(session, username, password, characterName, hub.config().firstMap());
        if (res == null) {
            sendError("AUTH_FAILED", "用户名或密码错误", refId);
            return;
        }
        Map<String, Object> out = Json.obj(
                "token", res.token(),
                "character", Json.obj("id", res.characterId(), "name", res.characterName(), "mapId", res.mapId()),
                "expiresAt", Instant.ofEpochMilli(res.expiresAt()).toString());
        send("auth.ok", out);
    }

    private void handleEnter(String refId, Map<String, Object> payload) {
        if (!session.authenticated) {
            sendError("NOT_AUTHENTICATED", "请先登录", refId);
            return;
        }
        Object m = payload.get("mapId");
        if (!(m instanceof String mapId) || !inRange(mapId, 1, ServerConfig.MAX_MAP_ID_CHARS)) {
            badRequest(refId, "mapId 缺失或非法");
            return;
        }
        Object e = payload.get("entranceId");
        if (e != null && (!(e instanceof String entranceId) || !inRange(entranceId, 1, ServerConfig.MAX_ENTRANCE_ID_CHARS))) {
            badRequest(refId, "entranceId 非法");
            return;
        }
        if (!hub.config().hasMap(mapId)) {
            sendError("UNKNOWN_MAP", "未知地图: " + mapId, refId);
            return;
        }
        hub.enterMap(session, mapId);
    }

    private void handleMove(String refId, Map<String, Object> payload) {
        if (!session.authenticated) {
            sendError("NOT_AUTHENTICATED", "请先登录", refId);
            return;
        }
        if (hub.battleActive(session)) {
            sendError("BATTLE_ACTIVE", "战斗中不能移动，请先结束当前战斗", refId);
            return;
        }
        Long seq = asLong(payload.get("seq"));
        if (seq == null || seq.longValue() < 0L) {
            badRequest(refId, "seq 必须是非负整数");
            return;
        }
        Map<String, Object> pos = asMap(payload.get("pos"));
        Double yaw = asDouble(payload.get("yaw"));
        if (pos == null || yaw == null || !Double.isFinite(yaw)) {
            badRequest(refId, "pos/yaw 缺失或类型错误");
            return;
        }
        Double x = asDouble(pos.get("x"));
        Double y = asDouble(pos.get("y"));
        Double z = asDouble(pos.get("z"));
        if (x == null || y == null || z == null || !Double.isFinite(x) || !Double.isFinite(y) || !Double.isFinite(z)) {
            badRequest(refId, "pos.x/y/z 必须是有限数字");
            return;
        }
        if (session.mapId == null) {
            sendError("NOT_IN_MAP", "尚未进入地图", refId);
            return;
        }
        String code = hub.applyMove(session, seq.longValue(), x.doubleValue(), y.doubleValue(), z.doubleValue(), yaw.doubleValue());
        if ("STALE_SEQ".equals(code)) {
            sendError("STALE_SEQ", "移动序号过期（seq 必须不小于上次接受值）", refId);
        } else if ("MOVE_REJECTED".equals(code)) {
            sendError("MOVE_REJECTED", "移动被拒绝（超速或越界）", refId);
        } else if ("SIDECAR_UNAVAILABLE".equals(code)) {
            sendError("SIDECAR_UNAVAILABLE", "战斗服务暂不可用（移动已生效，遭遇未能开始）", refId);
        }
    }

    private void handleMapChange(String refId, Map<String, Object> payload) {
        if (!session.authenticated) {
            sendError("NOT_AUTHENTICATED", "请先登录", refId);
            return;
        }
        if (hub.battleActive(session)) {
            sendError("BATTLE_ACTIVE", "战斗中不能切换地图，请先结束当前战斗", refId);
            return;
        }
        Object t = payload.get("toMapId");
        Object e = payload.get("entranceId");
        if (!(t instanceof String toMapId) || !inRange(toMapId, 1, ServerConfig.MAX_MAP_ID_CHARS)) {
            badRequest(refId, "toMapId 缺失或非法");
            return;
        }
        if (!(e instanceof String entranceId) || !inRange(entranceId, 1, ServerConfig.MAX_ENTRANCE_ID_CHARS)) {
            badRequest(refId, "entranceId 缺失或非法");
            return;
        }
        if (!hub.config().hasMap(toMapId)) {
            sendError("UNKNOWN_MAP", "未知地图: " + toMapId, refId);
            return;
        }
        hub.mapChange(session, toMapId, entranceId);
    }

    private void handleChat(String refId, Map<String, Object> payload) {
        if (!session.authenticated) {
            sendError("NOT_AUTHENTICATED", "请先登录", refId);
            return;
        }
        Object t = payload.get("text");
        if (!(t instanceof String raw)) {
            badRequest(refId, "text 缺失或类型错误");
            return;
        }
        String text = raw.trim();
        if (!inRange(text, 1, ServerConfig.CHAT_MAX_CHARS)) {
            badRequest(refId, "text 长度须为 1..200（去除首尾空白后）");
            return;
        }
        if (session.mapId == null) {
            sendError("NOT_IN_MAP", "尚未进入地图", refId);
            return;
        }
        String code = hub.chat(session, text);
        if ("RATE_LIMITED".equals(code)) {
            sendError("RATE_LIMITED", "发送太快了，请稍后再试", refId);
        }
    }

    /**
     * battle.action：只接受 battleId / action / moveId / itemId；其它字段（hp、damage 等）一律不看、不转发。
     * 业务错误（BATTLE_NOT_FOUND / BATTLE_ACTION_INVALID / RATE_LIMITED / SIDECAR_UNAVAILABLE）→ error 帧。
     */
    private void handleBattleAction(String refId, Map<String, Object> payload) {
        if (!session.authenticated) {
            sendError("NOT_AUTHENTICATED", "请先登录", refId);
            return;
        }
        Object b = payload.get("battleId");
        if (!(b instanceof String battleId) || !inRange(battleId, 1, ServerConfig.MAX_ID_CHARS)) {
            badRequest(refId, "battleId 缺失或非法");
            return;
        }
        Object a = payload.get("action");
        if (!(a instanceof String action) || action.isEmpty() || action.length() > 16) {
            badRequest(refId, "action 缺失或类型错误");
            return;
        }
        String moveId = null;
        Object m = payload.get("moveId");
        if (m != null) {
            if (!(m instanceof String s) || !inRange(s, 1, 32)) {
                badRequest(refId, "moveId 非法");
                return;
            }
            moveId = s;
        }
        String itemId = null;
        Object it = payload.get("itemId");
        if (it != null) {
            if (!(it instanceof String s) || !inRange(s, 1, 32)) {
                badRequest(refId, "itemId 非法");
                return;
            }
            itemId = s;
        }
        // 注意：payload 里其它字段一律忽略（hp / damage / maxHp / opponentHp 等）
        String code = hub.battleAction(session, battleId, action, moveId, itemId);
        if (code == null) {
            return;
        }
        switch (code) {
            case "BATTLE_NOT_FOUND":
                sendError("BATTLE_NOT_FOUND", "没有进行中的战斗，或 battleId 不匹配", refId);
                break;
            case "BATTLE_ACTION_INVALID":
                sendError("BATTLE_ACTION_INVALID", "动作无效：招式不可用、球不足或动作不受支持", refId);
                break;
            case "RATE_LIMITED":
                sendError("RATE_LIMITED", "操作太快了，请稍后再试", refId);
                break;
            case "SIDECAR_UNAVAILABLE":
                sendError("SIDECAR_UNAVAILABLE", "战斗服务暂不可用，当前战斗已中止", refId);
                break;
            default:
                sendError("INTERNAL", "服务器内部错误", refId);
                break;
        }
    }

    // ---- replies ----------------------------------------------------------

    private void send(String type, Map<String, Object> payload) {
        session.conn.sendText(Json.stringify(GameHub.envelope(hub.nextId(), type, payload)));
    }

    private void sendError(String code, String message, String refId) {
        Map<String, Object> payload = Json.obj("code", code, "message", message);
        if (refId != null) {
            payload.put("refId", refId);
        }
        send("error", payload);
    }

    private void badRequest(String refId, String message) {
        sendError("BAD_REQUEST", message, refId);
    }

    // ---- value helpers ----------------------------------------------------

    @SuppressWarnings("unchecked")
    private static Map<String, Object> asMap(Object o) {
        if (o instanceof Map<?, ?> m) {
            return (Map<String, Object>) m;
        }
        return null;
    }

    private static Long asLong(Object o) {
        if (o instanceof Long l) {
            return l;
        }
        if (o instanceof Integer i) {
            return i.longValue();
        }
        if (o instanceof Double d && Double.isFinite(d) && d == Math.rint(d) && Math.abs(d) < 9.0e15) {
            return d.longValue();
        }
        return null;
    }

    private static Double asDouble(Object o) {
        if (o instanceof Double d) {
            return d;
        }
        if (o instanceof Long l) {
            return l.doubleValue();
        }
        if (o instanceof Integer i) {
            return i.doubleValue();
        }
        return null;
    }

    private static int codePoints(String s) {
        return s.codePointCount(0, s.length());
    }

    private static boolean inRange(String s, int minCp, int maxCp) {
        int n = codePoints(s);
        return n >= minCp && n <= maxCp;
    }

    private static String truncate(String s, int maxCp) {
        if (codePoints(s) <= maxCp) {
            return s;
        }
        return s.substring(0, s.offsetByCodePoints(0, maxCp));
    }
}
