package pokeworld.usum.core;

/** LZ11 压缩流非法、被截断或回溯位移越界。 */
public final class Lz11Exception extends UsumException {
    private static final long serialVersionUID = 1L;

    public Lz11Exception(String message) {
        super(message);
    }

    public Lz11Exception(String message, Throwable cause) {
        super(message, cause);
    }
}
