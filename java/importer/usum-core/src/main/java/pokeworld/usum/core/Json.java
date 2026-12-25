package pokeworld.usum.core;

import java.util.ArrayDeque;
import java.util.Deque;

/** 极简 JSON 输出器（2 空格缩进、UTF-8 原文不转义非 ASCII）。 */
public final class Json {
    private Json() {
    }

    /** 转义 JSON 字符串（含双引号）。 */
    public static String quote(String s) {
        StringBuilder b = new StringBuilder(s.length() + 2);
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
                    if (c < 0x20) {
                        b.append(String.format("\\u%04x", (int) c));
                    } else {
                        b.append(c);
                    }
            }
        }
        b.append('"');
        return b.toString();
    }

    /** 流式写 JSON 的构建器。用法：beginObject().name("a").value(1).endObject()。 */
    public static final class Writer {
        private final StringBuilder out = new StringBuilder();
        private final Deque<Boolean> firstStack = new ArrayDeque<>();
        private int depth = 0;
        private boolean afterName = false;

        private Writer beforeValue() {
            if (afterName) {
                afterName = false;
                return this;
            }
            if (!firstStack.isEmpty()) {
                boolean first = firstStack.pop();
                if (!first) {
                    out.append(',');
                }
                firstStack.push(false);
                newline();
            }
            if (firstStack.isEmpty() && depth == 0 && out.length() == 0) {
                // 根值前不加换行（newline 已在上面处理；空栈时 newline 不缩进）
            }
            return this;
        }

        private void newline() {
            out.append('\n');
            for (int i = 0; i < depth; i++) {
                out.append("  ");
            }
        }

        public Writer beginObject() {
            beforeValue();
            out.append('{');
            firstStack.push(true);
            depth++;
            return this;
        }

        public Writer endObject() {
            depth--;
            boolean empty = firstStack.pop();
            if (!empty) {
                newline();
            }
            out.append('}');
            return this;
        }

        public Writer beginArray() {
            beforeValue();
            out.append('[');
            firstStack.push(true);
            depth++;
            return this;
        }

        public Writer endArray() {
            depth--;
            boolean empty = firstStack.pop();
            if (!empty) {
                newline();
            }
            out.append(']');
            return this;
        }

        public Writer name(String name) {
            beforeValue();
            out.append(quote(name)).append(": ");
            afterName = true;
            return this;
        }

        public Writer value(String v) {
            beforeValue();
            if (v == null) {
                out.append("null");
            } else {
                out.append(quote(v));
            }
            return this;
        }

        public Writer value(long v) {
            beforeValue();
            out.append(v);
            return this;
        }

        public Writer value(boolean v) {
            beforeValue();
            out.append(v);
            return this;
        }

        public Writer value(Number v) {
            beforeValue();
            if (v == null) {
                out.append("null");
            } else {
                out.append(v);
            }
            return this;
        }

        public Writer nullValue() {
            beforeValue();
            out.append("null");
            return this;
        }

        public String finish() {
            return out.toString() + "\n";
        }
    }

    public static Writer writer() {
        return new Writer();
    }
}
