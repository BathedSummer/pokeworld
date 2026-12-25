package pokeworld.usum.core;

/**
 * USUM CCI 导入器的基异常。所有失败路径都抛出本类（或其子类），
 * message 为面向用户的可读中文信息。
 */
public class UsumException extends RuntimeException {
    private static final long serialVersionUID = 1L;

    public UsumException(String message) {
        super(message);
    }

    public UsumException(String message, Throwable cause) {
        super(message, cause);
    }
}
