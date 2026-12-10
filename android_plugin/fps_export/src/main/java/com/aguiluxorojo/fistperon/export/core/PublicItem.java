package com.aguiluxorojo.fistperon.export.core;

/** Fila del almacén público (MediaStore u otro). {@code handle} es opaco para el motor. */
public final class PublicItem {
    public final Object handle;
    public final String relDir;
    public final String name;
    public final long size;
    public final boolean pending;

    public PublicItem(Object handle, String relDir, String name, long size, boolean pending) {
        this.handle = handle;
        this.relDir = relDir;
        this.name = name;
        this.size = size;
        this.pending = pending;
    }

    @Override
    public String toString() {
        return relDir + "/" + name + (pending ? " [pending]" : "") + " (" + size + " B)";
    }
}
