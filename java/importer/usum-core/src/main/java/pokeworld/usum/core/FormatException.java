package pokeworld.usum.core;

/** 容器结构不符合预期（魔数错误、字段越界、表结构非法等）。 */
public final class FormatException extends UsumException {
    private static final long serialVersionUID = 1L;

    public FormatException(String message) {
        super(message);
    }

    public FormatException(String message, Throwable cause) {
        super(message, cause);
    }
}
