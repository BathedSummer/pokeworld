package pokeworld.server;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;

import java.io.IOException;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Authoritative server-side battle loop (G3). Rules are delegated to the Node sidecar
 * ({@link SidecarProcess}); this class owns the session lifecycle, validates client choices,
 * maps engine events onto protocol {@code battle.event} / {@code battle.end} messages and persists
 * active snapshots plus final results.
 *
 * <p>Concurrency: every method whose name ends in {@code Locked} — and every public
 * {@code handle*} / {@code onWorldEnter} / {@link SidecarProcess.Listener} callback — runs while
 * holding the {@link GameServer} lock. The only exceptions are {@link #start()} and
 * {@link #close()}, which touch the sidecar process but no game state.</p>
 */
final class BattleManager implements SidecarProcess.Listener {
    static final long REQUEST_TIMEOUT_MS = 5000L;
    /** Client-facing message for any engine failure. Engine-internal detail is logged, never sent. */
    static final String ENGINE_UNAVAILABLE = "battle engine unavailable";

    private final GameServer game;
    private final ServerConfig config;
    private final Database db;
    private final java.security.SecureRandom random = new java.security.SecureRandom();
    private final Map<Long, BattleSession> byCharacter = new HashMap<>();
    private final Map<String, BattleSession> byBattle = new HashMap<>();
    private SidecarProcess sidecar;

    BattleManager(GameServer game, ServerConfig config, Database db) {
        this.game = game;
        this.config = config;
        this.db = db;
    }

    // ---- lifecycle (not under the game lock) ---------------------------------------------------

    /** Launches the sidecar when configured. A missing/failing engine never prevents startup. */
    void start() {
        if (!config.sidecarEnabled()) {
            GameServer.log("battle engine disabled (no sidecar configured); battle.* requests will fail with "
                    + Protocol.ERR_BATTLE_UNAVAILABLE);
            return;
        }
        try {
            SidecarProcess proc = new SidecarProcess(config.nodePath(), config.sidecarScript(), config.sidecarWorkdir(),
                    config.sidecarEnv(), this, GameServer::log);
            sidecar = proc;
            JsonObject hello = proc.request("hello", new JsonObject(), REQUEST_TIMEOUT_MS);
            String engine = hello.has("engine") && hello.get("engine").isJsonPrimitive()
                    ? hello.get("engine").getAsString() : "unknown";
            GameServer.log("battle engine ready: " + Protocol.shorten(engine, 80) + " (node=" + config.nodePath()
                    + ", script=" + config.sidecarScript() + ")");
        } catch (IOException | SidecarProcess.SidecarException e) {
            GameServer.log("battle engine unavailable at startup: " + e.getMessage()
                    + "; battle.* requests will fail with " + Protocol.ERR_BATTLE_UNAVAILABLE);
            if (sidecar != null) {
                sidecar.close();
                sidecar = null;
            }
        }
    }

    /** Kills the sidecar process. Called by {@link GameServer#stop()} after the game lock is released. */
    void close() {
        SidecarProcess proc = sidecar;
        sidecar = null;
        if (proc != null) {
            proc.close();
        }
    }

    // ---- engine lifecycle callbacks (sidecar threads) ------------------------------------------

    @Override
    public void onEvent(JsonObject msg) {
        synchronized (game.lock()) {
            if (game.isStopped()) {
                return;
            }
            String op = string(msg, "op", "");
            String battleId = string(msg, "battleId", "");
            BattleSession b = byBattle.get(battleId);
            if (b == null) {
                GameServer.log("battle engine: dropping " + Protocol.shorten(op, 24) + " for unknown or ended battle "
                        + Protocol.shorten(battleId, 40));
                return;
            }
            switch (op) {
                case "battle.event" -> onEngineEvent(b, msg);
                case "battle.end" -> onEngineEnd(b, msg);
                default -> GameServer.log("battle engine: ignoring push op " + Protocol.shorten(op, 24));
            }
        }
    }

    @Override
    public void onExit(String detail) {
        synchronized (game.lock()) {
            if (game.isStopped()) {
                return;
            }
            sidecar = null;
            GameServer.log("battle engine exited (" + detail + "); abandoning " + byCharacter.size() + " active battle(s)");
            for (BattleSession b : new ArrayList<>(byCharacter.values())) {
                finish(b, "abandoned", "sidecar_lost", null, false);
                game.sendErrorToCharacter(b.characterId, Protocol.ERR_BATTLE_UNAVAILABLE, null, ENGINE_UNAVAILABLE, null);
            }
        }
    }

    /** Marks every active battle abandoned without notifying clients. Runs under the lock during server stop. */
    void shutdownLocked() {
        for (BattleSession b : new ArrayList<>(byCharacter.values())) {
            finish(b, "abandoned", "server_shutdown", null, false);
        }
    }

    // ---- client entry points (under the game lock) ---------------------------------------------

    /** {@code battle.request}: resend the active snapshot, or create a new wild battle for the current map. */
    void handleRequest(ClientSession s, JsonObject p) throws ProtocolError {
        if (p.has("mapId")) {
            Protocol.requiredString(p, "mapId", 1, 64);
        }
        if (p.has("encounterId")) {
            Protocol.requiredString(p, "encounterId", 1, 64);
        }
        BattleSession existing = byCharacter.get(s.characterId);
        if (existing != null) {
            JsonObject state;
            try {
                state = queryState(existing);
            } catch (SidecarProcess.SidecarException e) {
                GameServer.log("battle resync failed battle=" + existing.battleId + ": " + e.getMessage());
                destroyQuietly(existing.battleId);
                finish(existing, "abandoned", "engine_error", null, false);
                throw new ProtocolError(Protocol.ERR_BATTLE_UNAVAILABLE, ENGINE_UNAVAILABLE);
            }
            existing.lastState = state.deepCopy();
            existing.lastTurn = turnOf(state);
            if (isFinished(state)) {
                finish(existing, mapWinner(state), "resync", state, true);
            } else {
                game.sendToCharacter(s.characterId, "battle.start", buildStartPayload(existing, state));
                GameServer.log("battle request: resent active battle battle=" + existing.battleId
                        + " character=" + s.characterId + " turn=" + existing.lastTurn);
                return;
            }
        }
        if (!engineReady()) {
            throw new ProtocolError(Protocol.ERR_BATTLE_UNAVAILABLE, ENGINE_UNAVAILABLE);
        }
        BattleRules.Encounter enc = BattleRules.encounterFor(s.mapId);
        if (enc == null) {
            throw new ProtocolError(Protocol.ERR_INTERNAL, "no wild encounter table for map " + s.mapId);
        }
        int level = BattleRules.WILD_LEVEL_MIN + random.nextInt(BattleRules.WILD_LEVEL_MAX - BattleRules.WILD_LEVEL_MIN + 1);
        JsonArray seed = new JsonArray();
        for (int i = 0; i < 4; i++) {
            seed.add(random.nextInt());
        }
        JsonObject p1 = buildSideCreate(s.characterName, BattleRules.PLAYER_SPECIES, BattleRules.PLAYER_LEVEL,
                BattleRules.PLAYER_MOVES, BattleRules.PLAYER_ABILITY);
        JsonObject p2 = buildSideCreate("Wild " + enc.speciesId(), enc.speciesId(), level, enc.moves(), enc.ability());
        String battleId = newBattleId();

        JsonObject create = new JsonObject();
        create.addProperty("battleId", battleId);
        create.add("seed", seed.deepCopy());
        create.add("p1", p1.deepCopy());
        create.add("p2", p2.deepCopy());
        JsonObject state;
        try {
            sidecar.request("battle.create", create, REQUEST_TIMEOUT_MS);
            JsonObject stateReq = new JsonObject();
            stateReq.addProperty("battleId", battleId);
            state = sidecar.request("battle.state", stateReq, REQUEST_TIMEOUT_MS);
            requireSides(state);
        } catch (SidecarProcess.SidecarException e) {
            GameServer.log("battle create failed character=" + s.characterId + ": " + e.getMessage());
            destroyQuietly(battleId);
            throw new ProtocolError(Protocol.ERR_BATTLE_UNAVAILABLE, ENGINE_UNAVAILABLE);
        }
        BattleSession b = new BattleSession(s.characterId, battleId, s.mapId, enc.speciesId(), seed, p1, p2,
                BattleRules.PLAYER_MOVES, enc.moves());
        b.lastState = state.deepCopy();
        b.lastTurn = turnOf(state);
        byCharacter.put(s.characterId, b);
        byBattle.put(battleId, b);
        saveSession(b);
        game.sendToCharacter(s.characterId, "battle.start", buildStartPayload(b, state));
        GameServer.log("battle start battle=" + battleId + " character=" + s.characterId + " map=" + s.mapId
                + " opponent=" + enc.speciesId() + " level=" + level + " turn=" + b.lastTurn);
    }

    /** {@code battle.action}: validate the small choice, forward it to the engine, or settle server-side. */
    void handleAction(ClientSession s, JsonObject p) throws ProtocolError {
        String battleId = Protocol.requiredString(p, "battleId", 1, 64);
        String action = Protocol.requiredString(p, "action", 1, 16);
        if (!BattleRules.ACTIONS.contains(action)) {
            throw actionInvalid("unsupported action: " + Protocol.shorten(action, 16));
        }
        BattleSession b = byCharacter.get(s.characterId);
        if (b == null || !b.battleId.equals(battleId)) {
            throw new ProtocolError(Protocol.ERR_BATTLE_NOT_FOUND, "no active battle with this battleId");
        }
        if (!engineReady()) {
            finish(b, "abandoned", "sidecar_lost", null, false);
            throw new ProtocolError(Protocol.ERR_BATTLE_UNAVAILABLE, ENGINE_UNAVAILABLE);
        }

        // Running away is always allowed on the player's turn and needs no engine round trip beyond forceEnd.
        if ("run".equals(action)) {
            forceEndOrFail(b, "run");
            JsonObject state = tryQueryState(b);
            finish(b, "run", "run", state, true);
            return;
        }

        JsonObject state;
        try {
            state = queryState(b);
        } catch (SidecarProcess.SidecarException e) {
            GameServer.log("battle state query failed battle=" + b.battleId + ": " + e.getMessage());
            destroyQuietly(b.battleId);
            finish(b, "abandoned", "engine_error", null, false);
            throw new ProtocolError(Protocol.ERR_BATTLE_UNAVAILABLE, ENGINE_UNAVAILABLE);
        }
        b.lastState = state.deepCopy();
        b.lastTurn = turnOf(state);
        if (isFinished(state)) {
            finish(b, mapWinner(state), "resync", state, true);
            throw new ProtocolError(Protocol.ERR_BATTLE_NOT_FOUND, "battle is already over");
        }
        if (!waitingForP1(state)) {
            throw actionInvalid("not your turn");
        }

        switch (action) {
            case "move" -> {
                String moveId = optionalString(p, "moveId");
                if (moveId == null) {
                    throw actionInvalid("moveId is required for action move");
                }
                int index = b.selfMoves.indexOf(moveId);
                if (index < 0) {
                    throw actionInvalid("unknown moveId: " + Protocol.shorten(moveId, 32));
                }
                String choice = "move " + (index + 1);
                sendEngineAction(b, choice);
                b.recordAction(b.lastTurn, "move", "moveId", moveId, choice);
                saveSession(b);
            }
            case "switch" -> {
                JsonElement slotEl = p.get("slot");
                if (slotEl == null || !slotEl.isJsonPrimitive() || !slotEl.getAsJsonPrimitive().isNumber()) {
                    throw actionInvalid("slot is required for action switch");
                }
                double slotNum = slotEl.getAsDouble();
                int slot = (int) slotNum;
                if (slotNum != slot || slot < 1 || slot >= b.partySize()) {
                    throw actionInvalid("slot is not a valid party slot");
                }
                String choice = "switch " + slot;
                sendEngineAction(b, choice);
                b.recordAction(b.lastTurn, "switch", "slot", String.valueOf(slot), choice);
                saveSession(b);
            }
            case "item" -> {
                String itemId = optionalString(p, "itemId");
                if (itemId == null) {
                    throw actionInvalid("itemId is required for action item");
                }
                if (!BattleRules.ITEM_POKEBALL.equals(itemId)) {
                    throw actionInvalid("unsupported itemId: " + Protocol.shorten(itemId, 32));
                }
                int attempt = ++b.captureAttempts;
                JsonObject opp = state.getAsJsonObject("p2");
                int hp = intOf(opp, "hp", -1);
                int maxHp = intOf(opp, "maxHp", -1);
                boolean caught = hp >= 0 && maxHp > 0 && BattleRules.captureSucceeds(b.battleId, attempt, hp, maxHp);
                if (!caught) {
                    // Deterministic miss: the engine never saw the attempt, so the turn does not advance
                    // and no battle.event is emitted (seq belongs to the engine). The explicit error is
                    // normal battle feedback, not a failed request; the player may act again.
                    b.recordAction(b.lastTurn, "item", "itemId", itemId, "pokeball:miss");
                    saveSession(b);
                    GameServer.log("battle capture missed battle=" + b.battleId + " attempt=" + attempt
                            + " hp=" + hp + "/" + maxHp);
                    throw new ProtocolError(Protocol.ERR_BATTLE_CAPTURE_MISSED, "the wild pokemon broke free");
                }
                forceEndOrFail(b, "capture");
                JsonObject after = tryQueryState(b);
                finish(b, "capture", "capture", after, true);
            }
            default -> throw actionInvalid("unsupported action: " + Protocol.shorten(action, 16));
        }
    }

    /**
     * Reconnect hook, called from {@code world.enter} after the world snapshots were sent. Resends
     * {@code battle.start} from the engine's current {@code battle.state}; when the engine can no
     * longer answer, the session is abandoned and the client is told, so nothing can get stuck.
     */
    void onWorldEnterLocked(ClientSession s) {
        BattleSession b = byCharacter.get(s.characterId);
        if (b == null) {
            return;
        }
        if (!engineReady()) {
            finish(b, "abandoned", "sidecar_lost", null, false);
            game.sendError(s, Protocol.ERR_BATTLE_UNAVAILABLE, null, ENGINE_UNAVAILABLE, null);
            return;
        }
        JsonObject state;
        try {
            state = queryState(b);
        } catch (SidecarProcess.SidecarException e) {
            GameServer.log("battle resync on enter failed battle=" + b.battleId + ": " + e.getMessage());
            destroyQuietly(b.battleId);
            finish(b, "abandoned", "engine_error", null, false);
            game.sendError(s, Protocol.ERR_BATTLE_UNAVAILABLE, null, ENGINE_UNAVAILABLE, null);
            return;
        }
        b.lastState = state.deepCopy();
        b.lastTurn = turnOf(state);
        if (isFinished(state)) {
            finish(b, mapWinner(state), "resync", state, true);
            return;
        }
        game.send(s, "battle.start", buildStartPayload(b, state));
        GameServer.log("battle resend battle.start battle=" + b.battleId + " character=" + s.characterId
                + " turn=" + b.lastTurn);
    }

    // ---- engine bridge -------------------------------------------------------------------------

    private boolean engineReady() {
        return sidecar != null && !sidecar.isClosed();
    }

    private JsonObject queryState(BattleSession b) throws SidecarProcess.SidecarException {
        SidecarProcess proc = sidecar;
        if (proc == null) {
            throw new SidecarProcess.SidecarException("engine process is not running");
        }
        JsonObject req = new JsonObject();
        req.addProperty("battleId", b.battleId);
        JsonObject state = proc.request("battle.state", req, REQUEST_TIMEOUT_MS);
        requireSides(state);
        return state;
    }

    private JsonObject tryQueryState(BattleSession b) {
        try {
            return queryState(b);
        } catch (SidecarProcess.SidecarException e) {
            GameServer.log("battle state after end failed battle=" + b.battleId + ": " + e.getMessage());
            return null;
        }
    }

    private static void requireSides(JsonObject state) throws SidecarProcess.SidecarException {
        if (state == null || !state.has("p1") || !state.get("p1").isJsonObject()
                || !state.has("p2") || !state.get("p2").isJsonObject()) {
            throw new SidecarProcess.SidecarException("malformed battle.state response");
        }
    }

    private void sendEngineAction(BattleSession b, String choice) throws ProtocolError {
        JsonObject req = new JsonObject();
        req.addProperty("battleId", b.battleId);
        req.addProperty("side", "p1");
        req.addProperty("choice", choice);
        req.addProperty("autoOpponent", true);
        try {
            sidecar.request("battle.action", req, REQUEST_TIMEOUT_MS);
        } catch (SidecarProcess.SidecarException e) {
            GameServer.log("battle action failed battle=" + b.battleId + " choice=" + Protocol.shorten(choice, 24)
                    + ": " + e.getMessage());
            destroyQuietly(b.battleId);
            finish(b, "abandoned", "engine_error", null, false);
            throw new ProtocolError(Protocol.ERR_BATTLE_UNAVAILABLE, ENGINE_UNAVAILABLE);
        }
    }

    private void forceEndOrFail(BattleSession b, String result) throws ProtocolError {
        JsonObject req = new JsonObject();
        req.addProperty("battleId", b.battleId);
        req.addProperty("result", result);
        try {
            sidecar.request("battle.forceEnd", req, REQUEST_TIMEOUT_MS);
        } catch (SidecarProcess.SidecarException e) {
            GameServer.log("battle forceEnd failed battle=" + b.battleId + " result=" + result + ": " + e.getMessage());
            destroyQuietly(b.battleId);
            finish(b, "abandoned", "engine_error", null, false);
            throw new ProtocolError(Protocol.ERR_BATTLE_UNAVAILABLE, ENGINE_UNAVAILABLE);
        }
    }

    private void destroyQuietly(String battleId) {
        SidecarProcess proc = sidecar;
        if (proc == null || proc.isClosed()) {
            return;
        }
        try {
            JsonObject req = new JsonObject();
            req.addProperty("battleId", battleId);
            proc.request("battle.destroy", req, 1000L);
        } catch (SidecarProcess.SidecarException e) {
            GameServer.log("battle destroy ignored battle=" + battleId + ": " + e.getMessage());
        }
    }

    // ---- engine push handling (under the lock) -------------------------------------------------

    private void onEngineEvent(BattleSession b, JsonObject msg) {
        JsonElement seqEl = msg.get("seq");
        JsonElement evEl = msg.get("event");
        if (seqEl == null || !seqEl.isJsonPrimitive() || !seqEl.getAsJsonPrimitive().isNumber()
                || evEl == null || !evEl.isJsonObject()) {
            GameServer.log("battle engine: malformed battle.event for battle=" + b.battleId);
            return;
        }
        long seq = seqEl.getAsLong();
        if (seq <= b.lastSentSeq) {
            GameServer.log("battle engine: duplicate/old seq " + seq + " (last " + b.lastSentSeq + ") battle=" + b.battleId);
            return;
        }
        if (seq <= 0 || b.pendingEvents.containsKey(seq)) {
            return;
        }
        b.pendingEvents.put(seq, evEl.getAsJsonObject().deepCopy());
        pump(b);
        if (!b.pendingEvents.isEmpty() && b.pendingEvents.size() % 64 == 0) {
            GameServer.log("battle engine: " + b.pendingEvents.size() + " event(s) waiting for seq "
                    + (b.lastSentSeq + 1) + " battle=" + b.battleId);
        }
    }

    /**
     * Forwards buffered events strictly in seq order. An event with seq {@code lastSentSeq + 1} is
     * sent immediately; later ones wait until the gap is filled.
     */
    private void pump(BattleSession b) {
        List<JsonObject> outgoing = new ArrayList<>();
        while (true) {
            long next = b.lastSentSeq + 1;
            JsonObject ev = b.pendingEvents.remove(next);
            if (ev == null) {
                break;
            }
            b.lastSentSeq = next;
            if (ev.has("turn") && ev.get("turn").isJsonPrimitive() && ev.get("turn").getAsJsonPrimitive().isNumber()) {
                b.lastTurn = ev.get("turn").getAsInt();
                if (b.lastState != null) {
                    b.lastState.addProperty("turn", b.lastTurn);
                }
            }
            JsonObject payload = new JsonObject();
            payload.addProperty("battleId", b.battleId);
            payload.addProperty("seq", next);
            payload.add("event", ev);
            outgoing.add(payload);
        }
        if (outgoing.isEmpty()) {
            return;
        }
        // Persist the snapshot BEFORE the client can observe the last forwarded event.
        saveSession(b);
        for (JsonObject payload : outgoing) {
            game.sendToCharacter(b.characterId, "battle.event", payload);
        }
    }

    private void onEngineEnd(BattleSession b, JsonObject msg) {
        pump(b);
        String raw = string(msg, "result", "");
        String result = switch (raw) {
            case "p1" -> "win";
            case "p2" -> "lose";
            case "tie" -> "lose";
            default -> "lose";
        };
        String reason = string(msg, "reason", "end");
        JsonObject state = tryQueryState(b);
        finish(b, result, reason, state, true);
    }

    // ---- settlement ----------------------------------------------------------------------------

    /**
     * Ends a battle exactly once: removes the in-memory session, deletes the active DB snapshot,
     * records the (immutable) final result and, when {@code notify}, sends {@code battle.end}.
     */
    private void finish(BattleSession b, String result, String reason, JsonObject state, boolean notify) {
        if (b.finished) {
            return;
        }
        b.finished = true;
        byCharacter.remove(b.characterId, b);
        byBattle.remove(b.battleId, b);
        b.pendingEvents.clear();
        JsonObject resolved = state != null ? state : b.lastState;
        JsonObject endState = buildEndState(b, resolved, reason);
        JsonObject record = b.toJson();
        record.addProperty("result", result);
        record.addProperty("reason", reason);
        record.add("finalState", endState.deepCopy());
        record.addProperty("finishedAt", System.currentTimeMillis());
        try {
            db.deleteBattleSession(b.battleId);
            boolean inserted = db.saveBattleResult(b.battleId, b.characterId, result, reason, Protocol.GSON.toJson(record));
            if (!inserted) {
                GameServer.log("battle result already settled, kept the first record battle=" + b.battleId);
            }
        } catch (SQLException e) {
            GameServer.log("battle persist failed battle=" + b.battleId + ": " + e.getMessage());
        }
        if (notify) {
            // Sent after the DB write so a client observing battle.end sees the settled state.
            JsonObject payload = new JsonObject();
            payload.addProperty("battleId", b.battleId);
            payload.addProperty("result", result);
            payload.add("state", endState);
            game.sendToCharacter(b.characterId, "battle.end", payload);
        }
        GameServer.log("battle end battle=" + b.battleId + " character=" + b.characterId + " result=" + result
                + " reason=" + Protocol.shorten(reason, 40) + (notify ? "" : " (silent)"));
    }

    private void saveSession(BattleSession b) {
        try {
            db.saveBattleSession(b.battleId, b.characterId, Protocol.GSON.toJson(b.toJson()));
        } catch (SQLException e) {
            GameServer.log("battle session save failed battle=" + b.battleId + ": " + e.getMessage());
        }
    }

    // ---- payload builders ----------------------------------------------------------------------

    /** {@code battle.start}: battleId, kind, turn and both sides with current hp from battle.state. */
    JsonObject buildStartPayload(BattleSession b, JsonObject state) {
        JsonObject payload = new JsonObject();
        payload.addProperty("battleId", b.battleId);
        payload.addProperty("kind", "wild");
        payload.add("self", buildSide(state.getAsJsonObject("p1"), b.selfMoves, BattleSession.lead(b.p1)));
        payload.add("opponent", buildSide(state.getAsJsonObject("p2"), b.opponentMoves, BattleSession.lead(b.p2)));
        payload.addProperty("turn", turnOf(state));
        return payload;
    }

    private JsonObject buildEndState(BattleSession b, JsonObject state, String reason) {
        JsonObject out = new JsonObject();
        out.addProperty("turn", turnOf(state));
        if (state != null) {
            out.add("self", buildSide(state.getAsJsonObject("p1"), b.selfMoves, BattleSession.lead(b.p1)));
            out.add("opponent", buildSide(state.getAsJsonObject("p2"), b.opponentMoves, BattleSession.lead(b.p2)));
            String winner = winnerOf(state);
            if (!winner.isEmpty()) {
                out.addProperty("winner", winner);
            }
        } else {
            out.add("self", fallbackSide(BattleSession.lead(b.p1), b.selfMoves));
            out.add("opponent", fallbackSide(BattleSession.lead(b.p2), b.opponentMoves));
        }
        out.addProperty("reason", reason);
        return out;
    }

    private static JsonObject fallbackSide(JsonObject teamLead, List<String> moves) {
        JsonObject side = new JsonObject();
        side.addProperty("speciesId", string(teamLead, "species", ""));
        side.addProperty("level", intOf(teamLead, "level", 1));
        side.addProperty("hp", 0);
        side.addProperty("maxHp", 0);
        JsonArray arr = new JsonArray();
        for (String m : moves) {
            arr.add(m);
        }
        side.add("moves", arr);
        return side;
    }

    /** A protocol {@code battleSide}: speciesId, level, hp, maxHp, optional status, plus moves. */
    static JsonObject buildSide(JsonObject sideState, List<String> moves, JsonObject teamLead) {
        JsonObject side = new JsonObject();
        side.addProperty("speciesId", string(sideState, "speciesId", string(teamLead, "species", "")));
        side.addProperty("level", intOf(sideState, "level", intOf(teamLead, "level", 1)));
        side.addProperty("hp", intOf(sideState, "hp", 0));
        side.addProperty("maxHp", intOf(sideState, "maxHp", 0));
        if (sideState.has("status") && sideState.get("status").isJsonPrimitive()) {
            String status = sideState.get("status").getAsString();
            if (!status.isEmpty()) {
                side.addProperty("status", status);
            }
        }
        JsonArray arr = new JsonArray();
        for (String m : moves) {
            arr.add(m);
        }
        side.add("moves", arr);
        return side;
    }

    private static JsonObject buildSideCreate(String name, String species, int level, List<String> moves, String ability) {
        JsonObject mon = new JsonObject();
        mon.addProperty("species", species);
        mon.addProperty("level", level);
        JsonArray arr = new JsonArray();
        for (String m : moves) {
            arr.add(m);
        }
        mon.add("moves", arr);
        if (ability != null && !ability.isEmpty()) {
            mon.addProperty("ability", ability);
        }
        JsonArray team = new JsonArray();
        team.add(mon);
        JsonObject side = new JsonObject();
        side.addProperty("name", name);
        side.add("team", team);
        return side;
    }

    // ---- small JSON helpers --------------------------------------------------------------------

    private String newBattleId() {
        for (int i = 0; i < 8; i++) {
            String id = "b-" + Long.toHexString(random.nextLong()) + Long.toHexString(random.nextLong());
            if (!byBattle.containsKey(id)) {
                return id;
            }
        }
        return "b-" + Long.toHexString(System.nanoTime());
    }

    private static ProtocolError actionInvalid(String message) {
        return new ProtocolError(Protocol.ERR_BATTLE_ACTION_INVALID, message);
    }

    private static boolean isFinished(JsonObject state) {
        return state != null && state.has("finished") && state.get("finished").isJsonPrimitive()
                && state.get("finished").getAsBoolean();
    }

    private static boolean waitingForP1(JsonObject state) {
        JsonElement wf = state.get("waitingFor");
        if (wf == null || !wf.isJsonArray()) {
            return false;
        }
        for (JsonElement e : wf.getAsJsonArray()) {
            if (e.isJsonPrimitive() && "p1".equals(e.getAsString())) {
                return true;
            }
        }
        return false;
    }

    private static String winnerOf(JsonObject state) {
        if (state == null) {
            return "";
        }
        JsonElement w = state.get("winner");
        return w != null && w.isJsonPrimitive() ? w.getAsString() : "";
    }

    private static String mapWinner(JsonObject state) {
        String winner = winnerOf(state);
        if ("tie".equals(winner)) {
            return "lose";
        }
        return "p1".equals(winner) ? "win" : "lose";
    }

    private static int turnOf(JsonObject state) {
        return state == null ? 1 : intOf(state, "turn", 1);
    }

    private static String optionalString(JsonObject o, String key) {
        JsonElement el = o.get(key);
        if (el == null || !el.isJsonPrimitive() || !el.getAsJsonPrimitive().isString()) {
            return null;
        }
        String v = el.getAsString();
        return v.isEmpty() || v.length() > 64 ? null : v;
    }

    private static String string(JsonObject o, String key, String fallback) {
        if (o == null) {
            return fallback;
        }
        JsonElement el = o.get(key);
        return el != null && el.isJsonPrimitive() ? el.getAsString() : fallback;
    }

    private static int intOf(JsonObject o, String key, int fallback) {
        if (o == null) {
            return fallback;
        }
        JsonElement el = o.get(key);
        if (el == null || !el.isJsonPrimitive() || !el.getAsJsonPrimitive().isNumber()) {
            return fallback;
        }
        return (int) el.getAsDouble();
    }
}
