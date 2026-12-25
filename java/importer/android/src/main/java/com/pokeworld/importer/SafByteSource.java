package com.pokeworld.importer;

import com.pokeworld.importer.core.ImportException;
import com.pokeworld.importer.core.RangeSource;

import pokeworld.usum.core.ByteSource;
import pokeworld.usum.core.UsumException;

/**
 * Adapter exposing a {@link RangeSource} (the SAF document descriptor held by
 * {@link SafImportSession}) through the G1 importer's {@link ByteSource}
 * contract, so the shared USUM core ({@code pokeworld.usum.core}: Ncsd, Ncch,
 * RomFs, Garc, ...) can parse a CCI straight from the picked SAF descriptor
 * without the file ever being copied into app storage.
 *
 * <p>This class lives in the Android plugin only to keep the G1 module
 * untouched. The G1 parsed entry points currently available are
 * {@code Ncsd.parse(ByteSource)}, {@code Ncch.parse(ByteSource, long, long)},
 * {@code RomFs.parse(ByteSource, long, long)} and
 * {@code Garc.open(ByteSource, long, long)}; {@code UsumCci.open(Path)} still
 * takes a filesystem path, so an Android-side "open CCI from ByteSource" entry
 * (G2 follow-up in {@code usum-core}) is what wires the whole importer to this
 * adapter.
 *
 * <p>Error mapping: range errors surface as {@link UsumException} with the
 * original {@code [E_*]} code preserved in the message and the
 * {@link ImportException} as the cause, matching the core's convention that
 * every read failure is a {@code UsumException}.
 */
public final class SafByteSource implements ByteSource {

    private final RangeSource source;

    public SafByteSource(RangeSource source) {
        if (source == null) {
            throw new UsumException("SAF 字节源为空");
        }
        this.source = source;
    }

    @Override
    public long size() {
        return source.size();
    }

    @Override
    public void readFully(long position, byte[] dst, int offset, int length) {
        try {
            source.readFully(position, dst, offset, length);
        } catch (ImportException e) {
            throw new UsumException("SAF 分段读取失败 [" + e.getCode() + "]: " + e.getMessage(), e);
        }
    }
}
