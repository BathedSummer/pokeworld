package pokeworld.server;

import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Server-side battle decisions that do NOT belong to the rules engine: the deterministic wild
 * encounter table, the default player team used until the {@code party} table is populated, and
 * the deterministic capture roll. Damage, turn order, accuracy and move effects stay in the
 * sidecar ({@code javascript/showdown-sidecar}); the server never accepts numbers from clients.
 */
public final class BattleRules {
    private BattleRules() {
    }

    /** A wild encounter entry for one map. */
    public record Encounter(String speciesId, List<String> moves, String ability) {
    }

    public static final String PLAYER_SPECIES = "pikachu";
    public static final int PLAYER_LEVEL = 5;
    public static final List<String> PLAYER_MOVES = List.of("thunderbolt", "quickattack");
    public static final String PLAYER_ABILITY = "static";
    public static final int WILD_LEVEL_MIN = 3;
    public static final int WILD_LEVEL_MAX = 5;
    public static final String ITEM_POKEBALL = "pokeball";
    public static final Set<String> ACTIONS = Set.of("move", "switch", "item", "run");

    private static final Map<String, Encounter> ENCOUNTERS = Map.of(
            Maps.PLACEHOLDER_A, new Encounter("rattata", List.of("tackle", "tailwhip"), "runaway"),
            Maps.PLACEHOLDER_B, new Encounter("pidgey", List.of("tackle", "sandattack"), "keeneye"),
            Maps.ROUTE_1, new Encounter("pikipek", List.of("tackle", "growl", "quickattack"), "keeneye"));

    /** The wild encounter table for a map, or null when the map has none. */
    public static Encounter encounterFor(String mapId) {
        return mapId == null ? null : ENCOUNTERS.get(mapId);
    }

    /**
     * Deterministic capture chance of a pokeball as a function of the opponent's HP:
     * 0 at full HP, 1 at 1 HP or less, linearly 1 - hp/maxHp in between (lower HP is easier).
     */
    public static double captureChance(int hp, int maxHp) {
        if (maxHp <= 0) {
            return 0.0;
        }
        if (hp <= 1) {
            return 1.0;
        }
        if (hp >= maxHp) {
            return 0.0;
        }
        return 1.0 - (double) hp / (double) maxHp;
    }

    /** A uniform number in [0, 1) derived only from the battle id and the attempt number. */
    public static double captureRoll(String battleId, int attempt) {
        String material = battleId + "#" + attempt;
        long h = 0xcbf29ce484222325L;
        for (int i = 0; i < material.length(); i++) {
            h ^= material.charAt(i);
            h *= 0x100000001b3L;
        }
        h ^= (h >>> 33);
        h *= 0xff51afd7ed558ccdL;
        h ^= (h >>> 33);
        h *= 0xc4ceb9fe1a85ec53L;
        h ^= (h >>> 33);
        return (h >>> 11) * 0x1.0p-53;
    }

    /** True when the pokeball attempt, number {@code attempt} (1-based), catches the opponent. */
    public static boolean captureSucceeds(String battleId, int attempt, int hp, int maxHp) {
        return captureRoll(battleId, attempt) < captureChance(hp, maxHp);
    }
}
