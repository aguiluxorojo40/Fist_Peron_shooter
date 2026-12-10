package com.aguiluxorojo.fistperon.export.core;

import java.io.IOException;
import java.io.InputStream;

/** Abre el origen de un archivo (ruta privada o content://). Cada llamada devuelve un flujo nuevo. */
public interface SourceOpener {
    InputStream open(String ref) throws IOException;
}
