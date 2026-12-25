package com.pokeworld.importer.core;

/**
 * Unchecked failure for the import pipeline. {@link #getCode()} carries a stable
 * machine-readable code that is forwarded to the Godot side as the first argument
 * of the {@code import_failed} signal.
 */
public final class ImportException extends RuntimeException {
    private static final long serialVersionUID = 1L;

    private final String code;

    public ImportException(String code, String message) {
        super(message);
        this.code = code == null ? ImportCore.E_IO : code;
    }

    public ImportException(String code, String message, Throwable cause) {
        super(message, cause);
        this.code = code == null ? ImportCore.E_IO : code;
    }

    public String getCode() {
        return code;
    }

    @Override
    public String toString() {
        return "ImportException[" + code + "]: " + getMessage();
    }
}
