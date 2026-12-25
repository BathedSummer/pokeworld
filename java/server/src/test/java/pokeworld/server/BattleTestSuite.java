package pokeworld.server;

import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * G3 战斗接入测试套件（真实服务端 + 真实 WebSocket 客户端 + Node mock sidecar）。
 *
 * <p>由 {@link ServerTestMain#main(String[])} 在 G2 用例之后调用；使用独立的临时数据库，
 * 结束后删除。没有 Node 时整段跳过并打印 NOTE（G2 用例仍全部运行）。
 *
 * <p>mock sidecar 位于 java/server/src/test/resources/mock-sidecar.js，数值规则见该文件头注释：
 * pikachu L5 maxHp 20，rattata L3 maxHp 13，thundershock 伤害 5、pp 30，对手每回合打 self 2 点，
 * pokeball 需 hp*3 &lt;= maxHp 才捕获，masterball 必中。
 */
final class BattleTestSuite {
    private static final long AWAIT = 3000;
    private static final String MAP = "area_3070";
    private static final String MAP2 = "area_3080";
    private static final double SPAWN_Y = 2.55;
    private static final double SPAWN_Z = -0.0617;
    private static final long[] SEED = {20261226L, 20261227L, 20261228L, 20261229L};
    private static final String[] BALLS = {"pokeball", "greatball", "ultraball", "masterball"};

    private int pass;
    private int fail;
    private int msgCounter;
    private final List<ServerTestMain.Client> clients = new ArrayList<>();
    private final List<Main.Server> servers = new ArrayList<>();
    private final List<Path> dbs = new ArrayList<>();

    /** 汇总结果。 */
    static final class Result {
        final int pass;
        final int fail;

        Result(int pass, int fail) {
            this.pass = pass;
            this.fail = fail;
        }
    }

    static Result run() {
        BattleTestSuite t = new BattleTestSuite();
        try {
            t.execute();
        } catch (Throwable e) {
            t.fail++;
            System.out.println("FAIL g3.suite_crashed - " + e);
            e.printStackTrace(System.out);
        } finally {
            t.cleanup();
        }
        return new Result(t.pass, t.fail);
    }

    // ---- main scenario ----------------------------------------------------

    private void execute() throws Exception {
        Path mock = ServerConfig.repoDir().resolve("java/server/src/test/resources/mock-sidecar.js");
        check("g3.mock_sidecar_present", Files.exists(mock), "missing " + mock);
        if (!Files.exists(mock) || !nodeAvailable()) {
            if (!nodeAvailable()) {
                System.out.println("NOTE battle tests skipped: node not found on PATH (mock sidecar needs Node)");
            }
            return;
        }

        Path dbPath = Paths.get(System.getProperty("java.io.tmpdir"), "pokeworld-g3-test-" + System.currentTimeMillis() + ".db");
        dbs.add(dbPath);
        String db = dbPath.toString();
        ServerConfig.BattleOptions bo = new ServerConfig.BattleOptions();
        bo.encounterSteps = 1;
        bo.sidecarScript = mock.toString();
        Main.Server server = Main.startServer(new ServerConfig(0, db, List.of(MAP, MAP2), bo));
        servers.add(server);
        Connection conn = DriverManager.getConnection("jdbc:sqlite:" + db);
        try {
            scenario(server, conn, db, bo);
        } finally {
            conn.close();
        }
    }

    private void scenario(Main.Server server, Connection conn, String db, ServerConfig.BattleOptions bo) throws Exception {
        // ---------- 1. 登录 / 首次发球 ----------
        ServerTestMain.Client a = loginEnter(server.port(), "red", "redpw1", "red");
        long redId = charId(conn, "red");
        check("g3.starter_balls.granted_10", ballCount(conn, redId, "pokeball") == 10, "pokeball=" + ballCount(conn, redId, "pokeball"));

        // ---------- 2. 遇敌触发（steps=1）+ battle.start 形状 ----------
        double redX = 0.0471;
        long redSeq = 1;
        redX += 0.05;
        move(a, redSeq, redX);
        Map<String, Object> bsA = payload(a.awaitType("battle.start"));
        check("g3.encounter.battle_start_received", bsA != null, "no battle.start after accepted move");
        String bIdA = bsA == null ? null : (String) bsA.get("battleId");
        check("g3.battle_start.battle_id_format", bIdA != null && bIdA.matches("b-[0-9a-f]{8}"), "battleId=" + bIdA);
        check("g3.battle_start.header", bsA != null && "wild".equals(bsA.get("kind"))
                && Boolean.FALSE.equals(bsA.get("resume")) && num(bsA.get("lastSeq"), -1) && num(bsA.get("turn"), 1),
                "header=" + bsA);
        check("g3.battle_start.self_pikachu_moves", bsA != null && isPikachuSelf(asMap(bsA.get("self"))), "self=" + (bsA == null ? null : bsA.get("self")));
        check("g3.battle_start.opponent_rattata", bsA != null && isRattata(asMap(bsA.get("opponent")), 13), "opponent=" + (bsA == null ? null : bsA.get("opponent")));
        Map<String, Object> ballsA = bsA == null ? null : asMap(bsA.get("balls"));
        check("g3.battle_start.balls", ballsA != null && ballsA.size() == 1 && num(ballsA.get("pokeball"), 10), "balls=" + ballsA);
        List<Map<String, Object>> evsA = awaitEvents(a, bIdA, 3);
        check("g3.battle_start.events_seq_0_2", seqsAre(evsA, 0) && "switch,switch,turn".equals(evTypes(evsA)), "types=" + evTypes(evsA));
        // 服务端先发事件、后写 battle_sessions.state，测试侧轮询等最终快照（seq=2）
        Map<String, Object> sessA = waitSession(conn, bIdA, 2);
        Map<String, Object> sessAState = sessA == null ? null : asMap(sessA.get("state"));
        check("g3.battle_sessions.open_row", sessA != null && sessA.get("ended_at") == null
                && sessA.get("started_at") instanceof Number st && st.longValue() > 0
                && sessAState != null && seedEquals(asList(sessAState.get("seed"))) && num(sessAState.get("seq"), 2), "row=" + sessA);
        check("g3.battle_sessions.state_shape", sessAState != null && num(sessAState.get("turn"), 1)
                && num(asMap(sessAState.get("self")).get("hp"), 20) && num(asMap(sessAState.get("opponent")).get("hp"), 13)
                && num(asMap(sessAState.get("balls")).get("pokeball"), 10), "state=" + sessAState);
        check("g3.starter.lazy_created_party_slot0", num(partySlot(conn, redId, 0) == null ? null : partySlot(conn, redId, 0).get("maxHp"), 20)
                && "pikachu".equals(partySlot(conn, redId, 0).get("speciesId")) && partyCount(conn, redId) == 1, "party=" + partySlot(conn, redId, 0));

        // ---------- 3. 第二个玩家：夹带数值字段被忽略 ----------
        ServerTestMain.Client b = loginEnter(server.port(), "blue", "bluepw1", "blue");
        long blueId = charId(conn, "blue");
        // 初始只发 pokeball×10；测试直接给 blue 塞一颗 masterball 用于「必中捕获」用例
        exec(conn, "INSERT INTO inventory(character_id, item_id, count) VALUES(?,?,?)", blueId, "masterball", 1L);
        double blueX = 0.0471 + 0.05;
        move(b, 1, blueX);
        Map<String, Object> bsB = payload(b.awaitType("battle.start"));
        String bIdB = bsB == null ? null : (String) bsB.get("battleId");
        check("g3.encounter.blue_battle_start", bIdB != null && bIdB.matches("b-[0-9a-f]{8}") && !bIdB.equals(bIdA), "battleId=" + bIdB);
        awaitEvents(b, bIdB, 3);

        b.send(nextId(), "battle.action", Json.obj("battleId", bIdB, "action", "move", "moveId", "thundershock",
                "damage", 999L, "hp", 1L, "maxHp", 1L, "opponentHp", 0L, "target", 0L, "slot", 0L,
                "crit", true, "amount", 999L, "pp", 0L));
        List<Map<String, Object>> bEvs = awaitEvents(b, bIdB, 5);
        Map<String, Object> bEarlyEnd = b.awaitMatch(m -> "battle.end".equals(m.get("type")), 300);
        check("g3.extras.no_end_too_early", bEarlyEnd == null, "battle ended unexpectedly");

        a.send(nextId(), "battle.action", Json.obj("battleId", bIdA, "action", "move", "moveId", "thundershock"));
        List<Map<String, Object>> aEvs = awaitEvents(a, bIdA, 5);
        check("g3.move.seq_3_7", seqsAre(aEvs, 3) && "move,damage,move,damage,turn".equals(evTypes(aEvs)), "types=" + evTypes(aEvs));
        Map<String, Object> aDmg = eventAt(aEvs, 1);
        check("g3.move.events_values", aDmg != null && num(aDmg.get("amount"), 5) && num(aDmg.get("hp"), 8)
                && num(aDmg.get("maxHp"), 13), "damage event=" + aDmg);
        Map<String, Object> aSelf = eventAt(aEvs, 3);
        check("g3.move.opponent_counter", aSelf != null && num(aSelf.get("amount"), 2) && num(aSelf.get("hp"), 18), "self damage=" + aSelf);
        check("g3.extras.ignored_events_identical", sameEventJson(aEvs, bEvs), "events differ between plain and extras action");
        boolean[] bNumbers = new boolean[3];
        Map<String, Object> bDmg = eventAt(bEvs, 1);
        Map<String, Object> bSelf = eventAt(bEvs, 3);
        bNumbers[0] = bDmg != null && num(bDmg.get("amount"), 5) && num(bDmg.get("hp"), 8) && num(bDmg.get("maxHp"), 13);
        bNumbers[1] = bSelf != null && num(bSelf.get("amount"), 2) && num(bSelf.get("hp"), 18);
        bNumbers[2] = evTypes(bEvs).equals("move,damage,move,damage,turn");
        check("g3.extras.client_damage_999_hp_1_ignored", bNumbers[0] && bNumbers[1] && bNumbers[2],
                "b events=" + evTypes(bEvs) + " dmg=" + bDmg + " self=" + bSelf);

        // ---------- 4. 捕获成功（masterball）+ 入队 ----------
        b.send(nextId(), "battle.action", Json.obj("battleId", bIdB, "action", "item", "itemId", "masterball"));
        List<Map<String, Object>> cEvs = awaitEvents(b, bIdB, 2);
        Map<String, Object> endB = payload(b.awaitType("battle.end"));
        check("g3.capture.ball_capture_events", seqsAre(cEvs, 8) && "ball,capture".equals(evTypes(cEvs))
                && Boolean.TRUE.equals(eventAt(cEvs, 0).get("caught")), "types=" + evTypes(cEvs));
        Map<String, Object> endBState = endB == null ? null : asMap(endB.get("state"));
        Map<String, Object> endBCaught = endBState == null ? null : asMap(endBState.get("caught"));
        check("g3.capture.battle_end_capture", endB != null && "capture".equals(endB.get("result"))
                && bIdB.equals(endB.get("battleId"))
                && endBCaught != null && "rattata".equals(endBCaught.get("speciesId")) && num(endBCaught.get("level"), 3)
                && num(endBCaught.get("hp"), 8) && num(endBCaught.get("maxHp"), 13)
                && num(asMap(endBState.get("self")).get("hp"), 18), "end=" + endB);
        eventually(() -> partySlot(conn, blueId, 1) != null && num(partySlot(conn, blueId, 0).get("hp"), 18));
        Map<String, Object> blueSlot0 = partySlot(conn, blueId, 0);
        Map<String, Object> blueSlot1 = partySlot(conn, blueId, 1);
        check("g3.capture.party_enqueued", blueSlot0 != null && num(blueSlot0.get("hp"), 18) && num(blueSlot0.get("maxHp"), 20)
                && blueSlot1 != null && "rattata".equals(blueSlot1.get("speciesId")) && num(blueSlot1.get("level"), 3)
                && num(blueSlot1.get("hp"), 8) && num(blueSlot1.get("maxHp"), 13) && partyCount(conn, blueId) == 2,
                "party=" + blueSlot0 + " / " + blueSlot1);
        check("g3.capture.masterball_deducted", ballCount(conn, blueId, "masterball") == 0 && ballCount(conn, blueId, "pokeball") == 10,
                "masterball=" + ballCount(conn, blueId, "masterball") + " pokeball=" + ballCount(conn, blueId, "pokeball"));
        Map<String, Object> sessB = waitClosed(conn, bIdB);
        check("g3.capture.session_closed", sessB != null && sessB.get("ended_at") != null
                && num(asMap(sessB.get("state")).get("seq"), 9), "session=" + sessB);
        check("g3.capture.battle_log_10_rows", eventually(() -> seqsContiguous(logSeqs(conn, bIdB), 10)), "seqs=" + logSeqs(conn, bIdB));
        check("g3.battle_log.event_text_matches", eventually(() -> logEventType(conn, bIdB, 9, "capture") && logEventType(conn, bIdB, 0, "switch")),
                "seq9=" + logEvent(conn, bIdB, 9));
        b.drain();

        // ---------- 5. 战斗中移动 / 切图被拒 BATTLE_ACTIVE ----------
        String mvId = nextId();
        a.send(mvId, "player.move", Json.obj("seq", redSeq + 1, "pos", pos(redX + 0.05), "yaw", 0.0));
        Map<String, Object> act = a.awaitError("BATTLE_ACTIVE");
        check("g3.battle_active.move_rejected", act != null && mvId.equals(payload(act).get("refId")), "err=" + act);
        check("g3.battle_active.move_not_broadcast", !b.hasType("player.move", 350), "rejected move was broadcast");
        String mcId = nextId();
        a.send(mcId, "world.map_change", Json.obj("toMapId", MAP2));
        Map<String, Object> actMc = a.awaitError("BATTLE_ACTIVE");
        check("g3.battle_active.map_change_rejected", actMc != null && mcId.equals(payload(actMc).get("refId")), "err=" + actMc);
        check("g3.battle_active.map_change_not_applied", !b.hasType("world.snapshot", 350) && server.hub().playerCount(MAP) == 2,
                "players in " + MAP + "=" + server.hub().playerCount(MAP));

        // ---------- 6. 非法 battle.action ----------
        check("g3.action.wrong_battle_id", battleActionError(a, Json.obj("battleId", "b-00000000", "action", "move", "moveId", "thundershock"), "BATTLE_NOT_FOUND"), "expected BATTLE_NOT_FOUND");
        check("g3.action.switch_invalid", battleActionError(a, Json.obj("battleId", bIdA, "action", "switch", "moveId", "tackle"), "BATTLE_ACTION_INVALID"), "expected BATTLE_ACTION_INVALID");
        check("g3.action.unknown_move_invalid", battleActionError(a, Json.obj("battleId", bIdA, "action", "move", "moveId", "flamethrower"), "BATTLE_ACTION_INVALID"), "expected BATTLE_ACTION_INVALID");
        check("g3.action.move_without_move_id_invalid", battleActionError(a, Json.obj("battleId", bIdA, "action", "move"), "BATTLE_ACTION_INVALID"), "expected BATTLE_ACTION_INVALID");
        check("g3.action.non_ball_item_invalid", battleActionError(a, Json.obj("battleId", bIdA, "action", "item", "itemId", "potion"), "BATTLE_ACTION_INVALID"), "expected BATTLE_ACTION_INVALID");
        check("g3.action.ball_not_owned_invalid", battleActionError(a, Json.obj("battleId", bIdA, "action", "item", "itemId", "greatball"), "BATTLE_ACTION_INVALID"), "expected BATTLE_ACTION_INVALID");
        check("g3.action.missing_battle_id_bad_request", battleActionError(a, Json.obj("action", "run"), "BAD_REQUEST"), "expected BAD_REQUEST");
        check("g3.action.missing_action_bad_request", battleActionError(a, Json.obj("battleId", bIdA), "BAD_REQUEST"), "expected BAD_REQUEST");
        check("g3.action.invalid_no_events_no_deduction", !a.hasType("battle.event", 350)
                && ballCount(conn, redId, "pokeball") == 10 && logSeqs(conn, bIdA).size() == 8, "events/deduction/log changed");
        ServerTestMain.Client guest = client(server.port());
        guest.send(nextId(), "battle.action", Json.obj("battleId", bIdA, "action", "run"));
        check("g3.action.unauthenticated", guest.awaitError("NOT_AUTHENTICATED") != null, "no NOT_AUTHENTICATED");
        guest.close();

        // ---------- 7. move 推进行为直到击败 → battle.end win + 写回 ----------
        a.send(nextId(), "battle.action", Json.obj("battleId", bIdA, "action", "move", "moveId", "thundershock"));
        List<Map<String, Object>> t1 = awaitEvents(a, bIdA, 5);
        a.send(nextId(), "battle.action", Json.obj("battleId", bIdA, "action", "move", "moveId", "thundershock"));
        // 第二发 thundershock 直接击倒（13→8→3→0）：move, damage, faint, end
        List<Map<String, Object>> t2 = awaitEvents(a, bIdA, 4);
        Map<String, Object> endA = payload(a.awaitType("battle.end"));
        check("g3.move.t1_seq_8_12", seqsAre(t1, 8) && "move,damage,move,damage,turn".equals(evTypes(t1))
                && num(eventAt(t1, 1).get("hp"), 3) && num(eventAt(t1, 3).get("hp"), 16), "t1=" + evTypes(t1));
        check("g3.move.t2_seq_13_16_win_events", seqsAre(t2, 13) && "move,damage,faint,end".equals(evTypes(t2))
                && num(eventAt(t2, 1).get("amount"), 3) && num(eventAt(t2, 1).get("hp"), 0), "t2=" + evTypes(t2));
        Map<String, Object> endAState = endA == null ? null : asMap(endA.get("state"));
        check("g3.defeat.battle_end_win", endA != null && "win".equals(endA.get("result"))
                && num(endAState.get("turn"), 3) && num(asMap(endAState.get("self")).get("hp"), 16)
                && num(asMap(endAState.get("opponent")).get("hp"), 0) && endAState.containsKey("caught") && endAState.get("caught") == null,
                "end=" + endA);
        waitPartyHp(conn, redId, 16);
        Map<String, Object> redSlot0 = partySlot(conn, redId, 0);
        check("g3.defeat.party_hp_written_back", redSlot0 != null && num(redSlot0.get("hp"), 16) && num(redSlot0.get("maxHp"), 20),
                "party=" + redSlot0);
        Map<String, Object> sessA2 = waitClosed(conn, bIdA);
        Map<String, Object> sessA2State = sessA2 == null ? null : asMap(sessA2.get("state"));
        check("g3.defeat.session_closed_with_snapshot", sessA2 != null && sessA2.get("ended_at") != null
                && num(sessA2State.get("turn"), 3) && num(sessA2State.get("seq"), 16)
                && seedEquals(asList(sessA2State.get("seed"))) && num(asMap(sessA2State.get("balls")).get("pokeball"), 10)
                && num(asMap(sessA2State.get("self")).get("hp"), 16), "state=" + sessA2State);
        check("g3.defeat.battle_log_17_rows_contiguous", eventually(() -> seqsContiguous(logSeqs(conn, bIdA), 17)
                && logEventType(conn, bIdA, 16, "end") && logEventType(conn, bIdA, 12, "turn")), "seqs=" + logSeqs(conn, bIdA));
        check("g3.action.after_end_not_found", battleActionError(a, Json.obj("battleId", bIdA, "action", "run"), "BATTLE_NOT_FOUND"), "expected BATTLE_NOT_FOUND");

        // ---------- 8. 战斗结束后可再移动；下一场回满血；masterball 捕获 ----------
        redX += 0.05;
        redSeq += 1;
        move(a, redSeq, redX);
        Map<String, Object> bsA2 = payload(a.awaitType("battle.start"));
        String bIdA2 = bsA2 == null ? null : (String) bsA2.get("battleId");
        awaitEvents(a, bIdA2, 3);
        check("g3.next_battle.new_id_and_healed", bIdA2 != null && !bIdA2.equals(bIdA)
                && num(asMap(bsA2.get("self")).get("hp"), 20), "start=" + bsA2);
        exec(conn, "INSERT INTO inventory(character_id, item_id, count) VALUES(?,?,?)", redId, "masterball", 1L);
        a.send(nextId(), "battle.action", Json.obj("battleId", bIdA2, "action", "item", "itemId", "masterball"));
        List<Map<String, Object>> mEvs = awaitEvents(a, bIdA2, 2);
        Map<String, Object> endA2 = payload(a.awaitType("battle.end"));
        check("g3.capture2.events_and_end", seqsAre(mEvs, 3) && "ball,capture".equals(evTypes(mEvs))
                && endA2 != null && "capture".equals(endA2.get("result"))
                && num(asMap(asMap(endA2.get("state")).get("caught")).get("hp"), 13), "end=" + endA2);
        eventually(() -> partySlot(conn, redId, 1) != null && num(partySlot(conn, redId, 0).get("hp"), 20));
        Map<String, Object> redSlot1 = partySlot(conn, redId, 1);
        check("g3.capture2.enqueued_slot1_healed_self", redSlot1 != null && "rattata".equals(redSlot1.get("speciesId"))
                && num(partySlot(conn, redId, 0).get("hp"), 20) && partyCount(conn, redId) == 2
                && ballCount(conn, redId, "masterball") == 0, "slot1=" + redSlot1 + " slot0=" + partySlot(conn, redId, 0));
        check("g3.capture2.battle_log_5_rows", eventually(() -> seqsContiguous(logSeqs(conn, bIdA2), 5)), "seqs=" + logSeqs(conn, bIdA2));

        // ---------- 9. pokeball 失败（扣球）/ 失败后继续打 / 半血捕获 ----------
        redX += 0.05;
        redSeq += 1;
        move(a, redSeq, redX);
        Map<String, Object> bsA3 = payload(a.awaitType("battle.start"));
        String bIdA3 = bsA3 == null ? null : (String) bsA3.get("battleId");
        awaitEvents(a, bIdA3, 3);
        a.send(nextId(), "battle.action", Json.obj("battleId", bIdA3, "action", "item", "itemId", "pokeball"));
        List<Map<String, Object>> fEvs = awaitEvents(a, bIdA3, 4);
        check("g3.pokeball_fail.events", seqsAre(fEvs, 3) && "ball,move,damage,turn".equals(evTypes(fEvs))
                && Boolean.FALSE.equals(eventAt(fEvs, 0).get("caught")) && num(eventAt(fEvs, 2).get("hp"), 18), "types=" + evTypes(fEvs));
        check("g3.pokeball_fail.no_end", a.awaitMatch(m -> "battle.end".equals(m.get("type")), 300) == null, "battle ended after failed catch");
        check("g3.pokeball_fail.deducted_to_9", ballCount(conn, redId, "pokeball") == 9, "pokeball=" + ballCount(conn, redId, "pokeball"));
        a.send(nextId(), "battle.action", Json.obj("battleId", bIdA3, "action", "move", "moveId", "thundershock"));
        List<Map<String, Object>> f1 = awaitEvents(a, bIdA3, 5);
        a.send(nextId(), "battle.action", Json.obj("battleId", bIdA3, "action", "move", "moveId", "thundershock"));
        List<Map<String, Object>> f2 = awaitEvents(a, bIdA3, 5);
        check("g3.pokeball_fail.then_moves_seq_7_16", seqsAre(f1, 7) && seqsAre(f2, 12)
                && num(eventAt(f1, 3).get("hp"), 16) && num(eventAt(f2, 1).get("hp"), 3) && num(eventAt(f2, 3).get("hp"), 14),
                "f1=" + evTypes(f1) + " f2=" + evTypes(f2));
        a.send(nextId(), "battle.action", Json.obj("battleId", bIdA3, "action", "item", "itemId", "pokeball"));
        List<Map<String, Object>> c3 = awaitEvents(a, bIdA3, 2);
        Map<String, Object> endA3 = payload(a.awaitType("battle.end"));
        check("g3.pokeball_success.events_seq_17_18", seqsAre(c3, 17) && "ball,capture".equals(evTypes(c3))
                && Boolean.TRUE.equals(eventAt(c3, 0).get("caught")) && "rattata".equals(eventAt(c3, 1).get("speciesId"))
                && num(eventAt(c3, 1).get("level"), 3), "types=" + evTypes(c3));
        Map<String, Object> endA3State = endA3 == null ? null : asMap(endA3.get("state"));
        check("g3.pokeball_success.capture_state", endA3 != null && "capture".equals(endA3.get("result"))
                && num(asMap(endA3State.get("caught")).get("hp"), 3) && num(asMap(endA3State.get("caught")).get("maxHp"), 13)
                && num(asMap(endA3State.get("self")).get("hp"), 14), "end=" + endA3);
        eventually(() -> partySlot(conn, redId, 2) != null && num(partySlot(conn, redId, 0).get("hp"), 14));
        Map<String, Object> redSlot2 = partySlot(conn, redId, 2);
        check("g3.pokeball_success.party_slot2_and_balls", redSlot2 != null && "rattata".equals(redSlot2.get("speciesId"))
                && num(redSlot2.get("hp"), 3) && num(redSlot2.get("level"), 3)
                && num(partySlot(conn, redId, 0).get("hp"), 14) && ballCount(conn, redId, "pokeball") == 8,
                "slot2=" + redSlot2 + " pokeball=" + ballCount(conn, redId, "pokeball"));
        check("g3.pokeball_success.battle_log_19_rows", eventually(() -> seqsContiguous(logSeqs(conn, bIdA3), 19)), "seqs=" + logSeqs(conn, bIdA3));

        // ---------- 10. 逃跑 ----------
        redX += 0.05;
        redSeq += 1;
        move(a, redSeq, redX);
        Map<String, Object> bsA4 = payload(a.awaitType("battle.start"));
        String bIdA4 = bsA4 == null ? null : (String) bsA4.get("battleId");
        awaitEvents(a, bIdA4, 3);
        a.send(nextId(), "battle.action", Json.obj("battleId", bIdA4, "action", "run"));
        List<Map<String, Object>> rEvs = awaitEvents(a, bIdA4, 1);
        Map<String, Object> endA4 = payload(a.awaitType("battle.end"));
        check("g3.run.events_and_end", seqsAre(rEvs, 3) && "run".equals(evTypes(rEvs))
                && endA4 != null && "run".equals(endA4.get("result"))
                && num(asMap(asMap(endA4.get("state")).get("self")).get("hp"), 20)
                && asMap(endA4.get("state")).get("caught") == null, "end=" + endA4);
        waitPartyHp(conn, redId, 20);
        check("g3.run.party_hp_healed_20", num(partySlot(conn, redId, 0).get("hp"), 20)
                && eventually(() -> seqsContiguous(logSeqs(conn, bIdA4), 4)), "party=" + partySlot(conn, redId, 0));
        Map<String, Object> sessA4 = waitClosed(conn, bIdA4);
        check("g3.run.session_closed", sessA4 != null && sessA4.get("ended_at") != null,
                "session=" + sessA4);

        // ---------- 11. 断线重连：resume:true，lastSeq 不重置 ----------
        redX += 0.05;
        redSeq += 1;
        move(a, redSeq, redX);
        Map<String, Object> bsA5 = payload(a.awaitType("battle.start"));
        String bIdA5 = bsA5 == null ? null : (String) bsA5.get("battleId");
        awaitEvents(a, bIdA5, 3);
        a.send(nextId(), "battle.action", Json.obj("battleId", bIdA5, "action", "move", "moveId", "thundershock"));
        List<Map<String, Object>> r5 = awaitEvents(a, bIdA5, 5);
        check("g3.reconnect.pre_disconnect_seq_3_7", seqsAre(r5, 3) && num(eventAt(r5, 3).get("hp"), 18), "types=" + evTypes(r5));
        a.close();
        waitPlayerCount(server, MAP, 1);
        eventually(() -> logSeqs(conn, bIdA5).size() == 8);
        Thread.sleep(150); // 让 onClose 收尾（离房/持久化）跑完，再确认战斗未被结算
        check("g3.reconnect.disconnect_does_not_settle",
                sessionRow(conn, bIdA5) != null && sessionRow(conn, bIdA5).get("ended_at") == null
                        && logSeqs(conn, bIdA5).size() == 8 && num(partySlot(conn, redId, 0).get("hp"), 20),
                "session=" + sessionRow(conn, bIdA5) + " log=" + logSeqs(conn, bIdA5).size()
                        + " party=" + partySlot(conn, redId, 0));

        ServerTestMain.Client a2 = client(server.port());
        a2.send(nextId(), "auth.login", Json.obj("username", "red", "password", "redpw1"));
        check("g3.reconnect.login_ok", a2.awaitType("auth.ok") != null, "no auth.ok");
        check("g3.reconnect.starter_balls_not_regranted", ballCount(conn, redId, "pokeball") == 8,
                "pokeball=" + ballCount(conn, redId, "pokeball"));
        a2.send(nextId(), "world.enter", Json.obj("mapId", MAP));
        Map<String, Object> first = a2.awaitAny(AWAIT);
        check("g3.reconnect.snapshot_then_resume", first != null && "world.snapshot".equals(first.get("type")),
                "first=" + (first == null ? null : first.get("type")));
        Map<String, Object> bsR = payload(a2.awaitType("battle.start"));
        Map<String, Object> bsRSelf = bsR == null ? null : asMap(bsR.get("self"));
        check("g3.reconnect.resume_start", bsR != null && bIdA5.equals(bsR.get("battleId"))
                && Boolean.TRUE.equals(bsR.get("resume")) && num(bsR.get("lastSeq"), 7) && num(bsR.get("turn"), 2)
                && num(bsRSelf.get("hp"), 18) && num(bsRSelf.get("maxHp"), 20)
                && num(asMap(bsR.get("opponent")).get("hp"), 8)
                && num(bsR.get("balls") == null ? null : asMap(bsR.get("balls")).get("pokeball"), 8), "resume=" + bsR);
        check("g3.reconnect.thundershock_pp_persisted", ppOf(bsRSelf, "thundershock") == 29, "pp=" + ppOf(bsRSelf, "thundershock"));
        check("g3.reconnect.no_event_replay", a2.awaitMatch(m -> "battle.event".equals(m.get("type")), 300) == null,
                "old events were replayed after resume");
        check("g3.reconnect.no_double_deduction_writeback", ballCount(conn, redId, "pokeball") == 8
                && num(partySlot(conn, redId, 0).get("hp"), 20) && logSeqs(conn, bIdA5).size() == 8,
                "pokeball=" + ballCount(conn, redId, "pokeball") + " party=" + partySlot(conn, redId, 0));
        a2.send(nextId(), "battle.action", Json.obj("battleId", "b-00000000", "action", "run"));
        check("g3.reconnect.wrong_battle_id_not_found", a2.awaitError("BATTLE_NOT_FOUND") != null, "expected BATTLE_NOT_FOUND");
        a2.send(nextId(), "battle.action", Json.obj("battleId", bIdA5, "action", "move", "moveId", "thundershock"));
        List<Map<String, Object>> r6 = awaitEvents(a2, bIdA5, 5);
        check("g3.reconnect.continue_seq_8_12", seqsAre(r6, 8) && num(eventAt(r6, 1).get("hp"), 3) && num(eventAt(r6, 3).get("hp"), 16),
                "types=" + evTypes(r6));
        a2.send(nextId(), "battle.action", Json.obj("battleId", bIdA5, "action", "move", "moveId", "thundershock"));
        List<Map<String, Object>> r7 = awaitEvents(a2, bIdA5, 4);
        Map<String, Object> endA5 = payload(a2.awaitType("battle.end"));
        check("g3.reconnect.finish_seq_13_16_win", seqsAre(r7, 13) && "move,damage,faint,end".equals(evTypes(r7))
                && endA5 != null && "win".equals(endA5.get("result")) && num(asMap(asMap(endA5.get("state")).get("self")).get("hp"), 16),
                "end=" + endA5);
        Map<String, Object> sessA5 = waitClosed(conn, bIdA5);
        waitPartyHp(conn, redId, 16);
        check("g3.reconnect.log_17_rows_party_hp_16", eventually(() -> seqsContiguous(logSeqs(conn, bIdA5), 17))
                && num(partySlot(conn, redId, 0).get("hp"), 16)
                && sessA5 != null && sessA5.get("ended_at") != null, "log=" + logSeqs(conn, bIdA5).size() + " party=" + partySlot(conn, redId, 0));

        // ---------- 12. 服务端重启：未结束战斗被放弃 ----------
        redX += 0.05;
        move(a2, 1, redX);
        Map<String, Object> bsA6 = payload(a2.awaitType("battle.start"));
        String bIdA6 = bsA6 == null ? null : (String) bsA6.get("battleId");
        check("g3.restart.battle_open", bIdA6 != null && sessionRow(conn, bIdA6) != null && sessionRow(conn, bIdA6).get("ended_at") == null,
                "battle=" + bIdA6);
        a2.close();
        b.close();
        server.close();
        Main.Server server2 = Main.startServer(new ServerConfig(0, db, List.of(MAP, MAP2), bo));
        servers.add(server2);
        check("g3.restart.open_session_abandoned", sessionRow(conn, bIdA6) != null && sessionRow(conn, bIdA6).get("ended_at") != null,
                "session=" + sessionRow(conn, bIdA6));
        ServerTestMain.Client a3 = loginEnter(server2.port(), "red", "redpw1", "red_after_restart");
        check("g3.restart.no_balls_regrant", ballCount(conn, redId, "pokeball") == 8, "pokeball=" + ballCount(conn, redId, "pokeball"));
        check("g3.restart.no_resume_after_restart", a3.awaitMatch(m -> "battle.start".equals(m.get("type")), 400) == null,
                "battle.start sent after restart");
        a3.send(nextId(), "battle.action", Json.obj("battleId", bIdA6, "action", "run"));
        check("g3.restart.action_not_found", a3.awaitError("BATTLE_NOT_FOUND") != null, "expected BATTLE_NOT_FOUND");
        a3.close();

        // ---------- 13. sidecar 不可用 → SIDECAR_UNAVAILABLE ----------
        Path badDb = Paths.get(System.getProperty("java.io.tmpdir"), "pokeworld-g3-bad-" + System.currentTimeMillis() + ".db");
        dbs.add(badDb);
        ServerConfig.BattleOptions bad = new ServerConfig.BattleOptions();
        bad.encounterSteps = 1;
        bad.sidecarScript = Paths.get(System.getProperty("java.io.tmpdir"),
                "pokeworld-no-such-sidecar-" + System.currentTimeMillis() + ".js").toString();
        Main.Server server3 = Main.startServer(new ServerConfig(0, badDb.toString(), List.of(MAP), bad));
        servers.add(server3);
        ServerTestMain.Client f = loginEnter(server3.port(), "yellow", "yellow1", "yellow");
        String mvF = nextId();
        f.send(mvF, "player.move", Json.obj("seq", 1L, "pos", pos(0.0471 + 0.05), "yaw", 0.0));
        Map<String, Object> unav = f.awaitError("SIDECAR_UNAVAILABLE");
        check("g3.sidecar_unavailable.error_on_encounter", unav != null && mvF.equals(payload(unav).get("refId")), "err=" + unav);
        check("g3.sidecar_unavailable.no_battle_started", !f.hasType("battle.start", 300)
                && battleActionError(f, Json.obj("battleId", "b-00000000", "action", "run"), "BATTLE_NOT_FOUND"), "battle unexpectedly started");
        f.send(nextId(), "ping", Json.obj());
        check("g3.sidecar_unavailable.server_still_alive", f.awaitType("pong") != null, "no pong after sidecar failure");
        try (Connection conn3 = DriverManager.getConnection("jdbc:sqlite:" + badDb)) {
            long yellowId = charId(conn3, "yellow");
            long sessions = one(conn3, "SELECT COUNT(*) FROM battle_sessions");
            check("g3.sidecar_unavailable.no_battle_row_no_party", sessions == 0 && partyCount(conn3, yellowId) == 0
                    && ballCount(conn3, yellowId, "pokeball") == 10, "sessions=" + sessions + " party=" + partyCount(conn3, yellowId));
        }
        f.close();
    }

    // ---- scenario helpers -------------------------------------------------

    private String nextId() {
        return "c-g" + (++msgCounter);
    }

    private ServerTestMain.Client client(int port) {
        ServerTestMain.Client c = ServerTestMain.Client.connect(port);
        clients.add(c);
        return c;
    }

    private ServerTestMain.Client loginEnter(int port, String user, String pw, String label) throws InterruptedException {
        ServerTestMain.Client c = client(port);
        c.send(nextId(), "auth.login", Json.obj("username", user, "password", pw));
        Map<String, Object> ok = c.awaitType("auth.ok");
        check("g3." + label + ".login", ok != null, "no auth.ok");
        c.send(nextId(), "world.enter", Json.obj("mapId", MAP));
        Map<String, Object> snap = c.awaitType("world.snapshot");
        check("g3." + label + ".enter", snap != null, "no world.snapshot");
        return c;
    }

    private void move(ServerTestMain.Client c, long seq, double x) {
        c.send(nextId(), "player.move", Json.obj("seq", seq, "pos", pos(x), "yaw", 0.0));
    }

    private static Map<String, Object> pos(double x) {
        return Json.obj("x", x, "y", SPAWN_Y, "z", SPAWN_Z);
    }

    private boolean battleActionError(ServerTestMain.Client c, Map<String, Object> payload, String code) throws InterruptedException {
        c.send(nextId(), "battle.action", payload);
        return c.awaitError(code) != null;
    }

    private List<Map<String, Object>> awaitEvents(ServerTestMain.Client c, String battleId, int n) throws InterruptedException {
        List<Map<String, Object>> out = new ArrayList<>();
        for (int i = 0; i < n; i++) {
            Map<String, Object> env = c.awaitMatch(m -> {
                if (!"battle.event".equals(m.get("type"))) {
                    return false;
                }
                Map<String, Object> p = payload(m);
                return p != null && battleId != null && battleId.equals(p.get("battleId"));
            }, AWAIT);
            out.add(payload(env));
        }
        return out;
    }

    private static boolean seqsAre(List<Map<String, Object>> evs, long start) {
        for (int i = 0; i < evs.size(); i++) {
            Map<String, Object> p = evs.get(i);
            if (p == null || !num(p.get("seq"), start + i)) {
                return false;
            }
        }
        return true;
    }

    private static String evTypes(List<Map<String, Object>> evs) {
        StringBuilder sb = new StringBuilder();
        for (Map<String, Object> p : evs) {
            if (sb.length() > 0) {
                sb.append(',');
            }
            Object ev = p == null ? null : p.get("event");
            sb.append(ev instanceof Map<?, ?> m ? m.get("type") : null);
        }
        return sb.toString();
    }

    private static Map<String, Object> eventAt(List<Map<String, Object>> evs, int i) {
        if (i < 0 || i >= evs.size() || evs.get(i) == null) {
            return null;
        }
        return asMap(evs.get(i).get("event"));
    }

    private static boolean sameEventJson(List<Map<String, Object>> x, List<Map<String, Object>> y) {
        if (x.size() != y.size()) {
            return false;
        }
        for (int i = 0; i < x.size(); i++) {
            Map<String, Object> a = x.get(i);
            Map<String, Object> b = y.get(i);
            if (a == null || b == null || !Json.stringify(a.get("event")).equals(Json.stringify(b.get("event")))) {
                return false;
            }
        }
        return true;
    }

    private static boolean isPikachuSelf(Map<String, Object> self) {
        if (self == null || !"pikachu".equals(self.get("speciesId"))) {
            return false;
        }
        if (!num(self.get("level"), 5) || !num(self.get("hp"), 20) || !num(self.get("maxHp"), 20) || self.get("status") != null) {
            return false;
        }
        if (!(self.get("moves") instanceof List<?> ms) || ms.size() != 3) {
            return false;
        }
        String[] ids = {"growl", "tailwhip", "thundershock"};
        for (int i = 0; i < ids.length; i++) {
            if (!(ms.get(i) instanceof Map<?, ?> m) || !ids[i].equals(m.get("id"))) {
                return false;
            }
            if (m.get("name") == null || m.get("type") == null || m.get("category") == null) {
                return false;
            }
        }
        Map<?, ?> ts = (Map<?, ?>) ms.get(2);
        return num(ts.get("power"), 40) && num(ts.get("accuracy"), 100) && num(ts.get("pp"), 30) && num(ts.get("maxpp"), 30);
    }

    private static boolean isRattata(Map<String, Object> opp, int maxHp) {
        return opp != null && "rattata".equals(opp.get("speciesId")) && num(opp.get("level"), 3)
                && num(opp.get("hp"), maxHp) && num(opp.get("maxHp"), maxHp) && opp.get("status") == null
                && !opp.containsKey("moves");
    }

    private static int ppOf(Map<String, Object> self, String moveId) {
        if (self == null || !(self.get("moves") instanceof List<?> ms)) {
            return -1;
        }
        for (Object o : ms) {
            if (o instanceof Map<?, ?> m && moveId.equals(m.get("id")) && m.get("pp") instanceof Number n) {
                return n.intValue();
            }
        }
        return -1;
    }

    private static Map<String, Object> payload(Map<String, Object> env) {
        if (env == null) {
            return null;
        }
        Object p = env.get("payload");
        return p instanceof Map<?, ?> ? asMap(p) : null;
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> asMap(Object o) {
        return o instanceof Map<?, ?> m ? (Map<String, Object>) m : null;
    }

    @SuppressWarnings("unchecked")
    private static List<Object> asList(Object o) {
        return o instanceof List<?> l ? (List<Object>) l : null;
    }

    private static boolean num(Object o, double expected) {
        return o instanceof Number n && Math.abs(n.doubleValue() - expected) < 1e-9;
    }

    private static boolean seedEquals(List<Object> seed) {
        if (seed == null || seed.size() != SEED.length) {
            return false;
        }
        for (int i = 0; i < SEED.length; i++) {
            if (!num(seed.get(i), SEED[i])) {
                return false;
            }
        }
        return true;
    }

    private static void waitPlayerCount(Main.Server server, String mapId, int expected) throws InterruptedException {
        long deadline = System.nanoTime() + 3000L * 1_000_000L;
        while (System.nanoTime() < deadline && server.hub().playerCount(mapId) != expected) {
            Thread.sleep(20);
        }
    }

    private static boolean nodeAvailable() {
        try {
            Process p = new ProcessBuilder("node", "--version").redirectErrorStream(true).start();
            p.getOutputStream().close();
            boolean done = p.waitFor(5, java.util.concurrent.TimeUnit.SECONDS);
            if (!done) {
                p.destroyForcibly();
                return false;
            }
            return p.exitValue() == 0;
        } catch (Exception e) {
            return false;
        }
    }

    // ---- db helpers -------------------------------------------------------

    private static long one(Connection c, String sql, Object... args) throws Exception {
        try (PreparedStatement ps = c.prepareStatement(sql)) {
            for (int i = 0; i < args.length; i++) {
                ps.setObject(i + 1, args[i]);
            }
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? rs.getLong(1) : 0L;
            }
        }
    }

    private static void exec(Connection c, String sql, Object... args) throws Exception {
        try (PreparedStatement ps = c.prepareStatement(sql)) {
            for (int i = 0; i < args.length; i++) {
                ps.setObject(i + 1, args[i]);
            }
            ps.executeUpdate();
        }
    }

    /** 轮询条件（服务端「先发事件、后写库」的顺序导致测试收到帧时写库可能尚未落盘）。2s 上限。 */
    private interface Cond {
        boolean get() throws Exception;
    }

    private static boolean eventually(Cond cond) {
        long deadline = System.currentTimeMillis() + 2000L;
        while (true) {
            try {
                if (cond.get()) {
                    return true;
                }
            } catch (Exception ignored) {
                // 继续重试
            }
            if (System.currentTimeMillis() > deadline) {
                return false;
            }
            try {
                Thread.sleep(25);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                return false;
            }
        }
    }

    private static Map<String, Object> waitSession(Connection c, String battleId, int expectedSeq) throws Exception {
        long deadline = System.currentTimeMillis() + 2000L;
        Map<String, Object> row = sessionRow(c, battleId);
        while (System.currentTimeMillis() < deadline) {
            row = sessionRow(c, battleId);
            Map<String, Object> st = row == null ? null : asMap(row.get("state"));
            if (st != null && num(st.get("seq"), expectedSeq)) {
                return row;
            }
            Thread.sleep(25);
        }
        return sessionRow(c, battleId);
    }

    private static Map<String, Object> waitClosed(Connection c, String battleId) throws Exception {
        long deadline = System.currentTimeMillis() + 2000L;
        Map<String, Object> row = sessionRow(c, battleId);
        while (System.currentTimeMillis() < deadline) {
            row = sessionRow(c, battleId);
            if (row != null && row.get("ended_at") != null) {
                return row;
            }
            Thread.sleep(25);
        }
        return sessionRow(c, battleId);
    }

    private static void waitPartyHp(Connection c, long cid, int hp) throws Exception {
        long deadline = System.currentTimeMillis() + 2000L;
        while (System.currentTimeMillis() < deadline) {
            Map<String, Object> slot = partySlot(c, cid, 0);
            if (slot != null && num(slot.get("hp"), hp)) {
                return;
            }
            Thread.sleep(25);
        }
    }

    private static long charId(Connection c, String name) throws Exception {
        return one(c, "SELECT id FROM characters WHERE name = ?", name);
    }

    private static int ballCount(Connection c, long cid, String itemId) throws Exception {
        return (int) one(c, "SELECT count FROM inventory WHERE character_id = ? AND item_id = ?", cid, itemId);
    }

    private static int partyCount(Connection c, long cid) throws Exception {
        return (int) one(c, "SELECT COUNT(*) FROM party WHERE character_id = ?", cid);
    }

    private static Map<String, Object> partySlot(Connection c, long cid, int slot) throws Exception {
        try (PreparedStatement ps = c.prepareStatement(
                "SELECT species_id, level, hp, max_hp FROM party WHERE character_id = ? AND slot = ?")) {
            ps.setLong(1, cid);
            ps.setInt(2, slot);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    return null;
                }
                return Json.obj("speciesId", rs.getString(1), "level", rs.getLong(2), "hp", rs.getLong(3), "maxHp", rs.getLong(4));
            }
        }
    }

    private static Map<String, Object> sessionRow(Connection c, String battleId) throws Exception {
        if (battleId == null) {
            return null;
        }
        try (PreparedStatement ps = c.prepareStatement("SELECT state, started_at, ended_at FROM battle_sessions WHERE id = ?")) {
            ps.setString(1, battleId);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    return null;
                }
                long ended = rs.getLong(3);
                boolean endedNull = rs.wasNull();
                return Json.obj("state", parseMap(rs.getString(1)), "started_at", rs.getLong(2),
                        "ended_at", endedNull ? null : Long.valueOf(ended));
            }
        }
    }

    private static List<Long> logSeqs(Connection c, String battleId) throws Exception {
        List<Long> out = new ArrayList<>();
        if (battleId == null) {
            return out;
        }
        try (PreparedStatement ps = c.prepareStatement("SELECT seq FROM battle_log WHERE battle_id = ? ORDER BY seq")) {
            ps.setString(1, battleId);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    out.add(rs.getLong(1));
                }
            }
        }
        return out;
    }

    private static boolean seqsContiguous(List<Long> seqs, int expectedCount) {
        if (seqs.size() != expectedCount) {
            return false;
        }
        for (int i = 0; i < expectedCount; i++) {
            if (seqs.get(i) != i) {
                return false;
            }
        }
        return true;
    }

    private static String logEvent(Connection c, String battleId, int seq) throws Exception {
        try (PreparedStatement ps = c.prepareStatement("SELECT event FROM battle_log WHERE battle_id = ? AND seq = ?")) {
            ps.setString(1, battleId);
            ps.setInt(2, seq);
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? rs.getString(1) : null;
            }
        }
    }

    private static boolean logEventType(Connection c, String battleId, int seq, String type) throws Exception {
        Map<String, Object> ev = parseMap(logEvent(c, battleId, seq));
        return ev != null && type.equals(ev.get("type"));
    }

    private static Map<String, Object> parseMap(String s) {
        return s == null ? null : asMap(Json.parse(s));
    }

    // ---- assertions / cleanup --------------------------------------------

    private void check(String name, boolean ok, String detail) {
        if (ok) {
            pass++;
            System.out.println("PASS " + name);
        } else {
            fail++;
            String d = detail == null ? "assertion failed" : detail;
            System.out.println("FAIL " + name + " - " + (d.length() > 500 ? d.substring(0, 500) + "..." : d));
        }
    }

    private void cleanup() {
        for (ServerTestMain.Client c : clients) {
            try {
                c.close();
            } catch (RuntimeException ignored) {
                // best effort
            }
        }
        for (Main.Server s : servers) {
            try {
                s.close();
            } catch (RuntimeException ignored) {
                // best effort
            }
        }
        for (Path db : dbs) {
            for (String suffix : new String[] {"", "-wal", "-shm", "-journal"}) {
                try {
                    Files.deleteIfExists(Paths.get(db.toString() + suffix));
                } catch (Exception ignored) {
                    // best effort
                }
            }
        }
    }
}
