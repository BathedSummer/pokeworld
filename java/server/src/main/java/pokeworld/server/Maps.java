package pokeworld.server;

import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Built-in G2 maps.
 *
 * <table>
 *   <tr><th>mapId</th><th>default spawn (x,y,z,yaw)</th><th>bounds</th><th>entrance spawns</th></tr>
 *   <tr><td>placeholder_a</td><td>(2,0,7,0)</td><td>x,z in [-20,20], y in [-100,1000]</td>
 *       <td>to_placeholder_a / from_placeholder_b -> (9,0,0,0)</td></tr>
 *   <tr><td>placeholder_b</td><td>(0,0,0,0)</td><td>x,z in [-20,20], y in [-100,1000]</td>
 *       <td>to_placeholder_b / from_placeholder_a -> (-9,0,0,0)</td></tr>
 * </table>
 *
 * Entrance ids mirror the portal ids used by the Godot placeholder maps in G1
 * (godot/scripts/usum/usum_placeholder_maps.gd). Unknown entrance ids fall back to the target
 * map's default spawn.
 */
public final class Maps {
    private Maps() {
    }

    public static final String PLACEHOLDER_A = "placeholder_a";
    public static final String PLACEHOLDER_B = "placeholder_b";
    public static final String DEFAULT_MAP = PLACEHOLDER_A;

    public static final String ENTRANCE_TO_A = "to_placeholder_a";
    public static final String ENTRANCE_TO_B = "to_placeholder_b";
    public static final String ENTRANCE_FROM_A = "from_placeholder_a";
    public static final String ENTRANCE_FROM_B = "from_placeholder_b";

    public static final double BOUND_XZ = 20.0;
    public static final double BOUND_MIN_Y = -100.0;
    public static final double BOUND_MAX_Y = 1000.0;

    public static final double[] SPAWN_A = {2.0, 0.0, 7.0, 0.0};
    public static final double[] SPAWN_B = {0.0, 0.0, 0.0, 0.0};
    public static final double[] ARRIVAL_A = {9.0, 0.0, 0.0, 0.0};
    public static final double[] ARRIVAL_B = {-9.0, 0.0, 0.0, 0.0};

    /** Fresh mutable map of the built-in maps, in declaration order. */
    public static Map<String, GameMap> builtin() {
        Map<String, GameMap> maps = new LinkedHashMap<>();

        Map<String, double[]> entrancesA = new LinkedHashMap<>();
        entrancesA.put(ENTRANCE_TO_A, ARRIVAL_A);
        entrancesA.put(ENTRANCE_FROM_B, ARRIVAL_A);
        entrancesA.put("default", SPAWN_A);
        maps.put(PLACEHOLDER_A, new GameMap(PLACEHOLDER_A, -BOUND_XZ, BOUND_XZ, -BOUND_XZ, BOUND_XZ,
                BOUND_MIN_Y, BOUND_MAX_Y, SPAWN_A, entrancesA));

        Map<String, double[]> entrancesB = new LinkedHashMap<>();
        entrancesB.put(ENTRANCE_TO_B, ARRIVAL_B);
        entrancesB.put(ENTRANCE_FROM_A, ARRIVAL_B);
        entrancesB.put("default", SPAWN_B);
        maps.put(PLACEHOLDER_B, new GameMap(PLACEHOLDER_B, -BOUND_XZ, BOUND_XZ, -BOUND_XZ, BOUND_XZ,
                BOUND_MIN_Y, BOUND_MAX_Y, SPAWN_B, entrancesB));

        return maps;
    }
}
