package pokeworld.server;

import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParseException;
import com.google.gson.JsonParser;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import java.util.function.Consumer;

/**
 * Owns the battle sidecar process ({@code node javascript/showdown-sidecar/src/sidecar.js}).
 *
 * <p>Contract ({@code docs/usum/battle/sidecar-protocol.md}): requests and responses are JSON
 * Lines on stdin/stdout, stderr is logged, and unsolicited messages ({@code battle.event},
 * {@code battle.end}) are delivered to the {@link Listener} on a single dispatcher thread so
 * their order is preserved. The reader thread never touches the game lock: it only completes
 * waiting request futures, so a game action may block on the sidecar while holding the lock
 * without deadlocking event delivery.</p>
 */
final class SidecarProcess {
    /** Failure talking to the sidecar. The message may contain engine-internal detail: log it, never send it to clients. */
    static final class SidecarException extends Exception {
        private static final long serialVersionUID = 1L;

        SidecarException(String message) {
            super(message);
        }
    }

    interface Listener {
        /** Called sequentially (one dispatcher thread) for every {@code battle.*} push message. */
        void onEvent(JsonObject message);

        /** Called once when the process ends on its own (not through {@link #close()}). */
        void onExit(String detail);
    }

    /** Sentinel pushed into the event queue to end the dispatcher thread. */
    private static final JsonObject POISON = new JsonObject();

    private final Process process;
    private final BufferedWriter writer;
    private final Listener listener;
    private final Consumer<String> log;
    private final ConcurrentHashMap<String, CompletableFuture<JsonObject>> pending = new ConcurrentHashMap<>();
    private final BlockingQueue<JsonObject> events = new LinkedBlockingQueue<>();
    private final AtomicLong idSeq = new AtomicLong();
    private final AtomicBoolean exited = new AtomicBoolean(false);
    private final Thread readerThread;
    private final Thread stderrThread;
    private final Thread dispatcherThread;
    private volatile boolean closing;

    SidecarProcess(String nodePath, String scriptPath, String workdir, Map<String, String> env,
                   Listener listener, Consumer<String> log) throws IOException {
        this.listener = listener;
        this.log = log;
        ProcessBuilder pb = new ProcessBuilder(nodePath, scriptPath);
        if (workdir != null && !workdir.isBlank()) {
            pb.directory(Path.of(workdir).toFile());
        }
        if (env != null) {
            pb.environment().putAll(env);
        }
        pb.redirectErrorStream(false);
        this.process = pb.start();
        this.writer = new BufferedWriter(new OutputStreamWriter(process.getOutputStream(), StandardCharsets.UTF_8));
        this.readerThread = new Thread(this::readLoop, "battle-sidecar-stdout");
        this.stderrThread = new Thread(this::stderrLoop, "battle-sidecar-stderr");
        this.dispatcherThread = new Thread(this::eventLoop, "battle-sidecar-events");
        readerThread.setDaemon(true);
        stderrThread.setDaemon(true);
        dispatcherThread.setDaemon(true);
        readerThread.start();
        stderrThread.start();
        dispatcherThread.start();
    }

    boolean isClosed() {
        return closing || exited.get();
    }

    /**
     * Sends one request and waits for the response with the same {@code id}. Returns the response
     * object only when {@code ok == true}; everything else (engine error, timeout, exit) raises
     * {@link SidecarException}.
     */
    JsonObject request(String op, JsonObject fields, long timeoutMs) throws SidecarException {
        if (isClosed()) {
            throw new SidecarException("engine process is not running");
        }
        String id = "sc-" + idSeq.incrementAndGet();
        JsonObject req = new JsonObject();
        req.addProperty("v", Protocol.VERSION);
        req.addProperty("id", id);
        req.addProperty("op", op);
        if (fields != null) {
            for (Map.Entry<String, JsonElement> e : fields.entrySet()) {
                req.add(e.getKey(), e.getValue());
            }
        }
        CompletableFuture<JsonObject> future = new CompletableFuture<>();
        pending.put(id, future);
        if (exited.get()) {
            pending.remove(id);
            throw new SidecarException("engine process ended before the request was written");
        }
        try {
            synchronized (writer) {
                writer.write(Protocol.GSON.toJson(req));
                writer.write("\n");
                writer.flush();
            }
        } catch (IOException e) {
            pending.remove(id);
            throw new SidecarException("engine write failed: " + e.getMessage());
        }
        JsonObject resp;
        try {
            resp = future.get(timeoutMs, TimeUnit.MILLISECONDS);
        } catch (TimeoutException e) {
            pending.remove(id);
            throw new SidecarException("engine request timed out after " + timeoutMs + " ms (op=" + op + ")");
        } catch (InterruptedException e) {
            pending.remove(id);
            Thread.currentThread().interrupt();
            throw new SidecarException("interrupted while waiting for the engine");
        } catch (ExecutionException e) {
            String cause = e.getCause() != null ? e.getCause().getMessage() : "unknown cause";
            throw new SidecarException("engine unavailable (op=" + op + "): " + cause);
        }
        if (!resp.has("ok") || !resp.get("ok").isJsonPrimitive() || !resp.get("ok").getAsBoolean()) {
            String code = "?";
            String message = "";
            if (resp.has("error") && resp.get("error").isJsonObject()) {
                JsonObject err = resp.getAsJsonObject("error");
                if (err.has("code") && err.get("code").isJsonPrimitive()) {
                    code = err.get("code").getAsString();
                }
                if (err.has("message") && err.get("message").isJsonPrimitive()) {
                    message = err.get("message").getAsString();
                }
            }
            throw new SidecarException("engine error (op=" + op + ", code=" + code + "): " + message);
        }
        return resp;
    }

    // ---- threads --------------------------------------------------------------------------------

    private void readLoop() {
        try (BufferedReader r = new BufferedReader(new InputStreamReader(process.getInputStream(), StandardCharsets.UTF_8))) {
            String line;
            while ((line = r.readLine()) != null) {
                if (line.isBlank()) {
                    continue;
                }
                JsonObject msg;
                try {
                    JsonElement el = JsonParser.parseString(line);
                    if (el == null || !el.isJsonObject()) {
                        log.accept("battle engine: ignoring non-object line on stdout");
                        continue;
                    }
                    msg = el.getAsJsonObject();
                } catch (JsonParseException | StackOverflowError e) {
                    log.accept("battle engine: ignoring malformed JSON line on stdout");
                    continue;
                }
                JsonElement idEl = msg.get("id");
                if (idEl != null && idEl.isJsonPrimitive() && msg.has("ok")) {
                    String id = idEl.getAsString();
                    CompletableFuture<JsonObject> f = pending.remove(id);
                    if (f != null) {
                        f.complete(msg);
                    } else {
                        log.accept("battle engine: response for unknown request id " + Protocol.shorten(id, 40));
                    }
                } else if (msg.has("op") && msg.get("op").isJsonPrimitive()) {
                    String op = msg.get("op").getAsString();
                    if (op.startsWith("battle.")) {
                        events.add(msg);
                    } else {
                        log.accept("battle engine: ignoring push message op=" + Protocol.shorten(op, 40));
                    }
                } else {
                    log.accept("battle engine: ignoring stdout message without id/ok or op");
                }
            }
        } catch (IOException e) {
            if (!closing) {
                log.accept("battle engine stdout error: " + e.getMessage());
            }
        } finally {
            finish("stdout closed");
        }
    }

    private void stderrLoop() {
        try (BufferedReader r = new BufferedReader(new InputStreamReader(process.getErrorStream(), StandardCharsets.UTF_8))) {
            String line;
            while ((line = r.readLine()) != null) {
                if (!line.isBlank()) {
                    log.accept("[battle-sidecar] " + Protocol.truncateCodePoints(line, 300));
                }
            }
        } catch (IOException ignored) {
            // process ended
        }
    }

    private void eventLoop() {
        while (true) {
            JsonObject msg;
            try {
                msg = events.take();
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                return;
            }
            if (msg == POISON) {
                return;
            }
            try {
                listener.onEvent(msg);
            } catch (RuntimeException e) {
                log.accept("battle engine event handler failed: " + e);
            }
        }
    }

    /** Marks the engine dead exactly once, fails waiting requests, ends the dispatcher, notifies the listener. */
    private void finish(String reason) {
        if (!exited.compareAndSet(false, true)) {
            return;
        }
        int exit = -1;
        try {
            if (process.waitFor(2, TimeUnit.SECONDS)) {
                exit = process.exitValue();
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (RuntimeException ignored) {
            // already reaped
        }
        SidecarException error = new SidecarException("engine process ended (" + reason + ")");
        for (String id : new ArrayList<>(pending.keySet())) {
            CompletableFuture<JsonObject> f = pending.remove(id);
            if (f != null) {
                f.completeExceptionally(error);
            }
        }
        events.offer(POISON);
        if (!closing) {
            String detail = reason + (exit >= 0 ? " exit=" + exit : "");
            try {
                listener.onExit(detail);
            } catch (RuntimeException e) {
                log.accept("battle engine exit handler failed: " + e);
            }
        }
    }

    /**
     * Stops the engine process. Must be called WITHOUT holding the game lock (the exit/event
     * threads may be waiting for it). Idempotent.
     */
    void close() {
        closing = true;
        try {
            synchronized (writer) {
                writer.close();
            }
        } catch (IOException ignored) {
            // process may already be gone
        }
        process.destroy();
        try {
            if (!process.waitFor(1, TimeUnit.SECONDS)) {
                process.destroyForcibly();
                process.waitFor(1, TimeUnit.SECONDS);
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            process.destroyForcibly();
        }
        events.offer(POISON);
        List<Thread> threads = List.of(readerThread, stderrThread, dispatcherThread);
        for (Thread t : threads) {
            try {
                t.join(500);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                break;
            }
        }
    }
}
