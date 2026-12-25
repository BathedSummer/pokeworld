package pokeworld.server;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;

import java.util.ArrayList;
import java.util.List;
import java.util.TreeMap;

/**
 * In-memory state of one active battle, owned by {@link BattleManager} and only touched while
 * holding the server lock.
 */
final class BattleSession {
    static final int MAX_RECORDED_ACTIONS = 256;

    final long characterId;
    final String battleId;
    final String mapId;
    final String encounterId;
    final JsonArray seed;
    /** {@code battle.create} p1/p2 objects: {@code {name, team:[{species,level,moves,ability}]}}. */
    final JsonObject p1;
    final JsonObject p2;
    final List<String> selfMoves;
    final List<String> opponentMoves;
    final List<JsonObject> actions = new ArrayList<>();
    /** Events received from the engine but not yet forwarded (waiting for the next seq). */
    final TreeMap<Long, JsonObject> pendingEvents = new TreeMap<>();

    int captureAttempts;
    int lastTurn = 1;
    /** Last {@code battle.state} response from the engine (deep copy), if any. */
    JsonObject lastState;
    long lastSentSeq;
    final long createdAt = System.currentTimeMillis();
    boolean finished;

    BattleSession(long characterId, String battleId, String mapId, String encounterId, JsonArray seed,
                  JsonObject p1, JsonObject p2, List<String> selfMoves, List<String> opponentMoves) {
        this.characterId = characterId;
        this.battleId = battleId;
        this.mapId = mapId;
        this.encounterId = encounterId;
        this.seed = seed.deepCopy();
        this.p1 = p1.deepCopy();
        this.p2 = p2.deepCopy();
        this.selfMoves = List.copyOf(selfMoves);
        this.opponentMoves = List.copyOf(opponentMoves);
    }

    int partySize() {
        JsonArray team = p1.getAsJsonArray("team");
        return team == null ? 0 : team.size();
    }

    /** The first team member of a {@code battle.create} side object. */
    static JsonObject lead(JsonObject side) {
        JsonArray team = side.getAsJsonArray("team");
        if (team == null || team.isEmpty() || !team.get(0).isJsonObject()) {
            return new JsonObject();
        }
        return team.get(0).getAsJsonObject();
    }

    void recordAction(int turn, String action, String detailKey, String detailValue, String choice) {
        if (actions.size() >= MAX_RECORDED_ACTIONS) {
            return;
        }
        JsonObject a = new JsonObject();
        a.addProperty("turn", turn);
        a.addProperty("action", action);
        if (detailKey != null && detailValue != null) {
            a.addProperty(detailKey, detailValue);
        }
        a.addProperty("choice", choice);
        a.addProperty("at", System.currentTimeMillis());
        actions.add(a);
    }

    JsonArray actionsJson() {
        JsonArray arr = new JsonArray();
        for (JsonObject a : actions) {
            arr.add(a.deepCopy());
        }
        return arr;
    }

    /** Minimal JSON snapshot persisted in {@code battle_sessions.state_json}. */
    JsonObject toJson() {
        JsonObject o = new JsonObject();
        o.addProperty("version", 1);
        o.addProperty("battleId", battleId);
        o.addProperty("characterId", characterId);
        o.addProperty("mapId", mapId);
        o.addProperty("encounterId", encounterId);
        o.add("seed", seed.deepCopy());
        o.add("p1", p1.deepCopy());
        o.add("p2", p2.deepCopy());
        o.add("actions", actionsJson());
        o.addProperty("captureAttempts", captureAttempts);
        o.addProperty("turn", lastTurn);
        o.addProperty("lastSentSeq", lastSentSeq);
        o.addProperty("createdAt", createdAt);
        o.addProperty("updatedAt", System.currentTimeMillis());
        if (lastState != null) {
            o.add("state", lastState.deepCopy());
        }
        return o;
    }

    /** Side object for internal team helpers: first moves array as strings. */
    static List<String> movesOf(JsonObject side) {
        JsonObject lead = lead(side);
        JsonElement movesEl = lead.get("moves");
        List<String> out = new ArrayList<>();
        if (movesEl != null && movesEl.isJsonArray()) {
            for (JsonElement m : movesEl.getAsJsonArray()) {
                if (m.isJsonPrimitive()) {
                    out.add(m.getAsString());
                }
            }
        }
        return out;
    }
}
