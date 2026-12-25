package com.pokeworld.importer;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.UriPermission;
import android.net.Uri;

import com.pokeworld.importer.core.CancelToken;
import com.pokeworld.importer.core.ImportCore;
import com.pokeworld.importer.core.ImportException;
import com.pokeworld.importer.core.ProgressListener;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Collections;
import java.util.HashSet;
import java.util.Set;

/**
 * Godot Android plugin (prebuilt AAR registered through the v1/{@code .gdap}
 * plugin format, singleton name {@value #PLUGIN_NAME}) exposing the SAF CCI
 * source picker.
 *
 * <p>Default mode (plan line 94): the user picks a CCI through the system
 * document picker; the plugin holds a persisted URI permission and an open
 * {@code ParcelFileDescriptor}/{@code FileChannel} and exposes it as a
 * segmented, read-only source ({@link SafImportSession}). The CCI is not copied
 * into app storage; only generated extraction caches go to {@code user://usum/}.
 *
 * <p>Range reads from GDScript: {@link #readRange(long, int)} returns at most
 * {@link #MAX_RANGE_READ} bytes per call as a {@code byte[]}
 * (PackedByteArray); <code>getLastRangeError()</code> is empty on success and
 * carries the {@code [E_*]} code + message on failure (the call then returns
 * an empty array instead of throwing across JNI). {@code getSourceUri()} /
 * {@link #openUri(String)} reopen a document whose persisted read permission
 * the app still holds (for example after a process restart). For Java-side
 * consumers, {@link #getByteSource()} wraps the open session as the G1 core's
 * {@code pokeworld.usum.core.ByteSource}.
 *
 * <p>Fallback mode (opt-in, {@link #setCopySource(boolean)} + non-empty
 * destination directory): the picked document is streamed into an app-private
 * directory (validated against {@link AppPrivatePaths}) through a 64 KiB
 * buffer, with progress and cancellation. This exists only for devices or
 * providers whose fd cannot be range-read; it is not the default and conflicts
 * with the "do not copy the whole 3.4 GiB CCI" rule in the plan.
 *
 * <p>Signals (all emitted on Godot's render thread via {@code emitSignal}):
 * <ul>
 *   <li>{@code import_picked(String fileName, long size, boolean persisted)}</li>
 *   <li>{@code import_progress(long copiedBytes, long totalBytes)} — total is -1 if unknown</li>
 *   <li>{@code import_finished(String destinationPath, long copiedBytes)} — fallback copy only</li>
 *   <li>{@code import_failed(String code, String message)}</li>
 *   <li>{@code import_cancelled(String reason)} — "pick" or "copy"</li>
 *   <li>{@code import_state_changed(String state)}</li>
 * </ul>
 */
public final class PokeWorldSafImport extends GodotPlugin {

    public static final String PLUGIN_NAME = "PokeWorldSafImport";
    public static final String VERSION = "1.0.0";

    /** Request code for {@code startActivityForResult}. */
    public static final int REQUEST_CODE_OPEN_DOCUMENT = 0x5043;

    public static final String STATE_IDLE = "idle";
    public static final String STATE_PICKING = "picking";
    public static final String STATE_SOURCE_READY = "source_ready";
    public static final String STATE_COPYING = "copying";
    public static final String STATE_FINISHED = "finished";
    public static final String STATE_CANCELLED = "cancelled";
    public static final String STATE_FAILED = "failed";

    /**
     * MIME types offered to the picker. {@code application/octet-stream} is what
     * most providers report for {@code .cci}; a provider reporting something
     * else greys the file out — widen this list if that happens on a device.
     */
    private static final String[] CCI_MIME_TYPES = {
        "application/octet-stream",
        "application/x-nintendo-3ds-rom",
        "application/cci",
        "application/x-cci",
    };

    /** Largest byte count accepted by one {@link #readRange(long, int)} call (16 MiB). */
    public static final int MAX_RANGE_READ = 16 * 1024 * 1024;

    private final Object lock = new Object();

    /** Error of the last {@link #readRange(long, int)} call; empty on success. */
    private volatile String lastRangeError = "";
    private volatile String state = STATE_IDLE;
    private SafImportSession session;
    private Uri lastUri;
    private String displayName = "";
    private boolean lastPersisted = false;

    private String pendingDestinationDir = "";
    private boolean pendingCopy = false;

    private volatile boolean copySource = false;
    private volatile CancelToken copyCancel;
    private volatile Thread copyThread;

    public PokeWorldSafImport(Godot godot) {
        super(godot);
    }

    @Override
    public String getPluginName() {
        return PLUGIN_NAME;
    }

    @Override
    public Set<SignalInfo> getPluginSignals() {
        Set<SignalInfo> signals = new HashSet<>();
        signals.add(new SignalInfo("import_picked", String.class, Long.class, Boolean.class));
        signals.add(new SignalInfo("import_progress", Long.class, Long.class));
        signals.add(new SignalInfo("import_finished", String.class, Long.class));
        signals.add(new SignalInfo("import_failed", String.class, String.class));
        signals.add(new SignalInfo("import_cancelled", String.class));
        signals.add(new SignalInfo("import_state_changed", String.class));
        return Collections.unmodifiableSet(signals);
    }

    // ---- Godot-visible API ------------------------------------------------------------------

    @UsedByGodot
    public String getVersion() {
        return VERSION;
    }

    @UsedByGodot
    public String getState() {
        return state;
    }

    /**
     * Enables/disables the opt-in fallback that copies the picked document into
     * an app-private directory instead of keeping only an fd. Default: disabled.
     */
    @UsedByGodot
    public void setCopySource(boolean enabled) {
        copySource = enabled;
    }

    @UsedByGodot
    public boolean isCopySourceEnabled() {
        return copySource;
    }

    /**
     * Launches the system document picker for a single CCI.
     *
     * <p>Must be safe to call from Godot's thread: the Activity launch is
     * posted to the host (UI) thread. When the picker returns, the document is
     * opened as a range source and {@code import_picked} is emitted. If
     * {@code setCopySource(true)} was called and {@code destinationDir} is
     * non-empty, the optional fallback copy starts automatically after the pick
     * (destination must be inside an app-private directory).
     *
     * @param destinationDir absolute app-private directory for the optional
     *                       fallback copy; pass "" for the default fd-only mode
     */
    @UsedByGodot
    public void startPickCci(final String destinationDir) {
        final String dir = destinationDir == null ? "" : destinationDir.trim();
        synchronized (lock) {
            closeSessionLocked();
            pendingDestinationDir = dir;
            pendingCopy = copySource && !dir.isEmpty();
        }
        setState(STATE_PICKING);
        try {
            runOnHostThread(new Runnable() {
                @Override
                public void run() {
                    Activity activity = getActivity();
                    if (activity == null) {
                        fail(ImportCore.E_NO_ACTIVITY, "Godot Activity 尚未就绪，无法打开文件选择器");
                        return;
                    }
                    Intent intent = buildOpenIntent();
                    try {
                        activity.startActivityForResult(intent, REQUEST_CODE_OPEN_DOCUMENT);
                    } catch (ActivityNotFoundException e) {
                        fail(ImportCore.E_NO_PICKER, "未找到系统文件选择器: " + e.getMessage());
                    } catch (RuntimeException e) {
                        fail(ImportCore.E_NO_ACTIVITY, "无法启动文件选择器: " + e.getMessage());
                    }
                }
            });
        } catch (RuntimeException e) {
            fail(ImportCore.E_NO_ACTIVITY, "无法切到主线程: " + e.getMessage());
        }
    }

    /**
     * Requests cancellation of a running fallback copy. Safe to call at any
     * time; a no-op when no copy is running (clearing a picker is not possible
     * from here).
     */
    @UsedByGodot
    public void cancelImport() {
        CancelToken token;
        synchronized (lock) {
            token = copyCancel;
        }
        if (token != null) {
            token.cancel();
        }
    }

    /**
     * Closes the held fd/source. While a fallback copy is running this only
     * cancels the copy (the source stays open until the copy thread unwinds);
     * call again once {@code import_cancelled} arrives to release it.
     */
    @UsedByGodot
    public void closeSource() {
        Thread t;
        synchronized (lock) {
            t = copyThread;
        }
        if (t != null && t.isAlive()) {
            cancelImport();
            return;
        }
        synchronized (lock) {
            closeSessionLocked();
        }
    }

    @UsedByGodot
    public boolean isSourceOpen() {
        synchronized (lock) {
            return session != null && !session.isClosed();
        }
    }

    /** Provider display name of the picked document (empty when nothing is open). */
    @UsedByGodot
    public String getSourceName() {
        synchronized (lock) {
            return displayName;
        }
    }

    /** Size in bytes of the picked document, or -1 when unknown / no source. */
    @UsedByGodot
    public long getSourceSize() {
        synchronized (lock) {
            return session == null ? -1L : session.size();
        }
    }

    /** Whether the last picked URI permission was persisted (takePersistableUriPermission). */
    @UsedByGodot
    public boolean isUriPermissionPersisted() {
        synchronized (lock) {
            return lastPersisted;
        }
    }

    /**
     * Reads a byte range from the open SAF descriptor (positional read through
     * the held {@code FileChannel}), for segment-by-segment consumption from
     * GDScript. Returns a {@code byte[]} (PackedByteArray in Godot); on any
     * failure it returns an empty array instead of throwing across JNI — check
     * {@link #getLastRangeError()} (empty on success) to tell a failure from a
     * legitimate zero-length read.
     *
     * @param offset absolute byte offset, {@code >= 0}
     * @param length byte count, in {@code [0, MAX_RANGE_READ]}
     */
    @UsedByGodot
    public byte[] readRange(long offset, int length) {
        lastRangeError = "";
        if (length < 0 || length > MAX_RANGE_READ) {
            lastRangeError = "[" + ImportCore.E_RANGE + "] length 超出范围 (0.." + MAX_RANGE_READ + "): " + length;
            return new byte[0];
        }
        SafImportSession s;
        synchronized (lock) {
            s = session;
        }
        if (s == null || s.isClosed()) {
            lastRangeError = "[" + ImportCore.E_NO_SOURCE + "] 尚未打开 CCI 源，请先调用 startPickCci() 或 openUri()";
            return new byte[0];
        }
        byte[] buffer = new byte[length];
        try {
            s.readFully(offset, buffer, 0, length);
        } catch (ImportException e) {
            lastRangeError = "[" + e.getCode() + "] " + e.getMessage();
            return new byte[0];
        }
        return buffer;
    }

    /** Error {@code [E_*] message} of the last {@link #readRange(long, int)} call; empty on success. */
    @UsedByGodot
    public String getLastRangeError() {
        return lastRangeError;
    }

    /** The open source supports segmented reads (open and provider-reported size {@code >= 0}). */
    @UsedByGodot
    public boolean isSourceRangeReadable() {
        synchronized (lock) {
            return session != null && !session.isClosed() && session.size() >= 0;
        }
    }

    /** URI of the last picked/opened document ({@code content://...}), or "" when none. */
    @UsedByGodot
    public String getSourceUri() {
        synchronized (lock) {
            return lastUri == null ? "" : lastUri.toString();
        }
    }

    /**
     * Re-opens a previously picked document by URI, for example after a process
     * restart while the app still holds the persisted read permission. Emits
     * {@code import_picked} on success, or {@code import_failed} with
     * {@link ImportCore#E_PICK_INVALID} / {@link ImportCore#E_IO}. Runs
     * synchronously on the calling (Godot) thread.
     */
    @UsedByGodot
    public void openUri(String uriString) {
        String trimmed = uriString == null ? "" : uriString.trim();
        Uri uri;
        try {
            uri = Uri.parse(trimmed);
        } catch (RuntimeException e) {
            fail(ImportCore.E_PICK_INVALID, "非法的文档 URI: " + e.getMessage());
            return;
        }
        if (!"content".equals(uri.getScheme())) {
            fail(ImportCore.E_PICK_INVALID, "仅支持 content:// 文档 URI: " + trimmed);
            return;
        }
        SafImportSession newSession;
        try {
            newSession = SafImportSession.open(getContext(), uri);
        } catch (ImportException e) {
            fail(e.getCode(), e.getMessage());
            return;
        }
        boolean persisted = hasPersistedRead(uri);
        String name;
        synchronized (lock) {
            closeSessionLocked();
            session = newSession;
            lastUri = uri;
            displayName = newSession.displayName();
            lastPersisted = persisted;
            name = displayName;
        }
        setState(STATE_SOURCE_READY);
        emitSignal("import_picked", name, Long.valueOf(newSession.size()), Boolean.valueOf(persisted));
    }

    /**
     * Java-side access for the shared importer core: the open session as the G1
     * {@code pokeworld.usum.core.ByteSource}, or {@code null} when nothing is
     * open. This is the seam G2 uses to feed Ncsd / Ncch / RomFs / Garc straight
     * from the SAF descriptor.
     */
    public pokeworld.usum.core.ByteSource getByteSource() {
        synchronized (lock) {
            if (session == null || session.isClosed()) {
                return null;
            }
            return new SafByteSource(session);
        }
    }

    private boolean hasPersistedRead(Uri uri) {
        try {
            for (UriPermission permission : getContext().getContentResolver().getPersistedUriPermissions()) {
                if (uri.equals(permission.getUri()) && permission.isReadPermission()) {
                    return true;
                }
            }
        } catch (RuntimeException ignored) {
            // Resolver does not expose persisted permissions here: report false.
        }
        return false;
    }

    // ---- GodotPlugin lifecycle --------------------------------------------------------------

    @Override
    public void onMainActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode != REQUEST_CODE_OPEN_DOCUMENT) {
            return;
        }
        if (resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
            setState(STATE_CANCELLED);
            emitSignal("import_cancelled", "pick");
            return;
        }
        final Uri uri = data.getData();
        final boolean persisted = takePersistablePermission(uri);
        final Context context = getContext();
        final SafImportSession newSession;
        try {
            newSession = SafImportSession.open(context, uri);
        } catch (ImportException e) {
            fail(e.getCode(), e.getMessage());
            return;
        }
        final String name;
        final boolean wantCopy;
        final String dir;
        synchronized (lock) {
            closeSessionLocked();
            session = newSession;
            lastUri = uri;
            displayName = newSession.displayName();
            lastPersisted = persisted;
            name = displayName;
            wantCopy = pendingCopy;
            dir = pendingDestinationDir;
        }
        setState(STATE_SOURCE_READY);
        emitSignal("import_picked", name, Long.valueOf(newSession.size()), Boolean.valueOf(persisted));
        if (wantCopy && !dir.isEmpty()) {
            startCopy(uri, newSession, dir);
        }
    }

    @Override
    public void onMainDestroy() {
        cancelImport();
        Thread t;
        synchronized (lock) {
            t = copyThread;
        }
        if (t != null && t != Thread.currentThread()) {
            try {
                t.join(2000L);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }
        synchronized (lock) {
            copyThread = null;
            copyCancel = null;
            closeSessionLocked();
        }
        state = STATE_IDLE;
    }

    // ---- picker helpers ---------------------------------------------------------------------

    private static Intent buildOpenIntent() {
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        intent.putExtra(Intent.EXTRA_MIME_TYPES, CCI_MIME_TYPES);
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION
                | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
        return intent;
    }

    /**
     * Requests a persisted, read-only URI permission. Not all providers grant
     * persistable permissions; a failure is reported through the
     * {@code persisted} flag of {@code import_picked} rather than treated as a
     * pick failure (the current process can still read the fd).
     */
    private boolean takePersistablePermission(Uri uri) {
        // The picker normally grants the read flag (requested in buildOpenIntent);
        // request read-only persisted access and let the provider accept or refuse.
        try {
            getContext().getContentResolver().takePersistableUriPermission(uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION);
            return true;
        } catch (RuntimeException e) {
            return false;
        }
    }

    // ---- optional fallback copy -------------------------------------------------------------

    private void startCopy(final Uri uri, final SafImportSession source, final String destinationDir) {
        final CancelToken token = new CancelToken();
        final Context context = getContext();
        synchronized (lock) {
            copyCancel = token;
        }
        setState(STATE_COPYING);
        Thread t = new Thread(new Runnable() {
            @Override
            public void run() {
                doCopy(context, uri, source, destinationDir, token);
            }
        }, "pokeworld-saf-copy");
        t.setDaemon(true);
        synchronized (lock) {
            copyThread = t;
        }
        t.start();
    }

    private void doCopy(final Context context, final Uri uri, final SafImportSession source,
            final String destinationDir, final CancelToken token) {
        try {
            if (token.isCancelled()) {
                throw new ImportException(ImportCore.E_CANCELLED, "导入已取消");
            }
            final Path destDir = Paths.get(destinationDir).toAbsolutePath().normalize();
            final String safeName = ImportCore.sanitizeCciFileName(source.displayName());
            final Path target = resolveAppPrivateDestination(context, destDir, safeName);
            final ProgressListener listener = new ProgressListener() {
                @Override
                public void onProgress(long copiedBytes, long totalBytes) {
                    emitSignal("import_progress", Long.valueOf(copiedBytes), Long.valueOf(totalBytes));
                }
            };
            final long copied;
            if (source.size() >= 0) {
                // Preferred: copy through the already-open fd via positional reads.
                copied = ImportCore.copyFromSource(source, target, false, token, listener);
            } else {
                // Unknown size: stream from the provider; still chunked and cancellable.
                try (InputStream in = context.getContentResolver().openInputStream(uri)) {
                    if (in == null) {
                        throw new ImportException(ImportCore.E_IO, "openInputStream 返回 null");
                    }
                    copied = ImportCore.copyToFile(in, target, -1L, false, token, listener);
                }
            }
            setState(STATE_FINISHED);
            emitSignal("import_finished", target.toString(), Long.valueOf(copied));
        } catch (ImportException e) {
            if (ImportCore.E_CANCELLED.equals(e.getCode())) {
                setState(STATE_CANCELLED);
                emitSignal("import_cancelled", "copy");
            } else {
                fail(e.getCode(), e.getMessage());
            }
        } catch (IOException e) {
            fail(ImportCore.E_IO, "复制失败: " + e.getMessage());
        } catch (RuntimeException e) {
            fail(ImportCore.E_IO, "复制异常: " + e);
        }
    }

    /**
     * Resolves the destination against the app-private roots. Tries each root
     * in turn; the first root that validates wins. Anything outside all roots
     * fails with {@link ImportCore#E_DEST_OUTSIDE_APP}.
     */
    private static Path resolveAppPrivateDestination(Context context, Path destDir, String safeName) {
        ImportException last = null;
        for (File root : AppPrivatePaths.roots(context)) {
            try {
                return ImportCore.resolveDestination(root.toPath(), destDir, safeName, false);
            } catch (ImportException e) {
                if (ImportCore.E_DEST_OUTSIDE_APP.equals(e.getCode())) {
                    last = e;
                    continue;
                }
                throw e;
            }
        }
        if (last != null) {
            throw last;
        }
        throw new ImportException(ImportCore.E_DEST_OUTSIDE_APP,
                "目标目录不在应用私有目录内: " + destDir);
    }

    // ---- state helpers ----------------------------------------------------------------------

    private void setState(String newState) {
        boolean changed;
        synchronized (lock) {
            changed = !newState.equals(state);
            state = newState;
        }
        if (changed) {
            emitSignal("import_state_changed", newState);
        }
    }

    private void fail(String code, String message) {
        setState(STATE_FAILED);
        emitSignal("import_failed",
                code == null ? ImportCore.E_IO : code,
                message == null ? "" : message);
    }

    private void closeSessionLocked() {
        if (session != null) {
            try {
                session.close();
            } catch (IOException ignored) {
                // The descriptor is being released either way.
            }
            session = null;
        }
        displayName = "";
    }
}
