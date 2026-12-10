package com.aguiluxorojo.fistperon.export.core;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.List;

/** MediaStore simulado con fallos inyectables. */
class FakeStore implements PublicStore {
    static final class Row {
        String dir;
        String name;
        byte[] data = new byte[0];
        boolean pending;
        int id;
    }

    final List<Row> rows = new ArrayList<>();
    int nextId = 1;
    // inyección de fallos
    boolean failMarkPublished;          // update afecta 0 filas
    boolean throwOnMark;
    boolean renameOnCollision = true;   // como MediaStore: "x (1).zip"
    boolean corruptWrites;              // el contenido guardado difiere
    long failWriteAfter = -1;           // IOException ENOSPC tras N bytes
    boolean failDelete;
    boolean failOpenInput;
    boolean markLeavesPending;          // update "ok" pero la fila sigue pendiente
    int writes;

    Row add(String dir, String name, byte[] data, boolean pending) {
        Row r = new Row();
        r.dir = dir;
        r.name = name;
        r.data = data;
        r.pending = pending;
        r.id = nextId++;
        rows.add(r);
        return r;
    }

    private static PublicItem item(Row r) {
        return new PublicItem(r, r.dir, r.name, r.data.length, r.pending);
    }

    @Override
    public List<PublicItem> findAll(String relDir, String name) {
        List<PublicItem> l = new ArrayList<>();
        for (Row r : rows) {
            if (r.dir.equals(relDir) && r.name.equals(name)) {
                l.add(item(r));
            }
        }
        return l;
    }

    @Override
    public List<PublicItem> list(String relDir) {
        List<PublicItem> l = new ArrayList<>();
        for (Row r : rows) {
            if (r.dir.equals(relDir)) {
                l.add(item(r));
            }
        }
        return l;
    }

    @Override
    public List<PublicItem> listPrefix(String prefix) {
        List<PublicItem> l = new ArrayList<>();
        for (Row r : rows) {
            if (r.dir.equals(prefix) || r.dir.startsWith(prefix + "/")) {
                l.add(item(r));
            }
        }
        return l;
    }

    @Override
    public PublicItem createPending(String relDir, String name, String mime) {
        String n = name;
        if (renameOnCollision) {
            int k = 1;
            while (exists(relDir, n)) {
                int dot = name.lastIndexOf('.');
                n = dot > 0 ? name.substring(0, dot) + " (" + k + ")" + name.substring(dot)
                        : name + " (" + k + ")";
                k++;
            }
        }
        Row r = add(relDir, n, new byte[0], true);
        return item(r);
    }

    private boolean exists(String d, String n) {
        for (Row r : rows) {
            if (r.dir.equals(d) && r.name.equals(n)) {
                return true;
            }
        }
        return false;
    }

    @Override
    public OutputStream openOutput(PublicItem it, boolean truncate) {
        final Row r = (Row) it.handle;
        final ByteArrayOutputStream bo = new ByteArrayOutputStream();
        if (!truncate) {
            bo.write(r.data, 0, r.data.length);
        }
        writes++;
        return new OutputStream() {
            long n;

            @Override
            public void write(int b) throws IOException {
                write(new byte[] {(byte) b}, 0, 1);
            }

            @Override
            public void write(byte[] b, int off, int len) throws IOException {
                if (failWriteAfter >= 0 && n + len > failWriteAfter) {
                    throw new IOException("write failed: ENOSPC (No space left on device)");
                }
                n += len;
                bo.write(b, off, len);
            }

            @Override
            public void close() {
                byte[] d = bo.toByteArray();
                if (corruptWrites && d.length > 0) {
                    d[d.length / 2] ^= 0x55;
                }
                r.data = d;
            }
        };
    }

    @Override
    public InputStream openInput(PublicItem it) throws StoreException {
        if (failOpenInput) {
            throw new StoreException(StoreException.IO, "open failed");
        }
        return new ByteArrayInputStream(((Row) it.handle).data);
    }

    @Override
    public boolean markPublished(PublicItem it) throws StoreException {
        if (throwOnMark) {
            throw new StoreException(StoreException.PERMISSION, "update denied");
        }
        if (failMarkPublished) {
            return false;
        }
        if (!markLeavesPending) {
            ((Row) it.handle).pending = false;
        }
        return true;
    }

    @Override
    public boolean delete(PublicItem it) {
        if (failDelete) {
            return false;
        }
        return rows.remove((Row) it.handle);
    }

    int count(String dir, boolean pending) {
        int c = 0;
        for (Row r : rows) {
            if (r.dir.equals(dir) && r.pending == pending) {
                c++;
            }
        }
        return c;
    }
}
