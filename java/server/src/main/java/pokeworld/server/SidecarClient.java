package pokeworld.server;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;

/**
 * showdown-sidecar 子进程客户端（G3）。
 *
 * <p>懒启动：只有真正需要战斗（dex / start / action）时才 spawn {@code node <main.js>}，
 * 所以不玩战斗的会话（以及 G2 测试）不需要本机有 Node。
 * 与 sidecar 之间是 stdio 行 JSON：请求 {@code {"id","op",...}}，响应 {@code {"id","ok":true,...}}
 * 或 {@code {"id","ok":false,"error":{"code","message"}}}。
 *
 * <p>调用是串行的（{@code synchronized}）：id 用 {@code r-<n>} 关联，响应 id 不匹配的行会被忽略并记日志。
 * 单次请求超时 {@link ServerConfig#SIDECAR_TIMEOUT_MS}（5000ms）；超时、进程崩溃或 stdout 关闭都会杀掉进程、
 * 下一次调用时重新拉起，并把错误以 {@code SIDECAR_UNAVAILABLE} 上报给调用方。
 * sidecar 的 stderr 逐行转发到服务端 stderr，前缀 {@code [sidecar] }。
 */
public final class SidecarClient implements AutoCloseable {

    /** sidecar 调用失败。{@code unavailable=true} 表示进程/超时层面的不可用（可重试重连）。 */
    public static final class SidecarException extends Exception {
        private static final long serialVersionUID = 1L;
        private final String code;
        private final boolean unavailable;

        SidecarException(String code, String message, boolean unavailable) {
            super(message == null || message.isEmpty() ? code : message);
            this.code = code == null || code.isEmpty() ? "INTERNAL" : code;
            this.unavailable = unavailable;
        }

        public String code() {
            return code;
        }

        public boolean isUnavailable() {
            return unavailable;
        }
    }

    /** stdout 关闭哨兵（按引用比较）。 */
    private static final String EOF = new String("<eof>");
    private static final long SHUTDOWN_WAIT_MS = 1500L;

    private final String node;
    private final String script;
    private final long timeoutMs;
    private Proc proc;
    private long requestSeq;

    public SidecarClient(String node, String script, long timeoutMs) {
        this.node = node;
        this.script = script;
        this.timeoutMs = timeoutMs;
    }

    public String script() {
        return script;
    }

    /**
     * 发送一个请求并等待同 id 的响应。
     *
     * @throws SidecarException 进程不可用（unavailable=true）或 sidecar 返回 ok:false（unavailable=false）
     */
    public synchronized Map<String, Object> call(String op, Map<String, Object> fields) throws SidecarException {
        if (op == null || op.isBlank()) {
            throw new IllegalArgumentException("op is required");
        }
        Proc pr = ensureProc();
        long n = ++requestSeq;
        String wantId = "r-" + n;
        Map<String, Object> req = new LinkedHashMap<>();
        req.put("id", wantId);
        req.put("op", op);
        if (fields != null) {
            req.putAll(fields);
        }
        try {
            pr.in.write(Json.stringify(req));
            pr.in.write('\n');
            pr.in.flush();
        } catch (IOException e) {
            failProcess(pr, "写入请求失败 op=" + op + ": " + e.getMessage());
            throw new SidecarException("SIDECAR_UNAVAILABLE", "sidecar 写入失败: " + e.getMessage(), true);
        }
        long deadline = System.nanoTime() + timeoutMs * 1_000_000L;
        while (true) {
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) {
                break;
            }
            String line;
            try {
                line = pr.lines.poll(remaining, TimeUnit.NANOSECONDS);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                failProcess(pr, "等待响应被中断 op=" + op);
                throw new SidecarException("SIDECAR_UNAVAILABLE", "等待 sidecar 响应被中断 (op=" + op + ")", true);
            }
            if (line == null) {
                break;
            }
            if (line == EOF) {
                String exit = exitInfo(pr);
                failProcess(pr, "进程已退出 op=" + op + exit);
                throw new SidecarException("SIDECAR_UNAVAILABLE", "sidecar 进程已退出 op=" + op + exit, true);
            }
            Map<String, Object> resp = parseObject(line);
            if (resp == null) {
                System.err.println("[sidecar] 忽略非 JSON 响应行 (op=" + op + "): " + truncate(line));
                continue;
            }
            Object rid = resp.get("id");
            if (!(rid instanceof String ridStr) || !wantId.equals(ridStr)) {
                System.err.println("[sidecar] 忽略 id 不匹配的响应 (op=" + op + ", 期望 " + wantId + ", 实际 " + rid + ")");
                continue;
            }
            if (Boolean.TRUE.equals(resp.get("ok"))) {
                return resp;
            }
            throw errorOf(resp);
        }
        failProcess(pr, "响应超时 (" + timeoutMs + "ms, op=" + op + ")");
        throw new SidecarException("SIDECAR_UNAVAILABLE", "sidecar 响应超时 (" + timeoutMs + "ms, op=" + op + ")", true);
    }

    /** 发送 shutdown 并结束子进程；进程不存在时什么也不做。 */
    @Override
    public synchronized void close() {
        Proc pr = proc;
        proc = null;
        if (pr == null) {
            return;
        }
        try {
            if (pr.process.isAlive()) {
                Map<String, Object> req = new LinkedHashMap<>();
                req.put("id", "r-shutdown");
                req.put("op", "shutdown");
                pr.in.write(Json.stringify(req));
                pr.in.write('\n');
                pr.in.flush();
                long deadline = System.nanoTime() + SHUTDOWN_WAIT_MS * 1_000_000L;
                while (true) {
                    long remaining = deadline - System.nanoTime();
                    if (remaining <= 0) {
                        break;
                    }
                    String line = pr.lines.poll(remaining, TimeUnit.NANOSECONDS);
                    if (line == null || line == EOF) {
                        break;
                    }
                    Map<String, Object> resp = parseObject(line);
                    if (resp != null && "r-shutdown".equals(resp.get("id"))) {
                        break;
                    }
                }
            }
        } catch (IOException e) {
            // 进程可能已经退出
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } finally {
            kill(pr);
        }
    }

    // ---- internals --------------------------------------------------------

    private Proc ensureProc() throws SidecarException {
        if (proc != null && proc.process.isAlive()) {
            return proc;
        }
        if (proc != null) {
            kill(proc);
            proc = null;
        }
        Process p;
        try {
            ProcessBuilder pb = new ProcessBuilder(node, script);
            pb.redirectErrorStream(false);
            p = pb.start();
        } catch (IOException e) {
            throw new SidecarException("SIDECAR_UNAVAILABLE",
                    "无法启动 sidecar 进程 (" + node + " " + script + "): " + e.getMessage(), true);
        }
        proc = new Proc(p);
        return proc;
    }

    private void failProcess(Proc pr, String reason) {
        System.err.println("[sidecar] " + reason);
        kill(pr);
        if (proc == pr) {
            proc = null;
        }
    }

    private static void kill(Proc pr) {
        Process p = pr.process;
        try {
            pr.in.close();
        } catch (IOException ignored) {
            // 进程可能已经退出
        }
        if (!p.isAlive()) {
            return;
        }
        p.destroy();
        try {
            if (!p.waitFor(500, TimeUnit.MILLISECONDS)) {
                p.destroyForcibly();
                p.waitFor(500, TimeUnit.MILLISECONDS);
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            p.destroyForcibly();
        }
    }

    private static String exitInfo(Proc pr) {
        if (pr.process.isAlive()) {
            return "";
        }
        try {
            return " (exit=" + pr.process.exitValue() + ")";
        } catch (IllegalThreadStateException e) {
            return "";
        }
    }

    private static SidecarException errorOf(Map<String, Object> resp) {
        String code = "INTERNAL";
        String msg = "sidecar error";
        Object e = resp.get("error");
        if (e instanceof Map<?, ?> em) {
            if (em.get("code") instanceof String c && !c.isBlank()) {
                code = c;
            }
            if (em.get("message") instanceof String m) {
                msg = m;
            }
        }
        return new SidecarException(code, msg, false);
    }

    private static Map<String, Object> parseObject(String line) {
        try {
            Object v = Json.parse(line);
            if (v instanceof Map<?, ?> m) {
                Map<String, Object> out = new LinkedHashMap<>();
                for (Map.Entry<?, ?> e : m.entrySet()) {
                    if (e.getKey() instanceof String k) {
                        out.put(k, e.getValue());
                    }
                }
                return out;
            }
        } catch (Json.ParseException ignored) {
            // 非 JSON 行
        }
        return null;
    }

    private static String truncate(String s) {
        return s.length() <= 200 ? s : s.substring(0, 200) + "...";
    }

    /** 一个已启动的 sidecar 进程加上 stdout/stderr 泵线程。 */
    private static final class Proc {
        final Process process;
        final BufferedWriter in;
        final BlockingQueue<String> lines = new LinkedBlockingQueue<>();

        Proc(Process process) {
            this.process = process;
            this.in = new BufferedWriter(new OutputStreamWriter(process.getOutputStream(), StandardCharsets.UTF_8));
            Thread out = new Thread(this::pumpOut, "sidecar-stdout");
            out.setDaemon(true);
            out.start();
            Thread err = new Thread(this::pumpErr, "sidecar-stderr");
            err.setDaemon(true);
            err.start();
        }

        private void pumpOut() {
            try (BufferedReader r = new BufferedReader(new InputStreamReader(process.getInputStream(), StandardCharsets.UTF_8))) {
                String line;
                while ((line = r.readLine()) != null) {
                    lines.offer(line);
                }
            } catch (IOException ignored) {
                // 进程被杀或管道关闭 → 交给 EOF 哨兵
            } finally {
                lines.offer(EOF);
            }
        }

        private void pumpErr() {
            try (BufferedReader r = new BufferedReader(new InputStreamReader(process.getErrorStream(), StandardCharsets.UTF_8))) {
                String line;
                while ((line = r.readLine()) != null) {
                    System.err.println("[sidecar] " + line);
                }
            } catch (IOException ignored) {
                // 进程退出
            }
        }
    }
}
