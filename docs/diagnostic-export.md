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

## Backend nativo Android (plugin v2 `FpsExport`)
Sustituye al intento anterior con `JavaClassWrapper` (descartado: `query` con tipos incompatibles, `delete(uri, null, null)`,
lectura por `/proc/self/fd`, `update` sin comprobar el resultado). Código en `android_plugin/` (Java, AGP 8.6.1 como la
plantilla de Godot 4.7.2); GDScript solo intercambia `String`/`int`/`bool` y recibe JSON, sin tipos Java.

- `core/ExportEngine` (Java puro, probado en JVM): insertar fila `IS_PENDING=1` → copiar por flujos con SHA-256 → releer la fila
  y comparar hash+tamaño → quitar `IS_PENDING` **comprobando que se actualizó exactamente una fila** → volver a consultar y
  exigir fila no pendiente con el tamaño esperado. Cualquier fallo borra la fila pendiente propia. Nunca devuelve `ok` sin
  esa verificación. Errores explícitos: `no_space`, `collision`, `verify_failed`, `publish_failed`, `cancelled`,
  `source_unreadable`, `source_changed`, `permission`, `io`, `unsupported_api` (Android < 10).
- `MediaStoreDownloads`: `ContentResolver` + `MediaStore.Downloads`; consultas con `Bundle` y filas pendientes incluidas.
- Entradas pendientes dejadas por la APK B: se borran antes de publicar (si no, MediaStore renombraría a `VA001 (1).zip`) y
  `cleanup_pending()` las elimina de `Download/FPS/**`.
- Índice público: se reemplaza en el sitio con relectura; **nunca se borra antes de escribir** el nuevo.
- Compartir (`ACTION_SEND` + `ClipData` + permiso de lectura temporal) y «Abrir ubicación» son nativos.
- Empaquetado: la exportación pasa a **Gradle** (`gradle_build/use_gradle_build=true`). `tools/ci/build_android_plugin.sh`
  compila los AAR (y ejecuta las pruebas JVM), `tools/ci/install_android_build_template.sh` instala la plantilla Gradle de
  Godot, `addons/fps_export/` (solo editor) registra el AAR y `tools/ci/verify_apk_plugin.sh` exige que el APK lo contenga.
  La firma persistente no cambia: Godot pasa el keystore fijado a Gradle y `verify_apk_signature.sh` sigue comparando la
  huella con la anclada (si Gradle no firmara con él, el flujo falla cerrado).

### Migración del diario (APK B → C)
`BACKEND_GEN=2`. Un diario sin esa marca se **reverifica una vez** contra el árbol público real: toda entrada «exportada»
cuya copia no exista, siga pendiente o tenga otro SHA-256 vuelve a «pendiente» (mismo identificador) y se republica desde el
original privado; los contadores de intentos se reinician. Un error de almacenamiento no es un veredicto: no degrada nada y
la migración se reintenta en la siguiente ejecución. La interfaz ya mostraba como fallo cualquier «exportado» sin
`dest_sha == sha`; el índice público solo lista entradas verificadas.

## Pruebas
- `tools/ci/run_tests.sh` → 2067 aserciones (1952 previas + 115 del puente nativo y de las correcciones del servicio), 0 fallos.
  Cubren numeración, recuperación histórica, duplicados, persistencia, diario corrupto/perdido, interrupción, falta de espacio,
  cancelación, integridad (SHA), colisiones tras reinstalación, importación manual, concurrencia, gating de gameplay, pausa A→B,
  panel y tarjeta de pausa, y (`tests/native_backend_tests.gd`) el puente con un plugin simulado, respuestas vacías o mal
  formadas, índices públicos vacíos/corruptos, directorios inexistentes y la migración del diario.
- JVM (`android_plugin/fps_export/src/test`): 26 pruebas del algoritmo con un MediaStore simulado (update que no afecta filas,
  fila que sigue pendiente, relectura corrupta, disco lleno, pendientes huérfanos, colisión/renombrado, cancelación, índice).
- Instrumentadas (`src/androidTest`, workflow `android-plugin.yml`, emulador API 29 y 34): MediaStore real.

**Limitación:** la validación en el OPPO sigue siendo manual (autoprueba, exportación automática, abrir ubicación, compartir).

## Limitaciones conocidas
- MediaStore solo muestra a la app los ficheros que ella creó: tras reinstalar no ve `Download/FPS/` previo. Se evita pisar
  nombres detectando la colisión al insertar (MediaStore renombra a `VA001 (1)`) y subiendo el número; no se puede
  deduplicar contra ficheros invisibles (de ahí el import SAF).
- `FileAccess` sobre URIs `content://` del selector SAF no está verificado en Godot 4.7.2/Android.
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

## Menú de pausa: estado de la exportación (APK C)

Tras una auditoría, el menú de pausa muestra una tarjeta que sigue al servicio por señales (`entry_updated`, `changed`),
sin temporizadores. Estados, en orden:

| Fase del servicio | Texto | Acciones |
|---|---|---|
| `generated` | AUDITORÍA GENERADA: falta exportarla | EXPORTAR AHORA |
| `unavailable` | …la exportación no está disponible en esta plataforma | — |
| `pending` | EXPORTACIÓN PENDIENTE: se publicará como VA00N.zip | — |
| `exporting` | EXPORTANDO VA00N.zip… | — |
| `exported` | EXPORTADA Y VERIFICADA (SHA-256): VA00N.zip | ABRIR UBICACIÓN, COMPARTIR |
| `failed` | ERROR DE EXPORTACIÓN: motivo | REINTENTAR |

- `exported` solo se informa si el journal dice exportado **y** el SHA-256 leído de la copia publicada (`dest_sha`) es
  el del original; si no, la fase es `failed` con `verify_mismatch`.
- Nombre público y ruta (`Download/FPS/visual_audit/VA00N.zip`) salen del servicio (`describe_origin`), no del nombre largo
  del ZIP. Las rutas privadas (`/data/data/...`, `user://`) solo aparecen en «DETALLES TÉCNICOS», plegado por defecto.
- ABRIR UBICACIÓN: `Intent.ACTION_VIEW` sobre la URI de documento de la carpeta (`vnd.android.document/directory`) y, si
  ningún gestor la resuelve, la pantalla de Descargas del sistema (`ACTION_VIEW_DOWNLOADS`). Sin permisos. **No validado en
  dispositivo**: la autoprueba lista qué intents resuelve el teléfono y el botón es la prueba real. Android 11+ puede
  ocultar el gestor a `resolveActivity`; en ese caso se envía igualmente y la nota mantiene la ruta textual visible.
- El menú respeta el área segura (`SafeArea`) con margen de 16 px y se escala uniformemente (mínimo 0,55) si no cabe. Los
  controles táctiles de combate se ocultan mientras el menú está abierto y se restauran al reanudar.
- Pruebas: `tests/diagnostic_export_tests.gd` (`_t_phases_and_signals`, `_t_pause_card`, `_t_pause_layout`,
  `_t_mobile_controls_during_pause`). Validan lógica y geometría en headless; **no** sustituyen la comprobación física.
