package pokeworld.android.usum;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.Uri;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

import java.io.FileNotFoundException;
import java.io.IOException;
import java.nio.file.Path;
import java.nio.file.Paths;

import pokeworld.usum.core.Json;

/**
 * Godot 4 Android 库插件（GodotPlugin v2）：USUM CCI 的 SAF 选择 + 流式导入 + 缓存清理。
 *
 * <p>GDScript 侧单例名 {@value #PLUGIN_NAME}（Engine.get_singleton("UsumImporter")），
 * 包装脚本见 {@code gdscript/android/usum_android_bridge.gd}。
 *
 * <p>线程模型：所有 {@code @UsedByGodot} 方法都在 Godot 主线程调用（或由 GDScript 轮询）；
 * 导入任务在名为 {@code usum-import} 的后台线程执行，主线程只读写受 {@code lock} 保护的小状态对象。
 * 打开的 SAF 文件描述符（ParcelFileDescriptor / FileInputStream / FileChannel）在任务结束时立即关闭。
 *
 * <p>本类依赖 Godot 的 {@code GodotPlugin}，只能在 AAR 构建期对照 godot-lib.aar 编译；
 * 本仓库用 {@code src/compileStub} 的桩做 javac 编译检查（桩不随包发布）。
 */
public class UsumImporterPlugin extends GodotPlugin {

    /** 插件名 = GDScript 侧 Engine.get_singleton 的名字。 */
    public static final String PLUGIN_NAME = "UsumImporter";

    /** SAF 选择请求码（仅需在本 Activity 内不与其他插件冲突）。 */
    public static final int REQUEST_CODE_PICK_CCI = 0x5A11;

    private final Object lock = new Object();
    private final State state = new State();

    /** 最近一次选择结果（takePersistableUriPermission 成功/失败都记录）；由 getPickedUri 读取并清空。 */
    private String pickedUri = "";

    private UsumImportJob currentJob;
    private Thread worker;

    public UsumImporterPlugin(Godot godot) {
        super(godot);
    }

    @Override
    public String getPluginName() {
        return PLUGIN_NAME;
    }

    // ------------------------------------------------------------------ SAF 选择

    /**
     * 拉起系统文件选择器（ACTION_OPEN_DOCUMENT）选择 CCI。
     *
     * @return "launching"（已拉起，结果通过 onMainActivityResult 回传，用 getPickedUri 轮询）；
     *         "error:no_activity"（Activity 尚不可用）；"error:no_picker"（设备没有文档选择器）。
     */
    @UsedByGodot
    public String pickCci() {
        Activity activity = getActivity();
        if (activity == null) {
            return "error:no_activity";
        }
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        // */* 让未知 MIME 的 .cci 也可见；EXTRA_MIME_TYPES 里再列一次 octet-stream 兼顾个别文档提供方
        intent.setType("*/*");
        intent.putExtra(Intent.EXTRA_MIME_TYPES, new String[] {"*/*", "application/octet-stream"});
        // 只要本地文件：云盘提供方给的是不可定位（pipe）流，FileChannel 定位读无法工作
        intent.putExtra(Intent.EXTRA_LOCAL_ONLY, true);
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
        try {
            activity.startActivityForResult(intent, REQUEST_CODE_PICK_CCI);
        } catch (ActivityNotFoundException e) {
            return "error:no_picker";
        }
        return "launching";
    }

    /**
     * Godot 4 的 GodotActivity 把 Activity 结果转发给插件。
     * 用户取消（resultCode != RESULT_OK）时静默忽略，pickedUri 保持为空。
     */
    @Override
    public void onMainActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode != REQUEST_CODE_PICK_CCI) {
            return;
        }
        if (resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
            return;
        }
        Uri uri = data.getData();
        Activity activity = getActivity();
        if (activity != null) {
            try {
                // best-effort：部分提供方不支持持久授权，当次会话的读授权仍有效
                activity.getContentResolver().takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
            } catch (SecurityException | IllegalArgumentException e) {
                // 忽略
            }
        }
        synchronized (lock) {
            pickedUri = uri.toString();
        }
    }

    /** 读取并清空最近一次选择到的 uri（没有时返回 ""）。GDScript 每次轮询都会消费它。 */
    @UsedByGodot
    public String getPickedUri() {
        synchronized (lock) {
            String u = pickedUri;
            pickedUri = "";
            return u;
        }
    }

    // ------------------------------------------------------------------ 导入任务

    /**
     * 启动后台导入任务。立即返回；进度/结果通过 getImportState() 轮询。
     * 已有任务在跑时本次调用被忽略（状态仍为 running）。
     *
     * @param uriString   content:// uri（来自 getPickedUri）
     * @param userDataDir 用户数据根目录（OS.get_user_data_dir()）；写入 {@code <userDataDir>/usum/}
     * @param mapId       占位 meta 的目录名（空/非法字符会被清洗，空时用 imported_map）
     */
    @UsedByGodot
    public void startImport(String uriString, String userDataDir, String mapId) {
        final String uriText = uriString == null ? "" : uriString.trim();
        if (uriText.isEmpty()) {
            setFailed(UsumImportJob.FILE_NOT_FOUND, "未选择 CCI 文件（uri 为空）");
            return;
        }
        if (userDataDir == null || userDataDir.trim().isEmpty()) {
            setFailed(UsumImportJob.UNKNOWN, "userDataDir 为空");
            return;
        }
        final Activity activity = getActivity();
        if (activity == null) {
            setFailed(UsumImportJob.UNKNOWN, "Godot Activity 不可用");
            return;
        }
        final Uri uri;
        try {
            uri = Uri.parse(uriText);
        } catch (RuntimeException e) {
            setFailed(UsumImportJob.FILE_NOT_FOUND, "无法解析文件 uri：" + e.getMessage());
            return;
        }
        final String dirText = userDataDir.trim();
        final String mapText = mapId == null ? "" : mapId;
        final UsumImportJob job = new UsumImportJob();
        final Thread t = new Thread(() -> runImport(activity, job, uri, dirText, mapText), "usum-import");
        t.setDaemon(true);
        synchronized (lock) {
            if ("running".equals(state.state)) {
                // 已有任务在跑：不打断、不改状态
                return;
            }
            currentJob = job;
            worker = t;
            state.state = "running";
            state.processed = 0;
            state.total = 0;
            state.percent = 0.0;
            state.phase = "open";
            state.message = "准备导入";
            state.errCode = "";
        }
        t.start();
    }

    /** 请求取消当前任务：在下一个 1 MiB 块边界生效，任务以 state="cancelled"、errCode="CANCELLED" 结束。 */
    @UsedByGodot
    public void cancelImport() {
        UsumImportJob job;
        synchronized (lock) {
            job = currentJob;
            if (job != null && "running".equals(state.state)) {
                state.phase = "cancelling";
                state.message = "正在取消…";
            }
        }
        if (job != null) {
            job.cancel();
        }
    }

    /**
     * 当前导入状态 JSON：{@code {"state":"idle|running|done|failed|cancelled","processed":..,"total":..,
     * "percent":..,"phase":"..","message":"..","errCode":".."}}。
     */
    @UsedByGodot
    public String getImportState() {
        synchronized (lock) {
            Json.Writer w = Json.writer();
            w.beginObject();
            w.name("state").value(state.state);
            w.name("processed").value(state.processed);
            w.name("total").value(state.total);
            w.name("percent").value(state.percent);
            w.name("phase").value(state.phase);
            w.name("message").value(state.message);
            w.name("errCode").value(state.errCode);
            w.endObject();
            return w.finish();
        }
    }

    // ------------------------------------------------------------------ 缓存用量 / 清理

    /** {@code <userDataDir>/usum} 的用量 JSON：{"exists","path","files","bytes","maps"}（出错时带 "error"）。 */
    @UsedByGodot
    public String cacheUsage(String userDataDir) {
        try {
            if (userDataDir == null || userDataDir.trim().isEmpty()) {
                return errorUsage("userDataDir 为空");
            }
            return UsumImportJob.cacheUsageJson(Paths.get(userDataDir.trim()));
        } catch (RuntimeException e) {
            return errorUsage(String.valueOf(e.getMessage()));
        }
    }

    /**
     * 删除 {@code <userDataDir>/usum}（仅该子目录，不动 userDataDir 下其它文件）。
     * 导入任务运行中为空操作；结果由调用方再用 cacheUsage 复核（void 签名不返回成功与否）。
     */
    @UsedByGodot
    public void clearCache(String userDataDir) {
        try {
            if (userDataDir == null || userDataDir.trim().isEmpty()) {
                return;
            }
            synchronized (lock) {
                if ("running".equals(state.state)) {
                    return;
                }
            }
            Path dir = Paths.get(userDataDir.trim());
            UsumImportJob.clearCache(dir);
        } catch (RuntimeException e) {
            // 非法路径等：忽略（GDScript 侧用 cacheUsage 复核）
        }
    }

    // ------------------------------------------------------------------ 内部

    private void runImport(Activity activity, UsumImportJob job, Uri uri, String userDataDir, String mapId) {
        UsumImportJob.Result result;
        SafUriStreams.Handle handle = null;
        try {
            handle = SafUriStreams.open(activity.getContentResolver(), uri);
            final UsumImportJob.ProgressListener listener = (processed, total, phase) -> {
                synchronized (lock) {
                    state.processed = processed;
                    state.total = total;
                    state.phase = phase;
                    state.percent = percentOf(processed, total, "running");
                }
            };
            result = job.run(handle.channel(), uri.toString(), Paths.get(userDataDir), mapId, listener);
        } catch (FileNotFoundException e) {
            result = UsumImportJob.Result.failure(UsumImportJob.FILE_NOT_FOUND,
                    "无法打开所选文件：" + e.getMessage(), 0, 0);
        } catch (SecurityException e) {
            result = UsumImportJob.Result.failure(UsumImportJob.FILE_NOT_FOUND,
                    "没有读取该文件的权限，请重新选择：" + e.getMessage(), 0, 0);
        } catch (IllegalArgumentException e) {
            result = UsumImportJob.Result.failure(UsumImportJob.IO_ERROR, "参数无效：" + e.getMessage(), 0, 0);
        } catch (RuntimeException e) {
            result = UsumImportJob.Result.failure(UsumImportJob.UNKNOWN, "未知错误：" + e, 0, 0);
        } finally {
            if (handle != null) {
                try {
                    handle.close();
                } catch (IOException ignored) {
                    // 关闭失败无可补救
                }
            }
        }
        synchronized (lock) {
            state.processed = result.processed;
            state.total = result.total;
            state.phase = result.phase;
            if (result.ok) {
                state.state = "done";
                state.errCode = "";
                state.message = result.message;
                state.percent = 100.0;
            } else if (UsumImportJob.CANCELLED.equals(result.errCode)) {
                state.state = "cancelled";
                state.errCode = UsumImportJob.CANCELLED;
                state.message = result.message;
                state.percent = percentOf(result.processed, result.total, "cancelled");
            } else {
                state.state = "failed";
                state.errCode = result.errCode;
                state.message = result.message;
                state.percent = percentOf(result.processed, result.total, "failed");
            }
            currentJob = null;
            worker = null;
        }
    }

    private static double percentOf(long processed, long total, String stateName) {
        if ("done".equals(stateName)) {
            return 100.0;
        }
        if (total <= 0) {
            return 0.0;
        }
        double p = processed * 100.0 / (double) total;
        if (p < 0.0) {
            p = 0.0;
        }
        // 运行中封顶 99.0，避免盘点/落盘阶段提前显示 100%
        double cap = "running".equals(stateName) ? 99.0 : 100.0;
        if (p > cap) {
            p = cap;
        }
        return Math.round(p * 10.0) / 10.0;
    }

    private void setFailed(String errCode, String message) {
        synchronized (lock) {
            if ("running".equals(state.state)) {
                return;
            }
            state.state = "failed";
            state.errCode = errCode;
            state.message = message;
            state.phase = "";
            state.processed = 0;
            state.total = 0;
            state.percent = 0.0;
        }
    }

    private static String errorUsage(String message) {
        Json.Writer w = Json.writer();
        w.beginObject();
        w.name("exists").value(false);
        w.name("files").value(0L);
        w.name("bytes").value(0L);
        w.name("maps").value(0L);
        w.name("error").value(message == null ? "" : message);
        w.endObject();
        return w.finish();
    }

    /** 受 lock 保护的状态快照（主线程轮询 / 任务线程更新）。 */
    private static final class State {
        String state = "idle";
        long processed;
        long total;
        double percent;
        String phase = "";
        String message = "";
        String errCode = "";
    }
}
