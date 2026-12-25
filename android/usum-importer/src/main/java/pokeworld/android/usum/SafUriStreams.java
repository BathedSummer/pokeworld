package pokeworld.android.usum;

import android.content.ContentResolver;
import android.net.Uri;
import android.os.ParcelFileDescriptor;

import java.io.Closeable;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.nio.channels.FileChannel;

/**
 * SAF（Storage Access Framework）content:// uri 到可定位 {@link FileChannel} 的最小桥接（Android 依赖）。
 *
 * <p>用 {@link ParcelFileDescriptor.AutoCloseInputStream} 包装 openFileDescriptor 返回的 pfd：
 * 关闭流即同时关闭 FileChannel 与 ParcelFileDescriptor（避免对同一 fd 二次 close）。
 * 只适用于可定位的本地文件（ACTION_OPEN_DOCUMENT + EXTRA_LOCAL_ONLY）；云盘/管道流在
 * FileChannel 定位读时会抛 IOException，由调用方映射为 IO_ERROR。
 */
public final class SafUriStreams {

    private SafUriStreams() {
    }

    /** 持有 FileInputStream + FileChannel；close 即关闭流（连带 pfd）。 */
    public static final class Handle implements Closeable {
        private final FileInputStream input;
        private final FileChannel channel;

        private Handle(FileInputStream input, FileChannel channel) {
            this.input = input;
            this.channel = channel;
        }

        public FileChannel channel() {
            return channel;
        }

        @Override
        public void close() throws IOException {
            input.close();
        }
    }

    /**
     * 以只读方式打开 uri 对应的文件描述符并暴露 FileChannel。
     *
     * @throws FileNotFoundException uri 不存在 / 无权限 / 提供方无法打开
     */
    public static Handle open(ContentResolver resolver, Uri uri) throws FileNotFoundException {
        if (resolver == null) {
            throw new FileNotFoundException("ContentResolver 为空");
        }
        if (uri == null) {
            throw new FileNotFoundException("uri 为空");
        }
        ParcelFileDescriptor pfd = resolver.openFileDescriptor(uri, "r");
        if (pfd == null) {
            throw new FileNotFoundException("openFileDescriptor 返回 null：" + uri);
        }
        FileInputStream in = new ParcelFileDescriptor.AutoCloseInputStream(pfd);
        try {
            FileChannel ch = in.getChannel();
            if (ch == null) {
                throw new IOException("FileInputStream 没有可用的 FileChannel");
            }
            return new Handle(in, ch);
        } catch (RuntimeException | IOException e) {
            try {
                in.close();
            } catch (IOException ignored) {
                // 清理失败忽略，抛出原始错误
            }
            if (e instanceof FileNotFoundException) {
                throw (FileNotFoundException) e;
            }
            FileNotFoundException fnf = new FileNotFoundException("无法取得 FileChannel：" + e.getMessage());
            fnf.initCause(e);
            throw fnf;
        }
    }
}
