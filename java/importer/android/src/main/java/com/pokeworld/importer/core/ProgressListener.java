package com.pokeworld.importer.core;

/**
 * Progress callback for a copy operation.
 *
 * <p>{@code copiedBytes} is the number of bytes written so far. {@code totalBytes}
 * is the declared source size, or {@code -1} when the size is unknown (callers
 * should then show an indeterminate progress indicator).
 */
public interface ProgressListener {
    void onProgress(long copiedBytes, long totalBytes);
}
