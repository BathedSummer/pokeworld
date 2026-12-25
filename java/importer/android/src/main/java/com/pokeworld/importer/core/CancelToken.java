package com.pokeworld.importer.core;

import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Cooperative cancellation flag. One token is created per copy operation; the
 * copy loop polls it between 64 KiB chunks and aborts with
 * {@link ImportCore#E_CANCELLED}.
 */
public final class CancelToken {
    private final AtomicBoolean cancelled = new AtomicBoolean(false);

    /** Requests cancellation. Safe to call from any thread (including a progress callback). */
    public void cancel() {
        cancelled.set(true);
    }

    public boolean isCancelled() {
        return cancelled.get();
    }

    /** @throws ImportException with code {@link ImportCore#E_CANCELLED} when cancellation was requested. */
    public void throwIfCancelled() {
        if (cancelled.get()) {
            throw new ImportException(ImportCore.E_CANCELLED, "导入已取消");
        }
    }
}
