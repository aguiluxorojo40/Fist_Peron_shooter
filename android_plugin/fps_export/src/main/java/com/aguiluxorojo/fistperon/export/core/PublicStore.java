package com.aguiluxorojo.fistperon.export.core;

import java.io.InputStream;
import java.io.OutputStream;
import java.util.List;

/**
 * Almacén público abstracto. Todas las rutas son relativas a Download/ (p. ej. "FPS/visual_audit").
 * Las filas pendientes SIEMPRE se incluyen en find/list para poder limpiarlas.
 */
public interface PublicStore {
    List<PublicItem> findAll(String relDir, String name) throws StoreException;

    List<PublicItem> list(String relDir) throws StoreException;

    /** Todas las filas cuya carpeta es relDirPrefix o cuelga de ella. */
    List<PublicItem> listPrefix(String relDirPrefix) throws StoreException;

    /** Inserta una fila pendiente. El nombre devuelto puede diferir (el sistema renombra colisiones). */
    PublicItem createPending(String relDir, String name, String mime) throws StoreException;

    OutputStream openOutput(PublicItem item, boolean truncate) throws StoreException;

    InputStream openInput(PublicItem item) throws StoreException;

    /** Quita IS_PENDING. Devuelve true SOLO si exactamente una fila fue actualizada. */
    boolean markPublished(PublicItem item) throws StoreException;

    /** true si se borró la fila. */
    boolean delete(PublicItem item) throws StoreException;
}
