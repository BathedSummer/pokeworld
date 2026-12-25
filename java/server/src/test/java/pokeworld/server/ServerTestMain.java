package pokeworld.server;

import static pokeworld.server.Json.obj;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.WebSocket;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.Statement;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;
import java.util.function.Predicate;

/**
 * G2 局域网服务端端到端测试（纯 main，无测试框架）：
 * 用 JDK 自带 java.net.http.WebSocket 客户端连接进程内启动的服务器（临时端口 + 临时 SQLite 文件），
 * 每个断言输出 PASS &lt;name&gt; / FAIL &lt;name&gt; - reason，最后输出 SUMMARY pass=N fail=M。
 */
public final class ServerTestMain {
    private static final long AWAIT_MS = 5000;

    private static int pass;
    private static int fail;

    private ServerTestMain() {
    }

    public static void main(String[] args) throws Exception {
        Path db = Paths.get(System.getProperty("java.io.tmpdir"),
                "pokeworld-g2-test-" + Long.toString(System.currentTimeMillis(), 36) + ".db");
        deleteDb(db);
        List<String> maps = List.of("area_3070", "area_3080");

        Main.Server server1 = Main.startServer(0, db.toString(), maps);
        int port1 = server1.port();
        System.out.println("server1 port=" + port1 + " db=" + db);

        Client c1 = null;
        Client c2 = null;
        Client c3 = null;
        Client c4 = null;
        Client c1b = null;
        Client c5 = null;
        Main.Server server2 = null;
        try {
            c1 = Client.connect(port1);
            c2 = Client.connect(port1);
            c3 = Client.connect(port1);
            c4 = Client.connect(port1);

            // ---------- 1. auth.login ----------
            c1.send("c-1", "auth.login", obj("username", "ash", "password", "pallet123"));
            Map<String, Object> ok1 = c1.awaitAny(AWAIT_MS);
            check("login.ok_replies_auth_ok", ok1 != null && "auth.ok".equals(ok1.get("type")), "reply=" + ok1);
            Map<String, Object> ok1p = payload(ok1);
            String token1 = ok1p == null ? null : (String) ok1p.get("token");
            Map<String, Object> ch1 = ok1p == null ? null : map(ok1p.get("character"));
            long ashId = ch1 == null ? -1 : idOf(ch1.get("id"));
            check("login.token_64_hex", token1 != null && token1.matches("[0-9a-f]{64}"), "token=" + token1);
            check("login.character_name_is_username", ch1 != null && "ash".equals(ch1.get("name")) && ashId > 0
                    && "area_3070".equals(ch1.get("mapId")), "character=" + ch1);
            check("login.expiresAt_iso8601", ok1p != null && isFutureIso(ok1p.get("expiresAt")),
                    "expiresAt=" + (ok1p == null ? null : ok1p.get("expiresAt")));
            check("login.reply_envelope_shape", ok1 != null && Long.valueOf(1L).equals(ok1.get("v"))
                    && ok1.get("id") instanceof String sid && sid.startsWith("s-"), "envelope=" + ok1);

            // 同一连接上登录失败后再成功
            c2.send("c-2", "auth.login", obj("username", "ash", "password", "wrong-password"));
            Map<String, Object> bad = c2.awaitError("AUTH_FAILED");
            check("login.bad_password_rejected", bad != null && "用户名或密码错误".equals(payload(bad).get("message")),
                    "reply=" + bad);
            check("login.error_refid_echo", bad != null && "c-2".equals(payload(bad).get("refId"))
                    && bad.get("id") instanceof String sid && sid.startsWith("s-"), "reply=" + bad);

            // ---------- 2. world.enter / snapshots ----------
            c1.drain();
            c1.send("c-3", "world.enter", obj("mapId", "area_3070"));
            Map<String, Object> snap1 = c1.awaitType("world.snapshot");
            Map<String, Object> sp1 = payload(snap1);
            Map<String, Object> self1 = sp1 == null ? null : map(sp1.get("self"));
            Map<String, Object> pos1 = self1 == null ? null : map(self1.get("pos"));
            check("enter.default_spawn", pos1 != null && near(pos1.get("x"), 0.0471) && near(pos1.get("y"), 2.55)
                    && near(pos1.get("z"), -0.0617) && near(self1.get("yaw"), 0.0), "self=" + self1);
            check("enter.snapshot_single_self", sp1 != null && "area_3070".equals(sp1.get("mapId"))
                    && self1 != null && idOf(self1.get("characterId")) == ashId
                    && players(sp1).size() == 1, "snapshot=" + sp1);

            c2.drain();
            c2.send("c-4", "auth.login", obj("username", "misty", "password", "cerulean1"));
            Map<String, Object> ok2 = c2.awaitType("auth.ok");
            check("login.second_account_ok", ok2 != null && payload(ok2).get("character") != null, "reply=" + ok2);
            long mistyId = idOf(map(payload(ok2).get("character")).get("id"));
            c2.drain();
            c2.send("c-5", "world.enter", obj("mapId", "area_3070"));
            Map<String, Object> snap2 = c2.awaitType("world.snapshot");
            check("enter.second_client_sees_two_players", snap2 != null
                    && players(payload(snap2)).size() == 2
                    && hasPlayer(payload(snap2), ashId) && hasPlayer(payload(snap2), mistyId)
                    && idOf(map(payload(snap2).get("self")).get("characterId")) == mistyId, "snapshot=" + payload(snap2));
            Map<String, Object> snap1b = c1.awaitType("world.snapshot");
            check("enter.first_client_notified_two_players", snap1b != null
                    && players(payload(snap1b)).size() == 2
                    && idOf(map(payload(snap1b).get("self")).get("characterId")) == ashId, "snapshot=" + payload(snap1b));

            c3.drain();
            c3.send("c-6", "auth.login", obj("username", "brock", "password", "pewter1"));
            Map<String, Object> ok3 = c3.awaitType("auth.ok");
            check("login.third_account_ok", ok3 != null, "reply=" + ok3);
            long brockId = idOf(map(payload(ok3).get("character")).get("id"));
            c3.drain();
            c3.send("c-7", "world.enter", obj("mapId", "area_3070"));
            Map<String, Object> snap3 = c3.awaitType("world.snapshot");
            check("enter.third_client_sees_three_players", snap3 != null && players(payload(snap3)).size() == 3
                    && hasPlayer(payload(snap3), ashId) && hasPlayer(payload(snap3), mistyId)
                    && hasPlayer(payload(snap3), brockId), "snapshot=" + payload(snap3));
            Map<String, Object> snap1c = c1.awaitType("world.snapshot");
            Map<String, Object> snap2c = c2.awaitType("world.snapshot");
            check("enter.existing_clients_notified_three_players",
                    snap1c != null && players(payload(snap1c)).size() == 3 && hasPlayer(payload(snap1c), brockId)
                            && snap2c != null && players(payload(snap2c)).size() == 3 && hasPlayer(payload(snap2c), brockId),
                    "c1=" + payload(snap1c) + " c2=" + payload(snap2c));

            // ---------- 3. player.move ----------
            c1.drain();
            c2.drain();
            c3.drain();
            c1.send("c-10", "player.move", obj("seq", 1L,
                    "pos", obj("x", 0.5471, "y", 2.55, "z", -0.0617), "yaw", 1.5));
            Map<String, Object> mv2 = c2.awaitType("player.move");
            Map<String, Object> mv3 = c3.awaitType("player.move");
            check("move.broadcast_to_other_two", isMoveOf(mv2, ashId, "ash", 0.5471, 1.5)
                    && isMoveOf(mv3, ashId, "ash", 0.5471, 1.5), "c2=" + mv2 + " c3=" + mv3);
            check("move.no_echo_to_sender", !c1.hasType("player.move", 350), "sender received its own move echo");

            // 超速跳变（200 m）被拒
            c1.send("c-11", "player.move", obj("seq", 2L,
                    "pos", obj("x", 200.5471, "y", 2.55, "z", -0.0617), "yaw", 0.0));
            Map<String, Object> rej = c1.awaitError("MOVE_REJECTED");
            check("move.speed_hack_rejected", rej != null, "no MOVE_REJECTED reply");
            check("move.speed_hack_not_broadcast", !c2.hasType("player.move", 350)
                    && !c3.hasType("player.move", 350), "rejected move was broadcast");

            // 被拒后仍可从小步移动继续（基准位置未被污染）
            c1.send("c-12", "player.move", obj("seq", 2L,
                    "pos", obj("x", 0.7471, "y", 2.55, "z", -0.0617), "yaw", 1.25));
            check("move.small_step_after_reject_accepted", isMoveOf(c2.awaitType("player.move"), ashId, "ash", 0.7471, 1.25),
                    "small step after reject was not broadcast");
            c3.awaitType("player.move");

            // 过期 seq
            c1.send("c-13", "player.move", obj("seq", 1L,
                    "pos", obj("x", 0.8471, "y", 2.55, "z", -0.0617), "yaw", 1.25));
            Map<String, Object> stale = c1.awaitError("STALE_SEQ");
            check("move.stale_seq_rejected", stale != null, "no STALE_SEQ reply");
            check("move.stale_seq_not_broadcast", !c2.hasType("player.move", 350), "stale move was broadcast");

            // ---------- 4. chat ----------
            c1.drain();
            c2.drain();
            c3.drain();
            boolean chatAll = true;
            String chatDetail = "";
            for (int i = 1; i <= 5; i++) {
                String text = "hello-" + i;
                c1.send("c-20" + i, "chat.send", obj("text", "  " + text + "  "));
                for (Client peer : new Client[] {c1, c2, c3}) {
                    Map<String, Object> chat = peer.awaitType("chat.message");
                    if (!isChat(chat, ashId, "ash", text)) {
                        chatAll = false;
                        chatDetail += peer + " got " + chat + "; ";
                    }
                }
            }
            check("chat.broadcast_to_map_incl_sender", chatAll, chatDetail);

            c1.send("c-206", "chat.send", obj("text", "hello-6"));
            Map<String, Object> limited = c1.awaitError("RATE_LIMITED");
            check("chat.rate_limited_6th_message", limited != null
                    && "发送太快了，请稍后再试".equals(payload(limited).get("message")), "reply=" + limited);
            check("chat.rate_limited_not_broadcast", !c2.hasType("chat.message", 350), "6th chat was broadcast");

            c2.send("c-207", "chat.send", obj("text", "    "));
            Map<String, Object> blank = c2.awaitError("BAD_REQUEST");
            check("chat.blank_text_bad_request", blank != null, "reply=" + blank);

            // ---------- 5. 协议错误与连接可用性 ----------
            c1.send("c-30", "nope.unknown", obj());
            Map<String, Object> unknownType = c1.awaitError("UNKNOWN_TYPE");
            check("protocol.unknown_type", unknownType != null
                    && "未知消息类型: nope.unknown".equals(payload(unknownType).get("message"))
                    && "c-30".equals(payload(unknownType).get("refId")), "reply=" + unknownType);
            c1.send("c-31", "ping", obj("nonce", "abc-123"));
            Map<String, Object> pong1 = c1.awaitType("pong");
            check("protocol.connection_usable_after_unknown_type",
                    pong1 != null && "abc-123".equals(payload(pong1).get("nonce")), "reply=" + pong1);

            // 未认证连接
            c4.send("c-40", "world.enter", obj("mapId", "area_3070"));
            Map<String, Object> notAuth = c4.awaitError("NOT_AUTHENTICATED");
            check("protocol.unauthenticated_enter_rejected", notAuth != null, "reply=" + notAuth);
            c4.send("c-41", "chat.send", obj("text", "hi"));
            check("protocol.unauthenticated_chat_rejected", c4.awaitError("NOT_AUTHENTICATED") != null, "no reply");
            c4.sendText("this is { not json");
            Map<String, Object> badJson = c4.awaitError("BAD_JSON");
            check("protocol.bad_json", badJson != null && payload(badJson).get("refId") == null, "reply=" + badJson);
            c4.sendText("{\"v\":1,\"id\":\"c-42\",\"type\":\"ping\"}");
            Map<String, Object> badEnv = c4.awaitError("BAD_ENVELOPE");
            check("protocol.bad_envelope_missing_payload", badEnv != null
                    && "c-42".equals(payload(badEnv).get("refId")), "reply=" + badEnv);
            c4.sendText("{\"v\":2,\"id\":\"c-43\",\"type\":\"ping\",\"payload\":{}}");
            Map<String, Object> badVer = c4.awaitError("BAD_ENVELOPE");
            check("protocol.bad_envelope_version", badVer != null && "c-43".equals(payload(badVer).get("refId")),
                    "reply=" + badVer);
            c4.send("c-44", "ping", obj());
            Map<String, Object> pong4 = c4.awaitType("pong");
            check("protocol.ping_before_auth_without_nonce", pong4 != null && !payload(pong4).containsKey("nonce"),
                    "reply=" + pong4);

            c1.send("c-32", "world.enter", obj("mapId", "area_9999"));
            check("protocol.enter_unknown_map", c1.awaitError("UNKNOWN_MAP") != null, "no UNKNOWN_MAP");
            c1.send("c-33", "world.map_change", obj("toMapId", "area_9999", "entranceId", "ent_1"));
            check("protocol.map_change_unknown_map", c1.awaitError("UNKNOWN_MAP") != null, "no UNKNOWN_MAP");

            // ---------- 6. map_change ----------
            c1.drain();
            c2.drain();
            c3.drain();
            c1.send("c-50", "world.map_change", obj("toMapId", "area_3080", "entranceId", "ent_1"));
            Map<String, Object> changed = c1.awaitType("world.map_changed");
            Map<String, Object> chp = payload(changed);
            Map<String, Object> spawn = chp == null ? null : map(chp.get("spawn"));
            check("map_change.reply_map_changed", chp != null && "area_3080".equals(chp.get("mapId"))
                    && "ent_1".equals(chp.get("entranceId")) && spawn != null && near(spawn.get("x"), 0.0)
                    && near(spawn.get("y"), 0.0) && near(spawn.get("z"), 0.0) && near(spawn.get("yaw"), 0.0),
                    "reply=" + chp);
            Map<String, Object> snapNew = c1.awaitType("world.snapshot");
            check("map_change.mover_gets_new_map_snapshot", snapNew != null && payload(snapNew) != null
                    && "area_3080".equals(payload(snapNew).get("mapId"))
                    && players(payload(snapNew)).size() == 1
                    && idOf(map(payload(snapNew).get("self")).get("characterId")) == ashId,
                    "snapshot=" + payload(snapNew));
            Map<String, Object> snapOld2 = c2.awaitType("world.snapshot");
            Map<String, Object> snapOld3 = c3.awaitType("world.snapshot");
            check("map_change.old_peers_snapshot_without_mover", snapOld2 != null && snapOld3 != null
                    && "area_3070".equals(payload(snapOld2).get("mapId"))
                    && players(payload(snapOld2)).size() == 2 && !hasPlayer(payload(snapOld2), ashId)
                    && players(payload(snapOld3)).size() == 2 && !hasPlayer(payload(snapOld3), ashId),
                    "c2=" + payload(snapOld2) + " c3=" + payload(snapOld3));

            // ---------- 7. 重连：同角色 + 存档位置 ----------
            c1.send("c-51", "player.move", obj("seq", 1L, "pos", obj("x", 0.5, "y", 0.0, "z", 0.0), "yaw", 0.5));
            Thread.sleep(800);
            c1.close();
            c1 = null;
            waitPlayers(server1, "area_3080", 0, 3000);
            check("reconnect.disconnect_removes_from_map", server1.hub().playerCount("area_3080") == 0,
                    "player still in area_3080 after disconnect");

            c1b = Client.connect(port1);
            c1b.send("c-60", "auth.login", obj("username", "ash", "password", "pallet123"));
            Map<String, Object> ok1b = c1b.awaitType("auth.ok");
            String token1b = ok1b == null ? null : (String) payload(ok1b).get("token");
            check("reconnect.same_character_id", ok1b != null
                    && idOf(map(payload(ok1b).get("character")).get("id")) == ashId
                    && token1b != null && !token1b.equals(token1), "reply=" + ok1b);
            c1b.send("c-61", "world.enter", obj("mapId", "area_3080"));
            Map<String, Object> snapRe = c1b.awaitType("world.snapshot");
            Map<String, Object> selfRe = snapRe == null ? null : map(payload(snapRe).get("self"));
            Map<String, Object> posRe = selfRe == null ? null : map(selfRe.get("pos"));
            check("reconnect.enter_restores_saved_position", posRe != null && near(posRe.get("x"), 0.5)
                    && near(posRe.get("y"), 0.0) && near(posRe.get("z"), 0.0) && near(selfRe.get("yaw"), 0.5),
                    "self=" + selfRe);

            // 移动过并切图 → 回到原图时用默认出生点（而不是上一张图的存档位置）
            c1b.drain();
            c2.drain();
            c3.drain();
            c1b.send("c-62", "world.map_change", obj("toMapId", "area_3070", "entranceId", "ent_2"));
            Map<String, Object> changedBack = c1b.awaitType("world.map_changed");
            Map<String, Object> spawnBack = changedBack == null ? null : map(payload(changedBack).get("spawn"));
            check("map_change.back_to_map_uses_default_spawn", spawnBack != null && near(spawnBack.get("x"), 0.0471)
                    && near(spawnBack.get("y"), 2.55) && near(spawnBack.get("z"), -0.0617)
                    && "ent_2".equals(payload(changedBack).get("entranceId")), "reply=" + changedBack);
            Map<String, Object> snapBack2 = c2.awaitType("world.snapshot");
            check("map_change.new_map_peers_snapshot_with_mover", snapBack2 != null
                    && players(payload(snapBack2)).size() == 3 && hasPlayer(payload(snapBack2), ashId),
                    "c2 snapshot=" + payload(snapBack2));
            c1b.awaitType("world.snapshot");
            c3.awaitType("world.snapshot");

            // 在 3070 上移动一小步并落盘，供重启验证
            Thread.sleep(300);
            c1b.send("c-63", "player.move", obj("seq", 1L, "pos", obj("x", 2.0471, "y", 2.55, "z", -0.0617), "yaw", 1.25));
            check("move.after_map_change_broadcast",
                    isMoveOf(c2.awaitType("player.move"), ashId, "ash", 2.0471, 1.25), "no move broadcast");
            c3.awaitType("player.move");
            Thread.sleep(800);

            c1b.close();
            c1b = null;
            c2.close();
            c2 = null;
            c3.close();
            c3 = null;
            c4.close();
            c4 = null;
            waitPlayers(server1, "area_3070", 0, 3000);
            waitPlayers(server1, "area_3080", 0, 3000);
            check("disconnect.room_emptied", server1.hub().playerCount("area_3070") == 0
                    && server1.hub().playerCount("area_3080") == 0, "rooms not empty after disconnects");

            // ---------- 8. 服务器重启后恢复本次会话的存档 ----------
            // 注意：上面 c1b 的移动在断线时被强制落库（x=2.0471, yaw=1.25）。
            server1.close();
            server1 = null;
            server2 = Main.startServer(0, db.toString(), maps);
            int port2 = server2.port();
            System.out.println("server2 port=" + port2 + " (restarted on same db)");
            c5 = Client.connect(port2);
            c5.send("c-70", "auth.login", obj("username", "ash", "password", "pallet123"));
            Map<String, Object> ok5 = c5.awaitType("auth.ok");
            check("restart.login_same_character", ok5 != null
                    && idOf(map(payload(ok5).get("character")).get("id")) == ashId, "reply=" + ok5);
            c5.send("c-71", "world.enter", obj("mapId", "area_3070"));
            Map<String, Object> snap5 = c5.awaitType("world.snapshot");
            Map<String, Object> self5 = snap5 == null ? null : map(payload(snap5).get("self"));
            Map<String, Object> pos5 = self5 == null ? null : map(self5.get("pos"));
            check("restart.snapshot_saved_map_and_position", snap5 != null
                    && "area_3070".equals(payload(snap5).get("mapId")) && pos5 != null
                    && near(pos5.get("x"), 2.0471) && near(pos5.get("y"), 2.55) && near(pos5.get("z"), -0.0617)
                    && near(self5.get("yaw"), 1.25), "self=" + self5);
            c5.close();
            c5 = null;
            waitPlayers(server2, "area_3070", 0, 3000);
            server2.close();
            server2 = null;

            // ---------- 9. SQLite 内容检查 ----------
            Class.forName("org.sqlite.JDBC");
            try (Connection conn = DriverManager.getConnection("jdbc:sqlite:" + db)) {
                try (PreparedStatement ps = conn.prepareStatement(
                        "SELECT password_hash, salt, iterations FROM accounts WHERE username = ?")) {
                    ps.setString(1, "ash");
                    try (ResultSet rs = ps.executeQuery()) {
                        boolean has = rs.next();
                        String hash = has ? rs.getString(1) : null;
                        String salt = has ? rs.getString(2) : null;
                        int iters = has ? rs.getInt(3) : -1;
                        check("sqlite.password_not_plaintext", has && hash != null && !hash.equals("pallet123")
                                && hash.matches("[0-9a-f]{64}") && salt != null && salt.matches("[0-9a-f]{32}")
                                && iters == 120000, "hash=" + hash + " salt=" + salt + " iters=" + iters);
                    }
                }
                try (Statement st = conn.createStatement();
                     ResultSet rs = st.executeQuery("SELECT count(*) FROM accounts")) {
                    check("sqlite.three_accounts", rs.next() && rs.getInt(1) == 3, "accounts=" + rs.getInt(1));
                }
                try (Statement st = conn.createStatement();
                     ResultSet rs = st.executeQuery("SELECT count(*) FROM player_state")) {
                    check("sqlite.player_state_rows", rs.next() && rs.getInt(1) >= 1, "rows=" + rs.getInt(1));
                }
                try (PreparedStatement ps = conn.prepareStatement(
                        "SELECT map_id, x, y, z, yaw FROM player_state WHERE character_id = ?")) {
                    ps.setLong(1, ashId);
                    try (ResultSet rs = ps.executeQuery()) {
                        boolean has = rs.next();
                        check("sqlite.ash_state_persisted", has && "area_3070".equals(rs.getString(1))
                                && Math.abs(rs.getDouble(2) - 2.0471) < 1e-9
                                && Math.abs(rs.getDouble(5) - 1.25) < 1e-9, "row=" + (has ? rs.getString(1) : "none"));
                    }
                }
            }
        } finally {
            for (Client c : new Client[] {c1, c2, c3, c4, c1b, c5}) {
                if (c != null) {
                    try {
                        c.close();
                    } catch (RuntimeException ignored) {
                        // best effort
                    }
                }
            }
            try {
                if (server1 != null) {
                    server1.close();
                }
            } catch (RuntimeException ignored) {
                // best effort
            }
            try {
                if (server2 != null) {
                    server2.close();
                }
            } catch (RuntimeException ignored) {
                // best effort
            }
            deleteDb(db);
        }

        // G3 战斗接入测试（真实服务端 + 真实 WebSocket 客户端 + mock sidecar；无 Node 时跳过）
        BattleTestSuite.Result battle = BattleTestSuite.run();
        pass += battle.pass;
        fail += battle.fail;

        System.out.println("SUMMARY pass=" + pass + " fail=" + fail);
        System.exit(fail == 0 ? 0 : 1);
    }

    // ---- assertions -------------------------------------------------------

    private static void check(String name, boolean ok, String detail) {
        if (ok) {
            pass++;
            System.out.println("PASS " + name);
        } else {
            fail++;
            System.out.println("FAIL " + name + " - " + reason(detail));
        }
    }

    private static String reason(String detail) {
        if (detail == null) {
            return "assertion failed";
        }
        return detail.length() > 600 ? detail.substring(0, 600) + "..." : detail;
    }

    // ---- payload inspection helpers --------------------------------------

    @SuppressWarnings("unchecked")
    private static Map<String, Object> payload(Map<String, Object> envelope) {
        if (envelope == null || !(envelope.get("payload") instanceof Map<?, ?> m)) {
            return null;
        }
        return (Map<String, Object>) m;
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> map(Object o) {
        return o instanceof Map<?, ?> m ? (Map<String, Object>) m : null;
    }

    @SuppressWarnings("unchecked")
    private static List<Map<String, Object>> players(Map<String, Object> snapshotPayload) {
        List<Map<String, Object>> out = new ArrayList<>();
        if (snapshotPayload != null && snapshotPayload.get("players") instanceof List<?> list) {
            for (Object o : list) {
                if (o instanceof Map<?, ?> m) {
                    out.add((Map<String, Object>) m);
                }
            }
        }
        return out;
    }

    private static boolean hasPlayer(Map<String, Object> snapshotPayload, long characterId) {
        for (Map<String, Object> p : players(snapshotPayload)) {
            if (idOf(p.get("characterId")) == characterId) {
                return true;
            }
        }
        return false;
    }

    private static boolean isMoveOf(Map<String, Object> msg, long characterId, String name, double x, double yaw) {
        Map<String, Object> p = payload(msg);
        if (msg == null || !"player.move".equals(msg.get("type")) || p == null) {
            return false;
        }
        Map<String, Object> pos = map(p.get("pos"));
        return idOf(p.get("characterId")) == characterId && name.equals(p.get("name"))
                && pos != null && near(pos.get("x"), x) && near(p.get("yaw"), yaw)
                && p.get("serverTime") instanceof Number;
    }

    private static boolean isChat(Map<String, Object> msg, long characterId, String name, String text) {
        Map<String, Object> p = payload(msg);
        if (msg == null || !"chat.message".equals(msg.get("type")) || p == null) {
            return false;
        }
        Map<String, Object> from = map(p.get("from"));
        return "map".equals(p.get("channel")) && text.equals(p.get("text"))
                && from != null && idOf(from.get("characterId")) == characterId && name.equals(from.get("name"))
                && p.get("serverTime") instanceof Number;
    }

    private static long idOf(Object o) {
        return o instanceof Number n ? n.longValue() : -1L;
    }

    private static boolean near(Object v, double expected) {
        return v instanceof Number n && Math.abs(n.doubleValue() - expected) <= 1e-9;
    }

    private static boolean isFutureIso(Object o) {
        if (!(o instanceof String s)) {
            return false;
        }
        try {
            return java.time.Instant.parse(s).toEpochMilli() > System.currentTimeMillis();
        } catch (RuntimeException e) {
            return false;
        }
    }

    private static void waitUntil(BooleanSupplier cond, long timeoutMs) throws InterruptedException {
        long deadline = System.nanoTime() + timeoutMs * 1_000_000L;
        while (System.nanoTime() < deadline) {
            if (cond.getAsBoolean()) {
                return;
            }
            Thread.sleep(20);
        }
    }

    private static void waitPlayers(Main.Server server, String mapId, int expected, long timeoutMs)
            throws InterruptedException {
        waitUntil(() -> server.hub().playerCount(mapId) == expected, timeoutMs);
    }

    private static void deleteDb(Path db) {
        for (String suffix : new String[] {"", "-wal", "-shm", "-journal"}) {
            try {
                Files.deleteIfExists(Paths.get(db.toString() + suffix));
            } catch (Exception ignored) {
                // best effort
            }
        }
    }

    // ---- websocket test client -------------------------------------------

    /** 同步风格的 WebSocket 测试客户端：收到的消息进 inbox，未匹配的消息暂存在 deferred。 */
    static final class Client implements WebSocket.Listener, AutoCloseable {
        final BlockingQueue<Map<String, Object>> inbox = new LinkedBlockingQueue<>();
        final List<Map<String, Object>> deferred = new ArrayList<>();
        final Object lock = new Object();
        final StringBuilder partial = new StringBuilder();
        WebSocket ws;

        static Client connect(int port) {
            Client c = new Client();
            HttpClient http = HttpClient.newHttpClient();
            c.ws = http.newWebSocketBuilder()
                    .buildAsync(URI.create("ws://127.0.0.1:" + port + "/"), c)
                    .join();
            return c;
        }

        void sendText(String text) {
            ws.sendText(text, true).join();
        }

        void send(String id, String type, Map<String, Object> payload) {
            sendText(Json.stringify(GameHub.envelope(id, type, payload)));
        }

        void drain() {
            synchronized (lock) {
                inbox.clear();
                deferred.clear();
            }
        }

        Map<String, Object> awaitMatch(Predicate<Map<String, Object>> pred, long timeoutMs) throws InterruptedException {
            long deadline = System.nanoTime() + timeoutMs * 1_000_000L;
            synchronized (lock) {
                Iterator<Map<String, Object>> it = deferred.iterator();
                while (it.hasNext()) {
                    Map<String, Object> m = it.next();
                    if (pred.test(m)) {
                        it.remove();
                        return m;
                    }
                }
            }
            while (true) {
                long remainMs = (deadline - System.nanoTime()) / 1_000_000L;
                if (remainMs <= 0) {
                    return null;
                }
                Map<String, Object> m = inbox.poll(remainMs, TimeUnit.MILLISECONDS);
                if (m == null) {
                    return null;
                }
                if (pred.test(m)) {
                    return m;
                }
                synchronized (lock) {
                    deferred.add(m);
                }
            }
        }

        Map<String, Object> awaitAny(long timeoutMs) throws InterruptedException {
            return awaitMatch(m -> true, timeoutMs);
        }

        Map<String, Object> awaitType(String type) throws InterruptedException {
            return awaitMatch(m -> type.equals(m.get("type")), AWAIT_MS);
        }

        Map<String, Object> awaitError(String code) throws InterruptedException {
            return awaitMatch(m -> {
                if (!"error".equals(m.get("type"))) {
                    return false;
                }
                Map<String, Object> p = payload(m);
                return p != null && code.equals(p.get("code"));
            }, AWAIT_MS);
        }

        /** 在 waitMs 内是否收到某类型消息（收到即消费）。 */
        boolean hasType(String type, long waitMs) throws InterruptedException {
            return awaitMatch(m -> type.equals(m.get("type")), waitMs) != null;
        }

        @Override
        public void onOpen(WebSocket webSocket) {
            webSocket.request(1);
        }

        @Override
        public CompletionStage<?> onText(WebSocket webSocket, CharSequence data, boolean last) {
            synchronized (lock) {
                partial.append(data);
                if (last) {
                    String text = partial.toString();
                    partial.setLength(0);
                    try {
                        Map<String, Object> m = map(Json.parse(text));
                        if (m != null) {
                            inbox.add(m);
                        }
                    } catch (RuntimeException e) {
                        System.out.println("client: server sent non-JSON text: " + text);
                    }
                }
            }
            webSocket.request(1);
            return null;
        }

        @Override
        public CompletionStage<?> onClose(WebSocket webSocket, int statusCode, String reason) {
            return null;
        }

        @Override
        public void onError(WebSocket webSocket, Throwable error) {
            // expected when the server closes connections during shutdown
        }

        @Override
        public void close() {
            WebSocket w = ws;
            if (w == null) {
                return;
            }
            try {
                w.sendClose(WebSocket.NORMAL_CLOSURE, "bye").get(3, TimeUnit.SECONDS);
            } catch (Exception ignored) {
                // best effort (connection may already be closed by server)
            }
        }
    }
}
