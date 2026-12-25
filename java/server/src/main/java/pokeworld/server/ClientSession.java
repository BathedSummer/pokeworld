package pokeworld.server;

import java.util.ArrayDeque;

import org.java_websocket.WebSocket;

/**
 * Per-connection session state. Everything except {@code conn} and {@code sessionId} is guarded by
 * the {@link GameServer} lock.
 */
final class ClientSession {
    final WebSocket conn;
    final long sessionId;

    // Authentication (set by auth.login).
    long accountId;
    long characterId;
    String characterName;
    String token;
    String tokenExpiresAt;

    // World state (set by world.enter).
    boolean inWorld;
    String mapId;
    double x;
    double y;
    double z;
    double yaw;

    /** Last accepted player.move seq; the initial value is -1, the first accepted seq must be >= 0. */
    long lastSeq = -1L;
    /** nanoTime of the last accepted move (or of entering the world), used for the speed check. */
    long lastMoveNanos;
    /** nanoTime of the last player_state write, used to throttle per-move persistence. */
    long lastPersistNanos;
    /** Timestamps of recently accepted chat messages (sliding rate-limit window). */
    final ArrayDeque<Long> chatNanos = new ArrayDeque<>();

    ClientSession(WebSocket conn, long sessionId) {
        this.conn = conn;
        this.sessionId = sessionId;
    }

    boolean authenticated() {
        return characterId > 0;
    }
}
