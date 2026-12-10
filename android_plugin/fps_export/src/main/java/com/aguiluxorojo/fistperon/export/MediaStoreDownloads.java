package com.aguiluxorojo.fistperon.export;

import android.annotation.TargetApi;
import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.MediaStore;
import com.aguiluxorojo.fistperon.export.core.PublicItem;
import com.aguiluxorojo.fistperon.export.core.PublicStore;
import com.aguiluxorojo.fistperon.export.core.StoreException;
import java.io.FileNotFoundException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.List;

/**
 * {@link PublicStore} sobre MediaStore.Downloads (API 29+). Sin rutas de archivo ni /proc/self/fd:
 * todo va por ContentResolver con flujos. Las filas pendientes se incluyen siempre en las consultas.
 */
@TargetApi(29)
public final class MediaStoreDownloads implements PublicStore {
    static final String ROOT = "Download/";
    private static final String[] PROJECTION = {
        MediaStore.MediaColumns._ID,
        MediaStore.MediaColumns.DISPLAY_NAME,
        MediaStore.MediaColumns.SIZE,
        MediaStore.MediaColumns.IS_PENDING,
        MediaStore.MediaColumns.RELATIVE_PATH,
    };

    private final ContentResolver resolver;

    public MediaStoreDownloads(ContentResolver resolver) {
        this.resolver = resolver;
    }

    static String relativePath(String relDir) {
        return ROOT + relDir + "/";
    }

    static String stripRoot(String relativePath) {
        String s = relativePath == null ? "" : relativePath;
        if (s.startsWith(ROOT)) {
            s = s.substring(ROOT.length());
        }
        while (s.endsWith("/")) {
            s = s.substring(0, s.length() - 1);
        }
        return s;
    }

    private Cursor query(String selection, String[] args) throws StoreException {
        Uri uri = MediaStore.Downloads.EXTERNAL_CONTENT_URI;
        Bundle extras = new Bundle();
        extras.putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection);
        extras.putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args);
        if (Build.VERSION.SDK_INT >= 30) {
            extras.putInt("android:query-arg-match-pending", 1); // MediaStore.MATCH_INCLUDE
        } else {
            uri = MediaStore.setIncludePending(uri);
        }
        try {
            Cursor c = resolver.query(uri, PROJECTION, extras, null);
            if (c == null) {
                throw new StoreException(StoreException.STORE, "query devolvió null");
            }
            return c;
        } catch (SecurityException e) {
            throw new StoreException(StoreException.PERMISSION, "query: " + e.getMessage(), e);
        } catch (RuntimeException e) {
            throw new StoreException(StoreException.STORE, "query: " + e.getMessage(), e);
        }
    }

    private static List<PublicItem> readAll(Cursor c) {
        List<PublicItem> out = new ArrayList<>();
        try {
            int iId = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID);
            int iName = c.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME);
            int iSize = c.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE);
            int iPend = c.getColumnIndexOrThrow(MediaStore.MediaColumns.IS_PENDING);
            int iPath = c.getColumnIndexOrThrow(MediaStore.MediaColumns.RELATIVE_PATH);
            while (c.moveToNext()) {
                Uri uri = ContentUris.withAppendedId(MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                        c.getLong(iId));
                String name = c.isNull(iName) ? "" : c.getString(iName);
                long size = c.isNull(iSize) ? 0L : c.getLong(iSize);
                boolean pending = !c.isNull(iPend) && c.getInt(iPend) != 0;
                out.add(new PublicItem(uri, stripRoot(c.getString(iPath)), name, size, pending));
            }
        } finally {
            c.close();
        }
        return out;
    }

    @Override
    public List<PublicItem> findAll(String relDir, String name) throws StoreException {
        return readAll(query(MediaStore.MediaColumns.RELATIVE_PATH + " = ? AND "
                + MediaStore.MediaColumns.DISPLAY_NAME + " = ?",
                new String[] {relativePath(relDir), name}));
    }

    @Override
    public List<PublicItem> list(String relDir) throws StoreException {
        return readAll(query(MediaStore.MediaColumns.RELATIVE_PATH + " = ?",
                new String[] {relativePath(relDir)}));
    }

    @Override
    public List<PublicItem> listPrefix(String relDirPrefix) throws StoreException {
        String exact = relativePath(relDirPrefix);
        String like = exact.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%";
        return readAll(query("(" + MediaStore.MediaColumns.RELATIVE_PATH + " = ? OR "
                + MediaStore.MediaColumns.RELATIVE_PATH + " LIKE ? ESCAPE '\\')",
                new String[] {exact, like}));
    }

    @Override
    public PublicItem createPending(String relDir, String name, String mime) throws StoreException {
        ContentValues v = new ContentValues();
        v.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
        v.put(MediaStore.MediaColumns.MIME_TYPE, mime);
        v.put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath(relDir));
        v.put(MediaStore.MediaColumns.IS_PENDING, 1);
        Uri uri;
        try {
            uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
        } catch (SecurityException e) {
            throw new StoreException(StoreException.PERMISSION, "insert: " + e.getMessage(), e);
        } catch (RuntimeException e) {
            throw new StoreException(StoreException.STORE, "insert: " + e.getMessage(), e);
        }
        if (uri == null) {
            throw new StoreException(StoreException.STORE, "insert devolvió null");
        }
        // El sistema puede haber renombrado (p. ej. "VA001 (1).zip"): se informa el nombre real.
        String actual = name;
        try (Cursor c = resolver.query(uri, new String[] {MediaStore.MediaColumns.DISPLAY_NAME},
                (Bundle) null, null)) {
            if (c != null && c.moveToFirst() && !c.isNull(0)) {
                actual = c.getString(0);
            }
        } catch (RuntimeException e) {
            // Sin nombre real no se puede garantizar la ruta pública: se borra y se informa.
            try {
                resolver.delete(uri, null, null);
            } catch (RuntimeException ignored) {
                // best effort
            }
            throw new StoreException(StoreException.STORE, "no se pudo leer el nombre: " + e.getMessage(), e);
        }
        return new PublicItem(uri, relDir, actual, 0L, true);
    }

    @Override
    public OutputStream openOutput(PublicItem item, boolean truncate) throws StoreException {
        try {
            OutputStream out = resolver.openOutputStream((Uri) item.handle, truncate ? "wt" : "w");
            if (out == null) {
                throw new StoreException(StoreException.IO, "openOutputStream devolvió null");
            }
            return out;
        } catch (FileNotFoundException e) {
            throw new StoreException(StoreException.classifyIo(e), "open output: " + e.getMessage(), e);
        } catch (SecurityException e) {
            throw new StoreException(StoreException.PERMISSION, "open output: " + e.getMessage(), e);
        }
    }

    @Override
    public InputStream openInput(PublicItem item) throws StoreException {
        try {
            InputStream in = resolver.openInputStream((Uri) item.handle);
            if (in == null) {
                throw new StoreException(StoreException.IO, "openInputStream devolvió null");
            }
            return in;
        } catch (FileNotFoundException e) {
            throw new StoreException(StoreException.classifyIo(e), "open input: " + e.getMessage(), e);
        } catch (SecurityException e) {
            throw new StoreException(StoreException.PERMISSION, "open input: " + e.getMessage(), e);
        }
    }

    @Override
    public boolean markPublished(PublicItem item) throws StoreException {
        ContentValues v = new ContentValues();
        v.put(MediaStore.MediaColumns.IS_PENDING, 0);
        try {
            return resolver.update((Uri) item.handle, v, null, null) == 1;
        } catch (SecurityException e) {
            throw new StoreException(StoreException.PERMISSION, "update: " + e.getMessage(), e);
        } catch (RuntimeException e) {
            throw new StoreException(StoreException.STORE, "update: " + e.getMessage(), e);
        }
    }

    @Override
    public boolean delete(PublicItem item) throws StoreException {
        try {
            return resolver.delete((Uri) item.handle, null, null) > 0;
        } catch (SecurityException e) {
            throw new StoreException(StoreException.PERMISSION, "delete: " + e.getMessage(), e);
        } catch (RuntimeException e) {
            throw new StoreException(StoreException.STORE, "delete: " + e.getMessage(), e);
        }
    }
}
