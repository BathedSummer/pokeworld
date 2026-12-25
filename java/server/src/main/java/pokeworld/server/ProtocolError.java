package pokeworld.server;

/**
 * A validation or state error that maps directly onto a protocol {@code error} message.
 *
 * <p>{@code code} is the code this implementation documents in {@code java/server/README.md};
 * {@code protocolCode} (when non-null) is the equivalent name listed in
 * {@code protocol/README.md} so clients written against either document can recognise it.</p>
 */
public final class ProtocolError extends Exception {
    private static final long serialVersionUID = 1L;

    /** Primary error code (payload.code). */
    public final String code;
    /** Alias from protocol/README.md (payload.protocolCode), or null when there is none. */
    public final String protocolCode;
    /** Envelope id of the offending request, when one could be parsed. */
    public final String refId;

    public ProtocolError(String code, String message) {
        this(code, message, null, null);
    }

    public ProtocolError(String code, String message, String protocolCode) {
        this(code, message, protocolCode, null);
    }

    public ProtocolError(String code, String message, String protocolCode, String refId) {
        super(message, null, false, false);
        this.code = code;
        this.protocolCode = protocolCode;
        this.refId = refId;
    }
}
