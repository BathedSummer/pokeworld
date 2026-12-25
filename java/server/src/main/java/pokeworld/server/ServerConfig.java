package pokeworld.server;

import java.util.Map;

/** Command-line configuration of the server (world, persistence and battle sidecar). */
public final class ServerConfig {
    public static final String DEFAULT_HOST = "0.0.0.0";
    public static final int DEFAULT_PORT = 8765;
    /** Relative to the repository root when the server is launched from there. */
    public static final String DEFAULT_DB = "java/server/data/pokeworld.db";
    /** Node executable used to launch the battle sidecar (resolved through PATH when not absolute). */
    public static final String DEFAULT_NODE = "node";
    /** Battle sidecar entry script, relative to the sidecar working directory (the repo root). */
    public static final String DEFAULT_SIDECAR_SCRIPT = "javascript/showdown-sidecar/src/sidecar.js";

    private final String host;
    private final int port;
    private final String dbPath;
    private final String nodePath;
    private final String sidecarScript;
    private final String sidecarWorkdir;
    private final Map<String, String> sidecarEnv;

    public ServerConfig(String host, int port, String dbPath) {
        this(host, port, dbPath, DEFAULT_NODE, DEFAULT_SIDECAR_SCRIPT, null, Map.of());
    }

    public ServerConfig(String host, int port, String dbPath, String nodePath, String sidecarScript,
                        String sidecarWorkdir, Map<String, String> sidecarEnv) {
        this.host = host;
        this.port = port;
        this.dbPath = dbPath;
        this.nodePath = nodePath;
        this.sidecarScript = sidecarScript;
        this.sidecarWorkdir = sidecarWorkdir;
        this.sidecarEnv = sidecarEnv == null ? Map.of() : Map.copyOf(sidecarEnv);
    }

    /** Same configuration with a different battle sidecar (null script or node disables the sidecar). */
    public ServerConfig withSidecar(String nodePath, String sidecarScript, Map<String, String> env) {
        return new ServerConfig(host, port, dbPath, nodePath, sidecarScript, sidecarWorkdir, env);
    }

    /** Same configuration with an explicit sidecar working directory. */
    public ServerConfig withSidecarWorkdir(String workdir) {
        return new ServerConfig(host, port, dbPath, nodePath, sidecarScript, workdir, sidecarEnv);
    }

    public String host() {
        return host;
    }

    public int port() {
        return port;
    }

    public String dbPath() {
        return dbPath;
    }

    public String nodePath() {
        return nodePath;
    }

    public String sidecarScript() {
        return sidecarScript;
    }

    /** Working directory for the sidecar process; defaults to the JVM working directory. */
    public String sidecarWorkdir() {
        return sidecarWorkdir == null ? System.getProperty("user.dir") : sidecarWorkdir;
    }

    public Map<String, String> sidecarEnv() {
        return sidecarEnv;
    }

    public boolean sidecarEnabled() {
        return nodePath != null && !nodePath.isBlank() && sidecarScript != null && !sidecarScript.isBlank();
    }
}
