package pokeworld.server;

import java.net.InetSocketAddress;
import java.nio.ByteBuffer;
import java.util.Collections;
import java.util.List;

import org.java_websocket.WebSocket;
import org.java_websocket.drafts.Draft_6455;
import org.java_websocket.handshake.ClientHandshake;
import org.java_websocket.server.WebSocketServer;

/**
 * Thin Java-WebSocket endpoint: framing, ping/pong control frames, close handshakes and the
 * per-connection read thread come from the library; all game logic lives in {@link GameServer}.
 *
 * <p>Java-WebSocket 1.6.1 configures its frame limit on the draft (default 16 MiB). We use a
 * 64 KiB frame limit so oversized frames are rejected by the library with close code 1009 before
 * they are buffered, and {@link GameServer} additionally caps assembled text messages at 16 KiB
 * UTF-8 (see {@code MAX_WS_TEXT_BYTES}).</p>
 */
final class WsEndpoint extends WebSocketServer {
    static final int MAX_FRAME_BYTES = 64 * 1024;

    private final GameServer game;

    WsEndpoint(GameServer game, String host, int port) {
        super(new InetSocketAddress(host, port), List.of(new Draft_6455(Collections.emptyList(), MAX_FRAME_BYTES)));
        this.game = game;
    }

    @Override
    public void onOpen(WebSocket conn, ClientHandshake handshake) {
        game.onOpen(conn);
    }

    @Override
    public void onClose(WebSocket conn, int code, String reason, boolean remote) {
        game.handleDisconnect(conn, "code=" + code + " reason=" + (reason == null ? "" : reason) + " remote=" + remote);
    }

    @Override
    public void onMessage(WebSocket conn, String message) {
        game.onText(conn, message);
    }

    @Override
    public void onMessage(WebSocket conn, ByteBuffer message) {
        game.onBinary(conn, message);
    }

    @Override
    public void onError(WebSocket conn, Exception ex) {
        game.onError(conn, ex);
    }

    @Override
    public void onStart() {
        game.onEndpointStarted();
    }
}
