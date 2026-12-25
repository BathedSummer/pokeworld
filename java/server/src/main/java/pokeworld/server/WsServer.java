package pokeworld.server;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.CharBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CharsetDecoder;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Collection;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;

/**
 * 纯 JDK 的 RFC 6455 WebSocket 服务端（文本帧、分片、close/ping/pong；单连接一线程）。
 * 仅支持 ws://（无 TLS）；不支持扩展（permessage-deflate 等）；二进制消息以 1003 关闭。
 * 行级协议错误对应关闭码：1002 协议错误 / 1003 不支持的数据类型 / 1007 非法 UTF-8 / 1009 消息过大 / 1011 内部错误。
 */
public final class WsServer implements AutoCloseable {
    /** 连接事件回调（在连接线程内串行调用；onClose 每条连接恰好一次）。 */
    public interface Listener {
        void onOpen(ClientConn conn);

        void onMessage(ClientConn conn, String text);

        void onClose(ClientConn conn);
    }

    private static final String WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
    private static final int OP_CONT = 0x0;
    private static final int OP_TEXT = 0x1;
    private static final int OP_BINARY = 0x2;
    private static final int OP_CLOSE = 0x8;
    private static final int OP_PING = 0x9;
    private static final int OP_PONG = 0xA;

    private final int maxMessageBytes;
    private final int maxHeaderBytes;
    private final ServerSocket serverSocket;
    private final Listener listener;
    private final Set<ClientConn> conns = ConcurrentHashMap.newKeySet();
    private final AtomicLong connSeq = new AtomicLong();
    private volatile boolean closed;
    private Thread acceptThread;

    public WsServer(int port, Listener listener) throws IOException {
        this(port, listener, ServerConfig.MAX_MESSAGE_BYTES, ServerConfig.MAX_HTTP_HEADER_BYTES);
    }

    public WsServer(int port, Listener listener, int maxMessageBytes, int maxHeaderBytes) throws IOException {
        this.listener = Objects.requireNonNull(listener, "listener");
        this.maxMessageBytes = maxMessageBytes;
        this.maxHeaderBytes = maxHeaderBytes;
        ServerSocket ss = new ServerSocket();
        ss.setReuseAddress(true);
        ss.bind(new InetSocketAddress(port), 64);
        this.serverSocket = ss;
    }

    /** 实际监听端口（构造时传 0 则为临时端口）。 */
    public int port() {
        return serverSocket.getLocalPort();
    }

    /** 启动 accept 线程（守护线程）。 */
    public synchronized void start() {
        if (acceptThread != null) {
            throw new IllegalStateException("WsServer already started");
        }
        if (closed) {
            throw new IllegalStateException("WsServer already closed");
        }
        acceptThread = new Thread(this::acceptLoop, "pw-ws-accept");
        acceptThread.setDaemon(true);
        acceptThread.start();
    }

    private void acceptLoop() {
        while (!closed) {
            try {
                Socket s = serverSocket.accept();
                s.setTcpNoDelay(true);
                Thread t = new Thread(() -> handleConnection(s), "pw-ws-conn");
                t.setDaemon(true);
                t.start();
            } catch (IOException e) {
                if (!closed) {
                    System.err.println("[ws] accept failed: " + e.getMessage());
                }
                if (serverSocket.isClosed()) {
                    break;
                }
            }
        }
    }

    /** 向一组连接各发一条文本消息。 */
    public void broadcast(Collection<ClientConn> targets, String text) {
        for (ClientConn c : targets) {
            c.sendText(text);
        }
    }

    /** 关闭服务器：关闭监听套接字并以 1001 关闭所有在线连接。幂等。 */
    @Override
    public synchronized void close() {
        if (closed) {
            return;
        }
        closed = true;
        try {
            serverSocket.close();
        } catch (IOException ignored) {
            // 忽略
        }
        for (ClientConn c : new ArrayList<>(conns)) {
            c.close(1001, "server shutting down");
        }
    }

    // ---- connection handling ---------------------------------------------

    private void handleConnection(Socket socket) {
        ClientConn conn = null;
        try {
            InputStream in = new BufferedInputStream(socket.getInputStream(), 8192);
            OutputStream out = new BufferedOutputStream(socket.getOutputStream(), 8192);
            if (!handshake(in, out)) {
                closeQuietly(socket);
                return;
            }
            conn = new ClientConn("ws-" + connSeq.incrementAndGet(), socket, out);
            conns.add(conn);
            listener.onOpen(conn);
            readLoop(conn, in);
        } catch (IOException e) {
            // 连接断开或握手前出错：静默结束
        } catch (RuntimeException e) {
            System.err.println("[ws] connection error: " + e);
        } finally {
            if (conn != null) {
                conns.remove(conn);
                conn.closeSocket();
                try {
                    listener.onClose(conn);
                } catch (RuntimeException e) {
                    System.err.println("[ws] onClose error: " + e);
                }
            } else {
                closeQuietly(socket);
            }
        }
    }

    private boolean handshake(InputStream in, OutputStream out) throws IOException {
        String head = readHttpHead(in, maxHeaderBytes);
        if (head == null) {
            writeHttpError(out, "400 Bad Request", null);
            return false;
        }
        String[] lines = head.split("\r\n");
        if (lines.length == 0 || !lines[0].startsWith("GET ")) {
            writeHttpError(out, "400 Bad Request", null);
            return false;
        }
        Map<String, String> headers = new HashMap<>();
        for (int i = 1; i < lines.length; i++) {
            int c = lines[i].indexOf(':');
            if (c > 0) {
                headers.put(lines[i].substring(0, c).trim().toLowerCase(Locale.ROOT), lines[i].substring(c + 1).trim());
            }
        }
        String upgrade = headers.get("upgrade");
        String key = headers.get("sec-websocket-key");
        String version = headers.get("sec-websocket-version");
        if (key == null || key.isEmpty() || upgrade == null || !upgrade.toLowerCase(Locale.ROOT).contains("websocket")) {
            writeHttpError(out, "400 Bad Request", null);
            return false;
        }
        if (!"13".equals(version)) {
            writeHttpError(out, "426 Upgrade Required", "Sec-WebSocket-Version: 13\r\n");
            return false;
        }
        String accept;
        try {
            accept = Base64.getEncoder().encodeToString(
                    MessageDigest.getInstance("SHA-1").digest((key + WS_GUID).getBytes(StandardCharsets.US_ASCII)));
        } catch (NoSuchAlgorithmException e) {
            writeHttpError(out, "500 Internal Server Error", null);
            return false;
        }
        String resp = "HTTP/1.1 101 Switching Protocols\r\n"
                + "Upgrade: websocket\r\n"
                + "Connection: Upgrade\r\n"
                + "Sec-WebSocket-Accept: " + accept + "\r\n\r\n";
        out.write(resp.getBytes(StandardCharsets.US_ASCII));
        out.flush();
        return true;
    }

    private static void writeHttpError(OutputStream out, String status, String extraHeaders) throws IOException {
        String resp = "HTTP/1.1 " + status + "\r\n" + (extraHeaders == null ? "" : extraHeaders)
                + "Connection: close\r\nContent-Length: 0\r\n\r\n";
        out.write(resp.getBytes(StandardCharsets.US_ASCII));
        out.flush();
    }

    /** 读 HTTP 请求头（直到 \r\n\r\n）；超限或 EOF 返回 null。 */
    private static String readHttpHead(InputStream in, int maxBytes) throws IOException {
        ByteArrayOutputStream buf = new ByteArrayOutputStream(512);
        int state = 0; // 匹配 \r\n\r\n 的进度
        while (buf.size() < maxBytes) {
            int b = in.read();
            if (b < 0) {
                return null;
            }
            buf.write(b);
            if ((state == 0 || state == 2) && b == '\r') {
                state++;
            } else if ((state == 1 || state == 3) && b == '\n') {
                state++;
                if (state == 4) {
                    return buf.toString(StandardCharsets.ISO_8859_1);
                }
            } else {
                state = (b == '\r') ? 1 : 0;
            }
        }
        return null;
    }

    private void readLoop(ClientConn conn, InputStream in) throws IOException {
        ByteArrayOutputStream fragments = null;
        int fragOpcode = -1;
        while (!conn.isClosed()) {
            int b0 = in.read();
            if (b0 < 0) {
                return;
            }
            int b1 = in.read();
            if (b1 < 0) {
                return;
            }
            boolean fin = (b0 & 0x80) != 0;
            if ((b0 & 0x70) != 0) {
                conn.close(1002, "reserved bits set");
                return;
            }
            int opcode = b0 & 0x0F;
            boolean masked = (b1 & 0x80) != 0;
            long len = b1 & 0x7F;
            if (len == 126) {
                int hi = in.read();
                int lo = in.read();
                if ((hi | lo) < 0) {
                    return;
                }
                len = (hi << 8) | lo;
            } else if (len == 127) {
                len = 0;
                for (int i = 0; i < 8; i++) {
                    int b = in.read();
                    if (b < 0) {
                        return;
                    }
                    len = (len << 8) | b;
                }
            }
            if (!masked) {
                conn.close(1002, "client frames must be masked");
                return;
            }
            boolean control = (opcode & 0x8) != 0;
            if (control) {
                if (!fin || len > 125) {
                    conn.close(1002, "invalid control frame");
                    return;
                }
            }
            if (len < 0 || len > maxMessageBytes) {
                conn.close(1009, "message too big");
                return;
            }
            byte[] mask = readFully(in, 4);
            if (mask == null) {
                return;
            }
            byte[] payload = readFully(in, (int) len);
            if (payload == null) {
                return;
            }
            for (int i = 0; i < payload.length; i++) {
                payload[i] ^= mask[i & 3];
            }
            switch (opcode) {
                case OP_CLOSE: {
                    int code = 1000;
                    if (payload.length == 1) {
                        code = 1002;
                    } else if (payload.length >= 2) {
                        int c = ((payload[0] & 0xFF) << 8) | (payload[1] & 0xFF);
                        code = (c >= 1000 && c <= 4999 && c != 1004 && c != 1005 && c != 1006 && c != 1015) ? c : 1002;
                    }
                    conn.sendCloseFrame(code, "");
                    return;
                }
                case OP_PING:
                    conn.sendFrame(OP_PONG, payload, true);
                    break;
                case OP_PONG:
                    break;
                case OP_TEXT:
                case OP_BINARY: {
                    if (fragOpcode != -1) {
                        conn.close(1002, "new data frame during fragmented message");
                        return;
                    }
                    if (fin) {
                        deliver(conn, opcode, payload);
                        if (conn.isClosed()) {
                            return;
                        }
                    } else {
                        fragOpcode = opcode;
                        fragments = new ByteArrayOutputStream();
                        fragments.write(payload, 0, payload.length);
                    }
                    break;
                }
                case OP_CONT: {
                    if (fragOpcode == -1 || fragments == null) {
                        conn.close(1002, "unexpected continuation frame");
                        return;
                    }
                    if ((long) fragments.size() + payload.length > maxMessageBytes) {
                        conn.close(1009, "message too big");
                        return;
                    }
                    fragments.write(payload, 0, payload.length);
                    if (fin) {
                        byte[] all = fragments.toByteArray();
                        int op = fragOpcode;
                        fragOpcode = -1;
                        fragments = null;
                        deliver(conn, op, all);
                        if (conn.isClosed()) {
                            return;
                        }
                    }
                    break;
                }
                default:
                    conn.close(1002, "unknown opcode");
                    return;
            }
        }
    }

    private void deliver(ClientConn conn, int opcode, byte[] data) {
        if (opcode == OP_BINARY) {
            conn.close(1003, "binary messages are not supported");
            return;
        }
        String text = decodeUtf8Strict(data);
        if (text == null) {
            conn.close(1007, "invalid UTF-8 in text frame");
            return;
        }
        try {
            listener.onMessage(conn, text);
        } catch (RuntimeException e) {
            System.err.println("[ws] onMessage error: " + e);
            conn.close(1011, "internal error");
        }
    }

    private static String decodeUtf8Strict(byte[] data) {
        CharsetDecoder dec = StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT);
        try {
            CharBuffer cb = dec.decode(ByteBuffer.wrap(data));
            return cb.toString();
        } catch (CharacterCodingException e) {
            return null;
        }
    }

    private static byte[] readFully(InputStream in, int n) throws IOException {
        if (n == 0) {
            return new byte[0];
        }
        byte[] buf = new byte[n];
        int off = 0;
        while (off < n) {
            int r = in.read(buf, off, n - off);
            if (r < 0) {
                return null;
            }
            off += r;
        }
        return buf;
    }

    private static void closeQuietly(Socket s) {
        try {
            s.close();
        } catch (IOException ignored) {
            // 忽略
        }
    }

    private static void writeFrame(OutputStream out, int opcode, byte[] payload) throws IOException {
        int len = payload.length;
        out.write(0x80 | (opcode & 0x0F));
        if (len < 126) {
            out.write(len);
        } else if (len < 65536) {
            out.write(126);
            out.write((len >>> 8) & 0xFF);
            out.write(len & 0xFF);
        } else {
            out.write(127);
            for (int i = 7; i >= 0; i--) {
                out.write((int) (((long) len >>> (8 * i)) & 0xFF));
            }
        }
        out.write(payload);
    }

    /**
     * 一条已完成握手的 WebSocket 连接。sendText/close 线程安全（单一写锁）。
     * 阻塞式写入：极慢的客户端可能拖慢同一广播线程（G2 局域网规模内可接受，见 QA 文档限制）。
     */
    public static final class ClientConn {
        private final String id;
        private final Socket socket;
        private final OutputStream out;
        private final Object writeLock = new Object();
        private volatile boolean closed;
        private boolean closeSent;

        ClientConn(String id, Socket socket, OutputStream out) {
            this.id = id;
            this.socket = socket;
            this.out = out;
        }

        public String id() {
            return id;
        }

        public boolean isClosed() {
            return closed;
        }

        /** 发送一条文本帧；失败则关闭连接并静默返回。 */
        public void sendText(String text) {
            sendFrame(OP_TEXT, text.getBytes(StandardCharsets.UTF_8), false);
        }

        /** 发送 close 帧（若尚未发过）并关闭套接字。阻塞等待写锁。 */
        public void close(int code, String reason) {
            sendCloseFrame(code, reason);
            closeSocket();
        }

        void sendCloseFrame(int code, String reason) {
            byte[] r = reason == null ? new byte[0] : reason.getBytes(StandardCharsets.UTF_8);
            if (r.length > 123) {
                byte[] cut = new byte[123];
                System.arraycopy(r, 0, cut, 0, 123);
                r = cut;
            }
            byte[] payload = new byte[2 + r.length];
            payload[0] = (byte) ((code >>> 8) & 0xFF);
            payload[1] = (byte) (code & 0xFF);
            System.arraycopy(r, 0, payload, 2, r.length);
            synchronized (writeLock) {
                if (closeSent) {
                    return;
                }
                closeSent = true;
                if (closed) {
                    return;
                }
                try {
                    writeFrame(out, OP_CLOSE, payload);
                    out.flush();
                } catch (IOException ignored) {
                    // 对端已断开
                }
                closed = true;
            }
        }

        /** 立刻关闭底层套接字（不再发帧）。 */
        void closeSocket() {
            synchronized (writeLock) {
                closed = true;
            }
            try {
                socket.close();
            } catch (IOException ignored) {
                // 忽略
            }
        }

        /** @param control true 时允许在 close 帧已发出后仍写（仅用于收尾）；普通 send 在 closed 后丢弃。 */
        void sendFrame(int opcode, byte[] payload, boolean control) {
            synchronized (writeLock) {
                if (closed || closeSent) {
                    return;
                }
                try {
                    writeFrame(out, opcode, payload);
                    out.flush();
                } catch (IOException e) {
                    closed = true;
                    closeQuietly(socket);
                }
            }
        }
    }
}
