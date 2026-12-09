# Protocolo físico guiado (solo Android: Termux + ADB inalámbrico, sin PC)

Cada fase: **Comando → Esperado → PARAR si → Recuperación**. No se presupone que la app sea debuggable, que haya root ni que ColorOS permita
cada operación. Todo lo de aquí está **pendiente de validación en el dispositivo**; los guiones solo se han probado en Linux con `adb` simulado.
**Regla global: nada de desinstalar, `pm clear`, borrar datos ni borrar la carpeta de rescate hasta que las tres fases R4–R6 den PASS.**
Registra cada salida (captura o texto) para el informe.

## Fase R0 — Entorno
```bash
pkg update -y && pkg install -y android-tools coreutils unzip zip gnupg openjdk-17 apksigner
termux-setup-storage; ls ~/storage/downloads | head -3
mkdir -p ~/rescate-tools && cp ~/storage/downloads/{termux_rescue,verify_manifest,compare_apk_signers,diagnose_install,keystore_restore_check}.sh ~/rescate-tools/ && chmod +x ~/rescate-tools/*.sh
cd ~/rescate-tools && sha256sum *.sh
```
- Esperado: `ls` lista tus archivos; 5 hashes que coinciden con `tools/rescue/SHA256SUMS` y con el informe de entrega.
- **PARAR si** falta algún paquete o un hash no coincide (script alterado o versión distinta).
- Recuperación: `pkg update`; reinstalar Termux desde F-Droid; volver a descargar el script.

## Fase R1 — ADB inalámbrico
Ajustes → Opciones de desarrollador → Depuración inalámbrica (Wi-Fi, no datos móviles).
```bash
adb pair localhost:<PUERTO_VINCULACION>      # introduce el código de 6 dígitos
adb connect localhost:<PUERTO_DEPURACION>
adb get-state
```
- Esperado: `Successfully paired`, `connected to ...`, `device`.
- **PARAR si** no existe el menú, falla el emparejamiento o el estado es `offline`/`unauthorized`. Si el menú no existe en tu ROM: no hay vía sin PC (informa).
- Recuperación: desactivar/activar Depuración inalámbrica (los puertos cambian), `adb kill-server`, repetir; si ColorOS la desactiva al apagar pantalla, mantener pantalla encendida.

## Fase R2 — ¿Qué se puede hacer con la app? (diagnóstico, no destructivo)
```bash
P=com.aguiluxorojo.fistperon
adb shell pm path $P ; adb shell dumpsys package $P | grep -iE "versionCode|versionName|flags=|pkgFlags="
adb shell run-as $P id
```
- Esperado (camino A): `uid=...` en `run-as` (y `DEBUGGABLE` en las flags).
- Camino B: `run-as: package not debuggable`. **PARAR el rescate por ADB.** Ni Shizuku ni ADB desde PC lo eluden y **desinstalar destruye los datos, no los recupera**. Sigue en R2b.
- **PARAR si** `pm path` no devuelve nada (paquete no instalado o nombre distinto).

### R2b — Alternativas soportadas por la app instalada (solo camino B)
```bash
find ~/storage/downloads -iname 'visual_audit_*.zip' -exec ls -l {} +
for z in ~/storage/downloads/visual_audit_*.zip; do unzip -tq "$z" && echo "OK $z"; done
```
- Esperado: copias que dejó la propia app en Descargas (si su copia dijo OK). Cópialas a `~/storage/downloads/FPS/rescate_descargas/` y súbelas.
- Botón COPY LOG de la pausa para logs. No hay más. **Decisión sobre qué se pierde: tuya, informada; no automática.**

## Fase R3 — Cerrar la app
Ajustes → Apps → Fist Peron Shooter → Forzar detención. No volver a abrirla ni tocar sus notificaciones.
```bash
adb shell pidof $P; echo "rc=$?"      # esperado: sin salida y rc=1
```
- **PARAR si** imprime un PID. Recuperación: Forzar detención de nuevo; o `FORCE_STOP=1` en R4.

## Fase R4 — Rescate (camino A)
```bash
EXPECT_AUDIT_ZIPS=<cuántas auditorías sabes que existen> FORCE_STOP=1 ~/rescate-tools/termux_rescue.sh; echo "salida: $?"
```
- Esperado: `Inventario inicial[int]: N archivos...`, `Copiados: ...`, y al final tres líneas `PASS_INTEGRITY=PASS`, `PASS_RECOVERY=PASS`, `PASS_OFF_DEVICE=PENDING`; salida 0.
- **PARAR si** cualquier otra combinación. Interpretación:
  - `PASS_INTEGRITY=FAIL` (`CORRUPCION_EN_TRANSFERENCIA`, `APP_INICIADA_DURANTE_RESCATE`, cambio durante el rescate): reejecutar el mismo comando; si persiste, informar.
  - `PASS_RECOVERY=FAIL` (`ZIP_CORRUPTO_EN_ORIGEN`, nombre no soportado, faltan auditorías esperadas, `inventario VACIO`): la copia es fiel pero hay datos no utilizables o no copiados; **no desinstalar**; informar.
  - `PASS_RECOVERY=INCOMPLETE` (almacenamiento externo inaccesible): revisar `~/storage/downloads/FPS/rescate/meta/exclusiones.txt` y la carpeta en el gestor de archivos; solo si es irrelevante, reejecutar con `ACK_EXTERNAL_EXCLUDED=1`.
  - `run-as NO disponible` / `adb ... device`: volver a R1/R2.
- Recuperación general: es **reanudable**; reejecutar converge. No borrar `~/storage/downloads/FPS/rescate`.

## Fase R5 — Sacar una copia del dispositivo
```bash
cat ~/storage/downloads/FPS/rescate/meta/resumen.txt        # anota manifest_sha256 FUERA del móvil (mensaje a otra persona/equipo)
cd ~/storage/downloads/FPS && zip -r -0 rescate.zip rescate && sha256sum rescate.zip
```
Sube `rescate.zip` a tu nube o envíalo a otro dispositivo (compartir de Android).
- **PARAR si** la subida falla o el tamaño remoto difiere. Recuperación: repetir con Wi-Fi estable.

## Fase R6 — Reverificar fuera del dispositivo
En otro dispositivo con Termux (o descargando de nuevo desde la nube a una ruta nueva en este móvil):
```bash
unzip rescate.zip -d copia && ~/rescate-tools/verify_manifest.sh copia/rescate <manifest_sha256_anotado>
```
- Esperado: `PASS_OFF_DEVICE=PASS`, salida 0.
- **PARAR si** `FAIL`: `FALTA en la copia`, `CORRUPCION_EN_TRASLADO...`, `recuento distinto`, `LA_COPIA_ES_LA_ORIGINAL`. Recuperación: volver a subir/descargar; nunca borrar el original.
- Con R4 y R6 en PASS tienes un respaldo. **La desinstalación sigue siendo una decisión aparte, irreversible; no se ejecuta en este protocolo.**

## Fase R7 — Compatibilidad de firma antes de instalar un APK (no destructiva)
Descarga el artefacto de Actions (zip) en el navegador del móvil, descomprímelo en Termux y obtén el APK instalado:
```bash
unzip ~/storage/downloads/<artefacto>.zip -d ~/apk && ls ~/apk
adb shell pm path $P        # package:/data/app/.../base.apk
adb pull <ruta_base.apk> ~/instalado.apk
~/rescate-tools/compare_apk_signers.sh ~/instalado.apk ~/apk/FistPeron-debug.apk; echo "salida: $?"
```
- Esperado: `0` (mismo conjunto de firmantes). `1` (disjuntos): Android rechazará; **no instales encima**. `3` (indeterminado, posible rotación): puedes probar R8. `2`: APK ilegible, no concluir.
- **PARAR si** `1` o `2`. Recuperación: comprobar el hash del APK; reconstruir con la firma correcta (Fase siguiente del proyecto, no aquí).

## Fase R8 — Actualizar encima (sin desinstalar) y clasificar el resultado
Solo con R4–R6 en PASS y tu autorización de instalar:
```bash
adb install -r ~/apk/FistPeron-debug.apk 2>&1 | tee ~/instalacion.txt
~/rescate-tools/diagnose_install.sh "$(cat ~/instalacion.txt)"
```
- Esperado: `Success` → `OK`. Cualquier otro texto: la categoría indica la causa. Solo `FIRMA` implica certificado distinto; `VERSIONCODE`, `ESPACIO`, `POLITICA` (ColorOS), `VERIFICACION` (Play Protect), `APK DANADO`, `SDK`, `ABI` **no** son fallos de firma.
- `adb install -r` no borra datos si falla. **Jamás** usar `adb uninstall` ni `pm clear` aquí.
- **PARAR si** `FIRMA`: no continuar; los datos siguen intactos.

## Fase R9 — Campaña A→B
Continúa con el checklist de `docs/diagnostic-export.md` (autoprueba Android, MediaStore, SAF, compartir, SHA-256, históricos, numeración, duplicados,
interrupciones, partidas/ajustes, actualización sin desinstalar, gameplay). Cada punto: PASS/FAIL con captura. La integración Android **no** está
validada hasta completar esa campaña en el dispositivo.
