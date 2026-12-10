package com.aguiluxorojo.fistperon.export;

import android.app.Activity;
import android.app.DownloadManager;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import com.aguiluxorojo.fistperon.export.core.ExportEngine;
import com.aguiluxorojo.fistperon.export.core.Json;
import com.aguiluxorojo.fistperon.export.core.PublicItem;
import com.aguiluxorojo.fistperon.export.core.StoreException;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;
import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

/**
 * Plugin Godot v2 "FpsExport". Todos los métodos devuelven una cadena JSON {"ok":bool,...} y reciben
 * solo String/int/boolean. Nunca lanzan hacia GDScript: cualquier excepción se convierte en
 * {"ok":false,"error":"exception"}.
 */
public class FpsExportPlugin extends GodotPlugin {
    public static final String VERSION = "2.0.0";
    static final String LOCATION_DIR = "FPS/visual_audit";

    private final AtomicBoolean cancel = new AtomicBoolean(false);
    private ExportEngine engine;
    private MediaStoreDownloads store;

    public FpsExportPlugin(Godot godot) {
        super(godot);
    }

    @Override
    public String getPluginName() {
        return "FpsExport";
    }

    // ---- infraestructura -----------------------------------------------------------------

    private interface Op {
        Map<String, Object> run() throws Exception;
    }

    private String guard(Op op) {
        try {
            if (Build.VERSION.SDK_INT < 29) {
                Map<String, Object> m = ExportEngine.fail(StoreException.UNSUPPORTED,
                        "MediaStore.Downloads requiere Android 10+ (API " + Build.VERSION.SDK_INT + ")");
                m.put("api", Build.VERSION.SDK_INT);
                return Json.stringify(m);
            }
            return Json.stringify(op.run());
        } catch (StoreException e) {
            return Json.stringify(ExportEngine.fail(e.code, e.getMessage()));
        } catch (Throwable t) {
            return Json.stringify(ExportEngine.fail("exception",
                    t.getClass().getSimpleName() + ": " + t.getMessage()));
        }
    }

    private synchronized ExportEngine engine() {
        if (engine == null) {
            Context ctx = getContext();
            store = new MediaStoreDownloads(ctx.getContentResolver());
            engine = new ExportEngine(store, new AndroidSourceOpener(ctx), cancel);
        }
        return engine;
    }

    private MediaStoreDownloads store() {
        engine();
        return store;
    }

    // ---- API para GDScript ---------------------------------------------------------------

    @UsedByGodot
    public String version() {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("ok", true);
        m.put("version", VERSION);
        m.put("api", Build.VERSION.SDK_INT);
        m.put("supported", Build.VERSION.SDK_INT >= 29);
        return Json.stringify(m);
    }

    @UsedByGodot
    public void requestCancel() {
        cancel.set(true);
    }

    @UsedByGodot
    public void resetCancel() {
        cancel.set(false);
    }

    @UsedByGodot
    public String hashSource(final String source) {
        return guard(() -> engine().hashSource(source));
    }

    @UsedByGodot
    public String publishFile(final String source, final String relDir, final String name,
            final String mime, final String expectedSha) {
        return guard(() -> engine().publishFile(source, relDir, name, mime, expectedSha));
    }

    @UsedByGodot
    public String listPublic(final String relDir) {
        return guard(() -> engine().listPublic(relDir));
    }

    @UsedByGodot
    public String readPublicSha(final String relDir, final String name) {
        return guard(() -> engine().readPublicSha(relDir, name));
    }

    @UsedByGodot
    public String readPublicText(final String relDir, final String name) {
        return guard(() -> engine().readPublicText(relDir, name));
    }

    @UsedByGodot
    public String writeText(final String relDir, final String name, final String text) {
        return guard(() -> engine().writeText(relDir, name, text));
    }

    @UsedByGodot
    public String deletePublic(final String relDir, final String name) {
        return guard(() -> engine().deletePublic(relDir, name));
    }

    @UsedByGodot
    public String cleanupPending(final String relDirPrefix) {
        return guard(() -> engine().cleanupPending(relDirPrefix));
    }

    @UsedByGodot
    public String selftest() {
        return guard(() -> engine().selftest("FPS/selftest"));
    }

    /** Abre el selector de apps para compartir un archivo ya publicado (permiso de lectura temporal). */
    @UsedByGodot
    public String share(final String relDir, final String name) {
        return guard(() -> {
            PublicItem live = null;
            for (PublicItem it : store().findAll(relDir, name)) {
                if (!it.pending) {
                    live = it;
                    break;
                }
            }
            if (live == null) {
                return ExportEngine.fail(ExportEngine.ERR_NOT_FOUND, name);
            }
            final Uri uri = (Uri) live.handle;
            final Activity act = getActivity();
            if (act == null) {
                return ExportEngine.fail("no_activity", "sin actividad");
            }
            final String mime = name.endsWith(".zip") ? "application/zip"
                    : name.endsWith(".json") ? "application/json" : "text/plain";
            Intent send = new Intent(Intent.ACTION_SEND);
            send.setType(mime);
            send.putExtra(Intent.EXTRA_STREAM, uri);
            send.setClipData(ClipData.newRawUri(name, uri));
            send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            final Intent chooser = Intent.createChooser(send, name);
            chooser.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            return startOnUi(act, chooser, "share");
        });
    }

    /** Abre la carpeta pública en el gestor de archivos; si no hay, la vista de Descargas. */
    @UsedByGodot
    public String openLocation(final String relDir) {
        return guard(() -> {
            final Activity act = getActivity();
            if (act == null) {
                return ExportEngine.fail("no_activity", "sin actividad");
            }
            String dir = (relDir == null || relDir.isEmpty()) ? LOCATION_DIR : relDir;
            String docId = Uri.encode("primary:Download/" + dir);
            Intent folder = new Intent(Intent.ACTION_VIEW);
            folder.setDataAndType(
                    Uri.parse("content://com.android.externalstorage.documents/document/" + docId),
                    "vnd.android.document/directory");
            Map<String, Object> r = startOnUi(act, folder, "folder");
            if (Boolean.TRUE.equals(r.get("ok"))) {
                return r;
            }
            return startOnUi(act, new Intent(DownloadManager.ACTION_VIEW_DOWNLOADS), "downloads");
        });
    }

    private Map<String, Object> startOnUi(final Activity act, final Intent intent, final String how)
            throws InterruptedException {
        final Map<String, Object> result = new LinkedHashMap<>();
        final Object lock = new Object();
        final boolean[] done = {false};
        runOnUiThread(() -> {
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                act.startActivity(intent);
                result.put("ok", true);
                result.put("via", how);
            } catch (ActivityNotFoundException e) {
                result.putAll(ExportEngine.fail("no_handler", how));
            } catch (RuntimeException e) {
                result.putAll(ExportEngine.fail("exception",
                        e.getClass().getSimpleName() + ": " + e.getMessage()));
            } finally {
                synchronized (lock) {
                    done[0] = true;
                    lock.notifyAll();
                }
            }
        });
        long deadline = System.currentTimeMillis() + 5000;
        synchronized (lock) {
            while (!done[0]) {
                long left = deadline - System.currentTimeMillis();
                if (left <= 0) {
                    return ExportEngine.fail("timeout", how);
                }
                lock.wait(left);
            }
        }
        return result;
    }
}
