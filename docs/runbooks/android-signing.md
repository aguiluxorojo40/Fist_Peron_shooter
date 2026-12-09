# Firma persistente de la APK (Android)

Objetivo: que cada APK de CI se firme con **la misma clave**, para poder instalar encima de la anterior (mismo
`applicationId`, mismo certificado, `versionCode` creciente) sin desinstalar ni perder datos privadas.

Causa del problema anterior: Godot genera un `androiddebugkey` aleatorio en cada runner nuevo, así que cada APK tenía
un certificado distinto. Aquí **no hay fallback a clave aleatoria**: sin secretos o con huella distinta, el build falla.

Regla de seguridad: la clave privada y las contraseñas se generan en TU dispositivo y **nunca** se pegan en chats con IA,
repositorios, logs ni artefactos. Solo la huella SHA-256 (pública) se sube al repo.

## 1. Generar el keystore (Termux, en tu OPPO)

```bash
pkg update && pkg install -y openjdk-17
mkdir -p ~/signing && cd ~/signing && umask 077
# Elige una contraseña larga y guárdala en tu gestor de contraseñas. Store y key password DEBEN ser la misma
# (Godot solo pasa --ks-pass a apksigner). PKCS12 ya fuerza eso.
read -rs -p "Contraseña: " KS_PASS; echo
export KS_PASS
keytool -genkeypair -keystore fps-signing.keystore -storetype PKCS12 -alias fps \
  -keyalg RSA -keysize 4096 -validity 36500 -dname "CN=Fist Peron Shooter" \
  -storepass:env KS_PASS -keypass:env KS_PASS
keytool -list -v -keystore fps-signing.keystore -alias fps -storepass:env KS_PASS | grep -E 'SHA-?256'
```

La línea `SHA256: AA:BB:...` es la huella pública del certificado.

## 2. Backup cifrado (hazlo antes de nada más)

```bash
cd ~/signing
pkg install -y gnupg
gpg --symmetric --cipher-algo AES256 -o fps-signing.keystore.gpg fps-signing.keystore
sha256sum fps-signing.keystore.gpg > fps-signing.keystore.gpg.sha256
```

Guarda `fps-signing.keystore.gpg` (cifrado) en al menos 2 sitios distintos (p. ej. Drive personal + otro dispositivo) y
la frase del gpg + la contraseña del keystore en el gestor de contraseñas. Si se pierde la clave, **todas** las
instalaciones futuras exigirán desinstalar de nuevo.

Prueba de restauración (obligatoria una vez), sin rutas fijas ni rastro: `tools/rescue/keystore_restore_check.sh`
descifra en un directorio `mktemp -d` (bajo `$TMPDIR`, o `$PREFIX/tmp` en Termux; modo 700), compara la huella con la esperada y
borra el temporal y `KS_PASS` al terminar, también ante errores o Ctrl-C:
```bash
read -rs -p "Contraseña keystore: " KS_PASS; echo; export KS_PASS
~/rescate-tools/keystore_restore_check.sh ~/signing/fps-signing.keystore.gpg <HUELLA_ANOTADA> fps   # esperado: "OK: backup restaurable"
unset KS_PASS
```
Credenciales: nunca como argumento de línea de comandos (quedan en `ps`/historial); el `.keystore` sin cifrar no sale de `~/signing`
(el almacenamiento compartido lo leen otras apps con permiso); para el Secret copia `base64 -w0` directo al formulario web y después
vacía el portapapeles (`termux-clipboard-set ""`) y revisa el historial del teclado/portapapeles de ColorOS.

## 3. Secretos en GitHub (a mano, en la web del repositorio)

Crea primero el **Environment** `android-signing` (Settings → Environments) con *Deployment branches* limitado a las ramas
de confianza (p. ej. `main`, `develop`, `integration/**`, `ci/persistent-signing`) y, si quieres, revisores obligatorios.
Guarda los secretos **en ese environment** (Environment secrets), no como secretos de repositorio: así un push o dispatch
desde una rama no permitida no los recibe. Los workflows de PR (`ci.yml`) no usan secretos y `android-apk.yml` no tiene
trigger `pull_request`; el único otro workflow no exporta APK. Nunca añadas `pull_request_target` ni `workflow_run` con acceso al keystore.

Environment secrets:

| Secreto | Valor |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | `base64 -w0 ~/signing/fps-signing.keystore` (copiar al portapapeles con `termux-clipboard-set`) |
| `ANDROID_KEYSTORE_PASSWORD` | la contraseña del keystore |
| `ANDROID_KEY_ALIAS` | `fps` |

Después: `unset KS_PASS`, borra el portapapeles y no pegues estos valores en ningún chat.

## 4. Anclar la huella pública

Sustituye `PENDING` en `tools/ci/signing_cert_sha256.txt` por la huella (64 hex, con o sin `:`) y súbelo por commit/PR.
Mientras ponga `PENDING`, el build falla a propósito.

## 5. Qué comprueba CI en cada build

1. `tools/ci/test_signing.sh`: pruebas offline de las comprobaciones.
2. Las 27 pruebas de `test_signing.sh` son **offline** y no validan una firma sobre una APK real; esa validación ocurre en el paso 3 de este listado, durante el primer build firmado. Los guiones de `tools/rescue/` se prueban aparte (`tools/rescue/tests/run_all.sh`, Linux, simulado).
2b. `install_signing_keystore.sh`: falla si falta algún secreto, si el base64 es inválido, si alias/contraseña no abren el
   keystore, si la clave no abre con la contraseña del store, o si la huella no coincide con la anclada.
3. `verify_apk_signature.sh` tras exportar: `apksigner verify` con esquema v2/v3, un único firmante y huella igual a la anclada.
4. El keystore temporal se borra siempre (`if: always()`).

Variables de Godot 4.7.2 (verificadas en el binario): `GODOT_ANDROID_KEYSTORE_DEBUG_PATH`, `_USER`, `_PASSWORD`.

## 6. Rotación o pérdida

Perder o cambiar la clave hace que Android rechace las actualizaciones (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`); la única forma de instalar la
nueva clave es desinstalar, y **desinstalar destruye los datos privados, no los recupera**. Rescátalos antes con
`docs/runbooks/android-data-rescue.md` y no desinstales hasta que `PASS_INTEGRITY`, `PASS_RECOVERY` y `PASS_OFF_DEVICE` sean PASS.

**Rotación de claves.** Android admite rotación (APK Signature Scheme v3, linaje). El CI fija **una sola** huella (`signing_cert_sha256.txt`) y rechaza
cualquier otra: una rotación legítima exige cambiar esa huella a propósito y reconstruir el linaje con `apksigner rotate`; no es automática.
`tools/rescue/compare_apk_signers.sh` compara los conjuntos de firmantes del APK instalado y del nuevo: *iguales* (0), *disjuntos* (1),
*comparten alguno* (3, **indeterminado**: posible rotación, solo Android decide; `adb install -r` es no destructivo si falla) o ilegibles (2).
Un rechazo de instalación no implica fallo de firma: clasifícalo con `tools/rescue/diagnose_install.sh`.
