# Rescate de datos de la app desde el propio móvil (Termux + ADB inalámbrico, sin PC ni root)

> **Estado de la evidencia.** Los guiones de `tools/rescue/` están probados **solo en Linux con un `adb` simulado**
> (`tools/rescue/tests/run_all.sh`). Nada de esto se ha ejecutado todavía en el OPPO: toybox, `adb exec-out`, ColorOS y Termux
> reales son **pendientes de validación física**. Procedimiento guiado paso a paso: `android-physical-protocol.md`.

## Principios
1. **Solo lectura** sobre la app. No se desinstala, no se borra, no se borra caché ni se hace `pm clear`.
2. **Desinstalar NO recupera datos.** Desinstalar **destruye** los datos privados de la app, accesibles o no. Un dato que hoy no se puede
   leer seguirá sin poder leerse y además se perderá. La desinstalación solo es una decisión posterior, tuya, cuando
   `PASS_INTEGRITY`, `PASS_RECOVERY` y `PASS_OFF_DEVICE` sean los tres PASS, y aun así es irreversible.
3. **No existe un PASS global.** Tres veredictos independientes:
   | Veredicto | Significa | Lo concede |
   |---|---|---|
   | `PASS_INTEGRITY` | Cada archivo copiado coincide en tamaño y SHA-256 con el origen, la app no se movió durante el rescate y los inventarios inicial y final son idénticos. | `termux_rescue.sh` |
   | `PASS_RECOVERY` | Además no queda dato relevante sin recuperar: nada inaccesible, ilegible, con nombre no soportado ni ZIP dañado en origen; se alcanzó el mínimo esperado. | `termux_rescue.sh` |
   | `PASS_OFF_DEVICE` | El manifiesto (hashes del **origen**) se reverifica sobre una copia fuera del móvil. | `verify_manifest.sh` |
   `PASS_RECOVERY` puede ser `INCOMPLETE` (p. ej. almacenamiento externo inaccesible): no es PASS.
4. **Corrupción en origen ≠ corrupción en transferencia.** `CORRUPCION_EN_TRANSFERENCIA` (la copia no coincide con el origen: se descarta y
   se reintenta) frente a `ZIP_CORRUPTO_EN_ORIGEN` (la copia es idéntica al origen, pero el ZIP ya estaba dañado en el móvil: no se arregla copiando).

## 1. Preparar Termux y los guiones
Termux de F-Droid (no Play Store).
```bash
pkg update -y && pkg install -y android-tools coreutils unzip zip openjdk-17 gnupg apksigner git
termux-setup-storage
```
Guiones: `tools/rescue/` de la rama `ci/persistent-signing`. Sin PC: descárgalos desde el navegador del móvil a *Descargas* y cópialos:
```bash
mkdir -p ~/rescate-tools && cp ~/storage/downloads/{termux_rescue,verify_manifest,compare_apk_signers,diagnose_install,keystore_restore_check}.sh ~/rescate-tools/
chmod +x ~/rescate-tools/*.sh
cd ~/rescate-tools && sha256sum *.sh        # compara con tools/rescue/SHA256SUMS (y con los hashes del informe, por otro canal)
```

## 2. Depuración inalámbrica
Ajustes → Opciones de desarrollador → Depuración inalámbrica (necesita Wi-Fi). Si tu ROM no la ofrece, **para aquí**: no hay alternativa que
no necesite un PC o root (ver sección 7).
```bash
adb pair localhost:<PUERTO_VINCULACION>
adb connect localhost:<PUERTO_DEPURACION>
adb get-state                              # esperado: device
```

## 3. ¿Es la app accesible? (no se asume)
```bash
P=com.aguiluxorojo.fistperon
adb shell dumpsys package $P | grep -iE "versionCode|flags=|pkgFlags="     # DEBUGGABLE en la lista = run-as debería funcionar
adb shell run-as $P id                     # esperado: uid=...   ; "not debuggable" => ver sección 7
```

## 4. Rescate (app cerrada; no la abras durante el proceso)
```bash
EXPECT_AUDIT_ZIPS=<n que sabes que existen> FORCE_STOP=1 ~/rescate-tools/termux_rescue.sh; echo "salida: $?"
cat ~/storage/downloads/FPS/rescate/meta/RESULT.txt
```
Reejecutar es seguro e idempotente (carpeta fija, sin timestamp). Copia a `X.partial`, publica con `mv` solo tras verificar tamaño y SHA-256, borra
`.partial` huérfanos al empezar y rehace cualquier archivo final que no coincida. Cubre **todo** `/data/data/<pkg>/` salvo `cache/` y
`code_cache/` (exclusión documentada en `RESULT.txt`; `INCLUDE_CACHE=1` para incluirlas) más, si `adb shell` puede leerlos,
`/sdcard/Android/data/<pkg>` y `/sdcard/Android/media/<pkg>`. Si el externo es inaccesible queda `PASS_RECOVERY=INCOMPLETE` hasta que revises
la carpeta y lo aceptes explícitamente con `ACK_EXTERNAL_EXCLUDED=1` (queda registrado en `meta/exclusiones.txt`).
La app se vigila (`pidof`) al inicio, antes de cada archivo y antes/después del inventario final: si arranca, `APP_INICIADA_DURANTE_RESCATE`.
Esto **detecta** pero no puede impedir que la lances: no toques la app ni abras notificaciones suyas mientras corre.

## 5. Fuera del dispositivo
Genera `MANIFEST.sha256`/`MANIFEST.meta` con los hashes calculados en el **origen**. Anota por otro canal (mensaje a ti mismo, nota) el `manifest_sha256`
de `meta/resumen.txt`.
```bash
cd ~/storage/downloads/FPS && zip -r -0 rescate.zip rescate      # luego súbelo a tu nube / compártelo con otro dispositivo
```
En el otro dispositivo (o descargándolo de nuevo a una ruta distinta), descomprime y:
```bash
unzip rescate.zip -d copia && ~/rescate-tools/verify_manifest.sh copia/rescate <manifest_sha256_anotado>
```
`PASS_OFF_DEVICE=PASS` exige: todos los hashes del manifiesto, recuento de archivos y bytes idénticos al origen, ningún `.partial`, ZIP válidos
y que no sea la carpeta original (misma máquina y ruta). Limitación: la comprobación de "no es el original" es heurística (nombre de máquina + ruta).
Un viaje de ida y vuelta por la nube valida lo que hay en la nube, no que el original siga existiendo.

## 6. Cuándo parar
Cualquier `FAIL`/`INCOMPLETE` no resuelto, `PASS_OFF_DEVICE` sin PASS, `run-as` no disponible o dudas: **no desinstales ni borres nada**. Informa del contenido de `meta/RESULT.txt`.

## 7. Si `run-as` no está disponible ("not debuggable")
No hay una vía soportada, sin root ni PC, para leer los ZIP privados históricos. Ni Shizuku ni ADB desde PC eluden `run-as`, y **desinstalar no los
recupera: los destruye**. Lo que sí existe en la versión instalada (por lectura del código de abcc2b4, pendiente de comprobar en el móvil):
- Cada auditoría intentó copiarse a Descargas (`visual_audit.gd:1258-1260`; la pausa mostraba "Downloads copy OK/FAILED"). Busca copias ya existentes:
  `find ~/storage/downloads -iname 'visual_audit_*.zip' -exec ls -l {} +` y valídalas con `unzip -tq`.
- Botón COPY LOG: últimas 200 líneas del log al portapapeles (solo log).
- Una auditoría nueva genera un ZIP nuevo en Descargas (dato nuevo, no histórico).
Nada más. Los datos privados históricos no accesibles quedan perdidos si se desinstala; decidir con esa información.

## 8. Errores frecuentes y recuperación
| Síntoma | Qué hacer |
|---|---|
| `adb: no devices` / `offline` | Reactivar Depuración inalámbrica y repetir `adb pair`/`connect` (los puertos cambian). |
| Termux se cierra a mitad | Desactivar optimización de batería para Termux y reejecutar `termux_rescue.sh` (reanuda). |
| `APP_INICIADA_DURANTE_RESCATE` | Forzar detención de la app y reejecutar; se recalcula el inventario. |
| `CORRUPCION_EN_TRANSFERENCIA` | Reejecutar; si persiste, probar `adb disconnect/connect` y otra red Wi-Fi. |
| `ZIP_CORRUPTO_EN_ORIGEN` | La copia es fiel; el ZIP ya estaba dañado. Conservarlo e informar. |
| `nombres con caracteres no soportados` | El guion rechaza nombres fuera de `[A-Za-z0-9._/@+=,:-]`; copiar ese archivo a mano y documentarlo. |
| `el sh/toybox del dispositivo no soporta…` | Toybox distinto al esperado: parar y enviar la salida; no usar el guion. |

## Limitaciones
Hashes del origen calculados en el propio dispositivo: protegen contra truncado/corrupción de transporte, no contra daño previo. No se recuperan
nombres de archivo fuera del alfabeto soportado. `/sdcard/Android/obb` no se cubre. Los guiones no se ejecutan en CI.
