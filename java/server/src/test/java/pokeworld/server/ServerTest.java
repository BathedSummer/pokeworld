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
import java.util.List;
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
            String battleId = b.send("battle.action", obj("action", "tackle", "target", charA));
            b.expectError(battleId, "NOT_SUPPORTED", null);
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
