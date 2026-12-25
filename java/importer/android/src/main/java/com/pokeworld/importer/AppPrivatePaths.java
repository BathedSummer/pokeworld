package com.pokeworld.importer;

import android.content.Context;

import java.io.File;
import java.util.ArrayList;
import java.util.List;

/**
 * The only roots the optional fallback copy may write into. On Android, Godot's
 * {@code user://} lives under the app's private files directory
 * ({@code getFilesDir()} or {@code getExternalFilesDir(null)}, depending on the
 * Godot version); both are listed here, together with the app cache
 * directories, because {@code ProjectSettings.globalize_path("user://...")}
 * resolves to one of them.
 *
 * <p>Roots are resolved with {@code toRealPath()} in
 * {@link com.pokeworld.importer.core.ImportCore#resolveDestination} so a
 * symlink inside a root cannot redirect a write outside the app sandbox.
 */
final class AppPrivatePaths {

    private AppPrivatePaths() {
    }

    static List<File> roots(Context context) {
        List<File> roots = new ArrayList<>();
        add(roots, context.getFilesDir());
        add(roots, context.getNoBackupFilesDir());
        add(roots, context.getCacheDir());
        add(roots, context.getExternalFilesDir(null));
        add(roots, context.getExternalCacheDir());
        return roots;
    }

    private static void add(List<File> roots, File dir) {
        if (dir != null) {
            roots.add(dir);
        }
    }
}
