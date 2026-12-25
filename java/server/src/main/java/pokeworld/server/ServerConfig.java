package pokeworld.server;

/** Command-line configuration of the G2 server. */
public record ServerConfig(String host, int port, String dbPath) {
    public static final String DEFAULT_HOST = "0.0.0.0";
    public static final int DEFAULT_PORT = 8765;
    /** Relative to the repository root when the server is launched from there. */
    public static final String DEFAULT_DB = "java/server/data/pokeworld.db";
}
