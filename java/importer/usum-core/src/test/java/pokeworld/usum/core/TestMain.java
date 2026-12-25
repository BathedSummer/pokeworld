package pokeworld.usum.core;

import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;

/** 单测入口：不依赖 JUnit。设置 POKEWORLD_USUM_CCI 时追加真实 CCI 集成测试。退出码 0=全通过，1=有失败。 */
public final class TestMain {
    private TestMain() {
    }

    public static void main(String[] args) {
        // 固定以 UTF-8 写出，避免 Windows 控制台代码页导致中文用例名乱码（build.ps1 以 UTF-8 解码）。
        System.setOut(new PrintStream(new FileOutputStream(FileDescriptor.out), true, StandardCharsets.UTF_8));
        TestRunner r = new TestRunner();
        System.out.println("== PokeWorld USUM 导入器核心 单元测试（合成字节） ==");
        Lz11Test.run(r);
        NcsdNcchTest.run(r);
        RomFsTest.run(r);
        GarcTest.run(r);
        ErrorsTest.run(r);
        SyntheticCciTest.run(r);
        System.out.println();
        System.out.println("== 真实 CCI 集成测试（POKEWORLD_USUM_CCI） ==");
        CciIntegrationTest.run(r);
        r.printSummary();
        if (r.failed() > 0) {
            System.exit(1);
        }
    }
}
