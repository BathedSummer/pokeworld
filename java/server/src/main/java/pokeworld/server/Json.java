package pokeworld.server;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 极简 JSON 解析/序列化（仅 JDK）。
 * 解析结果类型：LinkedHashMap&lt;String,Object&gt;（保持键顺序）、ArrayList&lt;Object&gt;、String、Long/Double、Boolean、null。
 * 解析严格：拒绝尾随内容、前导零、未转义控制字符、非法转义、超过 32 层嵌套。
 */
public final class Json {
    private Json() {
    }

    /** JSON 文本格式错误。 */
    public static final class ParseException extends RuntimeException {
        private static final long serialVersionUID = 1L;

        public ParseException(String message) {
            super(message);
        }
    }

    private static final int MAX_DEPTH = 32;

    /** 解析 JSON 文本；格式错误抛 {@link ParseException}。 */
    public static Object parse(String text) {
        if (text == null) {
            throw new ParseException("JSON text is null");
        }
        Parser p = new Parser(text);
        p.skipWs();
        Object v = p.value();
        p.skipWs();
        if (p.pos != text.length()) {
            throw p.error("trailing characters after JSON value");
        }
        return v;
    }

    /** 序列化为紧凑 JSON（UTF-8 安全：控制字符、代理项均转义为 \\uXXXX）。 */
    public static String stringify(Object value) {
        StringBuilder sb = new StringBuilder(128);
        writeValue(sb, value);
        return sb.toString();
    }

    /** 便捷构造保持键顺序的对象：obj("a", 1, "b", "x")。 */
    public static Map<String, Object> obj(Object... kv) {
        if (kv.length % 2 != 0) {
            throw new IllegalArgumentException("obj() needs key/value pairs");
        }
        LinkedHashMap<String, Object> m = new LinkedHashMap<>();
        for (int i = 0; i < kv.length; i += 2) {
            m.put((String) kv[i], kv[i + 1]);
        }
        return m;
    }

    public static List<Object> arr(Object... items) {
        List<Object> l = new ArrayList<>(items.length);
        for (Object o : items) {
            l.add(o);
        }
        return l;
    }

    public static String quote(String s) {
        StringBuilder sb = new StringBuilder(s.length() + 2);
        writeQuoted(sb, s);
        return sb.toString();
    }

    private static void writeValue(StringBuilder sb, Object v) {
        if (v == null) {
            sb.append("null");
        } else if (v instanceof String s) {
            writeQuoted(sb, s);
        } else if (v instanceof Boolean b) {
            sb.append(b ? "true" : "false");
        } else if (v instanceof Long || v instanceof Integer || v instanceof Short || v instanceof Byte) {
            sb.append(v.toString());
        } else if (v instanceof Double d) {
            if (!Double.isFinite(d)) {
                throw new IllegalArgumentException("cannot serialize non-finite double");
            }
            sb.append(d.toString());
        } else if (v instanceof Float f) {
            if (!Float.isFinite(f)) {
                throw new IllegalArgumentException("cannot serialize non-finite float");
            }
            sb.append(f.toString());
        } else if (v instanceof Map<?, ?> m) {
            sb.append('{');
            boolean first = true;
            for (Map.Entry<?, ?> e : m.entrySet()) {
                if (!first) {
                    sb.append(',');
                }
                first = false;
                writeQuoted(sb, String.valueOf(e.getKey()));
                sb.append(':');
                writeValue(sb, e.getValue());
            }
            sb.append('}');
        } else if (v instanceof Iterable<?> it) {
            sb.append('[');
            boolean first = true;
            for (Object o : it) {
                if (!first) {
                    sb.append(',');
                }
                first = false;
                writeValue(sb, o);
            }
            sb.append(']');
        } else {
            throw new IllegalArgumentException("unsupported JSON value type: " + v.getClass().getName());
        }
    }

    private static void writeQuoted(StringBuilder b, String s) {
        b.append('"');
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"':
                    b.append("\\\"");
                    break;
                case '\\':
                    b.append("\\\\");
                    break;
                case '\n':
                    b.append("\\n");
                    break;
                case '\r':
                    b.append("\\r");
                    break;
                case '\t':
                    b.append("\\t");
                    break;
                case '\b':
                    b.append("\\b");
                    break;
                case '\f':
                    b.append("\\f");
                    break;
                default:
                    if (c < 0x20 || Character.isSurrogate(c)) {
                        b.append(String.format("\\u%04x", (int) c));
                    } else {
                        b.append(c);
                    }
            }
        }
        b.append('"');
    }

    private static final class Parser {
        private final String s;
        private int pos;
        private int depth;

        Parser(String s) {
            this.s = s;
        }

        ParseException error(String msg) {
            return new ParseException("JSON parse error at position " + pos + ": " + msg);
        }

        void skipWs() {
            while (pos < s.length()) {
                char c = s.charAt(pos);
                if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
                    pos++;
                } else {
                    break;
                }
            }
        }

        private boolean peekIs(char c) {
            return pos < s.length() && s.charAt(pos) == c;
        }

        private void expect(char c) {
            if (pos >= s.length() || s.charAt(pos) != c) {
                throw error("expected '" + c + "'");
            }
            pos++;
        }

        Object value() {
            skipWs();
            if (pos >= s.length()) {
                throw error("unexpected end of input");
            }
            char c = s.charAt(pos);
            switch (c) {
                case '{':
                    return object();
                case '[':
                    return array();
                case '"':
                    return string();
                case 't':
                    literal("true");
                    return Boolean.TRUE;
                case 'f':
                    literal("false");
                    return Boolean.FALSE;
                case 'n':
                    literal("null");
                    return null;
                default:
                    if (c == '-' || (c >= '0' && c <= '9')) {
                        return number();
                    }
                    throw error("unexpected character '" + c + "'");
            }
        }

        private void literal(String lit) {
            if (!s.startsWith(lit, pos)) {
                throw error("expected " + lit);
            }
            pos += lit.length();
        }

        private Map<String, Object> object() {
            expect('{');
            if (++depth > MAX_DEPTH) {
                throw error("nesting too deep");
            }
            LinkedHashMap<String, Object> m = new LinkedHashMap<>();
            skipWs();
            if (peekIs('}')) {
                pos++;
                depth--;
                return m;
            }
            while (true) {
                skipWs();
                if (!peekIs('"')) {
                    throw error("object key must be a string");
                }
                String key = string();
                skipWs();
                expect(':');
                Object v = value();
                m.put(key, v);
                skipWs();
                if (peekIs(',')) {
                    pos++;
                    continue;
                }
                if (peekIs('}')) {
                    pos++;
                    depth--;
                    return m;
                }
                throw error("expected ',' or '}' in object");
            }
        }

        private List<Object> array() {
            expect('[');
            if (++depth > MAX_DEPTH) {
                throw error("nesting too deep");
            }
            List<Object> list = new ArrayList<>();
            skipWs();
            if (peekIs(']')) {
                pos++;
                depth--;
                return list;
            }
            while (true) {
                list.add(value());
                skipWs();
                if (peekIs(',')) {
                    pos++;
                    continue;
                }
                if (peekIs(']')) {
                    pos++;
                    depth--;
                    return list;
                }
                throw error("expected ',' or ']' in array");
            }
        }

        private String string() {
            expect('"');
            StringBuilder b = new StringBuilder();
            while (true) {
                if (pos >= s.length()) {
                    throw error("unterminated string");
                }
                char c = s.charAt(pos++);
                if (c == '"') {
                    return b.toString();
                }
                if (c < 0x20) {
                    throw error("unescaped control character in string");
                }
                if (c != '\\') {
                    b.append(c);
                    continue;
                }
                if (pos >= s.length()) {
                    throw error("dangling escape");
                }
                char e = s.charAt(pos++);
                switch (e) {
                    case '"':
                        b.append('"');
                        break;
                    case '\\':
                        b.append('\\');
                        break;
                    case '/':
                        b.append('/');
                        break;
                    case 'b':
                        b.append('\b');
                        break;
                    case 'f':
                        b.append('\f');
                        break;
                    case 'n':
                        b.append('\n');
                        break;
                    case 'r':
                        b.append('\r');
                        break;
                    case 't':
                        b.append('\t');
                        break;
                    case 'u': {
                        if (pos + 4 > s.length()) {
                            throw error("incomplete \\u escape");
                        }
                        int cp = 0;
                        for (int i = 0; i < 4; i++) {
                            char h = s.charAt(pos + i);
                            int d;
                            if (h >= '0' && h <= '9') {
                                d = h - '0';
                            } else if (h >= 'a' && h <= 'f') {
                                d = h - 'a' + 10;
                            } else if (h >= 'A' && h <= 'F') {
                                d = h - 'A' + 10;
                            } else {
                                throw error("invalid \\u escape");
                            }
                            cp = (cp << 4) | d;
                        }
                        pos += 4;
                        b.append((char) cp);
                        break;
                    }
                    default:
                        throw error("unknown escape \\" + e);
                }
            }
        }

        private Object number() {
            int start = pos;
            if (peekIs('-')) {
                pos++;
            }
            if (pos >= s.length()) {
                throw error("bad number");
            }
            char c = s.charAt(pos);
            if (c == '0') {
                pos++;
                if (pos < s.length() && isDigit(s.charAt(pos))) {
                    throw error("leading zero in number");
                }
            } else if (c >= '1' && c <= '9') {
                while (pos < s.length() && isDigit(s.charAt(pos))) {
                    pos++;
                }
            } else {
                throw error("bad number");
            }
            boolean isFloat = false;
            if (pos < s.length() && s.charAt(pos) == '.') {
                isFloat = true;
                pos++;
                int d = pos;
                while (pos < s.length() && isDigit(s.charAt(pos))) {
                    pos++;
                }
                if (pos == d) {
                    throw error("bad number fraction");
                }
            }
            if (pos < s.length() && (s.charAt(pos) == 'e' || s.charAt(pos) == 'E')) {
                isFloat = true;
                pos++;
                if (pos < s.length() && (s.charAt(pos) == '+' || s.charAt(pos) == '-')) {
                    pos++;
                }
                int d = pos;
                while (pos < s.length() && isDigit(s.charAt(pos))) {
                    pos++;
                }
                if (pos == d) {
                    throw error("bad number exponent");
                }
            }
            String num = s.substring(start, pos);
            if (!isFloat) {
                try {
                    return Long.valueOf(Long.parseLong(num));
                } catch (NumberFormatException ignored) {
                    // 超出 long 范围：退化为 double（后续按非有限/越界校验拒绝）
                }
            }
            return Double.valueOf(Double.parseDouble(num));
        }

        private static boolean isDigit(char c) {
            return c >= '0' && c <= '9';
        }
    }
}
