package pokeworld.server;

import com.google.gson.Gson;
import com.google.gson.GsonBuilder;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParseException;
import com.google.gson.JsonParser;
import com.google.gson.JsonPrimitive;
import com.google.gson.Strictness;
import com.google.gson.stream.JsonReader;

import java.io.StringReader;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * Protocol v1 (frozen, {@code protocol/v1/schema.json}): envelope parsing, payload field validation
 * helpers and error code constants. The schema itself is never modified by this server.
 */
public final class Protocol {
    private Protocol() {
    }

    public static final int VERSION = 1;

    // ---- error codes (primary, documented in java/server/README.md) ----
    public static final String ERR_BAD_MESSAGE = "BAD_MESSAGE";
    public static final String ERR_INVALID_ENVELOPE = "INVALID_ENVELOPE";
    public static final String ERR_PROTOCOL_VERSION = "PROTOCOL_VERSION_UNSUPPORTED";
    public static final String ERR_UNKNOWN_TYPE = "UNKNOWN_TYPE";
    public static final String ERR_AUTH_REQUIRED = "AUTH_REQUIRED";
    public static final String ERR_AUTH_FAILED = "AUTH_FAILED";
    public static final String ERR_NOT_IN_WORLD = "NOT_IN_WORLD";
    public static final String ERR_UNKNOWN_MAP = "UNKNOWN_MAP";
    public static final String ERR_BAD_MOVE = "BAD_MOVE";
    public static final String ERR_RATE_LIMITED = "RATE_LIMITED";
    public static final String ERR_NOT_SUPPORTED = "NOT_SUPPORTED";
    public static final String ERR_INTERNAL = "INTERNAL";
    // G3 battle loop (documented in java/server/README.md; protocol/README.md lists the first two)
    public static final String ERR_BATTLE_NOT_FOUND = "BATTLE_NOT_FOUND";
    public static final String ERR_BATTLE_ACTION_INVALID = "BATTLE_ACTION_INVALID";
    /** Server-side extension: a thrown ball missed; the battle stays open and the player may act again. */
    public static final String ERR_BATTLE_CAPTURE_MISSED = "BATTLE_CAPTURE_MISSED";
    /** Server-side extension: the battle engine (sidecar) is not running or failed the request. */
    public static final String ERR_BATTLE_UNAVAILABLE = "BATTLE_UNAVAILABLE";

    // ---- error code aliases from protocol/README.md (sent as payload.protocolCode) ----
    public static final String ALIAS_UNKNOWN_MESSAGE_TYPE = "UNKNOWN_MESSAGE_TYPE";
    public static final String ALIAS_MAP_NOT_FOUND = "MAP_NOT_FOUND";
    public static final String ALIAS_MOVE_REJECTED = "MOVE_REJECTED";

    /** Gson instance used for all wire messages (no HTML escaping so chat text stays readable). */
    public static final Gson GSON = new GsonBuilder().disableHtmlEscaping().create();

    private static final Pattern ID_PATTERN = Pattern.compile("^[cs]-[A-Za-z0-9_.-]+$");
    private static final Pattern INTEGER_LITERAL = Pattern.compile("-?(0|[1-9][0-9]*)");
    private static final Set<String> ENVELOPE_FIELDS = Set.of("v", "id", "type", "payload");
    private static final int MAX_TYPE_LENGTH = 64;
    private static final int MAX_ID_LENGTH = 64;

    /** A parsed and envelope-validated client message. */
    public record Incoming(String id, String type, JsonObject payload) {
    }

    /**
     * Parses and validates the envelope strictly (no lenient JSON, no trailing content, no extra
     * top-level fields). Payload fields are validated by the individual handlers.
     */
    public static Incoming parse(String text) throws ProtocolError {
        JsonElement rootEl;
        try {
            JsonReader reader = new JsonReader(new StringReader(text));
            reader.setStrictness(Strictness.STRICT);
            rootEl = JsonParser.parseReader(reader);
        } catch (JsonParseException e) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "invalid JSON: " + shorten(e.getMessage(), 200));
        } catch (StackOverflowError e) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "invalid JSON: nesting too deep");
        }
        if (rootEl == null || !rootEl.isJsonObject()) {
            throw new ProtocolError(ERR_INVALID_ENVELOPE, "message must be a JSON object");
        }
        JsonObject root = rootEl.getAsJsonObject();
        String rawId = refIdOf(root.get("id"));
        for (String key : root.keySet()) {
            if (!ENVELOPE_FIELDS.contains(key)) {
                throw new ProtocolError(ERR_INVALID_ENVELOPE, "unexpected envelope field: " + shorten(key, 40), null, rawId);
            }
        }
        for (String field : new String[]{"v", "id", "type", "payload"}) {
            if (!root.has(field)) {
                throw new ProtocolError(ERR_BAD_MESSAGE, "missing field: " + field, null, rawId);
            }
        }

        Long v = asLong(root.get("v"));
        if (v == null) {
            throw new ProtocolError(ERR_INVALID_ENVELOPE, "field v must be an integer", null, rawId);
        }
        if (v != VERSION) {
            throw new ProtocolError(ERR_PROTOCOL_VERSION, "unsupported protocol version: " + v, null, rawId);
        }

        JsonElement idEl = root.get("id");
        if (!isString(idEl)) {
            throw new ProtocolError(ERR_INVALID_ENVELOPE, "field id must be a string", null, rawId);
        }
        String id = idEl.getAsString();
        if (id.isEmpty() || id.length() > MAX_ID_LENGTH || !ID_PATTERN.matcher(id).matches()) {
            throw new ProtocolError(ERR_INVALID_ENVELOPE, "field id must match ^[cs]-[A-Za-z0-9_.-]+$ (1..64 chars)", null, rawId);
        }

        JsonElement typeEl = root.get("type");
        if (!isString(typeEl)) {
            throw new ProtocolError(ERR_INVALID_ENVELOPE, "field type must be a string", null, rawId);
        }
        String type = typeEl.getAsString();
        if (type.isEmpty() || type.length() > MAX_TYPE_LENGTH) {
            throw new ProtocolError(ERR_INVALID_ENVELOPE, "field type must be 1.." + MAX_TYPE_LENGTH + " characters", null, rawId);
        }

        JsonElement payloadEl = root.get("payload");
        if (payloadEl == null || !payloadEl.isJsonObject()) {
            throw new ProtocolError(ERR_INVALID_ENVELOPE, "field payload must be an object", null, rawId);
        }
        return new Incoming(id, type, payloadEl.getAsJsonObject());
    }

    // ---- payload field validation -------------------------------------------------------------

    public static String requiredString(JsonObject payload, String field, int minCodePoints, int maxCodePoints) throws ProtocolError {
        JsonElement el = payload.get(field);
        if (el == null || el.isJsonNull()) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "missing field: " + field);
        }
        if (!isString(el)) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "field " + field + " must be a string");
        }
        String s = el.getAsString();
        int cp = codePointLength(s);
        if (cp < minCodePoints || cp > maxCodePoints) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "field " + field + " length must be " + minCodePoints + ".." + maxCodePoints + " characters");
        }
        return s;
    }

    public static JsonObject requiredObject(JsonObject payload, String field) throws ProtocolError {
        JsonElement el = payload.get(field);
        if (el == null || el.isJsonNull()) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "missing field: " + field);
        }
        if (!el.isJsonObject()) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "field " + field + " must be an object");
        }
        return el.getAsJsonObject();
    }

    public static Long requiredLong(JsonObject payload, String field) throws ProtocolError {
        JsonElement el = payload.get(field);
        if (el == null || el.isJsonNull()) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "missing field: " + field);
        }
        Long value = asLong(el);
        if (value == null) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "field " + field + " must be an integer");
        }
        return value;
    }

    /**
     * Requires a JSON number. Returns the parsed double, which may be infinite when the literal
     * overflows (for example {@code 1e400}); callers decide whether that is a BAD_MOVE or BAD_MESSAGE.
     */
    public static double requiredNumber(JsonObject payload, String field) throws ProtocolError {
        JsonElement el = payload.get(field);
        if (el == null || el.isJsonNull()) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "missing field: " + field);
        }
        if (!el.isJsonPrimitive() || !el.getAsJsonPrimitive().isNumber()) {
            throw new ProtocolError(ERR_BAD_MESSAGE, "field " + field + " must be a number");
        }
        return el.getAsDouble();
    }

    // ---- small utilities ----------------------------------------------------------------------

    public static boolean isString(JsonElement el) {
        return el != null && el.isJsonPrimitive() && el.getAsJsonPrimitive().isString();
    }

    /** Strict integer literal (JSON Schema "integer"): no fraction, no exponent, no leading zeros. */
    public static Long asLong(JsonElement el) {
        if (el == null || !el.isJsonPrimitive()) {
            return null;
        }
        JsonPrimitive p = el.getAsJsonPrimitive();
        if (!p.isNumber()) {
            return null;
        }
        String raw = p.getAsString();
        if (!INTEGER_LITERAL.matcher(raw).matches()) {
            return null;
        }
        try {
            return Long.parseLong(raw);
        } catch (NumberFormatException e) {
            return null;
        }
    }

    public static int codePointLength(String s) {
        return s.codePointCount(0, s.length());
    }

    public static String truncateCodePoints(String s, int maxCodePoints) {
        int cp = codePointLength(s);
        if (cp <= maxCodePoints) {
            return s;
        }
        return s.substring(0, s.offsetByCodePoints(0, maxCodePoints));
    }

    public static String shorten(String s, int maxChars) {
        if (s == null) {
            return "";
        }
        return s.length() <= maxChars ? s : s.substring(0, maxChars) + "...";
    }

    /** Envelope id of a message when it is a usable refId (string, 1..64 chars), else null. */
    private static String refIdOf(JsonElement el) {
        if (!isString(el)) {
            return null;
        }
        String s = el.getAsString();
        return s.length() >= 1 && s.length() <= 64 ? s : null;
    }
}
