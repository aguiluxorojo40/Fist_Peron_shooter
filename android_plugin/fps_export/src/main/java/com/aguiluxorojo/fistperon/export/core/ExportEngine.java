package com.aguiluxorojo.fistperon.export.core;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Algoritmo de publicación en Download/. Pura JVM: se prueba con un almacén falso y en dispositivo
 * con MediaStore. Reglas:
 *  - nunca se devuelve ok sin releer el archivo publicado y comparar SHA-256 y tamaño;
 *  - la fila solo deja de ser pendiente si la actualización afectó exactamente una fila;
 *  - cualquier fallo borra la fila pendiente propia (sin huérfanos);
 *  - un índice existente nunca se borra antes de escribir su reemplazo.
 */
public final class ExportEngine {
    public static final String ERR_INVALID = "invalid_argument";
    public static final String ERR_SOURCE = "source_unreadable";
    public static final String ERR_SOURCE_CHANGED = "source_changed";
    public static final String ERR_COLLISION = "collision";
    public static final String ERR_STALE = "stale_pending_stuck";
    public static final String ERR_VERIFY = "verify_failed";
    public static final String ERR_PUBLISH = "publish_failed";
    public static final String ERR_CANCELLED = "cancelled";
    public static final String ERR_NOT_FOUND = "not_found";
    public static final String ERR_PENDING = "pending";
    public static final String ERR_WRITE = "write_failed";
    public static final int MAX_TEXT_BYTES = 8 * 1024 * 1024;
    private static final int BUF = 64 * 1024;

    private final PublicStore store;
    private final SourceOpener opener;
    private final AtomicBoolean cancel;

    public ExportEngine(PublicStore store, SourceOpener opener, AtomicBoolean cancel) {
        this.store = store;
        this.opener = opener;
        this.cancel = cancel;
    }

    // ---- resultados ----------------------------------------------------------------------

    public static Map<String, Object> fail(String error, String detail) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("ok", false);
        m.put("error", error);
        m.put("detail", detail == null ? "" : detail);
        return m;
    }

    private static Map<String, Object> failStore(StoreException e) {
        return fail(e.code, e.getMessage());
    }

    private static Map<String, Object> ok() {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("ok", true);
        return m;
    }

    // ---- validación ----------------------------------------------------------------------

    static String validateDir(String d) {
        if (d == null) {
            return null;
        }
        String s = d.replace('\\', '/');
        while (s.startsWith("/")) {
            s = s.substring(1);
        }
        while (s.endsWith("/")) {
            s = s.substring(0, s.length() - 1);
        }
        if (s.isEmpty()) {
            return null;
        }
        for (String part : s.split("/", -1)) {
            if (part.isEmpty() || part.equals(".") || part.equals("..") || hasControl(part)) {
                return null;
            }
        }
        return s;
    }

    static boolean validName(String n) {
        return n != null && !n.isEmpty() && !n.equals(".") && !n.equals("..")
                && n.indexOf('/') < 0 && n.indexOf('\\') < 0 && !hasControl(n) && n.length() <= 200;
    }

    private static boolean hasControl(String s) {
        for (int i = 0; i < s.length(); i++) {
            if (s.charAt(i) < 0x20) {
                return true;
            }
        }
        return false;
    }

    // ---- hash ----------------------------------------------------------------------------

    private static final class Digest {
        final String hex;
        final long size;

        Digest(String hex, long size) {
            this.hex = hex;
            this.size = size;
        }
    }

    private static MessageDigest sha256() {
        try {
            return MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }

    static String hex(byte[] b) {
        char[] h = "0123456789abcdef".toCharArray();
        char[] out = new char[b.length * 2];
        for (int i = 0; i < b.length; i++) {
            out[i * 2] = h[(b[i] >> 4) & 0xF];
            out[i * 2 + 1] = h[b[i] & 0xF];
        }
        return new String(out);
    }

    private Digest digest(InputStream in) throws IOException {
        MessageDigest md = sha256();
        byte[] buf = new byte[BUF];
        long total = 0;
        int n;
        try {
            while ((n = in.read(buf)) > 0) {
                md.update(buf, 0, n);
                total += n;
                if (cancel.get()) {
                    throw new CancelledIo();
                }
            }
        } finally {
            closeQuietly(in);
        }
        return new Digest(hex(md.digest()), total);
    }

    private static final class CancelledIo extends IOException {
        private static final long serialVersionUID = 1L;

        CancelledIo() {
            super("cancelled");
        }
    }

    private static void closeQuietly(InputStream in) {
        try {
            in.close();
        } catch (IOException ignored) {
            // solo lectura: un fallo al cerrar no invalida el resultado
        }
    }

    // ---- API -----------------------------------------------------------------------------

    /** Hash de un origen (ruta privada o content://). */
    public Map<String, Object> hashSource(String ref) {
        if (ref == null || ref.isEmpty()) {
            return fail(ERR_INVALID, "source");
        }
        try {
            Digest d = digest(opener.open(ref));
            Map<String, Object> r = ok();
            r.put("sha256", d.hex);
            r.put("size", d.size);
            return r;
        } catch (CancelledIo e) {
            return fail(ERR_CANCELLED, "");
        } catch (IOException | RuntimeException e) {
            return fail(ERR_SOURCE, String.valueOf(e.getMessage()));
        }
    }

    /** Publica un archivo. Idempotente: si ya hay una copia publicada idéntica devuelve ok. */
    public Map<String, Object> publishFile(String sourceRef, String relDir, String name, String mime,
            String expectedSha) {
        final String dir = validateDir(relDir);
        if (dir == null || !validName(name) || sourceRef == null || sourceRef.isEmpty()) {
            return fail(ERR_INVALID, "relDir/name/source");
        }
        final Digest src;
        try {
            src = digest(opener.open(sourceRef));
        } catch (CancelledIo e) {
            return fail(ERR_CANCELLED, "");
        } catch (IOException | RuntimeException e) {
            return fail(ERR_SOURCE, String.valueOf(e.getMessage()));
        }
        if (expectedSha != null && !expectedSha.isEmpty()
                && !expectedSha.toLowerCase(Locale.ROOT).equals(src.hex)) {
            Map<String, Object> r = fail(ERR_SOURCE_CHANGED, "sha256 del origen != esperado");
            r.put("sha256", src.hex);
            return r;
        }
        return publish(dir, name, mime, src, new Opener() {
            @Override
            public InputStream open() throws IOException {
                return opener.open(sourceRef);
            }
        });
    }

    /** Escribe texto (índice público). Reemplazo en el sitio: nunca se borra antes de escribir. */
    public Map<String, Object> writeText(String relDir, String name, String text) {
        final String dir = validateDir(relDir);
        if (dir == null || !validName(name) || text == null) {
            return fail(ERR_INVALID, "relDir/name/text");
        }
        final byte[] bytes = text.getBytes(StandardCharsets.UTF_8);
        final Digest d;
        try {
            d = digest(new ByteArrayInputStream(bytes));
        } catch (IOException e) {
            return fail(ERR_WRITE, String.valueOf(e.getMessage()));
        }
        List<PublicItem> rows;
        try {
            rows = store.findAll(dir, name);
        } catch (StoreException e) {
            return failStore(e);
        }
        PublicItem live = null;
        for (PublicItem it : rows) {
            if (it.pending) {
                deleteQuietly(it);
            } else if (live == null) {
                live = it;
            }
        }
        if (live == null) {
            return publish(dir, name, "application/json", d, new Opener() {
                @Override
                public InputStream open() {
                    return new ByteArrayInputStream(bytes);
                }
            });
        }
        // Reemplazo en el sitio con relectura; un reintento antes de rendirse.
        String last = "";
        for (int attempt = 0; attempt < 2; attempt++) {
            try {
                if (sameContent(live, d)) {
                    Map<String, Object> r = ok();
                    r.put("sha256", d.hex);
                    r.put("size", d.size);
                    r.put("name", name);
                    r.put("rel_dir", dir);
                    r.put("unchanged", attempt == 0);
                    return r;
                }
                try (OutputStream out = store.openOutput(live, true)) {
                    out.write(bytes);
                    out.flush();
                }
            } catch (StoreException e) {
                last = e.code + ": " + e.getMessage();
                continue;
            } catch (IOException e) {
                last = StoreException.classifyIo(e) + ": " + e.getMessage();
                continue;
            }
            try {
                if (sameContent(live, d)) {
                    Map<String, Object> r = ok();
                    r.put("sha256", d.hex);
                    r.put("size", d.size);
                    r.put("name", name);
                    r.put("rel_dir", dir);
                    r.put("replaced", true);
                    return r;
                }
                last = "relectura distinta";
            } catch (StoreException e) {
                last = e.code + ": " + e.getMessage();
            }
        }
        return fail(ERR_WRITE, last);
    }

    private boolean sameContent(PublicItem it, Digest want) throws StoreException {
        try {
            Digest got = digest(store.openInput(it));
            return got.hex.equals(want.hex) && got.size == want.size;
        } catch (IOException e) {
            throw new StoreException(StoreException.classifyIo(e), String.valueOf(e.getMessage()), e);
        }
    }

    public Map<String, Object> readPublicSha(String relDir, String name) {
        final String dir = validateDir(relDir);
        if (dir == null || !validName(name)) {
            return fail(ERR_INVALID, "relDir/name");
        }
        try {
            PublicItem live = null;
            boolean pending = false;
            for (PublicItem it : store.findAll(dir, name)) {
                if (it.pending) {
                    pending = true;
                } else if (live == null) {
                    live = it;
                }
            }
            if (live == null) {
                return fail(pending ? ERR_PENDING : ERR_NOT_FOUND, name);
            }
            Digest d = digest(store.openInput(live));
            Map<String, Object> r = ok();
            r.put("sha256", d.hex);
            r.put("size", d.size);
            r.put("name", name);
            return r;
        } catch (StoreException e) {
            return failStore(e);
        } catch (CancelledIo e) {
            return fail(ERR_CANCELLED, "");
        } catch (IOException e) {
            return fail(StoreException.classifyIo(e), String.valueOf(e.getMessage()));
        }
    }

    public Map<String, Object> readPublicText(String relDir, String name) {
        final String dir = validateDir(relDir);
        if (dir == null || !validName(name)) {
            return fail(ERR_INVALID, "relDir/name");
        }
        try {
            PublicItem live = null;
            for (PublicItem it : store.findAll(dir, name)) {
                if (!it.pending) {
                    live = it;
                    break;
                }
            }
            if (live == null) {
                return fail(ERR_NOT_FOUND, name);
            }
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            try (InputStream in = store.openInput(live)) {
                byte[] buf = new byte[BUF];
                int n;
                while ((n = in.read(buf)) > 0) {
                    bo.write(buf, 0, n);
                    if (bo.size() > MAX_TEXT_BYTES) {
                        return fail(ERR_INVALID, "texto demasiado grande");
                    }
                }
            }
            Map<String, Object> r = ok();
            r.put("text", new String(bo.toByteArray(), StandardCharsets.UTF_8));
            r.put("size", bo.size());
            return r;
        } catch (StoreException e) {
            return failStore(e);
        } catch (IOException e) {
            return fail(StoreException.classifyIo(e), String.valueOf(e.getMessage()));
        }
    }

    public Map<String, Object> listPublic(String relDir) {
        final String dir = validateDir(relDir);
        if (dir == null) {
            return fail(ERR_INVALID, "relDir");
        }
        try {
            List<Object> files = new ArrayList<>();
            for (PublicItem it : store.list(dir)) {
                Map<String, Object> f = new LinkedHashMap<>();
                f.put("name", it.name);
                f.put("size", it.size);
                f.put("pending", it.pending);
                files.add(f);
            }
            Map<String, Object> r = ok();
            r.put("files", files);
            return r;
        } catch (StoreException e) {
            return failStore(e);
        }
    }

    /** Borra las filas pendientes propias bajo relDirPrefix (restos de intentos incompletos). */
    public Map<String, Object> cleanupPending(String relDirPrefix) {
        final String dir = validateDir(relDirPrefix);
        if (dir == null) {
            return fail(ERR_INVALID, "relDir");
        }
        try {
            int removed = 0;
            int failed = 0;
            List<Object> names = new ArrayList<>();
            for (PublicItem it : store.listPrefix(dir)) {
                if (!it.pending) {
                    continue;
                }
                if (deleteQuietly(it)) {
                    removed++;
                    names.add(it.relDir + "/" + it.name);
                } else {
                    failed++;
                }
            }
            Map<String, Object> r = ok();
            r.put("removed", removed);
            r.put("failed", failed);
            r.put("names", names);
            return r;
        } catch (StoreException e) {
            return failStore(e);
        }
    }

    public Map<String, Object> deletePublic(String relDir, String name) {
        final String dir = validateDir(relDir);
        if (dir == null || !validName(name)) {
            return fail(ERR_INVALID, "relDir/name");
        }
        try {
            int removed = 0;
            for (PublicItem it : store.findAll(dir, name)) {
                if (store.delete(it)) {
                    removed++;
                }
            }
            if (removed == 0) {
                return fail(ERR_NOT_FOUND, name);
            }
            Map<String, Object> r = ok();
            r.put("removed", removed);
            return r;
        } catch (StoreException e) {
            return failStore(e);
        }
    }

    /** Ciclo completo contra el almacén real: escribe, publica, relee, lista y borra. */
    public Map<String, Object> selftest(String relDir) {
        Map<String, Object> steps = new LinkedHashMap<>();
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("steps", steps);
        final String name = "fps_selftest_" + System.currentTimeMillis() + ".txt";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < 200; i++) {
            sb.append("selftest ").append(i).append('\n');
        }
        final byte[] payload = sb.toString().getBytes(StandardCharsets.UTF_8);
        final String expected;
        try {
            expected = hex(sha256().digest(payload));
        } catch (RuntimeException e) {
            out.put("ok", false);
            return out;
        }
        SourceOpener mem = new SourceOpener() {
            @Override
            public InputStream open(String ref) {
                return new ByteArrayInputStream(payload);
            }
        };
        ExportEngine local = new ExportEngine(store, mem, cancel);
        Map<String, Object> pub = local.publishFile("mem", relDir, name, "text/plain", expected);
        step(steps, "publish", Boolean.TRUE.equals(pub.get("ok")), String.valueOf(pub.get("error")));
        boolean good = Boolean.TRUE.equals(pub.get("ok"));
        if (good) {
            Map<String, Object> sha = local.readPublicSha(relDir, name);
            step(steps, "read_sha", Boolean.TRUE.equals(sha.get("ok")) && expected.equals(sha.get("sha256")),
                    String.valueOf(sha.get("error")));
            Map<String, Object> ls = local.listPublic(relDir);
            boolean listed = false;
            Object files = ls.get("files");
            if (files instanceof List) {
                for (Object o : (List<?>) files) {
                    if (o instanceof Map && name.equals(((Map<?, ?>) o).get("name"))
                            && Boolean.FALSE.equals(((Map<?, ?>) o).get("pending"))) {
                        listed = true;
                    }
                }
            }
            step(steps, "list", listed, listed ? "" : "no_listado");
            Map<String, Object> del = local.deletePublic(relDir, name);
            step(steps, "delete", Boolean.TRUE.equals(del.get("ok")), String.valueOf(del.get("error")));
            Map<String, Object> gone = local.readPublicSha(relDir, name);
            step(steps, "gone", !Boolean.TRUE.equals(gone.get("ok")), "");
        }
        boolean all = true;
        for (Object v : steps.values()) {
            all &= Boolean.TRUE.equals(((Map<?, ?>) v).get("ok"));
        }
        out.put("ok", all && good);
        return out;
    }

    private static void step(Map<String, Object> steps, String k, boolean ok, String detail) {
        Map<String, Object> s = new LinkedHashMap<>();
        s.put("ok", ok);
        s.put("detail", ok ? "" : detail);
        steps.put(k, s);
    }

    // ---- publicación ---------------------------------------------------------------------

    private interface Opener {
        InputStream open() throws IOException;
    }

    private boolean deleteQuietly(PublicItem it) {
        try {
            return store.delete(it);
        } catch (StoreException | RuntimeException e) {
            return false;
        }
    }

    private Map<String, Object> publish(String dir, String name, String mime, Digest src, Opener source) {
        PublicItem live = null;
        try {
            for (PublicItem it : store.findAll(dir, name)) {
                if (it.pending) {
                    // Resto de un intento anterior. Si no se borra, el sistema renombraría la copia nueva.
                    if (!deleteQuietly(it)) {
                        return fail(ERR_STALE, "no se pudo borrar la fila pendiente " + name);
                    }
                } else if (live == null) {
                    live = it;
                }
            }
        } catch (StoreException e) {
            return failStore(e);
        }
        if (live != null) {
            try {
                Digest cur = digest(store.openInput(live));
                if (cur.hex.equals(src.hex) && cur.size == src.size) {
                    Map<String, Object> r = ok();
                    r.put("sha256", src.hex);
                    r.put("size", src.size);
                    r.put("name", name);
                    r.put("rel_dir", dir);
                    r.put("already_published", true);
                    return r;
                }
                Map<String, Object> r = fail(ERR_COLLISION, "ya existe " + name + " con otro contenido");
                r.put("existing_sha256", cur.hex);
                return r;
            } catch (StoreException e) {
                return failStore(e);
            } catch (CancelledIo e) {
                return fail(ERR_CANCELLED, "");
            } catch (IOException e) {
                return fail(ERR_COLLISION, "existente ilegible: " + e.getMessage());
            }
        }

        PublicItem item;
        try {
            item = store.createPending(dir, name, mime == null || mime.isEmpty()
                    ? "application/octet-stream" : mime);
        } catch (StoreException e) {
            return failStore(e);
        }
        if (!name.equals(item.name)) {
            boolean cleaned = deleteQuietly(item);
            Map<String, Object> r = fail(ERR_COLLISION, "el sistema renombró a " + item.name);
            r.put("cleanup_ok", cleaned);
            return r;
        }

        Map<String, Object> failure = null;
        try {
            failure = copyAndVerify(item, source, src);
            if (failure == null) {
                boolean marked;
                try {
                    marked = store.markPublished(item);
                } catch (StoreException e) {
                    failure = failStore(e);
                    marked = false;
                }
                if (failure == null && !marked) {
                    failure = fail(ERR_PUBLISH, "la actualización de IS_PENDING no afectó a una fila");
                }
            }
            if (failure == null) {
                failure = confirmPublished(dir, name, src);
            }
        } catch (RuntimeException e) {
            failure = fail(ERR_WRITE, e.getClass().getSimpleName() + ": " + e.getMessage());
        }
        if (failure != null) {
            boolean cleaned = deleteQuietly(item);
            failure.put("cleanup_ok", cleaned);
            return failure;
        }
        Map<String, Object> r = ok();
        r.put("sha256", src.hex);
        r.put("size", src.size);
        r.put("name", name);
        r.put("rel_dir", dir);
        r.put("uri", String.valueOf(item.handle));
        return r;
    }

    /** Copia al flujo de salida calculando el hash y relee la fila pendiente. null = todo bien. */
    private Map<String, Object> copyAndVerify(PublicItem item, Opener source, Digest want) {
        MessageDigest md = sha256();
        long total = 0;
        try (InputStream in = source.open(); OutputStream out = store.openOutput(item, true)) {
            byte[] buf = new byte[BUF];
            int n;
            while ((n = in.read(buf)) > 0) {
                if (cancel.get()) {
                    return fail(ERR_CANCELLED, "");
                }
                out.write(buf, 0, n);
                md.update(buf, 0, n);
                total += n;
            }
            out.flush();
        } catch (StoreException e) {
            return failStore(e);
        } catch (IOException e) {
            return fail(StoreException.classifyIo(e), String.valueOf(e.getMessage()));
        }
        if (!hex(md.digest()).equals(want.hex) || total != want.size) {
            return fail(ERR_SOURCE_CHANGED, "el origen cambió durante la copia");
        }
        try {
            Digest back = digest(store.openInput(item));
            if (!back.hex.equals(want.hex) || back.size != want.size) {
                Map<String, Object> r = fail(ERR_VERIFY, "relectura distinta: " + back.size + " B");
                r.put("read_back_sha256", back.hex);
                return r;
            }
        } catch (StoreException e) {
            return failStore(e);
        } catch (CancelledIo e) {
            return fail(ERR_CANCELLED, "");
        } catch (IOException e) {
            return fail(ERR_VERIFY, "no se pudo releer: " + e.getMessage());
        }
        return null;
    }

    /** Tras quitar IS_PENDING: debe existir exactamente una fila publicada con el tamaño esperado. */
    private Map<String, Object> confirmPublished(String dir, String name, Digest want) {
        try {
            int live = 0;
            for (PublicItem it : store.findAll(dir, name)) {
                if (it.pending) {
                    return fail(ERR_PUBLISH, "la fila sigue pendiente tras publicar");
                }
                if (it.size != want.size) {
                    return fail(ERR_VERIFY, "tamaño publicado " + it.size + " != " + want.size);
                }
                live++;
            }
            if (live != 1) {
                return fail(ERR_PUBLISH, "filas publicadas visibles: " + live);
            }
            return null;
        } catch (StoreException e) {
            return failStore(e);
        }
    }
}
