package com.aguiluxorojo.fistperon.export.core;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.io.ByteArrayInputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.concurrent.atomic.AtomicBoolean;
import org.junit.Before;
import org.junit.Test;

public class ExportEngineTest {
    private static final String DIR = "FPS/visual_audit";

    private FakeStore store;
    private Map<String, byte[]> sources;
    private AtomicBoolean cancel;
    private ExportEngine engine;

    @Before
    public void setUp() {
        store = new FakeStore();
        sources = new HashMap<>();
        cancel = new AtomicBoolean(false);
        engine = new ExportEngine(store, new SourceOpener() {
            @Override
            public InputStream open(String ref) throws IOException {
                byte[] d = sources.get(ref);
                if (d == null) {
                    throw new FileNotFoundException(ref);
                }
                return new ByteArrayInputStream(d);
            }
        }, cancel);
    }

    private static byte[] blob(int n, long seed) {
        byte[] b = new byte[n];
        new Random(seed).nextBytes(b);
        return b;
    }

    private static String sha(byte[] d) throws Exception {
        return ExportEngine.hex(MessageDigest.getInstance("SHA-256").digest(d));
    }

    private static boolean ok(Map<String, Object> r) {
        return Boolean.TRUE.equals(r.get("ok"));
    }

    // ---- camino feliz --------------------------------------------------------------------

    @Test
    public void publishesAndVerifies() throws Exception {
        byte[] d = blob(300_000, 1);
        sources.put("a", d);
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", sha(d));
        assertTrue(String.valueOf(r), ok(r));
        assertEquals(sha(d), r.get("sha256"));
        assertEquals(300_000L, ((Number) r.get("size")).longValue());
        assertEquals(1, store.count(DIR, false));
        assertEquals(0, store.count(DIR, true));
        assertEquals(sha(d), engine.readPublicSha(DIR, "VA001.zip").get("sha256"));
    }

    @Test
    public void emptyFileIsPublishable() throws Exception {
        sources.put("e", new byte[0]);
        Map<String, Object> r = engine.publishFile("e", DIR, "empty.txt", "text/plain", "");
        assertTrue(String.valueOf(r), ok(r));
        assertEquals(0L, ((Number) r.get("size")).longValue());
    }

    @Test
    public void republishingSameContentIsIdempotent() throws Exception {
        byte[] d = blob(1000, 2);
        sources.put("a", d);
        assertTrue(ok(engine.publishFile("a", DIR, "VA001.zip", "application/zip", "")));
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertTrue(ok(r));
        assertEquals(Boolean.TRUE, r.get("already_published"));
        assertEquals(1, store.rows.size());
    }

    // ---- P0: la fila no puede quedar pendiente ni marcarse como publicada sin comprobarlo ---

    @Test
    public void updateAffectingNoRowsIsAFailureAndCleansUp() throws Exception {
        byte[] d = blob(5000, 3);
        sources.put("a", d);
        store.failMarkPublished = true;
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_PUBLISH, r.get("error"));
        assertEquals(0, store.rows.size());
    }

    @Test
    public void rowStillPendingAfterUpdateIsAFailure() throws Exception {
        sources.put("a", blob(5000, 4));
        store.markLeavesPending = true;
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_PUBLISH, r.get("error"));
        assertEquals(0, store.rows.size());
    }

    @Test
    public void updateExceptionIsReportedNotSwallowed() throws Exception {
        sources.put("a", blob(100, 5));
        store.throwOnMark = true;
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(StoreException.PERMISSION, r.get("error"));
        assertEquals(0, store.rows.size());
    }

    @Test
    public void corruptedWriteIsDetectedByReadBack() throws Exception {
        sources.put("a", blob(10_000, 6));
        store.corruptWrites = true;
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_VERIFY, r.get("error"));
        assertEquals(0, store.rows.size());
    }

    @Test
    public void diskFullIsClassifiedAndLeavesNoOrphan() throws Exception {
        sources.put("a", blob(200_000, 7));
        store.failWriteAfter = 1000;
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(StoreException.NO_SPACE, r.get("error"));
        assertEquals(0, store.rows.size());
    }

    @Test
    public void unreadableSourceFailsBeforeTouchingTheStore() {
        Map<String, Object> r = engine.publishFile("nope", DIR, "VA001.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_SOURCE, r.get("error"));
        assertEquals(0, store.rows.size());
    }

    @Test
    public void expectedShaMismatchMeansSourceChanged() throws Exception {
        sources.put("a", blob(100, 8));
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip",
                "00".repeat(32));
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_SOURCE_CHANGED, r.get("error"));
        assertEquals(0, store.rows.size());
    }

    // ---- entradas pendientes dejadas por la APK B ------------------------------------------

    @Test
    public void stalePendingRowsAreRemovedBeforePublishing() throws Exception {
        byte[] d = blob(4000, 9);
        sources.put("a", d);
        store.add(DIR, "VA001.zip", new byte[0], true);   // fila pendiente de B
        store.add(DIR, "VA001.zip", new byte[3], true);   // duplicada
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertTrue(String.valueOf(r), ok(r));
        assertEquals(1, store.rows.size());
        assertFalse(store.rows.get(0).pending);
        assertEquals("VA001.zip", store.rows.get(0).name);
    }

    @Test
    public void stalePendingThatCannotBeDeletedBlocksInsteadOfRenaming() throws Exception {
        sources.put("a", blob(10, 10));
        store.add(DIR, "VA001.zip", new byte[0], true);
        store.failDelete = true;
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_STALE, r.get("error"));
    }

    @Test
    public void cleanupPendingRemovesOnlyPendingRowsUnderPrefix() {
        store.add("FPS/visual_audit", "VA001.zip", new byte[5], true);
        store.add("FPS/logs", "x.log", new byte[5], true);
        store.add("FPS/visual_audit", "VA002.zip", new byte[5], false);
        store.add("Other", "keep.bin", new byte[5], true);
        Map<String, Object> r = engine.cleanupPending("FPS");
        assertTrue(ok(r));
        assertEquals(2, r.get("removed"));
        assertEquals(0, r.get("failed"));
        assertEquals(2, store.rows.size());
    }

    // ---- colisiones ----------------------------------------------------------------------

    @Test
    public void differentExistingFileIsACollisionNotOverwritten() throws Exception {
        byte[] old = blob(100, 11);
        store.add(DIR, "VA001.zip", old, false);
        sources.put("a", blob(100, 12));
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_COLLISION, r.get("error"));
        assertEquals(sha(old), r.get("existing_sha256"));
        assertEquals(1, store.rows.size());
    }

    @Test
    public void systemRenameIsTreatedAsCollisionAndRemoved() throws Exception {
        sources.put("a", blob(100, 13));
        FakeStore s = new FakeStore() {
            @Override
            public List<PublicItem> findAll(String d, String n) {
                // Un archivo ajeno que no vemos pero que provoca el renombrado del sistema.
                return super.findAll(d, n).stream().filter(i -> !i.name.equals("VA001.zip")
                        || i.pending).collect(java.util.stream.Collectors.toList());
            }
        };
        s.add(DIR, "VA001.zip", new byte[1], false);
        ExportEngine e = new ExportEngine(s, new SourceOpener() {
            @Override
            public InputStream open(String ref) {
                return new ByteArrayInputStream(sources.get(ref));
            }
        }, cancel);
        Map<String, Object> r = e.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_COLLISION, r.get("error"));
        assertEquals(1, s.rows.size());
    }

    // ---- cancelación ---------------------------------------------------------------------

    @Test
    public void cancellationAbortsAndCleansUp() throws Exception {
        sources.put("a", blob(500_000, 14));
        cancel.set(true);
        Map<String, Object> r = engine.publishFile("a", DIR, "VA001.zip", "application/zip", "");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_CANCELLED, r.get("error"));
        assertEquals(0, store.rows.size());
    }

    // ---- índice público ------------------------------------------------------------------

    @Test
    public void writeTextCreatesAndReadsBack() {
        Map<String, Object> w = engine.writeText("FPS", "index.json", "{\"a\":1}");
        assertTrue(String.valueOf(w), ok(w));
        Map<String, Object> r = engine.readPublicText("FPS", "index.json");
        assertEquals("{\"a\":1}", r.get("text"));
    }

    @Test
    public void indexReplacementNeverDeletesTheOldOneBeforeWriting() throws Exception {
        store.add("FPS", "index.json", "OLD".getBytes(StandardCharsets.UTF_8), false);
        store.failWriteAfter = 0;                   // el reemplazo no puede escribirse
        Map<String, Object> w = engine.writeText("FPS", "index.json", "NEW-CONTENT");
        assertFalse(ok(w));
        assertEquals(1, store.rows.size());         // la fila sigue existiendo
        store.failWriteAfter = -1;
        Map<String, Object> w2 = engine.writeText("FPS", "index.json", "NEW-CONTENT");
        assertTrue(String.valueOf(w2), ok(w2));
        assertEquals("NEW-CONTENT", engine.readPublicText("FPS", "index.json").get("text"));
        assertEquals(1, store.rows.size());
    }

    @Test
    public void writeTextUnchangedSkipsWriting() {
        assertTrue(ok(engine.writeText("FPS", "index.json", "same")));
        int w = store.writes;
        Map<String, Object> r = engine.writeText("FPS", "index.json", "same");
        assertTrue(ok(r));
        assertEquals(w, store.writes);
    }

    @Test
    public void readMissingOrEmptyTextIsExplicit() {
        Map<String, Object> r = engine.readPublicText("FPS", "index.json");
        assertFalse(ok(r));
        assertEquals(ExportEngine.ERR_NOT_FOUND, r.get("error"));
        assertTrue(ok(engine.writeText("FPS", "empty.json", "")));
        Map<String, Object> e = engine.readPublicText("FPS", "empty.json");
        assertTrue(ok(e));
        assertEquals("", e.get("text"));
    }

    @Test
    public void readShaDistinguishesPendingFromMissing() {
        assertEquals(ExportEngine.ERR_NOT_FOUND, engine.readPublicSha(DIR, "VA001.zip").get("error"));
        store.add(DIR, "VA001.zip", new byte[3], true);
        assertEquals(ExportEngine.ERR_PENDING, engine.readPublicSha(DIR, "VA001.zip").get("error"));
    }

    // ---- validación y utilidades -----------------------------------------------------------

    @Test
    public void rejectsPathTraversalAndBadNames() {
        sources.put("a", new byte[1]);
        assertEquals(ExportEngine.ERR_INVALID,
                engine.publishFile("a", "../x", "a.zip", "", "").get("error"));
        assertEquals(ExportEngine.ERR_INVALID,
                engine.publishFile("a", DIR, "../a.zip", "", "").get("error"));
        assertEquals(ExportEngine.ERR_INVALID,
                engine.publishFile("a", DIR, "a/b.zip", "", "").get("error"));
        assertEquals(ExportEngine.ERR_INVALID, engine.publishFile("a", "", "a.zip", "", "").get("error"));
        assertNull(ExportEngine.validateDir("FPS//x"));
        assertEquals("FPS/x", ExportEngine.validateDir("/FPS/x/"));
    }

    @Test
    public void listShowsPendingFlag() {
        store.add(DIR, "VA001.zip", new byte[4], false);
        store.add(DIR, "VA002.zip", new byte[0], true);
        Map<String, Object> r = engine.listPublic(DIR);
        assertTrue(ok(r));
        assertEquals(2, ((List<?>) r.get("files")).size());
    }

    @Test
    public void selftestRoundTripsAndLeavesNothingBehind() {
        Map<String, Object> r = engine.selftest("FPS/selftest");
        assertTrue(String.valueOf(r), ok(r));
        assertEquals(0, store.rows.size());
    }

    @Test
    public void selftestReportsTheFailingStep() {
        store.failMarkPublished = true;
        Map<String, Object> r = engine.selftest("FPS/selftest");
        assertFalse(ok(r));
        assertEquals(0, store.rows.size());
    }

    @Test
    public void jsonEscapesAndNests() {
        Map<String, Object> m = new java.util.LinkedHashMap<>();
        m.put("a", "x\"y\\z\n\u0001");
        m.put("b", java.util.Arrays.asList(1, 2L, true, null));
        m.put("c", 1.5d);
        assertEquals("{\"a\":\"x\\\"y\\\\z\\n\\u0001\",\"b\":[1,2,true,null],\"c\":1.5}", Json.stringify(m));
    }
}
