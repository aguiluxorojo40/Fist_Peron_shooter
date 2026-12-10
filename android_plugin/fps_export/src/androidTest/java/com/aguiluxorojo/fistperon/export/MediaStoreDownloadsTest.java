package com.aguiluxorojo.fistperon.export;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;

import android.content.Context;
import android.os.Build;
import androidx.test.platform.app.InstrumentationRegistry;
import com.aguiluxorojo.fistperon.export.core.ExportEngine;
import com.aguiluxorojo.fistperon.export.core.PublicItem;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.concurrent.atomic.AtomicBoolean;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;

/** Pruebas instrumentadas contra el MediaStore REAL del emulador/dispositivo. */
public class MediaStoreDownloadsTest {
    private Context ctx;
    private MediaStoreDownloads store;
    private ExportEngine engine;
    private AtomicBoolean cancel;
    private String dir;
    private File cache;

    @Before
    public void setUp() {
        assumeTrue("MediaStore.Downloads requiere API 29", Build.VERSION.SDK_INT >= 29);
        ctx = InstrumentationRegistry.getInstrumentation().getTargetContext();
        store = new MediaStoreDownloads(ctx.getContentResolver());
        cancel = new AtomicBoolean(false);
        engine = new ExportEngine(store, new AndroidSourceOpener(ctx), cancel);
        dir = "FPS/it_" + System.currentTimeMillis();
        cache = ctx.getCacheDir();
    }

    @After
    public void tearDown() throws Exception {
        if (store == null) {
            return;
        }
        for (PublicItem it : store.listPrefix(dir)) {
            store.delete(it);
        }
    }

    private File file(String name, byte[] data) throws Exception {
        File f = new File(cache, name);
        try (OutputStream o = new FileOutputStream(f)) {
            o.write(data);
        }
        return f;
    }

    private static byte[] blob(int n, long seed) {
        byte[] b = new byte[n];
        new Random(seed).nextBytes(b);
        return b;
    }

    private static String sha(byte[] d) throws Exception {
        byte[] h = MessageDigest.getInstance("SHA-256").digest(d);
        StringBuilder sb = new StringBuilder();
        for (byte x : h) {
            sb.append(String.format("%02x", x));
        }
        return sb.toString();
    }

    private static boolean ok(Map<String, Object> r) {
        return Boolean.TRUE.equals(r.get("ok"));
    }

    @Test
    public void publishedFileIsVisibleNotPendingAndHashMatches() throws Exception {
        byte[] d = blob(1_500_000, 1);
        File f = file("va001.zip", d);
        Map<String, Object> r = engine.publishFile(f.getAbsolutePath(), dir, "VA001.zip",
                "application/zip", sha(d));
        assertTrue(String.valueOf(r), ok(r));
        List<PublicItem> rows = store.findAll(dir, "VA001.zip");
        assertEquals(1, rows.size());
        assertFalse("la fila no puede seguir pendiente", rows.get(0).pending);
        assertEquals(d.length, rows.get(0).size);
        assertEquals(sha(d), engine.readPublicSha(dir, "VA001.zip").get("sha256"));
    }

    @Test
    public void largeFileRoundTrips() throws Exception {
        byte[] d = blob(24 * 1024 * 1024, 2);
        File f = file("big.bin", d);
        Map<String, Object> r = engine.publishFile(f.getAbsolutePath(), dir, "big.bin",
                "application/octet-stream", "");
        assertTrue(String.valueOf(r), ok(r));
        assertEquals(sha(d), r.get("sha256"));
        assertEquals(sha(d), engine.readPublicSha(dir, "big.bin").get("sha256"));
    }

    @Test
    public void republishingIsIdempotent() throws Exception {
        byte[] d = blob(10_000, 3);
        File f = file("same.bin", d);
        assertTrue(ok(engine.publishFile(f.getAbsolutePath(), dir, "same.bin", "application/octet-stream", "")));
        Map<String, Object> r = engine.publishFile(f.getAbsolutePath(), dir, "same.bin",
                "application/octet-stream", "");
        assertTrue(ok(r));
        assertEquals(Boolean.TRUE, r.get("already_published"));
        assertEquals(1, store.findAll(dir, "same.bin").size());
    }

    @Test
    public void differentContentSameNameIsACollisionAndKeepsTheOriginal() throws Exception {
        byte[] a = blob(5000, 4);
        byte[] b = blob(5000, 5);
        assertTrue(ok(engine.publishFile(file("a.bin", a).getAbsolutePath(), dir, "x.bin",
                "application/octet-stream", "")));
        Map<String, Object> r = engine.publishFile(file("b.bin", b).getAbsolutePath(), dir, "x.bin",
                "application/octet-stream", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_COLLISION, r.get("error"));
        assertEquals(sha(a), engine.readPublicSha(dir, "x.bin").get("sha256"));
        assertEquals("sin copias renombradas", 1, store.list(dir).size());
    }

    @Test
    public void stalePendingRowFromAnEarlierBuildIsReplaced() throws Exception {
        // Lo que dejó la APK B: una fila IS_PENDING=1 sin contenido.
        PublicItem stale = store.createPending(dir, "VA002.zip", "application/zip");
        assertTrue(stale.pending);
        assertEquals("VA002.zip", stale.name);
        byte[] d = blob(20_000, 6);
        Map<String, Object> r = engine.publishFile(file("va002.zip", d).getAbsolutePath(), dir,
                "VA002.zip", "application/zip", "");
        assertTrue(String.valueOf(r), ok(r));
        List<PublicItem> rows = store.list(dir);
        assertEquals(1, rows.size());
        assertEquals("VA002.zip", rows.get(0).name);
        assertFalse(rows.get(0).pending);
    }

    @Test
    public void readPublicShaReportsPendingRows() throws Exception {
        store.createPending(dir, "VA003.zip", "application/zip");
        assertEquals(ExportEngine.ERR_PENDING, engine.readPublicSha(dir, "VA003.zip").get("error"));
    }

    @Test
    public void cleanupPendingDeletesOnlyPendingRows() throws Exception {
        byte[] d = blob(1000, 7);
        assertTrue(ok(engine.publishFile(file("keep.bin", d).getAbsolutePath(), dir, "keep.bin",
                "application/octet-stream", "")));
        store.createPending(dir, "p1.zip", "application/zip");
        store.createPending(dir + "/sub", "p2.zip", "application/zip");
        Map<String, Object> r = engine.cleanupPending(dir);
        assertTrue(String.valueOf(r), ok(r));
        assertEquals(2, ((Number) r.get("removed")).intValue());
        assertEquals(1, store.listPrefix(dir).size());
    }

    @Test
    public void indexIsReplacedInPlaceWithoutDeletingFirst() throws Exception {
        assertTrue(ok(engine.writeText(dir, "index.json", "{\"v\":1}")));
        long idBefore = ((android.net.Uri) store.findAll(dir, "index.json").get(0).handle).hashCode();
        assertTrue(ok(engine.writeText(dir, "index.json", "{\"v\":2,\"longer\":true}")));
        assertEquals("{\"v\":2,\"longer\":true}", engine.readPublicText(dir, "index.json").get("text"));
        // Un texto más corto no puede dejar basura del anterior (truncado real).
        assertTrue(ok(engine.writeText(dir, "index.json", "{}")));
        assertEquals("{}", engine.readPublicText(dir, "index.json").get("text"));
        List<PublicItem> rows = store.findAll(dir, "index.json");
        assertEquals(1, rows.size());
        assertEquals(idBefore, ((android.net.Uri) rows.get(0).handle).hashCode());
    }

    @Test
    public void unicodeAndSpacesInNames() throws Exception {
        byte[] d = blob(300, 8);
        Map<String, Object> r = engine.publishFile(file("u.bin", d).getAbsolutePath(), dir,
                "auditoría ñ 1.zip", "application/zip", "");
        assertTrue(String.valueOf(r), ok(r));
        assertEquals(sha(d), engine.readPublicSha(dir, "auditoría ñ 1.zip").get("sha256"));
    }

    @Test
    public void missingSourceLeavesNothingBehind() throws Exception {
        Map<String, Object> r = engine.publishFile(new File(cache, "no_existe.zip").getAbsolutePath(),
                dir, "VA009.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_SOURCE, r.get("error"));
        assertEquals(0, store.list(dir).size());
    }

    @Test
    public void cancelledPublishLeavesNothingBehind() throws Exception {
        byte[] d = blob(2_000_000, 9);
        File f = file("c.bin", d);
        cancel.set(true);
        Map<String, Object> r = engine.publishFile(f.getAbsolutePath(), dir, "c.bin",
                "application/octet-stream", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_CANCELLED, r.get("error"));
        assertEquals(0, store.list(dir).size());
    }

    @Test
    public void deletePublicRemovesTheRow() throws Exception {
        byte[] d = blob(100, 10);
        assertTrue(ok(engine.publishFile(file("d.bin", d).getAbsolutePath(), dir, "d.bin",
                "application/octet-stream", "")));
        assertTrue(ok(engine.deletePublic(dir, "d.bin")));
        assertEquals(ExportEngine.ERR_NOT_FOUND, engine.readPublicSha(dir, "d.bin").get("error"));
    }

    @Test
    public void builtInSelftestPasses() {
        Map<String, Object> r = engine.selftest("FPS/selftest_it");
        assertTrue(String.valueOf(r), ok(r));
    }

    @Test
    public void publicTextOfMissingIndexIsNotFoundNotEmpty() {
        Map<String, Object> r = engine.readPublicText(dir, "nope.json");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_NOT_FOUND, r.get("error"));
        assertNull(r.get("text"));
    }

    @Test
    public void hashSourceMatches() throws Exception {
        byte[] d = "hola".getBytes(StandardCharsets.UTF_8);
        Map<String, Object> r = engine.hashSource(file("h.txt", d).getAbsolutePath());
        assertTrue(ok(r));
        assertEquals(sha(d), r.get("sha256"));
        assertNotNull(r.get("size"));
    }

    @Test
    public void streamsOfPublishedItemAreReadable() throws Exception {
        byte[] d = blob(777, 11);
        assertTrue(ok(engine.publishFile(file("s.bin", d).getAbsolutePath(), dir, "s.bin",
                "application/octet-stream", "")));
        PublicItem it = store.findAll(dir, "s.bin").get(0);
        try (InputStream in = store.openInput(it)) {
            byte[] got = new byte[d.length + 10];
            int n = 0;
            int r;
            while ((r = in.read(got, n, got.length - n)) > 0) {
                n += r;
            }
            assertEquals(d.length, n);
        }
    }
}
