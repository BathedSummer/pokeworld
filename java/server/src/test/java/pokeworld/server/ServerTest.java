package pokeworld.server;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.WebSocket;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.Statement;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.stream.Stream;

/**
 * End-to-end tests for the G2 authoritative server. Plain {@code main} (no JUnit).
 *
 * <p>Starts a real {@link GameServer} on a free ephemeral port with a temporary SQLite file and
 * drives it through real WebSocket connections. Exits with status 0 only when every check
 * passes. Usage: {@code java -cp ... pokeworld.server.ServerTest [--keep-db]}.</p>
 */
public final class ServerTest {
    private static final long RECV_TIMEOUT_MS = 5000;
    private static final long SILENCE_MS = 300;

    private static int passed = 0;
    private static final List<String> failed = new ArrayList<>();

    private ServerTest() {
    }

    // ---- tiny assertion kit -------------------------------------------------------------------

    private static void section(String name) {
        System.out.println("== " + name);
    }

    private static void check(String name, boolean condition) {
        if (condition) {
            passed++;
            System.out.println("  PASS " + name);
        } else {
            failed.add(name);
            System.out.println("  FAIL " + name);
        }
    }

    private static void checkEq(String name, Object actual, Object expected) {
        boolean ok = expected == null ? actual == null : expected.equals(actual);
        if (ok) {
            passed++;
            System.out.println("  PASS " + name);
        } else {
            failed.add(name + " (expected=" + expected + ", actual=" + actual + ")");
            System.out.println("  FAIL " + name + " expected=" + expected + " actual=" + actual);
        }
    }

    private static void checkNear(String name, double actual, double expected) {
        boolean ok = Math.abs(actual - expected) <= 1e-6;
        if (ok) {
            passed++;
            System.out.println("  PASS " + name);
        } else {
            failed.add(name + " (expected=" + expected + ", actual=" + actual + ")");
            System.out.println("  FAIL " + name + " expected=" + expected + " actual=" + actual);
        }
    }

    // ---- JSON helpers -------------------------------------------------------------------------

    private static JsonObject obj(Object... kv) {
        JsonObject o = new JsonObject();
        for (int i = 0; i + 1 < kv.length; i += 2) {
            o.addProperty(String.valueOf(kv[i]), String.valueOf(kv[i + 1]));
        }
        return o;
    }

    private static JsonObject pos(double x, double y, double z) {
        JsonObject p = new JsonObject();
        p.addProperty("x", x);
        p.addProperty("y", y);
        p.addProperty("z", z);
        return p;
    }

    private static JsonObject movePayload(long seq, double x, double y, double z, double yaw) {
        JsonObject p = new JsonObject();
        p.addProperty("seq", seq);
        p.add("pos", pos(x, y, z));
        p.addProperty("yaw", yaw);
        return p;
    }

    private static JsonObject payload(JsonObject env) {
        return env.getAsJsonObject("payload");
    }

    private static String str(JsonObject o, String field) {
        JsonElement e = o.get(field);
        return e == null || e.isJsonNull() ? null : e.getAsString();
    }

    private static long lng(JsonObject o, String field) {
        return o.get(field).getAsLong();
    }

    private static double dbl(JsonObject o, String field) {
        return o.get(field).getAsDouble();
    }

    private static void checkPos(String name, JsonObject posObj, double x, double y, double z) {
        checkNear(name + ".x", dbl(posObj, "x"), x);
        checkNear(name + ".y", dbl(posObj, "y"), y);
        checkNear(name + ".z", dbl(posObj, "z"), z);
    }

    // ---- WebSocket test client ----------------------------------------------------------------

    private static final class TestClient implements WebSocket.Listener {
        final String tag;
        private final HttpClient http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
        private final BlockingQueue<String> inbox = new LinkedBlockingQueue<>();
        private final Object sendLock = new Object();
        private final StringBuilder partial = new StringBuilder();
        private WebSocket ws;
        private final AtomicInteger counter = new AtomicInteger();
        volatile String closeReason;

        TestClient(String tag) {
            this.tag = tag;
        }

        TestClient connect(int port) throws Exception {
            ws = http.newWebSocketBuilder()
                    .connectTimeout(Duration.ofSeconds(5))
                    .buildAsync(URI.create("ws://127.0.0.1:" + port + "/"), this)
                    .get(5, TimeUnit.SECONDS);
            return this;
        }

        @Override
        public void onOpen(WebSocket webSocket) {
            webSocket.request(1);
        }

        @Override
        public CompletionStage<?> onText(WebSocket webSocket, CharSequence data, boolean last) {
            synchronized (partial) {
                partial.append(data);
                if (last) {
                    inbox.add(partial.toString());
                    partial.setLength(0);
                }
            }
            webSocket.request(1);
            return null;
        }

        @Override
        public CompletionStage<?> onClose(WebSocket webSocket, int statusCode, String reason) {
            closeReason = statusCode + " " + reason;
            return null;
        }

        @Override
        public void onError(WebSocket webSocket, Throwable error) {
            closeReason = "error " + error;
        }

        /**
         * Schema v1 requires envelope id to match ^[cs]-[A-Za-z0-9_.-]+$:
         * client ids MUST start with "c-". The tag stays in the middle so
         * failures remain attributable to a client.
         */
        String nextId() {
            return "c-" + tag + "-" + String.format("%06d", counter.incrementAndGet());
        }

        void sendRaw(String text) throws Exception {
            synchronized (sendLock) {
                ws.sendText(text, true).get(5, TimeUnit.SECONDS);
            }
        }

        void send(String id, String type, JsonObject payload) throws Exception {
            JsonObject env = new JsonObject();
            env.addProperty("v", 1);
            env.addProperty("id", id);
            env.addProperty("type", type);
            env.add("payload", payload);
            sendRaw(Protocol.GSON.toJson(env));
        }

        /** Sends with a fresh id and returns that id. */
        String send(String type, JsonObject payload) throws Exception {
            String id = nextId();
            send(id, type, payload);
            return id;
        }

        /** Next raw text message, or null on timeout. Fails the test run if the socket is dead. */
        JsonObject next(long timeoutMs) throws Exception {
            String text = inbox.poll(timeoutMs, TimeUnit.MILLISECONDS);
            if (text == null) {
                if (ws.isOutputClosed() || closeReason != null) {
                    System.out.println("  (" + tag + " socket closed: " + closeReason + ")");
                }
                return null;
            }
            return JsonParser.parseString(text).getAsJsonObject();
        }

        JsonObject expect(String type) throws Exception {
            JsonObject env = next(RECV_TIMEOUT_MS);
            if (env == null) {
                failed.add(tag + ": timed out waiting for " + type);
                System.out.println("  FAIL " + tag + ": timed out waiting for " + type);
                return null;
            }
            String got = str(env, "type");
            if (!type.equals(got)) {
                failed.add(tag + ": expected " + type + " but got " + got + " " + env);
                System.out.println("  FAIL " + tag + ": expected " + type + " but got " + got + " " + env);
                return null;
            }
            return env;
        }

        JsonObject awaitType(String type) throws Exception {
            return expect(type);
        }

        /** Asserts the next error matches ref/code (and protocolCode, null = absent). */
        JsonObject expectError(String refId, String code, String protocolCode) throws Exception {
            JsonObject env = expect("error");
            if (env == null) {
                return null;
            }
            JsonObject p = payload(env);
            checkEq(tag + " error.code (" + code + ")", str(p, "code"), code);
            if (protocolCode != null) {
                checkEq(tag + " error.protocolCode", str(p, "protocolCode"), protocolCode);
            } else {
                check(tag + " error has no protocolCode", !p.has("protocolCode"));
            }
            if (refId != null) {
                checkEq(tag + " error.refId", str(p, "refId"), refId);
            }
            check(tag + " error.message non-empty", str(p, "message") != null && !str(p, "message").isEmpty());
            return env;
        }

        boolean silent(long ms, String what) throws Exception {
            JsonObject env = next(ms);
            if (env != null) {
                failed.add(tag + ": unexpected message during " + what + ": " + env);
                System.out.println("  FAIL " + tag + ": unexpected message during " + what + ": " + env);
                return false;
            }
            return true;
        }

        void close() {
            try {
                ws.sendClose(WebSocket.NORMAL_CLOSURE, "bye").get(5, TimeUnit.SECONDS);
            } catch (Exception e) {
                // best effort
            }
        }
    }

    // ---- DB helpers ---------------------------------------------------------------------------

    private static Connection openDb(Path db) throws Exception {
        return DriverManager.getConnection("jdbc:sqlite:" + db.toAbsolutePath());
    }

    private static String queryString(Path db, String sql, Object... args) throws Exception {
        try (Connection c = openDb(db); PreparedStatement ps = c.prepareStatement(sql)) {
            for (int i = 0; i < args.length; i++) {
                ps.setObject(i + 1, args[i]);
            }
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? rs.getString(1) : null;
            }
        }
    }

    private static double queryDouble(Path db, String sql, Object... args) throws Exception {
        try (Connection c = openDb(db); PreparedStatement ps = c.prepareStatement(sql)) {
            for (int i = 0; i < args.length; i++) {
                ps.setObject(i + 1, args[i]);
            }
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? rs.getDouble(1) : Double.NaN;
            }
        }
    }

    private static void checkDbState(String name, Path db, long characterId, String mapId, double x, double y, double z) throws Exception {
        checkEq(name + ".map_id", queryString(db, "SELECT map_id FROM player_state WHERE character_id = ?", characterId), mapId);
        checkNear(name + ".x", queryDouble(db, "SELECT x FROM player_state WHERE character_id = ?", characterId), x);
        checkNear(name + ".y", queryDouble(db, "SELECT y FROM player_state WHERE character_id = ?", characterId), y);
        checkNear(name + ".z", queryDouble(db, "SELECT z FROM player_state WHERE character_id = ?", characterId), z);
    }

    // ---- G3 battle test helpers ----------------------------------------------------------------

    /**
     * Awaits a {@code battle.start} and validates the common shape (battleId b-*, kind wild,
     * positive turn, self/opponent with speciesId/level/hp/maxHp/moves and hp <= maxHp).
     * Returns the payload or null.
     */
    private static JsonObject awaitBattleStart(TestClient c, String label, String expectedBattleId) throws Exception {
        JsonObject env = c.awaitType("battle.start");
        if (env == null) {
            return null;
        }
        JsonObject p = payload(env);
        String bid = str(p, "battleId");
        if (expectedBattleId != null) {
            checkEq(label + " battle.start battleId", bid, expectedBattleId);
        }
        check(label + " battle.start battleId is b-*", bid != null && bid.startsWith("b-") && bid.length() > 4);
        checkEq(label + " battle.start kind", str(p, "kind"), "wild");
        check(label + " battle.start turn >= 1", p.has("turn") && p.get("turn").isJsonPrimitive()
                && p.get("turn").getAsInt() >= 1);
        JsonObject self = p.get("self") != null && p.get("self").isJsonObject() ? p.getAsJsonObject("self") : null;
        JsonObject opp = p.get("opponent") != null && p.get("opponent").isJsonObject() ? p.getAsJsonObject("opponent") : null;
        check(label + " battle.start self/opponent are objects", self != null && opp != null);
        for (JsonObject sd : new JsonObject[]{self, opp}) {
            if (sd == null) {
                continue;
            }
            boolean shape = str(sd, "speciesId") != null && sd.has("level") && sd.has("hp") && sd.has("maxHp")
                    && sd.get("moves") != null && sd.get("moves").isJsonArray()
                    && sd.get("hp").getAsInt() <= sd.get("maxHp").getAsInt()
                    && sd.get("hp").getAsInt() >= 0;
            check(label + " battleSide shape " + str(sd, "speciesId"), shape);
        }
        return p;
    }

    /** Awaits one battle.event and validates battleId/seq; returns the event object or null. */
    private static JsonObject awaitBattleEvent(TestClient c, String battleId, long expectedSeq) throws Exception {
        JsonObject env = c.awaitType("battle.event");
        if (env == null) {
            return null;
        }
        JsonObject p = payload(env);
        checkEq("battle.event battleId", str(p, "battleId"), battleId);
        JsonElement seqEl = p.get("seq");
        boolean seqOk = seqEl != null && seqEl.isJsonPrimitive() && seqEl.getAsJsonPrimitive().isNumber()
                && seqEl.getAsLong() == expectedSeq;
        checkEq("battle.event seq", seqOk ? String.valueOf(expectedSeq) : String.valueOf(seqEl), String.valueOf(expectedSeq));
        JsonObject ev = p.get("event") != null && p.get("event").isJsonObject() ? p.getAsJsonObject("event") : null;
        check("battle.event has event.type", ev != null && str(ev, "type") != null);
        return ev;
    }

    /**
     * Reads battle.event messages (validating battleId and seq continuity) until a turn event or
     * battle.end. Events are appended to {@code events}; {@code endOut[0]} becomes the battle.end
     * result string (null when a turn event ended the read) and {@code endOut[1]} the payload.
     * Returns the next expected seq.
     */
    private static long readBattleTurn(TestClient c, String battleId, long expectedSeq, List<JsonObject> events,
                                       Object[] endOut) throws Exception {
        endOut[0] = null;
        endOut[1] = null;
        events.clear();
        while (true) {
            JsonObject env = c.next(RECV_TIMEOUT_MS);
            if (env == null) {
                failed.add(c.tag + ": timed out waiting for battle events");
                System.out.println("  FAIL " + c.tag + ": timed out waiting for battle events");
                return expectedSeq;
            }
            String type = str(env, "type");
            JsonObject p = payload(env);
            if ("battle.event".equals(type)) {
                checkEq("battle.event battleId", str(p, "battleId"), battleId);
                JsonElement seqEl = p.get("seq");
                boolean seqOk = seqEl != null && seqEl.isJsonPrimitive() && seqEl.getAsJsonPrimitive().isNumber()
                        && seqEl.getAsLong() == expectedSeq;
                checkEq("battle.event seq continuous", seqOk ? String.valueOf(expectedSeq) : String.valueOf(seqEl),
                        String.valueOf(expectedSeq));
                expectedSeq++;
                JsonObject ev = p.get("event") != null && p.get("event").isJsonObject() ? p.getAsJsonObject("event") : null;
                check("battle.event has event.type", ev != null && str(ev, "type") != null);
                if (ev != null) {
                    events.add(ev);
                    if ("turn".equals(str(ev, "type"))) {
                        return expectedSeq;
                    }
                }
            } else if ("battle.end".equals(type)) {
                checkEq("battle.end battleId", str(p, "battleId"), battleId);
                check("battle.end state is an object", p.get("state") != null && p.get("state").isJsonObject());
                endOut[0] = str(p, "result");
                endOut[1] = p;
                return expectedSeq;
            } else {
                check("unexpected message while waiting for battle events: " + type + " " + env, false);
                return expectedSeq;
            }
        }
    }

    private static TestClient connectAndLogin(int port, String tag, String username, String password,
                                              List<TestClient> clients) throws Exception {
        TestClient c = track(clients, new TestClient(tag).connect(port));
        c.send("auth.login", obj("username", username, "password", password));
        JsonObject auth = c.awaitType("auth.ok");
        check(tag + " auth.ok", auth != null);
        return c;
    }

    private static void drainInitialEvents(TestClient c, String battleId, int count) throws Exception {
        for (int i = 0; i < count; i++) {
            awaitBattleEvent(c, battleId, i + 1);
        }
    }

    /**
     * G3 battle suite (T25..T33) on its own SQLite file and fake sidecar
     * ({@code java/server/src/test/resources/fake-sidecar.js}). The fake sidecar is fully
     * deterministic: wild level 3..5, maxHp = 4*level+10, p1 deals 7, p2 deals 2, p1 moves kill
     * the opponent in 4 (maxHp 22/26) or 5 (maxHp 30) uses.
     */
    private static void runBattleSuite(Path dir, List<TestClient> clients, List<GameServer> servers) throws Exception {
        Path battleDir = dir.resolve("battle");
        Files.createDirectories(battleDir);
        Path battleDb = battleDir.resolve("battle.db");
        Path fakeScriptPath = Path.of("src", "test", "resources", "fake-sidecar.js").toAbsolutePath().normalize();
        if (!Files.isRegularFile(fakeScriptPath)) {
            fakeScriptPath = Path.of("java", "server", "src", "test", "resources", "fake-sidecar.js").toAbsolutePath().normalize();
        }
        String fakeScript = fakeScriptPath.toString();
        Path crashFile = battleDir.resolve("crash.flag");
        Path failCreateFile = battleDir.resolve("fail-create.flag");
        Path stallFile = battleDir.resolve("stall.flag");
        Map<String, String> env = new HashMap<>();
        env.put("FAKE_SIDECAR_CRASH_FILE", crashFile.toString());
        env.put("FAKE_SIDECAR_FAIL_CREATE_FILE", failCreateFile.toString());
        env.put("FAKE_SIDECAR_STALL_FILE", stallFile.toString());
        String user = "battle-ash";
        String pass = "pikachu-password";

        GameServer bs = new GameServer(new ServerConfig("127.0.0.1", freePort(), battleDb.toString())
                .withSidecar("node", fakeScript, env));
        bs.start();
        servers.add(bs);
        int port = bs.getPort();
        System.out.println("battle test server started on 127.0.0.1:" + port + " db=" + battleDb);

        // ---- T25: battle.request -> battle.start + initial events -------------------------------------------------
        section("T25 battle.request creates a wild battle: battle.start, initial events, DB snapshot, resend");
        TestClient c = connectAndLogin(port, "battle-c", user, pass, clients);
        String reqNotInWorld = c.send("battle.request", new JsonObject());
        c.expectError(reqNotInWorld, "NOT_IN_WORLD", null);
        c.send("world.enter", obj("mapId", "placeholder_a"));
        check("T25 world.snapshot received", c.awaitType("world.snapshot") != null);
        String actNoBattle = c.send("battle.action", obj("battleId", "b-none", "action", "move", "moveId", "thunderbolt"));
        c.expectError(actNoBattle, "BATTLE_NOT_FOUND", null);
        String actBadAction = c.send("battle.action", obj("battleId", "b-none", "action", "hack"));
        c.expectError(actBadAction, "BATTLE_ACTION_INVALID", null);

        c.send("battle.request", new JsonObject());
        JsonObject start1 = awaitBattleStart(c, "T25", null);
        String battleId = start1 == null ? null : str(start1, "battleId");
        int oppMaxHp = start1 == null ? -1 : start1.getAsJsonObject("opponent").get("maxHp").getAsInt();
        if (start1 != null) {
            JsonObject self = start1.getAsJsonObject("self");
            JsonObject opp = start1.getAsJsonObject("opponent");
            checkEq("T25 self.speciesId (default team)", str(self, "speciesId"), "pikachu");
            checkEq("T25 self.level", self.get("level").getAsInt(), 5);
            checkEq("T25 self.hp", self.get("hp").getAsInt(), 30);
            checkEq("T25 self.maxHp", self.get("maxHp").getAsInt(), 30);
            checkEq("T25 self.moves size", self.getAsJsonArray("moves").size(), 2);
            checkEq("T25 self.moves[0]", self.getAsJsonArray("moves").get(0).getAsString(), "thunderbolt");
            checkEq("T25 self.moves[1]", self.getAsJsonArray("moves").get(1).getAsString(), "quickattack");
            checkEq("T25 opponent.speciesId (map placeholder_a -> rattata)", str(opp, "speciesId"), "rattata");
            int oppLevel = opp.get("level").getAsInt();
            check("T25 opponent.level in 3..5", oppLevel >= 3 && oppLevel <= 5);
            checkEq("T25 opponent.hp == maxHp at start", opp.get("hp").getAsInt(), opp.get("maxHp").getAsInt());
            checkEq("T25 opponent.maxHp = 4*level+10 (fake sidecar)", opp.get("maxHp").getAsInt(), 4 * oppLevel + 10);
            check("T25 opponent.moves present", opp.getAsJsonArray("moves").size() >= 1);
            checkEq("T25 turn 1", start1.get("turn").getAsInt(), 1);
            check("T25 self has no status field while healthy", !self.has("status"));
        }
        if (battleId != null) {
            String[] initTypes = {"turn", "switch", "switch"};
            for (int i = 0; i < initTypes.length; i++) {
                JsonObject ev = awaitBattleEvent(c, battleId, i + 1);
                if (ev != null) {
                    checkEq("T25 initial event " + (i + 1) + " type", str(ev, "type"), initTypes[i]);
                }
            }
            String snapJson = queryString(battleDb, "SELECT state_json FROM battle_sessions WHERE id = ?", battleId);
            check("T25 DB battle_sessions row holds snapshot (battleId/seed/p1/p2/actions)", snapJson != null
                    && snapJson.contains(battleId) && snapJson.contains("\"seed\"") && snapJson.contains("\"p1\"")
                    && snapJson.contains("\"p2\"") && snapJson.contains("\"actions\"") && snapJson.contains("\"turn\":1"));
            checkEq("T25 DB battle_sessions row belongs to the character",
                    queryString(battleDb, "SELECT ch.name FROM battle_sessions bs JOIN characters ch ON ch.id = bs.character_id WHERE bs.id = ?", battleId),
                    user);
            // second battle.request while a battle is active: resend the snapshot, no new events
            c.send("battle.request", new JsonObject());
            JsonObject resent = awaitBattleStart(c, "T25-resend", battleId);
            check("T25 resend keeps turn 1", resent != null && resent.get("turn").getAsInt() == 1);
            check("T25 resend emits no duplicate events", c.silent(SILENCE_MS, "battle.request resend"));
        }

        // ---- T26: move advances the turn; invalid choices; forged numbers ignored ----------------------------------
        section("T26 battle.action move -> events in seq order -> turn 2; invalid choices and forged numbers");
        long seq = 1;
        if (battleId != null) {
            seq = 4;
            String badMoveId = c.send("battle.action", obj("battleId", battleId, "action", "move", "moveId", "tackle"));
            c.expectError(badMoveId, "BATTLE_ACTION_INVALID", null);
            String missingMoveId = c.send("battle.action", obj("battleId", battleId, "action", "move"));
            c.expectError(missingMoveId, "BATTLE_ACTION_INVALID", null);
            String wrongBattle = c.send("battle.action", obj("battleId", "b-deadbeef", "action", "move", "moveId", "thunderbolt"));
            c.expectError(wrongBattle, "BATTLE_NOT_FOUND", null);
            String badItem = c.send("battle.action", obj("battleId", battleId, "action", "item", "itemId", "potion"));
            c.expectError(badItem, "BATTLE_ACTION_INVALID", null);
            String missingItem = c.send("battle.action", obj("battleId", battleId, "action", "item"));
            c.expectError(missingItem, "BATTLE_ACTION_INVALID", null);
            JsonObject switchSlot = new JsonObject();
            switchSlot.addProperty("battleId", battleId);
            switchSlot.addProperty("action", "switch");
            switchSlot.addProperty("slot", 1);
            String badSwitch = c.send("battle.action", switchSlot);
            c.expectError(badSwitch, "BATTLE_ACTION_INVALID", null);
            check("T26 failed validations emitted no battle messages", c.silent(150, "after invalid actions"));

            JsonObject forged = obj("battleId", battleId, "action", "move", "moveId", "thunderbolt");
            forged.addProperty("damage", 999);
            forged.addProperty("hp", 0);
            forged.addProperty("opponentHp", 0);
            forged.addProperty("seq", 999);
            c.send("battle.action", forged);
            Object[] turnOut = new Object[2];
            List<JsonObject> events = new ArrayList<>();
            seq = readBattleTurn(c, battleId, seq, events, turnOut);
            check("T26 move round did not end the battle", turnOut[0] == null);
            checkEq("T26 events in one move round (move/damage/move/damage/turn)", seq - 4L, 5L);
            JsonObject p2Damage = null;
            JsonObject p1Damage = null;
            JsonObject p2Move = null;
            for (JsonObject ev : events) {
                String t = str(ev, "type");
                if ("damage".equals(t) && "p2".equals(str(ev, "target"))) {
                    p2Damage = ev;
                }
                if ("damage".equals(t) && "p1".equals(str(ev, "target"))) {
                    p1Damage = ev;
                }
                if ("move".equals(t) && "p2".equals(str(ev, "side"))) {
                    p2Move = ev;
                }
            }
            check("T26 damage to opponent is exactly 7 (client numbers ignored)", p2Damage != null
                    && p2Damage.get("amount").getAsInt() == 7);
            checkEq("T26 opponent hp after first move", p2Damage == null ? -1 : p2Damage.get("hp").getAsInt(), oppMaxHp - 7);
            checkEq("T26 opponent maxHp unchanged in damage event", p2Damage == null ? -1 : p2Damage.get("maxHp").getAsInt(), oppMaxHp);
            check("T26 opponent hit back for 2", p1Damage != null && p1Damage.get("amount").getAsInt() == 2
                    && p1Damage.get("hp").getAsInt() == 28);
            check("T26 opponent move event names its move", p2Move != null && str(p2Move, "move") != null);
            JsonObject lastEvent = events.isEmpty() ? null : events.get(events.size() - 1);
            check("T26 last event is turn 2", lastEvent != null && "turn".equals(str(lastEvent, "type"))
                    && lastEvent.get("turn").getAsInt() == 2);

            c.send("battle.request", new JsonObject());
            JsonObject afterMove = awaitBattleStart(c, "T26-state", battleId);
            if (afterMove != null) {
                checkEq("T26 snapshot turn 2", afterMove.get("turn").getAsInt(), 2);
                checkEq("T26 snapshot self.hp 28", afterMove.getAsJsonObject("self").get("hp").getAsInt(), 28);
                checkEq("T26 snapshot opponent.hp", afterMove.getAsJsonObject("opponent").get("hp").getAsInt(), oppMaxHp - 7);
            }
            check("T26 snapshot resend emits no events", c.silent(150, "T26 snapshot resend"));
            String movedSnap = queryString(battleDb, "SELECT state_json FROM battle_sessions WHERE id = ?", battleId);
            check("T26 DB snapshot updated (turn 2, move recorded, lastSentSeq 8)", movedSnap != null
                    && movedSnap.contains("\"turn\":2") && movedSnap.contains("\"moveId\":\"thunderbolt\"")
                    && movedSnap.contains("\"lastSentSeq\":8") && movedSnap.contains("\"captureAttempts\":0"));
        }

        // ---- T27: run ----------------------------------------------------------------------------------------------
        section("T27 battle.action run settles server-side with result=run");
        if (battleId != null) {
            c.send("battle.action", obj("battleId", battleId, "action", "run"));
            JsonObject end = c.awaitType("battle.end");
            if (end != null) {
                JsonObject ep = payload(end);
                checkEq("T27 battle.end battleId", str(ep, "battleId"), battleId);
                checkEq("T27 battle.end result", str(ep, "result"), "run");
                JsonObject st = ep.get("state") != null && ep.get("state").isJsonObject() ? ep.getAsJsonObject("state") : null;
                checkEq("T27 battle.end state.reason", st == null ? null : str(st, "reason"), "run");
                checkEq("T27 battle.end state.turn", st == null ? -1 : st.get("turn").getAsInt(), 2);
                checkEq("T27 battle.end state.opponent.hp", st == null ? -1
                        : st.getAsJsonObject("opponent").get("hp").getAsInt(), oppMaxHp - 7);
            }
            check("T27 run sends no battle.event after the server-settled battle.end", c.silent(200, "after run"));
            check("T27 DB battle_sessions row removed", queryDouble(battleDb,
                    "SELECT COUNT(*) FROM battle_sessions WHERE id = ?", battleId) == 0.0);
            checkEq("T27 DB battle_results result run", queryString(battleDb,
                    "SELECT result FROM battle_results WHERE battle_id = ?", battleId), "run");
            checkEq("T27 DB battle_results reason run", queryString(battleDb,
                    "SELECT reason FROM battle_results WHERE battle_id = ?", battleId), "run");
            String afterRun = c.send("battle.action", obj("battleId", battleId, "action", "move", "moveId", "thunderbolt"));
            c.expectError(afterRun, "BATTLE_NOT_FOUND", null);
            check("T27 action after run emits nothing else", c.silent(100, "after post-run action error"));
        }

        // ---- T28: capture ------------------------------------------------------------------------------------------
        section("T28 battle.action item pokeball -> deterministic capture; full HP never captures");
        if (battleId != null) {
            c.send("battle.request", new JsonObject());
            JsonObject cs = awaitBattleStart(c, "T28", null);
            String capBattle = cs == null ? null : str(cs, "battleId");
            check("T28 new battle created after run (new battleId)", capBattle != null && !capBattle.equals(battleId));
            int capOppMax = cs == null ? -1 : cs.getAsJsonObject("opponent").get("maxHp").getAsInt();
            if (capBattle != null) {
                drainInitialEvents(c, capBattle, 3);
                c.send("battle.action", obj("battleId", capBattle, "action", "move", "moveId", "quickattack"));
                Object[] capTurn = new Object[2];
                List<JsonObject> capEvents = new ArrayList<>();
                long capSeq = readBattleTurn(c, capBattle, 4, capEvents, capTurn);
                check("T28 move round leaves the battle running", capTurn[0] == null);
                checkEq("T28 next seq after one move round", capSeq, 9L);
                int capHp = capOppMax - 7;
                int successAt = -1;
                for (int attempt = 1; attempt <= 100; attempt++) {
                    if (BattleRules.captureSucceeds(capBattle, attempt, capHp, capOppMax)) {
                        successAt = attempt;
                        break;
                    }
                }
                check("T28 capture becomes possible below full HP within 100 attempts", successAt > 0);
                if (successAt > 0) {
                    List<String> missRefs = new ArrayList<>();
                    for (int attempt = 1; attempt < successAt; attempt++) {
                        missRefs.add(c.send("battle.action", obj("battleId", capBattle, "action", "item", "itemId", "pokeball")));
                    }
                    for (String ref : missRefs) {
                        c.expectError(ref, Protocol.ERR_BATTLE_CAPTURE_MISSED, null);
                    }
                    check("T28 failed capture attempts advance nothing (no battle.event/battle.end before the throw)",
                            c.silent(200, "failed capture attempts"));
                    c.send("battle.action", obj("battleId", capBattle, "action", "item", "itemId", "pokeball"));
                    JsonObject cend = c.awaitType("battle.end");
                    if (cend != null) {
                        JsonObject ep = payload(cend);
                        checkEq("T28 battle.end battleId", str(ep, "battleId"), capBattle);
                        checkEq("T28 battle.end result", str(ep, "result"), "capture");
                        JsonObject st = ep.get("state") != null && ep.get("state").isJsonObject()
                                ? ep.getAsJsonObject("state") : null;
                        checkEq("T28 battle.end state.opponent.hp", st == null ? -1
                                : st.getAsJsonObject("opponent").get("hp").getAsInt(), capHp);
                    }
                    checkEq("T28 DB battle_results result capture", queryString(battleDb,
                            "SELECT result FROM battle_results WHERE battle_id = ?", capBattle), "capture");
                    check("T28 DB battle_sessions row removed after capture", queryDouble(battleDb,
                            "SELECT COUNT(*) FROM battle_sessions WHERE id = ?", capBattle) == 0.0);
                }
            }
            // full HP: captureChance is 0, so no number of balls can succeed
            c.send("battle.request", new JsonObject());
            JsonObject fs = awaitBattleStart(c, "T28-full", null);
            String fullBattle = fs == null ? null : str(fs, "battleId");
            if (fullBattle != null) {
                drainInitialEvents(c, fullBattle, 3);
                for (int i = 0; i < 20; i++) {
                    String ref = c.send("battle.action", obj("battleId", fullBattle, "action", "item", "itemId", "pokeball"));
                    c.expectError(ref, Protocol.ERR_BATTLE_CAPTURE_MISSED, null);
                }
                check("T28 pokeball at full HP never captures (20 attempts, 20 misses)", c.silent(250, "full-HP capture attempts"));
                c.send("battle.request", new JsonObject());
                JsonObject still = awaitBattleStart(c, "T28-full-resend", fullBattle);
                check("T28 full-HP battle still active at turn 1", still != null && still.get("turn").getAsInt() == 1
                        && still.getAsJsonObject("opponent").get("hp").getAsInt() == still.getAsJsonObject("opponent").get("maxHp").getAsInt());
                String fullSnap = queryString(battleDb, "SELECT state_json FROM battle_sessions WHERE id = ?", fullBattle);
                check("T28 DB snapshot counted 20 failed attempts", fullSnap != null && fullSnap.contains("\"captureAttempts\":20"));
            }
        }

        // ---- T29: not your turn (stalled engine) -------------------------------------------------------------------
        section("T29 battle.action while the engine waits for the opponent -> BATTLE_ACTION_INVALID, run still works");
        if (battleId != null) {
            String active = queryString(battleDb, "SELECT id FROM battle_sessions LIMIT 1");
            if (active != null) {
                Files.writeString(stallFile, "stall");
                c.send("battle.action", obj("battleId", active, "action", "move", "moveId", "thunderbolt"));
                check("T29 stalled move emits no events", c.silent(250, "stalled move"));
                String notYourTurn = c.send("battle.action", obj("battleId", active, "action", "move", "moveId", "thunderbolt"));
                c.expectError(notYourTurn, "BATTLE_ACTION_INVALID", null);
                String notYourTurnItem = c.send("battle.action", obj("battleId", active, "action", "item", "itemId", "pokeball"));
                c.expectError(notYourTurnItem, "BATTLE_ACTION_INVALID", null);
                c.send("battle.request", new JsonObject());
                JsonObject stalledSnap = awaitBattleStart(c, "T29", active);
                check("T29 rejected actions did not advance the turn", stalledSnap != null && stalledSnap.get("turn").getAsInt() == 1);
                Files.deleteIfExists(stallFile);
                c.send("battle.action", obj("battleId", active, "action", "run"));
                JsonObject end = c.awaitType("battle.end");
                check("T29 run settles even while the engine waits for the opponent", end != null
                        && "run".equals(str(payload(end), "result")));
                check("T29 no events after run", c.silent(150, "T29 after run"));
            }
        }

        // ---- T30: disconnect / reconnect resend --------------------------------------------------------------------
        section("T30 world.enter after reconnect resends battle.start from battle.state, no replayed events");
        String reconnectBattle = null;
        if (battleId != null) {
            c.send("battle.request", new JsonObject());
            JsonObject rs = awaitBattleStart(c, "T30", null);
            reconnectBattle = rs == null ? null : str(rs, "battleId");
            int rsOppMax = rs == null ? -1 : rs.getAsJsonObject("opponent").get("maxHp").getAsInt();
            if (reconnectBattle != null) {
                drainInitialEvents(c, reconnectBattle, 3);
                c.send("battle.action", obj("battleId", reconnectBattle, "action", "move", "moveId", "thunderbolt"));
                Object[] to = new Object[2];
                List<JsonObject> evs = new ArrayList<>();
                readBattleTurn(c, reconnectBattle, 4, evs, to);
                c.close();
                Thread.sleep(400);
                TestClient c2 = connectAndLogin(port, "battle-c2", user, pass, clients);
                c2.send("world.enter", obj("mapId", "placeholder_a"));
                check("T30 reconnect world.snapshot", c2.awaitType("world.snapshot") != null);
                JsonObject resend = awaitBattleStart(c2, "T30-resend", reconnectBattle);
                if (resend != null) {
                    checkEq("T30 resend turn 2", resend.get("turn").getAsInt(), 2);
                    checkEq("T30 resend self.hp 28", resend.getAsJsonObject("self").get("hp").getAsInt(), 28);
                    checkEq("T30 resend opponent.hp", resend.getAsJsonObject("opponent").get("hp").getAsInt(), rsOppMax - 7);
                    checkEq("T30 resend self.moves", resend.getAsJsonObject("self").getAsJsonArray("moves").get(0).getAsString(), "thunderbolt");
                }
                check("T30 resend does not replay battle.event", c2.silent(250, "after battle.start resend"));
                // the battle is live on the new connection and continues where it stopped
                c2.send("battle.action", obj("battleId", reconnectBattle, "action", "move", "moveId", "thunderbolt"));
                Object[] to2 = new Object[2];
                List<JsonObject> evs2 = new ArrayList<>();
                long afterSeq = readBattleTurn(c2, reconnectBattle, 9, evs2, to2);
                check("T30 action after reconnect advances the turn", to2[0] == null && afterSeq > 9);
                // finish it
                c2.send("battle.action", obj("battleId", reconnectBattle, "action", "run"));
                JsonObject end = c2.awaitType("battle.end");
                check("T30 run after reconnect", end != null && "run".equals(str(payload(end), "result"))
                        && reconnectBattle.equals(str(payload(end), "battleId")));
                check("T30 no delayed events after run", c2.silent(150, "T30 after run"));
            }
        }

        // ---- T31: sidecar crash does not crash the server -----------------------------------------------------------------
        section("T31 sidecar crash abandons the battle, tells the player, keeps the world alive");
        TestClient c2 = null;
        for (TestClient cl : clients) {
            if (cl.tag.equals("battle-c2")) {
                c2 = cl;
            }
        }
        if (c2 != null && battleId != null) {
            c2.send("battle.request", new JsonObject());
            JsonObject crashStart = awaitBattleStart(c2, "T31", null);
            String crashBattle = crashStart == null ? null : str(crashStart, "battleId");
            if (crashBattle != null) {
                drainInitialEvents(c2, crashBattle, 3);
                Files.writeString(crashFile, "crash");
                JsonObject err = c2.awaitType("error");
                if (err != null) {
                    JsonObject ep = payload(err);
                    checkEq("T31 error.code on sidecar crash", str(ep, "code"), "BATTLE_UNAVAILABLE");
                    checkEq("T31 error.message hides engine detail", str(ep, "message"), "battle engine unavailable");
                    check("T31 error.message contains no engine internals", !str(ep, "message").contains("exit=")
                            && !str(ep, "message").contains("SECRET"));
                    check("T31 error has no protocolCode", !ep.has("protocolCode"));
                }
                check("T31 sidecar crash emits no battle.end", c2.silent(200, "after crash error"));
                checkEq("T31 DB result abandoned", queryString(battleDb,
                        "SELECT result FROM battle_results WHERE battle_id = ?", crashBattle), "abandoned");
                checkEq("T31 DB reason sidecar_lost", queryString(battleDb,
                        "SELECT reason FROM battle_results WHERE battle_id = ?", crashBattle), "sidecar_lost");
                check("T31 DB battle_sessions empty after crash", queryDouble(battleDb,
                        "SELECT COUNT(*) FROM battle_sessions") == 0.0);
                c2.send("battle.action", obj("battleId", crashBattle, "action", "move", "moveId", "thunderbolt"));
                c2.expectError(null, "BATTLE_NOT_FOUND", null);
                c2.send("battle.request", new JsonObject());
                c2.expectError(null, "BATTLE_UNAVAILABLE", null);
                // the world is still fully alive
                c2.send("ping", obj("nonce", "after-crash"));
                JsonObject pong = c2.awaitType("pong");
                check("T31 server answers ping after sidecar crash", pong != null
                        && "after-crash".equals(str(payload(pong), "nonce")));
                JsonObject move = movePayload(0, 2.2, 0, 7, 0);
                c2.send("player.move", move);
                check("T31 player.move still works after sidecar crash", c2.silent(150, "T31 move (no echo)"));
                Files.deleteIfExists(crashFile);
            }
        }
        bs.stop();
        check("T31 server stop with dead sidecar returns cleanly", true);

        // ---- T32: restart recovers a working engine; stale snapshots are harmless ------------------------------------------
        section("T32 restart with a healthy sidecar: new battles work; stale battle_sessions cleared at startup");
        Path bs2Db = battleDb;
        check("T32 DB has abandoned results from the crashed battle", queryDouble(bs2Db,
                "SELECT COUNT(*) FROM battle_results WHERE result = 'abandoned'") >= 1.0);
        Files.writeString(battleDir.resolve("battle-sessions-marker.txt"), "marker");
        GameServer bs2 = new GameServer(new ServerConfig("127.0.0.1", freePort(), bs2Db.toString())
                .withSidecar("node", fakeScript, env));
        bs2.start();
        servers.add(bs2);
        int port2 = bs2.getPort();
        TestClient c3 = connectAndLogin(port2, "battle-c3", user, pass, clients);
        c3.send("world.enter", obj("mapId", "placeholder_b"));
        check("T32 world.snapshot on restarted server", c3.awaitType("world.snapshot") != null);
        check("T32 no battle.start for the abandoned battle", c3.silent(200, "after restart enter"));
        c3.send("battle.request", new JsonObject());
        JsonObject startB = awaitBattleStart(c3, "T32", null);
        String battleB = startB == null ? null : str(startB, "battleId");
        if (startB != null) {
            checkEq("T32 map placeholder_b -> pidgey", str(startB.getAsJsonObject("opponent"), "speciesId"), "pidgey");
            check("T32 new battle after restart is a fresh battleId", battleB != null && !battleB.equals(battleId));
        }
        if (battleB != null) {
            drainInitialEvents(c3, battleB, 3);
            checkEq("T32 DB battle_sessions has exactly one active row for the new battle", queryString(battleDb,
                    "SELECT id FROM battle_sessions"), battleB);
        }

        // ---- T33: engine errors are not leaked; battles of two characters stay independent ------------------------------------
        section("T33 engine create failure hides internal detail; two characters' events stay separate");
        TestClient c4 = connectAndLogin(port2, "battle-c4", "battle-misty", "starmie-password", clients);
        c4.send("world.enter", obj("mapId", "placeholder_a"));
        check("T33 battle-c4 world.snapshot", c4.awaitType("world.snapshot") != null);
        Files.writeString(failCreateFile, "fail");
        c4.send("battle.request", new JsonObject());
        JsonObject failErr = c4.awaitType("error");
        if (failErr != null) {
            JsonObject ep = payload(failErr);
            checkEq("T33 error.code on engine create failure", str(ep, "code"), "BATTLE_UNAVAILABLE");
            checkEq("T33 error.message hides engine detail", str(ep, "message"), "battle engine unavailable");
            check("T33 error.message does not leak SECRET_INTERNAL_DETAIL", !str(ep, "message").contains("SECRET_INTERNAL_DETAIL"));
        }
        check("T33 failed create leaves no new battle_sessions row", queryDouble(battleDb,
                "SELECT COUNT(*) FROM battle_sessions") == (battleB == null ? 0.0 : 1.0));
        Files.deleteIfExists(failCreateFile);
        c4.send("battle.request", new JsonObject());
        JsonObject start4 = awaitBattleStart(c4, "T33", null);
        String battle4 = start4 == null ? null : str(start4, "battleId");
        if (start4 != null) {
            checkEq("T33 create works again after the failure clears (rattata)", str(start4.getAsJsonObject("opponent"), "speciesId"), "rattata");
        }
        if (battle4 != null) {
            drainInitialEvents(c4, battle4, 3);
            if (battleB != null) {
                c3.send("battle.action", obj("battleId", battleB, "action", "move", "moveId", "thunderbolt"));
                Object[] to = new Object[2];
                List<JsonObject> evs = new ArrayList<>();
                readBattleTurn(c3, battleB, 4, evs, to);
                check("T33 c3 move round finished without end", to[0] == null);
                check("T33 c4 receives none of c3's battle events", c4.silent(250, "T33 cross-character events"));
            }
            c4.send("battle.action", obj("battleId", battle4, "action", "run"));
            JsonObject end4 = c4.awaitType("battle.end");
            check("T33 c4 run settles", end4 != null && battle4.equals(str(payload(end4), "battleId")));
            if (battleB != null) {
                check("T33 c3 receives none of c4's battle.end", c3.silent(150, "T33 cross-character end"));
                c3.send("battle.action", obj("battleId", battleB, "action", "run"));
                JsonObject end3 = c3.awaitType("battle.end");
                check("T33 c3 run settles", end3 != null && battleB.equals(str(payload(end3), "battleId")));
            }
        }
        check("T33 both battles settled in DB", queryDouble(battleDb,
                "SELECT COUNT(*) FROM battle_sessions") == 0.0
                && queryDouble(battleDb, "SELECT COUNT(*) FROM battle_results") >= 5.0);
        System.out.println("  (DB rows: battle_results=" + queryDouble(battleDb, "SELECT COUNT(*) FROM battle_results") + ")");
    }

    // ---- main scenario ------------------------------------------------------------------------

    public static void main(String[] args) throws Exception {
        boolean keepDb = false;
        for (String a : args) {
            keepDb |= a.equals("--keep-db");
        }
        System.setProperty("org.slf4j.simpleLogger.defaultLogLevel", "warn");

        Path dir = Files.createTempDirectory("pokeworld-g2-test-");
        Path db = dir.resolve("data").resolve("pokeworld.db");
        Files.createDirectories(db.getParent());
        GameServer server = null;
        GameServer server2 = null;
        List<TestClient> clients = new ArrayList<>();
        List<GameServer> battleServers = new ArrayList<>();
        int exit = 0;
        try {
            int port = freePort();
            server = new GameServer(new ServerConfig("127.0.0.1", port, db.toString()));
            server.start();
            System.out.println("server started on 127.0.0.1:" + server.getPort() + " db=" + db);

            // ---- T01..T04: transport, envelope errors, unauthenticated access -----------------
            TestClient p = track(clients, new TestClient("p").connect(port));
            section("T01 ping/pong");
            String pingId = p.send("ping", obj("nonce", "abc123"));
            JsonObject pong = p.awaitType("pong");
            if (pong != null) {
                checkEq("pong.v", pong.get("v").getAsInt(), 1);
                check("pong.id is server-generated (s-*)", str(pong, "id").startsWith("s-"));
                checkEq("pong.nonce echoed", str(payload(pong), "nonce"), "abc123");
                check("pong id != ping id", !pingId.equals(str(pong, "id")));
            }
            p.send("ping", new JsonObject());
            JsonObject pong2 = p.awaitType("pong");
            if (pong2 != null) {
                check("pong without nonce has no nonce field", !payload(pong2).has("nonce"));
            }

            section("T02 unknown type");
            String unknownId = p.send("bogus.type", new JsonObject());
            p.expectError(unknownId, "UNKNOWN_TYPE", "UNKNOWN_MESSAGE_TYPE");
            // connection must stay usable after the error
            p.send("ping", obj("nonce", "still-alive"));
            JsonObject pong3 = p.awaitType("pong");
            if (pong3 != null) {
                checkEq("connection alive after UNKNOWN_TYPE", str(payload(pong3), "nonce"), "still-alive");
            }

            section("T03 unauthenticated access rejected");
            p.send("world.enter", obj("mapId", "placeholder_a"));
            p.expectError(null, "AUTH_REQUIRED", null);
            p.send("chat.send", obj("text", "hi"));
            p.expectError(null, "AUTH_REQUIRED", null);
            p.send("player.move", movePayload(0, 2, 0, 7, 0));
            p.expectError(null, "AUTH_REQUIRED", null);
            p.send("world.map_change", obj("toMapId", "placeholder_b", "entranceId", "to_placeholder_b"));
            p.expectError(null, "AUTH_REQUIRED", null);
            p.send("battle.action", obj("action", "tackle"));
            p.expectError(null, "AUTH_REQUIRED", null);
            p.send("ping", obj("nonce", "after-auth-errors"));
            JsonObject pong4 = p.awaitType("pong");
            check("connection alive after AUTH_REQUIRED errors", pong4 != null);

            section("T04 malformed messages");
            p.sendRaw("{\"v\":1,\"id\":\"c-badjson\",\"type\":");
            p.expectError(null, "BAD_MESSAGE", null);
            p.sendRaw("[]");
            p.expectError(null, "INVALID_ENVELOPE", null);
            p.sendRaw("{\"v\":1,\"id\":\"c-notype\",\"payload\":{}}");
            p.expectError("c-notype", "BAD_MESSAGE", null);
            p.sendRaw("{\"v\":2,\"id\":\"c-v2\",\"type\":\"ping\",\"payload\":{}}");
            p.expectError("c-v2", "PROTOCOL_VERSION_UNSUPPORTED", null);
            p.sendRaw("{\"v\":1,\"id\":\"c-extra\",\"type\":\"ping\",\"payload\":{},\"extra\":1}");
            p.expectError("c-extra", "INVALID_ENVELOPE", null);
            // id not matching ^[cs]-[A-Za-z0-9_.-]+$ -> envelope rejected, refId unavailable
            p.sendRaw("{\"v\":1,\"id\":\"x-1\",\"type\":\"ping\",\"payload\":{}}");
            p.expectError(null, "INVALID_ENVELOPE", null);
            p.sendRaw("{\"v\":1,\"id\":\"c-arr\",\"type\":\"ping\",\"payload\":[]}");
            p.expectError("c-arr", "INVALID_ENVELOPE", null);
            p.sendRaw("{\"v\":1,\"id\":\"c-null\",\"type\":\"ping\",\"payload\":null}");
            p.expectError("c-null", "INVALID_ENVELOPE", null);
            p.sendRaw("{\"v\":1,\"id\":\"c-badtype\",\"type\":42,\"payload\":{}}");
            p.expectError(null, "INVALID_ENVELOPE", null);
            p.send("ping", obj("nonce", "after-bad-messages"));
            JsonObject pong5 = p.awaitType("pong");
            check("connection alive after malformed messages", pong5 != null);
            p.close();

            // ---- T05: login / auto-register / password hashing -------------------------------
            section("T05 auth.login validation and auto-register");
            TestClient a = track(clients, new TestClient("a").connect(port));
            a.send("auth.login", obj("username", "", "password", "x"));
            a.expectError(null, "BAD_MESSAGE", null);
            a.send("auth.login", obj("username", "u".repeat(33), "password", "x"));
            a.expectError(null, "BAD_MESSAGE", null);
            a.send("auth.login", obj("username", "ash", "password", "x".repeat(129)));
            a.expectError(null, "BAD_MESSAGE", null);
            a.send("auth.login", obj("username", "ash", "password", ""));
            a.expectError(null, "BAD_MESSAGE", null);

            String aLoginId = a.send("auth.login", obj("username", "ash", "password", "pikachu-password"));
            JsonObject authA = a.awaitType("auth.ok");
            long charA = -1;
            String tokenA = null;
            if (authA != null) {
                JsonObject ap = payload(authA);
                tokenA = str(ap, "token");
                check("auth.ok.token >= 8 chars", tokenA != null && tokenA.length() >= 8);
                String expiresAt = str(ap, "expiresAt");
                boolean expOk = false;
                try {
                    expOk = expiresAt != null && Instant.parse(expiresAt).isAfter(Instant.now());
                } catch (RuntimeException ignored) {
                }
                check("auth.ok.expiresAt parses and is in the future", expOk);
                JsonObject ch = ap.getAsJsonObject("character");
                checkEq("auto-registered character.name == username", str(ch, "name"), "ash");
                checkEq("auto-registered character.mapId", str(ch, "mapId"), "placeholder_a");
                charA = lng(ch, "id");
                check("character.id > 0", charA > 0);
                check("auth.ok id is server-generated (s-*)", str(authA, "id").startsWith("s-"));
                checkEq("auth.ok envelope v", authA.get("v").getAsInt(), 1);
            }
            String hash = queryString(db, "SELECT password_hash FROM accounts WHERE username = ?", "ash");
            check("DB password_hash present", hash != null);
            check("DB password_hash is not plaintext", hash != null && !hash.contains("pikachu-password"));
            check("DB password_hash uses pbkdf2_sha256$120000$", hash != null && hash.startsWith("pbkdf2_sha256$120000$") && hash.split("\\$").length == 4);
            check("PBKDF2 verify(plain) == true", PasswordHasher.verify("pikachu-password", hash));
            check("PBKDF2 verify(wrong) == false", !PasswordHasher.verify("pikachu-password2", hash));
            checkEq("DB characters.name", queryString(db, "SELECT name FROM characters WHERE id = ?", charA), "ash");
            checkEq("DB accounts count for ash", queryString(db, "SELECT COUNT(*) FROM accounts WHERE username = ?", "ash"), "1");

            section("T06 wrong password and re-login");
            TestClient x = track(clients, new TestClient("x").connect(port));
            x.send("auth.login", obj("username", "ash", "password", "wrong-password"));
            x.expectError(null, "AUTH_FAILED", null);
            x.close();
            a.send("auth.login", obj("username", "ash", "password", "pikachu-password"));
            JsonObject authA2 = a.awaitType("auth.ok");
            if (authA2 != null) {
                JsonObject ap2 = payload(authA2);
                checkEq("re-login returns the same character id", lng(ap2.getAsJsonObject("character"), "id"), charA);
                check("re-login returns a fresh token", tokenA != null && !tokenA.equals(str(ap2, "token")));
                checkEq("re-login mapId still placeholder_a", str(ap2.getAsJsonObject("character"), "mapId"), "placeholder_a");
                checkEq("DB accounts count for ash after re-login", queryString(db, "SELECT COUNT(*) FROM accounts WHERE username = ?", "ash"), "1");
            }

            section("T08 username-to-character-name truncation");
            String longName = "abcdefghij0123456789klmnopqrst"; // 30 chars
            TestClient y = track(clients, new TestClient("y").connect(port));
            y.send("auth.login", obj("username", longName, "password", "y-password"));
            JsonObject authY = y.awaitType("auth.ok");
            if (authY != null) {
                checkEq("30-char username -> 24-char character name", str(payload(authY).getAsJsonObject("character"), "name"), longName.substring(0, 24));
            }
            y.close();

            // ---- T09..T12: world enter and snapshots ------------------------------------------
            section("T09 A enters placeholder_a");
            a.send("world.enter", obj("mapId", "placeholder_a"));
            JsonObject snapA = a.awaitType("world.snapshot");
            JsonObject selfA = null;
            if (snapA != null) {
                JsonObject sp = payload(snapA);
                checkEq("A snapshot.mapId", str(sp, "mapId"), "placeholder_a");
                selfA = sp.getAsJsonObject("self");
                checkEq("A snapshot.self.characterId", lng(selfA, "characterId"), charA);
                checkEq("A snapshot.self.name", str(selfA, "name"), "ash");
                checkPos("A snapshot.self.pos (default spawn)", selfA.getAsJsonObject("pos"), 2, 0, 7);
                checkNear("A snapshot.self.yaw", dbl(selfA, "yaw"), 0);
                checkEq("A snapshot.players is empty", sp.getAsJsonArray("players").size(), 0);
                check("A snapshot.serverTime > 0", lng(sp, "serverTime") > 0);
            }

            section("T10 unknown map");
            a.send("world.enter", obj("mapId", "no_such_map"));
            a.expectError(null, "UNKNOWN_MAP", "MAP_NOT_FOUND");
            a.send("world.enter", obj("mapId", "PLACEHOLDER_A"));
            a.expectError(null, "UNKNOWN_MAP", "MAP_NOT_FOUND");

            section("T11 B enters same map, A is notified");
            TestClient b = track(clients, new TestClient("b").connect(port));
            b.send("auth.login", obj("username", "misty", "password", "totodile-password"));
            JsonObject authB = b.awaitType("auth.ok");
            long charB = -1;
            if (authB != null) {
                JsonObject ch = payload(authB).getAsJsonObject("character");
                charB = lng(ch, "id");
                checkEq("B character.name", str(ch, "name"), "misty");
                checkEq("B character.mapId", str(ch, "mapId"), "placeholder_a");
                check("B token present", str(payload(authB), "token") != null);
            }
            // G3: battle.request needs a world session; battle.action validates the action first
            // and then reports unknown battles with BATTLE_NOT_FOUND (this server has no sidecar).
            String reqBeforeWorld = b.send("battle.request", new JsonObject());
            b.expectError(reqBeforeWorld, "NOT_IN_WORLD", null);
            String battleId = b.send("battle.action", obj("battleId", "b-none", "action", "move", "moveId", "thunderbolt", "target", charA));
            b.expectError(battleId, "BATTLE_NOT_FOUND", null);
            String badAction = b.send("battle.action", obj("battleId", "b-none", "action", "tackle", "target", charA));
            b.expectError(badAction, "BATTLE_ACTION_INVALID", null);
            b.send("world.enter", obj("mapId", "placeholder_a"));
            JsonObject snapB = b.awaitType("world.snapshot");
            if (snapB != null) {
                JsonObject sp = payload(snapB);
                checkEq("B snapshot.self.characterId", lng(sp.getAsJsonObject("self"), "characterId"), charB);
                checkPos("B snapshot.self.pos (default spawn)", sp.getAsJsonObject("self").getAsJsonObject("pos"), 2, 0, 7);
                JsonArray pl = sp.getAsJsonArray("players");
                checkEq("B snapshot.players size 1", pl.size(), 1);
                if (pl.size() == 1) {
                    JsonObject other = pl.get(0).getAsJsonObject();
                    checkEq("B sees A (characterId)", lng(other, "characterId"), charA);
                    checkEq("B sees A (name)", str(other, "name"), "ash");
                    checkPos("B sees A pos", other.getAsJsonObject("pos"), 2, 0, 7);
                    checkNear("B sees A yaw", dbl(other, "yaw"), 0);
                }
            }
            JsonObject snapA2 = a.awaitType("world.snapshot");
            if (snapA2 != null) {
                JsonObject sp = payload(snapA2);
                checkEq("A broadcast snapshot.mapId", str(sp, "mapId"), "placeholder_a");
                checkEq("A snapshot.self unchanged", lng(sp.getAsJsonObject("self"), "characterId"), charA);
                JsonArray pl = sp.getAsJsonArray("players");
                checkEq("A snapshot.players size 1", pl.size(), 1);
                if (pl.size() == 1) {
                    JsonObject other = pl.get(0).getAsJsonObject();
                    checkEq("A sees B (characterId)", lng(other, "characterId"), charB);
                    checkEq("A sees B (name)", str(other, "name"), "misty");
                    checkPos("A sees B pos", other.getAsJsonObject("pos"), 2, 0, 7);
                }
            }

            section("T12 C enters, all three see each other");
            TestClient c = track(clients, new TestClient("c").connect(port));
            c.send("auth.login", obj("username", "shore", "password", "onix-password"));
            JsonObject authC = c.awaitType("auth.ok");
            long charC = -1;
            if (authC != null) {
                JsonObject ch = payload(authC).getAsJsonObject("character");
                charC = lng(ch, "id");
                checkEq("C character.name", str(ch, "name"), "shore");
                checkEq("C character.mapId (new)", str(ch, "mapId"), "placeholder_a");
            }
            c.send("world.enter", obj("mapId", "placeholder_a"));
            JsonObject snapC = c.awaitType("world.snapshot");
            if (snapC != null) {
                JsonArray pl = payload(snapC).getAsJsonArray("players");
                checkEq("C snapshot.players size 2", pl.size(), 2);
                check("C snapshot.players = [A, B] (sorted, no self)",
                        idsOf(pl).equals(List.of(charA, charB)) && !idsOf(pl).contains(charC));
            }
            JsonObject snapA3 = a.awaitType("world.snapshot");
            if (snapA3 != null) {
                JsonArray pl = payload(snapA3).getAsJsonArray("players");
                check("A snapshot.players = [B, C] (no self)", idsOf(pl).equals(List.of(charB, charC)));
            }
            JsonObject snapB3 = b.awaitType("world.snapshot");
            if (snapB3 != null) {
                JsonArray pl = payload(snapB3).getAsJsonArray("players");
                check("B snapshot.players = [A, C] (no self)", idsOf(pl).equals(List.of(charA, charC)));
            }

            // ---- T13: movement broadcast ------------------------------------------------------
            section("T13 A moves, B and C receive player.move, A gets no echo");
            String mv1 = a.send("player.move", movePayload(0, 2.3, 0, 7, 0.1));
            JsonObject moveB1 = b.awaitType("player.move");
            JsonObject moveC1 = c.awaitType("player.move");
            for (JsonObject m : new JsonObject[]{moveB1, moveC1}) {
                if (m == null) {
                    continue;
                }
                JsonObject mp = payload(m);
                checkEq("player.move.characterId == A", lng(mp, "characterId"), charA);
                checkEq("player.move.name == ash", str(mp, "name"), "ash");
                checkPos("player.move.pos", mp.getAsJsonObject("pos"), 2.3, 0, 7);
                checkNear("player.move.yaw", dbl(mp, "yaw"), 0.1);
                check("player.move.serverTime > 0", lng(mp, "serverTime") > 0);
            }
            check("A gets no echo of its own move #1", a.silent(SILENCE_MS, "move echo #1"));
            a.send("player.move", movePayload(1, 2.6, 0, 7, 0.15));
            JsonObject moveB2 = b.awaitType("player.move");
            JsonObject moveC2 = c.awaitType("player.move");
            if (moveB2 != null) {
                checkPos("second move.pos reached B", payload(moveB2).getAsJsonObject("pos"), 2.6, 0, 7);
                checkNear("second move.yaw", dbl(payload(moveB2), "yaw"), 0.15);
            }
            check("C received second move", moveC2 != null);
            check("A gets no echo of its own move #2", a.silent(SILENCE_MS, "move echo #2"));

            // ---- T14: invalid moves rejected, no broadcast ------------------------------------
            section("T14 invalid moves");
            String id = a.send("player.move", movePayload(2, 25, 0, 7, 0)); // out of bounds
            a.expectError(id, "BAD_MOVE", "MOVE_REJECTED");
            id = a.send("player.move", movePayload(2, -15, 0, -15, 0)); // teleport (28 m)
            a.expectError(id, "BAD_MOVE", "MOVE_REJECTED");
            id = a.send("player.move", movePayload(1, 2.7, 0, 7, 0)); // duplicate seq
            a.expectError(id, "BAD_MOVE", "MOVE_REJECTED");
            id = a.send("player.move", movePayload(-1, 2.7, 0, 7, 0)); // negative seq
            a.expectError(id, "BAD_MOVE", "MOVE_REJECTED");
            JsonObject badYaw = movePayload(2, 2.7, 0, 7, 0);
            badYaw.addProperty("yaw", "north");
            id = a.send("player.move", badYaw);
            a.expectError(id, "BAD_MESSAGE", null);
            String infId = a.nextId();
            a.sendRaw("{\"v\":1,\"id\":\"" + infId + "\",\"type\":\"player.move\",\"payload\":{\"seq\":2,\"pos\":{\"x\":1e400,\"y\":0,\"z\":7},\"yaw\":0}}");
            a.expectError(infId, "BAD_MOVE", "MOVE_REJECTED");
            JsonObject noPos = new JsonObject();
            noPos.addProperty("seq", 2);
            noPos.addProperty("yaw", 0);
            id = a.send("player.move", noPos);
            a.expectError(id, "BAD_MESSAGE", null);
            check("B receives nothing for invalid moves", b.silent(SILENCE_MS, "invalid moves"));
            check("C receives nothing for invalid moves", c.silent(SILENCE_MS, "invalid moves"));
            a.send("player.move", movePayload(2, 2.8, 0, 7, 0.2)); // valid, seq continues after rejected ones
            JsonObject moveB3 = b.awaitType("player.move");
            JsonObject moveC3 = c.awaitType("player.move");
            if (moveB3 != null) {
                checkPos("move after rejected ones accepted", payload(moveB3).getAsJsonObject("pos"), 2.8, 0, 7);
                checkNear("move after rejected yaw", dbl(payload(moveB3), "yaw"), 0.2);
            }
            check("C received move after rejected ones", moveC3 != null);

            // ---- T15: chat on the same map ----------------------------------------------------
            section("T15 chat broadcast (same map, includes sender)");
            a.send("chat.send", obj("text", "hello from ash"));
            for (TestClient rc : List.of(a, b, c)) {
                JsonObject msg = rc.awaitType("chat.message");
                if (msg == null) {
                    continue;
                }
                JsonObject cp = payload(msg);
                checkEq(rc.tag + " chat.channel == map", str(cp, "channel"), "map");
                checkEq(rc.tag + " chat.from.characterId == A", lng(cp.getAsJsonObject("from"), "characterId"), charA);
                checkEq(rc.tag + " chat.from.name == ash", str(cp.getAsJsonObject("from"), "name"), "ash");
                checkEq(rc.tag + " chat.text", str(cp, "text"), "hello from ash");
                check(rc.tag + " chat.serverTime > 0", lng(cp, "serverTime") > 0);
                check(rc.tag + " chat.message.id is s-*", str(msg, "id").startsWith("s-"));
            }
            a.send("chat.send", obj("text", "你好，阿罗拉！"));
            for (TestClient rc : List.of(a, b, c)) {
                JsonObject msg = rc.awaitType("chat.message");
                if (msg != null) {
                    checkEq(rc.tag + " chat text round-trips UTF-8", str(payload(msg), "text"), "你好，阿罗拉！");
                }
            }
            id = a.send("chat.send", obj("text", ""));
            a.expectError(id, "BAD_MESSAGE", null);
            id = a.send("chat.send", obj("text", "x".repeat(201)));
            a.expectError(id, "BAD_MESSAGE", null);
            check("B receives nothing for invalid chat", b.silent(SILENCE_MS, "invalid chat"));
            check("C receives nothing for invalid chat", c.silent(SILENCE_MS, "invalid chat"));

            // ---- T16: map change --------------------------------------------------------------
            section("T16 C changes map to placeholder_b");
            c.send("world.map_change", obj("toMapId", "placeholder_b", "entranceId", "to_placeholder_b"));
            JsonObject changed = c.awaitType("world.map_changed");
            if (changed != null) {
                JsonObject cp = payload(changed);
                checkEq("map_changed.mapId", str(cp, "mapId"), "placeholder_b");
                checkEq("map_changed.entranceId", str(cp, "entranceId"), "to_placeholder_b");
                JsonObject spawn = cp.getAsJsonObject("spawn");
                checkPos("map_changed.spawn", spawn, -9, 0, 0);
                checkNear("map_changed.spawn.yaw", dbl(spawn, "yaw"), 0);
            }
            JsonObject snapCB = c.awaitType("world.snapshot");
            if (snapCB != null) {
                JsonObject sp = payload(snapCB);
                checkEq("C new-map snapshot.mapId", str(sp, "mapId"), "placeholder_b");
                checkEq("C snapshot.self.characterId", lng(sp.getAsJsonObject("self"), "characterId"), charC);
                checkPos("C snapshot.self.pos == entrance spawn", sp.getAsJsonObject("self").getAsJsonObject("pos"), -9, 0, 0);
                checkEq("C new-map snapshot.players empty (A/B not here)", sp.getAsJsonArray("players").size(), 0);
            }
            JsonObject snapA4 = a.awaitType("world.snapshot");
            JsonObject snapB4 = b.awaitType("world.snapshot");
            for (JsonObject s : new JsonObject[]{snapA4, snapB4}) {
                if (s != null) {
                    checkEq("old-map snapshot.mapId", str(payload(s), "mapId"), "placeholder_a");
                    check("old-map snapshot.players no longer contains C", !idsOf(payload(s).getAsJsonArray("players")).contains(charC));
                    check("old-map snapshot.players contains only the other remaining player",
                            idsOf(payload(s).getAsJsonArray("players")).equals(s == snapA4 ? List.of(charB) : List.of(charA)));
                }
            }
            checkDbState("DB C after map_change", db, charC, "placeholder_b", -9, 0, 0);

            // ---- T17: cross-map isolation -----------------------------------------------------
            section("T17 unknown map change and cross-map chat isolation");
            c.send("world.map_change", obj("toMapId", "atlantis", "entranceId", "default"));
            c.expectError(null, "UNKNOWN_MAP", "MAP_NOT_FOUND");
            c.send("ping", obj("nonce", "c-alive"));
            JsonObject pongC = c.awaitType("pong");
            check("C alive after rejected map_change", pongC != null);

            a.send("chat.send", obj("text", "map a only"));
            JsonObject echoA = a.awaitType("chat.message");
            JsonObject chatB = b.awaitType("chat.message");
            if (echoA != null) {
                checkEq("A echo text (map a)", str(payload(echoA), "text"), "map a only");
            }
            check("B receives A's chat", chatB != null);
            check("C (on map b) does NOT receive map a chat", c.silent(SILENCE_MS, "cross-map chat a->b"));

            c.send("chat.send", obj("text", "map b only"));
            JsonObject echoC = c.awaitType("chat.message");
            if (echoC != null) {
                checkEq("C echo text (map b)", str(payload(echoC), "text"), "map b only");
                checkEq("C echo from.characterId", lng(payload(echoC).getAsJsonObject("from"), "characterId"), charC);
            }
            check("A does NOT receive map b chat", a.silent(SILENCE_MS, "cross-map chat b->a (A)"));
            check("B does NOT receive map b chat", b.silent(SILENCE_MS, "cross-map chat b->a (B)"));

            Thread.sleep(800); // let server-side move allowance (15 m/s) cover the 9.5 m walk
            section("T17b movement in map b is visible only to map b");
            // A and B are still on placeholder_a; nobody else is on C's map, so no one receives C's moves.
            c.send("player.move", movePayload(0, 0.5, 0, 0.5, 0.3));
            check("A (map a) does NOT receive C's map-b move", a.silent(SILENCE_MS, "cross-map move (A)"));
            check("B (map a) does NOT receive C's map-b move", b.silent(SILENCE_MS, "cross-map move (B)"));
            check("C gets no echo of its move", c.silent(SILENCE_MS, "C move echo"));
            c.send("player.move", movePayload(1, 0.6, 0, 0.5, 0.3));
            check("A (map a) does NOT receive C's second map-b move", a.silent(SILENCE_MS, "cross-map move 2 (A)"));
            check("C gets no echo of its second move", c.silent(SILENCE_MS, "C move echo 2"));

            // ---- T18: chat rate limit ---------------------------------------------------------
            section("T18 chat rate limit (5 messages / 2 s)");
            Thread.sleep(2100);
            for (int i = 1; i <= 5; i++) {
                a.send("chat.send", obj("text", "burst-" + i));
            }
            boolean aEchoes = true;
            for (int i = 1; i <= 5; i++) {
                JsonObject e = a.awaitType("chat.message");
                aEchoes &= e != null && ("burst-" + i).equals(str(payload(e), "text"));
            }
            check("A receives all 5 echoes in order", aEchoes);
            boolean bGets = true;
            for (int i = 1; i <= 5; i++) {
                JsonObject e = b.awaitType("chat.message");
                bGets &= e != null && ("burst-" + i).equals(str(payload(e), "text"));
            }
            check("B receives all 5 burst messages in order", bGets);
            String limitedId = a.send("chat.send", obj("text", "burst-6"));
            a.expectError(limitedId, "RATE_LIMITED", null);
            check("B receives nothing for rate-limited message", b.silent(SILENCE_MS, "rate-limited chat"));
            check("A gets no echo for rate-limited message", a.silent(50, "rate-limited echo"));
            Thread.sleep(2100);
            a.send("chat.send", obj("text", "after cooldown"));
            JsonObject echoAfter = a.awaitType("chat.message");
            JsonObject bAfter = b.awaitType("chat.message");
            if (echoAfter != null) {
                checkEq("A can chat again after the window", str(payload(echoAfter), "text"), "after cooldown");
            }
            check("B receives post-cooldown chat", bAfter != null);

            // ---- T19: A follows C to placeholder_b --------------------------------------------
            section("T19 A changes map to placeholder_b");
            a.send("world.map_change", obj("toMapId", "placeholder_b", "entranceId", "to_placeholder_b"));
            JsonObject changedA = a.awaitType("world.map_changed");
            if (changedA != null) {
                JsonObject cp = payload(changedA);
                checkEq("A map_changed.mapId", str(cp, "mapId"), "placeholder_b");
                checkEq("A map_changed.entranceId", str(cp, "entranceId"), "to_placeholder_b");
                checkPos("A map_changed.spawn", cp.getAsJsonObject("spawn"), -9, 0, 0);
            }
            JsonObject snapAB1 = a.awaitType("world.snapshot");
            if (snapAB1 != null) {
                JsonObject sp = payload(snapAB1);
                checkEq("A map_b snapshot.mapId", str(sp, "mapId"), "placeholder_b");
                checkPos("A map_b snapshot.self.pos", sp.getAsJsonObject("self").getAsJsonObject("pos"), -9, 0, 0);
                JsonArray pl = sp.getAsJsonArray("players");
                check("A map_b snapshot.players = [C]", idsOf(pl).equals(List.of(charC)));
            }
            JsonObject snapC5 = c.awaitType("world.snapshot");
            if (snapC5 != null) {
                JsonObject sp = payload(snapC5);
                check("C map_b snapshot.players = [A]", idsOf(sp.getAsJsonArray("players")).equals(List.of(charA)));
                checkEq("C snapshot.self still C", lng(sp.getAsJsonObject("self"), "characterId"), charC);
            }
            JsonObject snapB5 = b.awaitType("world.snapshot");
            if (snapB5 != null) {
                checkEq("B (map a) snapshot.players is empty", payload(snapB5).getAsJsonArray("players").size(), 0);
                checkEq("B snapshot.mapId", str(payload(snapB5), "mapId"), "placeholder_a");
            }
            checkDbState("DB A after map_change", db, charA, "placeholder_b", -9, 0, 0);

            // ---- T20: C disconnects -----------------------------------------------------------
            section("T20 C disconnects: removed from map, position persisted, A notified");
            // C's move seq continues across the session (0 and 1 were accepted in T17b).
            c.send("player.move", movePayload(2, 0.7, 0, 0.5, 0.31));
            JsonObject mA = a.awaitType("player.move");
            if (mA != null) {
                checkPos("A sees C move to 0.7", payload(mA).getAsJsonObject("pos"), 0.7, 0, 0.5);
            }
            check("C no echo (move)", c.silent(SILENCE_MS, "C move echo 2"));
            c.send("player.move", movePayload(3, 0.8, 0, 0.5, 0.32));
            JsonObject mA2 = a.awaitType("player.move");
            if (mA2 != null) {
                checkPos("A sees C move to 0.8", payload(mA2).getAsJsonObject("pos"), 0.8, 0, 0.5);
            }
            check("B receives nothing from map b moves", b.silent(SILENCE_MS, "map b move leak"));
            c.close();
            JsonObject snapAfterC = a.awaitType("world.snapshot");
            if (snapAfterC != null) {
                checkEq("A snapshot after C left: players empty", payload(snapAfterC).getAsJsonArray("players").size(), 0);
            }
            checkDbState("DB C after disconnect", db, charC, "placeholder_b", 0.8, 0, 0.5);

            // ---- T21: reconnect restores the saved position -----------------------------------
            section("T21 C reconnects with the same account");
            TestClient c2 = track(clients, new TestClient("c2").connect(port));
            c2.send("auth.login", obj("username", "shore", "password", "onix-password"));
            JsonObject authC2 = c2.awaitType("auth.ok");
            if (authC2 != null) {
                JsonObject ch = payload(authC2).getAsJsonObject("character");
                checkEq("C2 same character id", lng(ch, "id"), charC);
                checkEq("C2 character.mapId == placeholder_b (saved)", str(ch, "mapId"), "placeholder_b");
            }
            c2.send("world.enter", obj("mapId", "placeholder_b"));
            JsonObject snapC2 = c2.awaitType("world.snapshot");
            if (snapC2 != null) {
                JsonObject sp = payload(snapC2);
                checkEq("C2 snapshot.self.characterId", lng(sp.getAsJsonObject("self"), "characterId"), charC);
                checkPos("C2 restored position (0.8, 0, 0.5)", sp.getAsJsonObject("self").getAsJsonObject("pos"), 0.8, 0, 0.5);
                checkNear("C2 restored yaw", dbl(sp.getAsJsonObject("self"), "yaw"), 0.32);
                check("C2 snapshot.players = [A]", idsOf(sp.getAsJsonArray("players")).equals(List.of(charA)));
            }
            JsonObject snapA6 = a.awaitType("world.snapshot");
            if (snapA6 != null) {
                check("A sees C2 after reconnect", idsOf(payload(snapA6).getAsJsonArray("players")).equals(List.of(charC)));
            }

            // ---- T22: A moves on, persisted for the restart test ------------------------------
            section("T22 A moves to (1.0, 0, 1.0)");
            Thread.sleep(1200);
            a.send("player.move", movePayload(0, 1.0, 0, 1.0, 0.5)); // seq restarts at 0 after map_change
            JsonObject mC2 = c2.awaitType("player.move");
            if (mC2 != null) {
                checkEq("C2 receives A's move", lng(payload(mC2), "characterId"), charA);
                checkPos("A move pos", payload(mC2).getAsJsonObject("pos"), 1.0, 0, 1.0);
                checkNear("A move yaw", dbl(payload(mC2), "yaw"), 0.5);
            }
            check("A gets no echo of its move after map_change", a.silent(SILENCE_MS, "A move echo"));

            // ---- T23: server restart with the same DB -----------------------------------------
            section("T23 restart server with same DB, positions and map restored");
            server.stop();
            server = null;
            checkDbState("DB A after server stop", db, charA, "placeholder_b", 1.0, 0, 1.0);
            checkNear("DB A yaw after server stop", queryDouble(db, "SELECT yaw FROM player_state WHERE character_id = ?", charA), 0.5);

            int port2 = freePort();
            server2 = new GameServer(new ServerConfig("127.0.0.1", port2, db.toString()));
            server2.start();
            TestClient a2 = track(clients, new TestClient("a2").connect(port2));
            a2.send("auth.login", obj("username", "ash", "password", "pikachu-password"));
            JsonObject authA2b = a2.awaitType("auth.ok");
            if (authA2b != null) {
                JsonObject ch = payload(authA2b).getAsJsonObject("character");
                checkEq("A2 same character id after restart", lng(ch, "id"), charA);
                checkEq("A2 character.mapId == placeholder_b", str(ch, "mapId"), "placeholder_b");
            }
            a2.send("world.enter", obj("mapId", "placeholder_b"));
            JsonObject snapA2Enter = a2.awaitType("world.snapshot");
            if (snapA2Enter != null) {
                JsonObject sp = payload(snapA2Enter);
                checkPos("A2 position restored (1, 0, 1)", sp.getAsJsonObject("self").getAsJsonObject("pos"), 1, 0, 1);
                checkNear("A2 yaw restored (0.5)", dbl(sp.getAsJsonObject("self"), "yaw"), 0.5);
                checkEq("A2 snapshot.players empty (alone after restart)", sp.getAsJsonArray("players").size(), 0);
            }
            TestClient c3 = track(clients, new TestClient("c3").connect(port2));
            c3.send("auth.login", obj("username", "shore", "password", "onix-password"));
            JsonObject authC3 = c3.awaitType("auth.ok");
            if (authC3 != null) {
                checkEq("C3 character.mapId == placeholder_b", str(payload(authC3).getAsJsonObject("character"), "mapId"), "placeholder_b");
            }
            c3.send("world.enter", obj("mapId", "placeholder_b"));
            JsonObject snapC3 = c3.awaitType("world.snapshot");
            if (snapC3 != null) {
                JsonObject sp = payload(snapC3);
                checkPos("C3 position restored (0.8, 0, 0.5)", sp.getAsJsonObject("self").getAsJsonObject("pos"), 0.8, 0, 0.5);
                check("C3 snapshot.players = [A]", idsOf(sp.getAsJsonArray("players")).equals(List.of(charA)));
            }
            JsonObject snapA2b = a2.awaitType("world.snapshot");
            if (snapA2b != null) {
                check("A2 sees C after C3 enters", idsOf(payload(snapA2b).getAsJsonArray("players")).equals(List.of(charC)));
            }
            TestClient b2 = track(clients, new TestClient("b2").connect(port2));
            b2.send("auth.login", obj("username", "misty", "password", "totodile-password"));
            JsonObject authB2 = b2.awaitType("auth.ok");
            if (authB2 != null) {
                JsonObject ch = payload(authB2).getAsJsonObject("character");
                checkEq("B2 same character id", lng(ch, "id"), charB);
                checkEq("B2 character.mapId == placeholder_a (still saved)", str(ch, "mapId"), "placeholder_a");
            }
            b2.send("world.enter", obj("mapId", "placeholder_a"));
            JsonObject snapB2 = b2.awaitType("world.snapshot");
            if (snapB2 != null) {
                JsonObject sp = payload(snapB2);
                checkPos("B2 default spawn (2, 0, 7) in map a", sp.getAsJsonObject("self").getAsJsonObject("pos"), 2, 0, 7);
                checkEq("B2 snapshot.players empty (alone in map a)", sp.getAsJsonArray("players").size(), 0);
            }
            check("A2/C3 received no snapshot from B2 entering map a",
                    a2.silent(SILENCE_MS, "map a enter leak (A2)") && c3.silent(50, "map a enter leak (C3)"));

            // ---- T24: graceful restart persists a connected player ---------------------------
            section("T24 server stop persists players still connected");
            a2.send("player.move", movePayload(0, 1.1, 0, 1.0, 0.5));
            JsonObject mC3 = c3.awaitType("player.move");
            check("C3 receives A2 move before shutdown", mC3 != null);
            check("A2 no echo", a2.silent(SILENCE_MS, "A2 move echo"));
            server2.stop();
            server2 = null;
            checkDbState("DB A after stop (connected player)", db, charA, "placeholder_b", 1.1, 0, 1.0);

            // ---- T25..T33: G3 battle loop against the deterministic fake sidecar ----------------
            runBattleSuite(dir, clients, battleServers);
        } catch (Throwable t) {
            failed.add("EXCEPTION: " + t);
            System.out.println("UNEXPECTED EXCEPTION");
            t.printStackTrace(System.out);
        } finally {
            for (TestClient cl : clients) {
                try {
                    cl.close();
                } catch (RuntimeException ignored) {
                }
            }
            if (server != null) {
                try {
                    server.stop();
                } catch (RuntimeException ignored) {
                }
            }
            if (server2 != null) {
                try {
                    server2.stop();
                } catch (RuntimeException ignored) {
                }
            }
            for (GameServer bs : battleServers) {
                try {
                    bs.stop();
                } catch (RuntimeException ignored) {
                }
            }
            if (keepDb) {
                System.out.println("kept test DB: " + db);
            } else {
                try (Stream<Path> walk = Files.walk(dir)) {
                    walk.sorted(Comparator.reverseOrder()).forEach(p -> {
                        try {
                            Files.deleteIfExists(p);
                        } catch (Exception ignored) {
                        }
                    });
                } catch (Exception ignored) {
                }
            }
        }

        System.out.println();
        System.out.println("PASSED=" + passed + " FAILED=" + failed.size());
        if (!failed.isEmpty()) {
            System.out.println("Failed checks:");
            for (String f : failed) {
                System.out.println("  - " + f);
            }
            exit = 1;
        }
        System.exit(exit);
    }

    private static TestClient track(List<TestClient> clients, TestClient c) {
        clients.add(c);
        return c;
    }

    private static List<Long> idsOf(JsonArray players) {
        List<Long> ids = new ArrayList<>();
        for (JsonElement e : players) {
            ids.add(e.getAsJsonObject().get("characterId").getAsLong());
        }
        return ids;
    }

    private static int freePort() throws Exception {
        try (java.net.ServerSocket socket = new java.net.ServerSocket(0, 1, java.net.InetAddress.getByName("127.0.0.1"))) {
            return socket.getLocalPort();
        }
    }
}
