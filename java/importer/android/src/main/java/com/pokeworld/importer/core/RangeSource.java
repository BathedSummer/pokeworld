package com.pokeworld.importer.core;

import java.io.Closeable;
import java.io.IOException;

/**
 * Random-access, read-only byte source. This is the shape the SAF layer
 * exposes to the import core when a CCI is opened through a file descriptor
 * and never copied into app storage.
 *
 * <p>The method contract deliberately mirrors the G1 PC importer's
 * {@code ByteSource} ({@code size()} + {@code readFully(position, dst, offset, length)})
 * so a future bridge can adapt either side without touching the CCI reader.
 */
public interface RangeSource extends Closeable {

    /** Total size in bytes, or {@code -1} when the provider could not report a size. */
    long size();

    /**
     * Reads exactly {@code length} bytes starting at {@code position} into
     * {@code dst[offset .. offset + length)}.
     *
     * @throws ImportException with code {@link ImportCore#E_RANGE} when the requested
     *         range falls outside {@code [0, size()]}, or {@link ImportCore#E_IO} /
     *         {@link ImportCore#E_NO_SOURCE} on read failure or after close.
     */
    void readFully(long position, byte[] dst, int offset, int length);

    @Override
    void close() throws IOException;
}
