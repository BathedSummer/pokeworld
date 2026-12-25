package pokeworld.usum.core;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 极简 JSON 解析器（只用于读回 manifest.json）。
 * 结果类型：Map&lt;String,Object&gt;（保持顺序）、List&lt;Object&gt;、String、Long、Double、Boolean、null。
 */
public final class JsonParser {
    private final String s;
    private int pos;

    private JsonParser(String s) {
        this.s = s;
    }

    /** 解析 JSON 文本；格式错误抛 {@link FormatException}。 */
    public static Object parse(String text) {
        if (text == null) {
            throw new FormatException("JSON 文本为 null");
        }
        JsonParser p = new JsonParser(text);
        p.skipWs();
        Object v = p.value();
        p.skipWs();
        if (p.pos != p.s.length()) {
            throw p.error("JSON 末尾有多余内容");
        }
        return v;
    }

    private FormatException error(String msg) {
        return new FormatException("JSON 解析失败（位置 " + pos + "）：" + msg + "；附近文本：\""
                + s.substring(Math.max(0, pos - 10), Math.min(s.length(), pos + 16)) + "\"");
    }

    private void skipWs() {
        while (pos < s.length()) {
            char c = s.charAt(pos);
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
                pos++;
            } else {
                break;
            }
        }
    }

    private char peek() {
        if (pos >= s.length()) {
            throw error("意外到达末尾");
        }
        return s.charAt(pos);
    }

    private void expect(char c) {
        if (pos >= s.length() || s.charAt(pos) != c) {
            throw error("期望 '" + c + "'");
        }
        pos++;
    }

    private Object value() {
        skipWs();
        char c = peek();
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
                throw error("非法字符 '" + c + "'");
        }
    }

    private void literal(String lit) {
        if (!s.startsWith(lit, pos)) {
            throw error("期望 " + lit);
        }
        pos += lit.length();
    }

    private Map<String, Object> object() {
        expect('{');
        Map<String, Object> map = new LinkedHashMap<>();
        skipWs();
        if (peek() == '}') {
            pos++;
            return map;
        }
        while (true) {
            skipWs();
            if (peek() != '"') {
                throw error("对象的键必须是字符串");
            }
            String key = string();
            skipWs();
            expect(':');
            Object v = value();
            map.put(key, v);
            skipWs();
            char c = peek();
            if (c == ',') {
                pos++;
                continue;
            }
            if (c == '}') {
                pos++;
                return map;
            }
            throw error("对象中期望 ',' 或 '}'");
        }
    }

    private List<Object> array() {
        expect('[');
        List<Object> list = new ArrayList<>();
        skipWs();
        if (peek() == ']') {
            pos++;
            return list;
        }
        while (true) {
            list.add(value());
            skipWs();
            char c = peek();
            if (c == ',') {
                pos++;
                continue;
            }
            if (c == ']') {
                pos++;
                return list;
            }
            throw error("数组中期望 ',' 或 ']'");
        }
    }

    private String string() {
        expect('"');
        StringBuilder b = new StringBuilder();
        while (true) {
            if (pos >= s.length()) {
                throw error("字符串未闭合");
            }
            char c = s.charAt(pos++);
            if (c == '"') {
                return b.toString();
            }
            if (c == '\\') {
                if (pos >= s.length()) {
                    throw error("转义序列不完整");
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
                    case 'u':
                        if (pos + 4 > s.length()) {
                            throw error("\\u 转义不完整");
                        }
                        String hex = s.substring(pos, pos + 4);
                        try {
                            b.append((char) Integer.parseInt(hex, 16));
                        } catch (NumberFormatException nfe) {
                            throw error("\\u 转义非法：" + hex);
                        }
                        pos += 4;
                        break;
                    default:
                        throw error("未知转义 \\" + e);
                }
            } else {
                b.append(c);
            }
        }
    }

    private Object number() {
        int start = pos;
        if (pos < s.length() && s.charAt(pos) == '-') {
            pos++;
        }
        while (pos < s.length() && Character.isDigit(s.charAt(pos))) {
            pos++;
        }
        boolean isFloat = false;
        if (pos < s.length() && s.charAt(pos) == '.') {
            isFloat = true;
            pos++;
            while (pos < s.length() && Character.isDigit(s.charAt(pos))) {
                pos++;
            }
        }
        if (pos < s.length() && (s.charAt(pos) == 'e' || s.charAt(pos) == 'E')) {
            isFloat = true;
            pos++;
            if (pos < s.length() && (s.charAt(pos) == '+' || s.charAt(pos) == '-')) {
                pos++;
            }
            while (pos < s.length() && Character.isDigit(s.charAt(pos))) {
                pos++;
            }
        }
        String num = s.substring(start, pos);
        try {
            if (isFloat) {
                return Double.parseDouble(num);
            }
            return Long.parseLong(num);
        } catch (NumberFormatException e) {
            throw error("数字非法：" + num);
        }
    }
}
