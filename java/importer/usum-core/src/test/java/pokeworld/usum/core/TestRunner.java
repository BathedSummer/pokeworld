package pokeworld.usum.core;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/** 极简自研断言 runner（不依赖 JUnit）。每个 test 捕获 Throwable 记为 FAIL 并继续。 */
public final class TestRunner {

    @FunctionalInterface
    public interface Body {
        void run() throws Exception;
    }

    private int passed;
    private int failed;
    private final List<String> failures = new ArrayList<>();

    public void test(String name, Body body) {
        try {
            body.run();
            passed++;
            System.out.println("  PASS  " + name);
        } catch (Throwable t) {
            failed++;
            String msg = t.getClass().getSimpleName() + ": " + t.getMessage();
            failures.add(name + " — " + msg);
            System.out.println("  FAIL  " + name + " — " + msg);
        }
    }

    public int passed() {
        return passed;
    }

    public int failed() {
        return failed;
    }

    public List<String> failures() {
        return failures;
    }

    public void printSummary() {
        System.out.println();
        if (!failures.isEmpty()) {
            System.out.println("失败详情:");
            for (String f : failures) {
                System.out.println("  - " + f);
            }
        }
        System.out.println("测试汇总: 通过 " + passed + "，失败 " + failed);
    }

    // ------------------------------------------------------------ assertions

    public static void assertTrue(boolean cond, String msg) {
        if (!cond) {
            throw new AssertionError(msg);
        }
    }

    public static void assertFalse(boolean cond, String msg) {
        if (cond) {
            throw new AssertionError(msg);
        }
    }

    public static void assertEquals(long expected, long actual, String msg) {
        if (expected != actual) {
            throw new AssertionError(msg + "：期望 " + expected + "，实际 " + actual);
        }
    }

    public static void assertEquals(String expected, String actual, String msg) {
        if (expected == null ? actual != null : !expected.equals(actual)) {
            throw new AssertionError(msg + "：期望 \"" + expected + "\"，实际 \"" + actual + "\"");
        }
    }

    /** 引用/包装类型相等（Integer、Long、Double、List、Map、null 等）。 */
    public static void assertEquals(Object expected, Object actual, String msg) {
        if (expected == null ? actual != null : !expected.equals(actual)) {
            throw new AssertionError(msg + "：期望 " + expected + "，实际 " + actual);
        }
    }

    public static void assertArrayEquals(byte[] expected, byte[] actual, String msg) {
        if (!Arrays.equals(expected, actual)) {
            throw new AssertionError(msg + "：数组不等（期望长度 " + expected.length + "，实际长度 " + actual.length
                    + "，期望前 16 字节 " + hexPrefix(expected) + "，实际前 16 字节 " + hexPrefix(actual) + "）");
        }
    }

    public static <T extends Throwable> T assertThrows(Class<T> type, Body body, String what) {
        try {
            body.run();
        } catch (Throwable t) {
            if (type.isInstance(t)) {
                return type.cast(t);
            }
            throw new AssertionError(what + "：期望抛出 " + type.getSimpleName() + "，实际抛出 "
                    + t.getClass().getSimpleName() + ": " + t.getMessage());
        }
        throw new AssertionError(what + "：期望抛出 " + type.getSimpleName() + "，但未抛出");
    }

    public static void assertContains(String haystack, String needle, String msg) {
        if (haystack == null || !haystack.contains(needle)) {
            throw new AssertionError(msg + "：文本中未找到 \"" + needle + "\"；实际：" + haystack);
        }
    }

    private static String hexPrefix(byte[] b) {
        int n = Math.min(16, b.length);
        return Bytes.hex(b, 0, n);
    }
}
