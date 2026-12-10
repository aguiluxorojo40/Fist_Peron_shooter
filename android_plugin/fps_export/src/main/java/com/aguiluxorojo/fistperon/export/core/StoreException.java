package com.aguiluxorojo.fistperon.export.core;

/** Error explícito del almacén; {@code code} es estable y lo consume la capa GDScript. */
public final class StoreException extends Exception {
    private static final long serialVersionUID = 1L;
    public static final String NO_SPACE = "no_space";
    public static final String PERMISSION = "permission";
    public static final String IO = "io";
    public static final String STORE = "store";
    public static final String UNSUPPORTED = "unsupported_api";

    public final String code;

    public StoreException(String code, String message, Throwable cause) {
        super(message, cause);
        this.code = code;
    }

    public StoreException(String code, String message) {
        this(code, message, null);
    }

    /** Clasifica una excepción de E/S: ENOSPC => no_space, el resto => io. */
    public static String classifyIo(Throwable t) {
        for (Throwable c = t; c != null; c = c.getCause()) {
            String m = c.getMessage();
            if (m != null) {
                String l = m.toLowerCase(java.util.Locale.ROOT);
                if (l.contains("enospc") || l.contains("no space left") || l.contains("quota")) {
                    return NO_SPACE;
                }
            }
            if (c instanceof SecurityException) {
                return PERMISSION;
            }
        }
        return IO;
    }
}
