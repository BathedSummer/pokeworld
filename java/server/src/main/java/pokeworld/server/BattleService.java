package pokeworld.server;

import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 战斗逻辑（G3）：遇敌判定、sidecar 调用、battle.* 帧发送、存档写回与断线续战。
 *
 * <p>所有方法都在 {@link GameHub} 的锁内调用（与玩家移动 / 切图 / 登录互斥）。
 * 进行中的战斗只保存在内存 {@link #battles}（按角色 id）：断线不结算，重连后补发
 * {@code battle.start(resume:true)}；服务端重启由启动时的 {@link Db#abandonOpenBattles(long)} 放弃。
 * battle.event 的 seq 在整场战斗内从 0 单调递增（{@link Battle#nextSeq}），重连不重置。
 */
final class BattleService {

    /** 一场进行中战斗的运行时状态。 */
    static final class Battle {
        final String battleId;
        final long characterId;
        final List<Object> seed;
        /** 下一个 battle.event 的 seq（整场战斗从 0 单调递增）。 */
        long nextSeq;
        /** sidecar 最近一次返回的 state（战斗结束/放弃后保留结束时的 state 用于落库快照）。 */
        Map<String, Object> state;
        /** 当前接收 battle.* 帧的连接（重连后更新）。 */
        GameHub.Session owner;
        final long startedAt;

        Battle(String battleId, long characterId, List<Object> seed, Map<String, Object> state,
               GameHub.Session owner, long startedAt) {
            this.battleId = battleId;
            this.characterId = characterId;
            this.seed = seed;
            this.state = state;
            this.owner = owner;
            this.startedAt = startedAt;
        }
    }

    private final GameHub hub;
    private final Db db;
    private final ServerConfig cfg;
    private final SidecarClient sidecar;
    private final SecureRandom random = new SecureRandom();
    private final Map<Long, Battle> battles = new LinkedHashMap<>();
    /** 角色自上次开战以来被接受的移动次数。 */
    private final Map<Long, Integer> steps = new LinkedHashMap<>();

    BattleService(GameHub hub, Db db, ServerConfig cfg, SidecarClient sidecar) {
        this.hub = hub;
        this.db = db;
        this.cfg = cfg;
        this.sidecar = sidecar;
    }

    boolean hasBattle(long characterId) {
        return battles.containsKey(characterId);
    }

    int activeBattleCount() {
        return battles.size();
    }

    String activeBattleId(long characterId) {
        Battle b = battles.get(characterId);
        return b == null ? null : b.battleId;
    }

    // ---- encounter --------------------------------------------------------

    /**
     * 一条 player.move 已通过校验并广播之后调用：步数 +1，达到阈值时开战。
     *
     * @return null 表示正常（无战斗或已开战）；否则为应回给移动发送者的错误码（SIDECAR_UNAVAILABLE）
     */
    String onMoveAccepted(GameHub.Session s) {
        int limit = cfg.encounterSteps();
        if (limit <= 0 || battles.containsKey(s.characterId)) {
            return null;
        }
        int n = steps.merge(s.characterId, 1, Integer::sum);
        if (n < limit) {
            return null;
        }
        steps.put(s.characterId, 0);
        try {
            startBattle(s);
            return null;
        } catch (SidecarClient.SidecarException e) {
            System.err.println("[battle] 遇敌开战失败（sidecar " + e.code() + "）: " + e.getMessage());
            return "SIDECAR_UNAVAILABLE";
        }
    }

    private void startBattle(GameHub.Session s) throws SidecarClient.SidecarException {
        long cid = s.characterId;
        Db.PartyRow lead = db.partySlot0(cid);
        if (lead == null) {
            // 懒建 starter：maxHp 来自 sidecar dex（契约 5.3）
            Map<String, Object> dex = sidecar.call("dex",
                    Json.obj("speciesId", cfg.starterSpecies(), "level", (long) cfg.starterLevel()));
            int maxHp = intValue(dex.get("maxHp"), 0);
            if (maxHp < 1) {
                throw new SidecarClient.SidecarException("INTERNAL", "sidecar dex 响应缺少合法 maxHp", false);
            }
            db.addPartyMember(cid, cfg.starterSpecies(), cfg.starterLevel(), maxHp, maxHp);
            lead = db.partySlot0(cid);
            if (lead == null) {
                throw new IllegalStateException("starter 写入 party 槽 0 失败");
            }
        }
        // 开战前把槽 0 回满（上次战斗 hp 0 也在这里恢复）
        db.healPartySlot0(cid);
        lead = db.partySlot0(cid);
        if (lead == null) {
            throw new IllegalStateException("party 槽 0 丢失");
        }
        String battleId = newBattleId();
        List<Object> seed = new ArrayList<>();
        for (int i = 0; i < 4; i++) {
            seed.add(cfg.battleSeed() + i);
        }
        Map<String, Object> req = Json.obj(
                "battleId", battleId,
                "seed", seed,
                "self", Json.obj("speciesId", lead.speciesId(), "level", (long) lead.level()),
                "opponent", Json.obj("speciesId", cfg.encounterSpecies(), "level", (long) cfg.encounterLevel()));
        Map<String, Object> resp = sidecar.call("start", req);
        Map<String, Object> state = asMap(resp.get("state"));
        List<Object> events = asList(resp.get("events"));
        if (state == null || events == null) {
            throw new SidecarClient.SidecarException("INTERNAL", "sidecar start 响应缺少 state/events", false);
        }
        long now = System.currentTimeMillis();
        Battle b = new Battle(battleId, cid, seed, state, s, now);
        battles.put(cid, b);
        db.insertBattleSession(battleId, cid, Json.stringify(snapshot(b)), now);
        sendStart(b, false, -1L);
        emitEvents(b, events);
        Map<String, Object> end = asMap(resp.get("end"));
        if (end != null) {
            finishBattle(b, end);
        } else {
            db.updateBattleSessionState(battleId, Json.stringify(snapshot(b)));
        }
    }

    // ---- battle.action ----------------------------------------------------

    /**
     * 处理 battle.action（已认证、已通过 payload 形状校验）。客户端数值字段不会被传入这里，更不会转发给 sidecar。
     *
     * @return null 表示已接受并处理；否则为错误码 BATTLE_NOT_FOUND / BATTLE_ACTION_INVALID / RATE_LIMITED / SIDECAR_UNAVAILABLE
     */
    String action(GameHub.Session s, String battleId, String action, String moveId, String itemId) {
        if (!allowAction(s)) {
            return "RATE_LIMITED";
        }
        Battle b = battles.get(s.characterId);
        if (b == null || battleId == null || !b.battleId.equals(battleId)) {
            return "BATTLE_NOT_FOUND";
        }
        b.owner = s;
        // 只组装契约允许的字段；客户端带来的 hp/damage 等数值一律丢弃
        Map<String, Object> fields = new LinkedHashMap<>();
        fields.put("battleId", b.battleId);
        fields.put("action", action);
        switch (action) {
            case "move": {
                if (moveId == null || !moveAvailable(b, moveId)) {
                    return "BATTLE_ACTION_INVALID";
                }
                fields.put("moveId", moveId);
                break;
            }
            case "item": {
                if (itemId == null || !ServerConfig.BALL_IDS.contains(itemId)) {
                    return "BATTLE_ACTION_INVALID";
                }
                if (db.ballCount(b.characterId, itemId) <= 0) {
                    return "BATTLE_ACTION_INVALID";
                }
                if (!db.consumeBall(b.characterId, itemId)) {
                    return "BATTLE_ACTION_INVALID";
                }
                fields.put("itemId", itemId);
                break;
            }
            case "run":
                break;
            default:
                return "BATTLE_ACTION_INVALID";
        }
        Map<String, Object> resp;
        try {
            resp = sidecar.call("action", fields);
        } catch (SidecarClient.SidecarException e) {
            System.err.println("[battle] battle.action 失败（sidecar " + e.code() + "）battle=" + b.battleId + ": " + e.getMessage());
            if (!e.isUnavailable() && "ACTION_INVALID".equals(e.code())) {
                return "BATTLE_ACTION_INVALID";
            }
            abandonBattle(b, "sidecar 不可用: " + e.getMessage());
            return "SIDECAR_UNAVAILABLE";
        }
        List<Object> events = asList(resp.get("events"));
        Map<String, Object> state = asMap(resp.get("state"));
        if (events == null || state == null) {
            System.err.println("[battle] sidecar action 响应缺少 events/state，battle=" + b.battleId);
            abandonBattle(b, "sidecar 响应格式错误");
            return "SIDECAR_UNAVAILABLE";
        }
        b.state = state;
        emitEvents(b, events);
        Map<String, Object> end = asMap(resp.get("end"));
        if (end != null) {
            finishBattle(b, end);
        } else {
            db.updateBattleSessionState(b.battleId, Json.stringify(snapshot(b)));
        }
        return null;
    }

    /** 重连后补发 resume battle.start（若有进行中战斗）。 */
    void sendResume(GameHub.Session s) {
        Battle b = battles.get(s.characterId);
        if (b == null) {
            return;
        }
        b.owner = s;
        sendStart(b, true, b.nextSeq - 1);
    }

    /** 关服：内存战斗丢弃（battle_sessions 的 ended_at 留给下次启动标为放弃）。 */
    void onShutdown() {
        if (!battles.isEmpty()) {
            System.err.println("[battle] 关服时有 " + battles.size()
                    + " 场进行中战斗未结算（battle_sessions 保留，下次启动标 ended_at=now 放弃，battle_log 已留）");
        }
        battles.clear();
        steps.clear();
    }

    // ---- frames -----------------------------------------------------------

    private void sendStart(Battle b, boolean resume, long lastSeq) {
        Map<String, Object> st = b.state;
        Map<String, Object> selfSt = asMap(st.get("self"));
        Map<String, Object> oppSt = asMap(st.get("opponent"));
        if (selfSt == null || oppSt == null) {
            throw new IllegalStateException("battle state 缺少 self/opponent");
        }
        Map<String, Object> selfOut = new LinkedHashMap<>();
        if (!resume) {
            // 开战帧：species/level/hp/maxHp 取 party 槽 0（已回满），moves/status 取 sidecar state
            Db.PartyRow lead = db.partySlot0(b.characterId);
            if (lead != null) {
                selfOut.put("speciesId", lead.speciesId());
                selfOut.put("level", (long) lead.level());
                selfOut.put("hp", (long) lead.hp());
                selfOut.put("maxHp", (long) lead.maxHp());
            }
        }
        if (!selfOut.containsKey("speciesId")) {
            selfOut.put("speciesId", selfSt.get("speciesId"));
            selfOut.put("level", selfSt.get("level"));
            selfOut.put("hp", selfSt.get("hp"));
            selfOut.put("maxHp", selfSt.get("maxHp"));
        }
        selfOut.put("status", selfSt.get("status"));
        List<Object> moves = asList(selfSt.get("moves"));
        selfOut.put("moves", moves != null ? moves : new ArrayList<>());
        Map<String, Object> oppOut = new LinkedHashMap<>();
        oppOut.put("speciesId", oppSt.get("speciesId"));
        oppOut.put("level", oppSt.get("level"));
        oppOut.put("hp", oppSt.get("hp"));
        oppOut.put("maxHp", oppSt.get("maxHp"));
        oppOut.put("status", oppSt.get("status"));
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("battleId", b.battleId);
        payload.put("kind", "wild");
        payload.put("self", selfOut);
        payload.put("opponent", oppOut);
        payload.put("turn", st.get("turn"));
        payload.put("resume", resume);
        payload.put("lastSeq", lastSeq);
        payload.put("balls", db.ballCounts(b.characterId));
        b.owner.conn.sendText(Json.stringify(GameHub.envelope(hub.nextId(), "battle.start", payload)));
    }

    /** 把 sidecar 返回的 events 依次发成 battle.event 并写 battle_log；seq 从 0 单调递增。 */
    private void emitEvents(Battle b, List<Object> events) {
        for (Object ev : events) {
            if (!(ev instanceof Map)) {
                continue;
            }
            long seq = b.nextSeq++;
            long now = System.currentTimeMillis();
            Map<String, Object> payload = Json.obj("battleId", b.battleId, "seq", seq, "event", ev);
            b.owner.conn.sendText(Json.stringify(GameHub.envelope(hub.nextId(), "battle.event", payload)));
            db.insertBattleLog(b.battleId, seq, now, Json.stringify(ev));
        }
    }

    /** 结束一场战斗：发 battle.end，写回 party 槽 0 hp、捕获入队、落库 battle_sessions，清内存引用。 */
    private void finishBattle(Battle b, Map<String, Object> end) {
        Map<String, Object> endState = asMap(end.get("state"));
        Object resultObj = end.get("result");
        String result = resultObj instanceof String r && !r.isBlank() ? r : "win";
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("battleId", b.battleId);
        payload.put("result", result);
        payload.put("state", endState != null ? endState : new LinkedHashMap<String, Object>());
        b.owner.conn.sendText(Json.stringify(GameHub.envelope(hub.nextId(), "battle.end", payload)));
        long now = System.currentTimeMillis();
        if (endState != null) {
            Map<String, Object> self = asMap(endState.get("self"));
            if (self != null && self.get("hp") instanceof Number hp) {
                db.updatePartySlot0Hp(b.characterId, Math.max(0, (int) Math.round(hp.doubleValue())));
            }
            Map<String, Object> caught = asMap(endState.get("caught"));
            if (caught != null) {
                String sp = caught.get("speciesId") instanceof String str ? str : null;
                int level = intValue(caught.get("level"), 0);
                int hp = intValue(caught.get("hp"), 0);
                int maxHp = intValue(caught.get("maxHp"), 0);
                if (sp != null && !sp.isBlank() && level >= 1 && maxHp >= 1) {
                    int hpClamped = Math.max(0, Math.min(hp, maxHp));
                    boolean added = db.addPartyMember(b.characterId, sp, level, hpClamped, maxHp);
                    if (!added) {
                        System.err.println("[battle] 队伍已满 " + ServerConfig.PARTY_MAX + "，捕获的 " + sp
                                + " 仅保留在 battle.end.state.caught（battle=" + b.battleId + "）");
                    }
                } else {
                    System.err.println("[battle] battle.end.state.caught 字段不完整，忽略入队（battle=" + b.battleId + "）");
                }
            }
            b.state = endState;
        }
        db.endBattleSession(b.battleId, Json.stringify(snapshot(b)), now);
        battles.remove(b.characterId);
    }

    private void abandonBattle(Battle b, String reason) {
        System.err.println("[battle] 放弃进行中战斗 battle=" + b.battleId + " character=" + b.characterId + ": " + reason);
        try {
            db.endBattleSession(b.battleId, Json.stringify(snapshot(b)), System.currentTimeMillis());
        } catch (RuntimeException e) {
            System.err.println("[battle] 放弃战斗写库失败 battle=" + b.battleId + ": " + e.getMessage());
        }
        battles.remove(b.characterId);
    }

    /** battle_sessions.state 的快照：turn/self/opponent/caught/seq/seed/balls。 */
    private Map<String, Object> snapshot(Battle b) {
        Map<String, Object> snap = new LinkedHashMap<>();
        Map<String, Object> st = b.state;
        if (st != null) {
            snap.put("turn", st.get("turn"));
            if (st.containsKey("turns")) {
                snap.put("turns", st.get("turns"));
            }
            snap.put("self", st.get("self"));
            snap.put("opponent", st.get("opponent"));
            if (st.containsKey("caught")) {
                snap.put("caught", st.get("caught"));
            }
        }
        snap.put("seq", b.nextSeq - 1);
        snap.put("seed", b.seed);
        snap.put("balls", db.ballCounts(b.characterId));
        return snap;
    }

    // ---- helpers ----------------------------------------------------------

    private String newBattleId() {
        byte[] bytes = new byte[4];
        random.nextBytes(bytes);
        return "b-" + Db.toHex(bytes);
    }

    private static boolean moveAvailable(Battle b, String moveId) {
        Map<String, Object> self = b.state == null ? null : asMap(b.state.get("self"));
        List<Object> moves = self == null ? null : asList(self.get("moves"));
        if (moves == null) {
            return false;
        }
        for (Object o : moves) {
            Map<String, Object> m = asMap(o);
            if (m != null && moveId.equals(m.get("id"))) {
                int pp = intValue(m.get("pp"), 0);
                return pp > 0;
            }
        }
        return false;
    }

    /** battle.action 滑动窗口限速（每连接 20 次 / 10 秒）。 */
    private static boolean allowAction(GameHub.Session s) {
        long now = System.nanoTime();
        long window = ServerConfig.BATTLE_ACTION_WINDOW_MS * 1_000_000L;
        while (!s.battleActionNanos.isEmpty() && now - s.battleActionNanos.peekFirst() >= window) {
            s.battleActionNanos.pollFirst();
        }
        if (s.battleActionNanos.size() >= ServerConfig.BATTLE_MAX_ACTIONS) {
            return false;
        }
        s.battleActionNanos.addLast(now);
        return true;
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> asMap(Object o) {
        return o instanceof Map ? (Map<String, Object>) o : null;
    }

    @SuppressWarnings("unchecked")
    private static List<Object> asList(Object o) {
        return o instanceof List ? (List<Object>) o : null;
    }

    private static int intValue(Object o, int dflt) {
        if (o instanceof Number n) {
            return (int) Math.round(n.doubleValue());
        }
        return dflt;
    }
}
