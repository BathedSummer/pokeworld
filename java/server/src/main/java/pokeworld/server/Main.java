package pokeworld.server;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.CountDownLatch;

/**
 * Entry point.
 *
 * <pre>
 *   java -cp "java/server/out;java/server/lib/*" pokeworld.server.Main \
 *        --host 0.0.0.0 --port 8765 --db java/server/data/pokeworld.db
 * </pre>
 */
public final class Main {
    private Main() {
    }

    public static void main(String[] args) throws Exception {
        Map<String, String> opts = new HashMap<>();
        for (int i = 0; i < args.length; i++) {
            String arg = args[i];
            if (arg.equals("-h") || arg.equals("--help")) {
                printUsage();
                return;
            }
            if (!arg.startsWith("--")) {
                System.err.println("unexpected argument: " + arg);
                printUsage();
                System.exit(2);
                return;
            }
            String key;
            String value;
            int eq = arg.indexOf('=');
            if (eq > 0) {
                key = arg.substring(2, eq);
                value = arg.substring(eq + 1);
            } else {
                key = arg.substring(2);
                if (i + 1 >= args.length) {
                    System.err.println("missing value for --" + key);
                    printUsage();
                    System.exit(2);
                    return;
                }
                value = args[++i];
            }
            switch (key) {
                case "host", "port", "db" -> opts.put(key, value);
                default -> {
                    System.err.println("unknown option: --" + key);
                    printUsage();
                    System.exit(2);
                    return;
                }
            }
        }

        String host = opts.getOrDefault("host", ServerConfig.DEFAULT_HOST);
        int port;
        try {
            port = Integer.parseInt(opts.getOrDefault("port", String.valueOf(ServerConfig.DEFAULT_PORT)));
        } catch (NumberFormatException e) {
            port = -1;
        }
        if (port < 1 || port > 65535) {
            System.err.println("invalid --port: must be an integer in 1..65535");
            System.exit(2);
            return;
        }
        String db = opts.getOrDefault("db", ServerConfig.DEFAULT_DB);
        Path dbPath = Path.of(db).toAbsolutePath().normalize();
        if (dbPath.getParent() != null) {
            Files.createDirectories(dbPath.getParent());
        }

        GameServer server = new GameServer(new ServerConfig(host, port, dbPath.toString()));
        Runtime.getRuntime().addShutdownHook(new Thread(server::stop, "pokeworld-shutdown"));
        server.start();
        System.out.println("[pokeworld] server ready: ws://" + host + ":" + server.getPort() + "  db=" + dbPath);
        // The server threads keep running; the JVM exits on SIGINT/SIGTERM, which triggers the
        // shutdown hook (persists online characters and closes the DB).
        new CountDownLatch(1).await();
    }

    private static void printUsage() {
        System.out.println("PokemonWorld G2 server (protocol v1, WebSocket JSON text frames)");
        System.out.println("Usage: java -cp \"out;lib/*\" pokeworld.server.Main [options]");
        System.out.println("  --host <addr>   listen address (default " + ServerConfig.DEFAULT_HOST + ")");
        System.out.println("  --port <port>   listen port (default " + ServerConfig.DEFAULT_PORT + ")");
        System.out.println("  --db <path>     SQLite file (default " + ServerConfig.DEFAULT_DB + ")");
        System.out.println("  --help          show this help");
    }
}
