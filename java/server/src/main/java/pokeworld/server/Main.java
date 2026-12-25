package pokeworld.server;

import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;

/**
 * PokeWorld G2 局域网服务端入口。
 *
 * 参数：
 *   --port &lt;n&gt;        监听端口（默认 7777）
 *   --db &lt;path&gt;      SQLite 文件（默认 &lt;serverDir&gt;/build/data/pokeworld.db）
 *   --maps &lt;a,b&gt;     地图注册表（逗号分隔，默认 area_3070；第一张为新建角色默认地图）
 *   --help | -h       打印用法
 *
 * serverDir 取值顺序：-Dpw.server.dir → 环境变量 PW_SERVER_DIR → 当前工作目录（user.dir）。
 * 相对 --db 路径按当前工作目录解析（run.ps1 会把工作目录切到 java/server）。
 */
public final class Main {
    private Main() {
    }

    public static void main(String[] args) {
        PrintStream out = new PrintStream(new FileOutputStream(FileDescriptor.out), true, StandardCharsets.UTF_8);
        System.setOut(out);
        int port = ServerConfig.DEFAULT_PORT;
        String dbArg = null;
        List<String> maps = new ArrayList<>(ServerConfig.DEFAULT_MAPS);
        try {
            for (int i = 0; i < args.length; i++) {
                String a = args[i];
                switch (a) {
                    case "--help":
                    case "-h":
                        printUsage(out);
                        return;
                    case "--port":
                        port = parsePort(requireValue(args, ++i, a));
                        break;
                    case "--db":
                        dbArg = requireValue(args, ++i, a);
                        break;
                    case "--maps":
                        maps = parseMaps(requireValue(args, ++i, a));
                        break;
                    default:
                        throw new IllegalArgumentException("unknown option: " + a);
                }
            }
        } catch (IllegalArgumentException e) {
            System.err.println("error: " + e.getMessage());
            printUsage(System.err);
            System.exit(2);
            return;
        }

        String dbPath = dbArg != null
                ? Paths.get(dbArg).toAbsolutePath().normalize().toString()
                : defaultDbPath().toAbsolutePath().normalize().toString();

        final Server server;
        try {
            server = startServer(port, dbPath, maps);
        } catch (RuntimeException e) {
            System.err.println("failed to start server: " + e.getMessage());
            System.exit(1);
            return;
        }
        out.println("POKEWORLD SERVER listening on ws://0.0.0.0:" + server.port() + " db=" + server.config().dbPath());
        out.flush();

        CountDownLatch done = new CountDownLatch(1);
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            try {
                server.close();
            } finally {
                done.countDown();
            }
        }, "pw-shutdown"));
        try {
            done.await();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            server.close();
        }
    }

    private static String requireValue(String[] args, int i, String option) {
        if (i >= args.length) {
            throw new IllegalArgumentException("missing value for " + option);
        }
        return args[i];
    }

    private static int parsePort(String s) {
        int p;
        try {
            p = Integer.parseInt(s);
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException("invalid port: " + s);
        }
        if (p < 1 || p > 65535) {
            throw new IllegalArgumentException("port out of range 1..65535: " + s);
        }
        return p;
    }

    private static List<String> parseMaps(String s) {
        List<String> maps = new ArrayList<>();
        for (String part : s.split(",")) {
            String m = part.trim();
            if (!m.isEmpty()) {
                maps.add(m);
            }
        }
        if (maps.isEmpty()) {
            throw new IllegalArgumentException("--maps needs at least one map id");
        }
        for (String m : maps) {
            if (!ServerConfig.MAP_ID_PATTERN.matcher(m).matches()) {
                throw new IllegalArgumentException("invalid map id: " + m);
            }
        }
        return maps;
    }

    /** 默认数据库路径：&lt;serverDir&gt;/build/data/pokeworld.db。 */
    public static Path defaultDbPath() {
        String dir = System.getProperty("pw.server.dir");
        if (dir == null || dir.isBlank()) {
            dir = System.getenv("PW_SERVER_DIR");
        }
        if (dir == null || dir.isBlank()) {
            dir = System.getProperty("user.dir");
        }
        return Paths.get(dir).resolve(ServerConfig.DEFAULT_DB_RELATIVE);
    }

    private static void printUsage(PrintStream ps) {
        ps.println("PokeWorld G2 LAN server (protocol v1, ws://)");
        ps.println("Usage: java -cp \"build/classes;libs/sqlite-jdbc-3.46.1.3.jar\" pokeworld.server.Main [options]");
        ps.println("  --port <n>     listen port (default " + ServerConfig.DEFAULT_PORT + ")");
        ps.println("  --db <path>    SQLite database file (default <serverDir>/build/data/pokeworld.db)");
        ps.println("  --maps <a,b>   map registry, comma separated (default area_3070)");
        ps.println("  --help, -h     show this help");
        ps.println("serverDir = -Dpw.server.dir, else env PW_SERVER_DIR, else current working directory");
    }

    /**
     * 启动服务端（测试与 CLI 共用）。port=0 表示临时端口。
     * 启动失败时抛出 IllegalStateException。
     */
    public static Server startServer(int port, String dbPath, List<String> maps) {
        ServerConfig cfg = new ServerConfig(port, dbPath, maps);
        Db db = new Db(cfg.dbPath());
        try {
            db.init();
            GameHub hub = new GameHub(cfg, db);
            WsServer ws = new WsServer(cfg.port(), hub);
            ws.start();
            return new Server(cfg, db, hub, ws);
        } catch (IOException | RuntimeException e) {
            db.close();
            if (e instanceof RuntimeException re) {
                throw re;
            }
            throw new IllegalStateException("cannot listen on port " + port + ": " + e.getMessage(), e);
        }
    }

    /** 一个运行中的服务端实例。close() 幂等：先关连接（触发断线落库），再强制落库并关库。 */
    public static final class Server implements AutoCloseable {
        private final ServerConfig cfg;
        private final Db db;
        private final GameHub hub;
        private final WsServer ws;
        private boolean closed;

        Server(ServerConfig cfg, Db db, GameHub hub, WsServer ws) {
            this.cfg = cfg;
            this.db = db;
            this.hub = hub;
            this.ws = ws;
        }

        public int port() {
            return ws.port();
        }

        public ServerConfig config() {
            return cfg;
        }

        public GameHub hub() {
            return hub;
        }

        @Override
        public synchronized void close() {
            if (closed) {
                return;
            }
            closed = true;
            ws.close();
            try {
                hub.shutdown();
            } finally {
                db.close();
            }
        }
    }
}
