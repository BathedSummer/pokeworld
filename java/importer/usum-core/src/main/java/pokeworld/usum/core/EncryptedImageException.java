package pokeworld.usum.core;

/**
 * CCI 的 NCCH 未置位 NoCrypto（镜像仍处于加密状态）。
 * 本导入器不实现解密与密钥派生，遇到此情况直接失败并给出说明。
 */
public final class EncryptedImageException extends UsumException {
    private static final long serialVersionUID = 1L;

    public EncryptedImageException(String message) {
        super(message);
    }
}
