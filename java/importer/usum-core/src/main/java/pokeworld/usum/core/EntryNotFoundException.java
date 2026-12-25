package pokeworld.usum.core;

/** 请求的 RomFS 路径或 GARC 条目不存在。 */
public final class EntryNotFoundException extends UsumException {
    private static final long serialVersionUID = 1L;

    public EntryNotFoundException(String message) {
        super(message);
    }
}
