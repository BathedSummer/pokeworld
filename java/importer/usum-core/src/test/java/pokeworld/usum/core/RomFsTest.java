package pokeworld.usum.core;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

import static pokeworld.usum.core.TestRunner.assertArrayEquals;
import static pokeworld.usum.core.TestRunner.assertContains;
import static pokeworld.usum.core.TestRunner.assertEquals;
import static pokeworld.usum.core.TestRunner.assertThrows;
import static pokeworld.usum.core.TestRunner.assertTrue;

/** RomFS 目录/文件元数据索引解析（合成字节）。 */
final class RomFsTest {
    private RomFsTest() {
    }

    static final class Fixture {
        RomFsBuilder rb = new RomFsBuilder();
        byte[] romfs;
        RomFsBuilder.File fileA;
        RomFsBuilder.File fileRoot;
        RomFsBuilder.Dir dirArchive;
        List<String> expectedPaths = new ArrayList<>();

        Fixture() {
            fileRoot = rb.root.addFile("example.txt", "hello world".getBytes(StandardCharsets.US_ASCII));
            RomFsBuilder.File binary = rb.root.addFile("readme.bin", TestSupport.bytes(0, 1, 2, 3, 0x7F, 0x80, 0xFE, 0xFF));
            RomFsBuilder.Dir a = rb.root.addDir("a");
            RomFsBuilder.Dir a0 = a.addDir("0");
            RomFsBuilder.Dir a08 = a0.addDir("8");
            RomFsBuilder.Dir a086 = a08.addDir("6");
            fileA = a086.addFile("main", "main-content".getBytes(StandardCharsets.US_ASCII));
            RomFsBuilder.Dir a1 = a.addDir("1");
            a1.addFile("sub binary.dat", TestSupport.repeat((byte) 0x5A, 300));
            dirArchive = rb.root.addDir("archive");
            dirArchive.addFile("empty.garc", new byte[0]);
            dirArchive.addFile("a.garc", "GARC".getBytes(StandardCharsets.US_ASCII));
            // 空目录
            rb.root.addDir("emptydir");
            expectedPaths.add("a/0/8/6/main");
            expectedPaths.add("a/1/sub binary.dat");
            expectedPaths.add("archive/a.garc");
            expectedPaths.add("archive/empty.garc");
            expectedPaths.add("example.txt");
            expectedPaths.add("readme.bin");
            romfs = rb.build();
        }
    }

    static void run(TestRunner r) {
        System.out.println("[RomFsTest]");

        r.test("合成 RomFS：文件数 / 排序后的路径 / 无目录条目混入", () -> {
            Fixture f = new Fixture();
            RomFs romfs = RomFs.parse(new ArrayByteSource(f.romfs), 0, f.romfs.length);
            assertEquals(6, romfs.fileCount(), "文件数");
            assertEquals(f.expectedPaths, new ArrayList<>(romfs.files().keySet()), "路径集合（按字符串排序）");
            assertEquals(6, romfs.files().size(), "files() 条目数");
        });

        r.test("合成 RomFS：文件内容读取（read 与 copyTo）", () -> {
            Fixture f = new Fixture();
            RomFs romfs = RomFs.parse(new ArrayByteSource(f.romfs), 0, f.romfs.length);
            assertEquals("hello world", new String(romfs.read(romfs.requireFile("example.txt")), StandardCharsets.US_ASCII), "example.txt");
            assertArrayEquals(TestSupport.bytes(0, 1, 2, 3, 0x7F, 0x80, 0xFE, 0xFF),
                    romfs.read(romfs.requireFile("readme.bin")), "readme.bin 二进制");
            assertArrayEquals("main-content".getBytes(StandardCharsets.US_ASCII),
                    romfs.read(romfs.requireFile("a/0/8/6/main")), "a/0/8/6/main");
            assertEquals(300, romfs.requireFile("a/1/sub binary.dat").size(), "大文件大小");
            assertEquals(0, romfs.requireFile("archive/empty.garc").size(), "空文件大小");
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            romfs.copyTo(romfs.requireFile("a/1/sub binary.dat"), bos);
            assertArrayEquals(TestSupport.repeat((byte) 0x5A, 300), bos.toByteArray(), "copyTo 分块读取");
        });

        r.test("合成 RomFS：数据基址与偏移（文件条目中的 offset 为相对文件数据区偏移）", () -> {
            Fixture f = new Fixture();
            RomFs romfs = RomFs.parse(new ArrayByteSource(f.romfs), 0, f.romfs.length);
            assertEquals(f.rb.level3Offset, romfs.level3Offset(), "Level 3 偏移");
            assertEquals(f.rb.level3Offset + f.rb.fileDataOffset, romfs.dataOffset(), "文件数据基址相对 RomFS 起点 = level3Offset + L3.fileDataOffset");
            assertEquals(f.rb.level3Offset + f.rb.fileDataOffset, romfs.fileDataBase(), "romfsOffset=0 时数据基址");
            assertEquals(0L, romfs.requireFile("example.txt").offset(), "首个文件 offset=0");
            RomFs.FileEntry e = romfs.requireFile("archive/a.garc");
            assertEquals(f.dirArchive.files.get(1).dataOffset, e.offset(), "archive/a.garc 的 offset 取自构建器布局");
            assertEquals(4L, e.size(), "archive/a.garc 的 size");
        });

        r.test("normalizePath：前导斜杠 / 反斜杠 / 重复斜杠 / 空段", () -> {
            assertEquals("a/0/8/6", RomFs.normalizePath("/a/0/8/6/"), "前后斜杠");
            assertEquals("a/0/8/6", RomFs.normalizePath("a\\0\\8\\6"), "反斜杠");
            assertEquals("a/0/8/6", RomFs.normalizePath("a//0///8/6"), "重复斜杠");
            assertEquals("", RomFs.normalizePath(""), "空串");
            assertEquals("", RomFs.normalizePath("/"), "仅斜杠");
        });

        r.test("requireFile 缺失 → EntryNotFoundException；file() 返回 null", () -> {
            Fixture f = new Fixture();
            RomFs romfs = RomFs.parse(new ArrayByteSource(f.romfs), 0, f.romfs.length);
            EntryNotFoundException e = assertThrows(EntryNotFoundException.class,
                    () -> romfs.requireFile("a/0/8/6"), "目录不是文件");
            assertContains(e.getMessage(), "a/0/8/6", "错误信息含路径");
            assertEquals(null, romfs.file("no/such/file"), "file() 缺失返回 null");
        });

        r.test("错误：IVFC 魔数错误 → FormatException（含 IVFC）", () -> {
            Fixture f = new Fixture();
            byte[] bad = f.romfs.clone();
            bad[0] = 'X';
            FormatException e = assertThrows(FormatException.class,
                    () -> RomFs.parse(new ArrayByteSource(bad), 0, bad.length), "IVFC 魔数");
            assertContains(e.getMessage(), "IVFC", "错误信息");
        });

        r.test("错误：IVFC 版本不是 0x10000", () -> {
            Fixture f = new Fixture();
            byte[] bad = f.romfs.clone();
            Bytes.putU32le(bad, 0x04, 0x20000);
            FormatException e = assertThrows(FormatException.class,
                    () -> RomFs.parse(new ArrayByteSource(bad), 0, bad.length), "IVFC 版本");
            assertContains(e.getMessage(), "版本", "错误信息");
        });

        r.test("错误：文件数据范围越界", () -> {
            Fixture f = new Fixture();
            byte[] bad = f.romfs.clone();
            int meta = f.rb.level3Offset + f.rb.fileMetaOffset;
            int rootEntry = f.rb.root.files.get(0).entryOffset;
            Bytes.putU64le(bad, meta + rootEntry + 0x10, 0x7FFFFFFFL);
            FormatException e = assertThrows(FormatException.class,
                    () -> RomFs.parse(new ArrayByteSource(bad), 0, bad.length), "文件范围越界");
            assertContains(e.getMessage(), "文件数据", "错误信息");
        });

        r.test("错误：目录出现环（root.firstChild 指向自身）", () -> {
            Fixture f = new Fixture();
            byte[] bad = f.romfs.clone();
            int rootEntry = f.rb.root.entryOffset;
            int dirMetaPos = f.rb.level3Offset + f.rb.dirMetaOffset;
            Bytes.putU32le(bad, dirMetaPos + rootEntry + 0x08, rootEntry); // firstChild = root
            FormatException e = assertThrows(FormatException.class,
                    () -> RomFs.parse(new ArrayByteSource(bad), 0, bad.length), "目录环");
            assertContains(e.getMessage(), "环", "错误信息");
        });

        r.test("错误：重复的路径（两个同名目录）", () -> {
            RomFsBuilder rb = new RomFsBuilder();
            rb.root.addDir("dup").addFile("x", "1".getBytes(StandardCharsets.US_ASCII));
            rb.root.addDir("dup").addFile("x", "2".getBytes(StandardCharsets.US_ASCII));
            byte[] romfs = rb.build();
            FormatException e = assertThrows(FormatException.class,
                    () -> RomFs.parse(new ArrayByteSource(romfs), 0, romfs.length), "重复路径");
            assertContains(e.getMessage(), "重复", "错误信息");
        });

        r.test("错误：文件名含路径分隔符", () -> {
            RomFsBuilder rb = new RomFsBuilder();
            rb.root.addFile("a/b", "1".getBytes(StandardCharsets.US_ASCII));
            byte[] romfs = rb.build();
            FormatException e = assertThrows(FormatException.class,
                    () -> RomFs.parse(new ArrayByteSource(romfs), 0, romfs.length), "非法文件名");
            assertContains(e.getMessage(), "文件名", "错误信息");
        });

        r.test("错误：RomFS 区域小于头", () -> {
            Fixture f = new Fixture();
            FormatException e = assertThrows(FormatException.class,
                    () -> RomFs.parse(new ArrayByteSource(f.romfs), 0, 0x40), "区域过小");
            assertContains(e.getMessage(), "RomFS", "错误信息");
        });

        r.test("romfsOffset 非零时解析", () -> {
            Fixture f = new Fixture();
            byte[] padded = new byte[0x2000 + f.romfs.length];
            System.arraycopy(f.romfs, 0, padded, 0x2000, f.romfs.length);
            RomFs romfs = RomFs.parse(new ArrayByteSource(padded), 0x2000, f.romfs.length);
            assertEquals(6, romfs.fileCount(), "文件数");
            assertTrue(romfs.fileDataBase() > 0x2000, "数据基址含 romfsOffset");
        });
    }
}
