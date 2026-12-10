package com.aguiluxorojo.fistperon.export;

import android.content.ContentResolver;
import android.content.Context;
import android.net.Uri;
import com.aguiluxorojo.fistperon.export.core.SourceOpener;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;

/** Origen: ruta absoluta del almacenamiento privado, o content:// (SAF / FileProvider). */
final class AndroidSourceOpener implements SourceOpener {
    private final Context context;

    AndroidSourceOpener(Context context) {
        this.context = context;
    }

    @Override
    public InputStream open(String ref) throws IOException {
        if (ref.startsWith("content://")) {
            ContentResolver cr = context.getContentResolver();
            InputStream in = cr.openInputStream(Uri.parse(ref));
            if (in == null) {
                throw new FileNotFoundException(ref);
            }
            return in;
        }
        File f = new File(ref);
        if (!f.isFile()) {
            throw new FileNotFoundException(ref);
        }
        return new FileInputStream(f);
    }
}
