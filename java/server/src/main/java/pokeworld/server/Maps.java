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
 *   <tr><td>heahea_city</td><td>(0,0.27,3.2,0)</td><td>x,z in [-34,34], y in [-100,1000]</td>
 *       <td>to_heahea_city / from_route_1 -> (0,0.4608,-18.2,0)</td></tr>
 *   <tr><td>route_1</td><td>(0,0.27,18.2,0)</td><td>x,z in [-20,20] / [-22,22], y in [-100,1000]</td>
 *       <td>to_route_1 / from_heahea_city -> (0,0.27,18.2,0)</td></tr>
 * </table>
 *
 * Entrance ids mirror the portal ids used by the Godot maps
 * (gdscript/usum/usum_placeholder_maps.gd). Unknown entrance ids fall back to the target
 * map's default spawn.
 */
public final class Maps {
    private Maps() {
    }

    public static final String PLACEHOLDER_A = "placeholder_a";
    public static final String PLACEHOLDER_B = "placeholder_b";
    public static final String HEAHEA_CITY = "heahea_city";
    public static final String ROUTE_1 = "route_1";
    public static final String DEFAULT_MAP = PLACEHOLDER_A;

    public static final String ENTRANCE_TO_A = "to_placeholder_a";
    public static final String ENTRANCE_TO_B = "to_placeholder_b";
    public static final String ENTRANCE_FROM_A = "from_placeholder_a";
    public static final String ENTRANCE_FROM_B = "from_placeholder_b";
    public static final String ENTRANCE_TO_CITY = "to_heahea_city";
    public static final String ENTRANCE_TO_ROUTE_1 = "to_route_1";

    public static final double BOUND_XZ = 20.0;
    public static final double BOUND_MIN_Y = -100.0;
    public static final double BOUND_MAX_Y = 1000.0;
    public static final double CITY_BOUND_XZ = 34.0;
    public static final double ROUTE_BOUND_X = 20.0;
    public static final double ROUTE_BOUND_Z = 22.0;

    public static final double[] SPAWN_A = {2.0, 0.0, 7.0, 0.0};
    public static final double[] SPAWN_B = {0.0, 0.0, 0.0, 0.0};
    public static final double[] ARRIVAL_A = {9.0, 0.0, 0.0, 0.0};
    public static final double[] ARRIVAL_B = {-9.0, 0.0, 0.0, 0.0};
    public static final double[] SPAWN_CITY = {0.0, 0.27, 3.2, 0.0};
    public static final double[] ARRIVAL_CITY_FROM_ROUTE = {0.0, 0.4608, -18.2, 0.0};
    public static final double[] SPAWN_ROUTE_1 = {0.0, 0.27, 18.2, 0.0};
    public static final double[] ARRIVAL_ROUTE_1_FROM_CITY = {0.0, 0.27, 18.2, 0.0};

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

        Map<String, double[]> entrancesCity = new LinkedHashMap<>();
        entrancesCity.put(ENTRANCE_TO_CITY, ARRIVAL_CITY_FROM_ROUTE);
        entrancesCity.put("from_route_1", ARRIVAL_CITY_FROM_ROUTE);
        entrancesCity.put("default", SPAWN_CITY);
        maps.put(HEAHEA_CITY, new GameMap(HEAHEA_CITY, -CITY_BOUND_XZ, CITY_BOUND_XZ,
                -CITY_BOUND_XZ, CITY_BOUND_XZ, BOUND_MIN_Y, BOUND_MAX_Y, SPAWN_CITY, entrancesCity));

        Map<String, double[]> entrancesRoute1 = new LinkedHashMap<>();
        entrancesRoute1.put(ENTRANCE_TO_ROUTE_1, ARRIVAL_ROUTE_1_FROM_CITY);
        entrancesRoute1.put("from_heahea_city", ARRIVAL_ROUTE_1_FROM_CITY);
        entrancesRoute1.put("default", SPAWN_ROUTE_1);
        maps.put(ROUTE_1, new GameMap(ROUTE_1, -ROUTE_BOUND_X, ROUTE_BOUND_X,
                -ROUTE_BOUND_Z, ROUTE_BOUND_Z, BOUND_MIN_Y, BOUND_MAX_Y, SPAWN_ROUTE_1, entrancesRoute1));

        return maps;
    }
}
