package pokeworld.server;

import java.util.Map;

/**
 * Immutable server-side description of one map: bounds, default spawn and per-entrance spawns.
 * G2 ships two built-in placeholder maps (see {@link Maps}); no ROM or official assets are involved.
 */
public final class GameMap {
    private final String id;
    private final double minX;
    private final double maxX;
    private final double minZ;
    private final double maxZ;
    private final double minY;
    private final double maxY;
    private final double[] defaultSpawn; // {x, y, z, yaw}
    private final Map<String, double[]> entranceSpawns; // entranceId -> {x, y, z, yaw}

    public GameMap(String id, double minX, double maxX, double minZ, double maxZ, double minY, double maxY,
                   double[] defaultSpawn, Map<String, double[]> entranceSpawns) {
        this.id = id;
        this.minX = minX;
        this.maxX = maxX;
        this.minZ = minZ;
        this.maxZ = maxZ;
        this.minY = minY;
        this.maxY = maxY;
        this.defaultSpawn = defaultSpawn.clone();
        this.entranceSpawns = Map.copyOf(entranceSpawns);
    }

    public String id() {
        return id;
    }

    /** Defensive copy of the default spawn {x, y, z, yaw}. */
    public double[] defaultSpawn() {
        return defaultSpawn.clone();
    }

    /** Spawn for a map_change entrance; unknown entrance ids fall back to the default spawn. */
    public double[] spawnForEntrance(String entranceId) {
        double[] spawn = entranceId == null ? null : entranceSpawns.get(entranceId);
        return spawn != null ? spawn.clone() : defaultSpawn();
    }

    /** True when the point is inside the map bounds (inclusive). Callers check finiteness first. */
    public boolean contains(double x, double y, double z) {
        return x >= minX && x <= maxX && z >= minZ && z <= maxZ && y >= minY && y <= maxY;
    }
}
