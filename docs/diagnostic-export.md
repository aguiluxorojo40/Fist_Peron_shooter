# DiagnosticExportService — exportación autónoma a Download/FPS/

Rama `feat/diagnostic-export` (apilada sobre `ci/persistent-signing`). Sin ADB, PC ni root.

## Qué hace
- **Primer arranque tras actualizar** (en Android, fuera de gameplay): detecta todos los ZIP históricos privados
  (`user://visual_audit/*.zip`, logs rotados), los publica en `Download/FPS/` numerados cronológicamente
  (`VA001.zip`…), verifica SHA-256 origen/destino y escribe `index.json`. Hilo único de baja prioridad; sin timers.
- **Auditorías nuevas**: `VisualAudit` avisa al servicio (`notify_new_file`); sustituye la copia directa que fallaba.
- **Diario** `user://diagnostics/export_journal.json` (escritura atómica + `.bak`): contadores persistentes, entradas por
  SHA-256 (sin duplicados), estados `pending/exported/failed`, intentos, errores, builds vistos. Los números se asignan una vez y se
  journalizan *antes* de copiar; tras una interrupción se reutiliza el mismo número.
- **Importación de archivos recuperados a mano**: «Importar Download/FPS» (lectura directa si Android lo permite) y
  «Importar archivos (SAF)» (selector nativo). Los ya publicados con nombre `VAnnn` se adoptan sin copiarlos.
- **Panel «DIAGNÓSTICOS»** (Pausa → DIAGNÓSTICOS): ejecutar auditoría, historial, exportar todo/pendientes/seleccionado,
  reintentar, compartir (Intent `ACTION_SEND` con URI de MediaStore), importar, paquete DIAG, log actual, ubicación,
  autoprueba Android y herramientas A→B.
- Originales: solo lectura; nunca se borran ni se ocultan resultados FAIL.

## Instalación / uso
Nada que instalar: es un autoload (`DiagnosticExport`). En escritorio queda inerte (los tests crean sus propias instancias).
En Android se activa solo. Ubicación: Archivos → Descargas → FPS.

## Pruebas
`tools/ci/run_tests.sh` → 1906 aserciones (1805 previas + 101 del exportador), 0 fallos. Cubren numeración, recuperación
histórica, duplicados, persistencia, diario corrupto/perdido, interrupción, falta de espacio, cancelación, integridad
(SHA), colisiones tras reinstalación, importación manual, concurrencia (hilos), gating de gameplay, pausa A→B y panel.

**Limitación clave:** todo esto usa `FilesystemExportBackend`. **La integración Android (MediaStore vía JavaClassWrapper)
NO está validada**: ningún test Linux puede ejercitarla. No se declara validada hasta ejecutar la autoprueba en el OPPO.

## JavaClassWrapper vs plugin nativo (decisión por evidencia)
Botón «Autoprueba Android» (`AndroidMediaStoreBackend.selftest`): comprueba runtime, insertar+escribir 300 KB con
`IS_PENDING`, SHA-256 de lectura, listado, detección de colisión y borrado propio. Criterio:
- Las 6 comprobaciones OK en el dispositivo → se mantiene JavaClassWrapper.
- Cualquier FAIL (constructores `new`, sobrecargas, `/proc/self/fd`, `startActivity`) → se implementa plugin Gradle nativo
  (cambia `export_presets.cfg` y CI; requiere autorización aparte). El resultado queda en `runtime.log` (`diagnostic_export.selftest`).

## Limitaciones conocidas
- MediaStore solo muestra a la app los ficheros que ella creó: tras reinstalar no ve `Download/FPS/` previo. Se evita pisar
  nombres detectando la colisión al insertar (MediaStore renombra a `VA001 (1)`) y subiendo el número; no se puede
  deduplicar contra ficheros invisibles (de ahí el import SAF).
- `FileAccess` sobre URIs `content://` del selector SAF no está verificado en Godot 4.7.2/Android.
- La auto-lectura de `/proc/self/fd/<n>` en MediaStore (FUSE) es una hipótesis a confirmar con la autoprueba.
- Si el APK instalado no es el mismo firmante, el servicio no puede leer los datos antiguos (la actualización es imposible): ver `docs/runbooks/`.
- `runtime.log` vivo se omite del escaneo automático (crece); se exporta como copia desde el panel.

## Campaña física A→B (preparada, no ejecutada)
Requisitos: Secrets y huella reales configurados; builds A y B de commits distintos (el `versionName` incluye `.r<run>`),
misma firma, `versionCode` creciente.
0. Antes de nada: rescate completo con `PASS_INTEGRITY`, `PASS_RECOVERY` y `PASS_OFF_DEVICE` (docs/runbooks/android-physical-protocol.md). Desinstalar **destruye** los datos privados; nunca los recupera.
1. Instalar APK A (la primera vez exige desinstalar la actual, lo que borra sus datos privados: solo con el punto 0 cumplido y por decisión tuya). Abrir DIAGNÓSTICOS → «Autoprueba Android» (anotar resultado).
2. «Crear auditoría A→B»: crea una auditoría privada de prueba y activa la pausa de este build (NO se exporta). Crear también una partida y cambiar ajustes de calidad.
3. Cerrar la app. Instalar APK B **encima, sin desinstalar** (si Android lo rechaza, clasifica el motivo con `tools/rescue/diagnose_install.sh`: solo `FIRMA` indica certificado distinto; `compare_apk_signers.sh` lo predice antes).
4. Abrir B: el diario muestra 2 builds; la auditoría de A se recupera sola a `Download/FPS/visual_audit/VA00n.zip`; comprobar partida/ajustes intactos, SHA-256 en `index.json`, sin duplicados.
5. Repetir: nuevo export, «Exportar todo» (sin duplicados), matar la app durante una exportación y reabrir (reanuda), compartir un ZIP desde el panel.
