# Informe de traspaso — firma persistente y DiagnosticExportService

Ramas: `ci/persistent-signing` (d0295e7, 01dde76) → `feat/diagnostic-export` (e375745, e7f0af2). Base abcc2b4. Sin PR, sin merge, sin APK.

## Hecho y verificado
- Workflow con instalación de keystore desde Secrets (environment `android-signing`), verificación de firma v2/v3 con huella anclada, borrado del keystore. Falla si faltan secretos; sin fallback aleatorio. Único otro workflow (`ci.yml`) no exporta APK ni usa secretos; `android-apk.yml` no tiene trigger de PR.
- `tools/ci/test_signing.sh`: 27 pruebas **offline** (no validan firma de APK real).
- Exportador: 1906 aserciones, 0 fallos (2 ejecuciones consecutivas), con backend de ficheros.
- `signing_cert_sha256.txt` sigue en `PENDING`.

## NO validado
- Integración Android (MediaStore/JavaClassWrapper, `/proc/self/fd`, share, SAF): sin dispositivo; solo existe la autoprueba en el panel.
- Firma real: pendiente de Secrets y huella del propietario.
- Los 2 FAIL de la auditoría 12-19-01 siguen sin identificar (hace falta el ZIP recuperado). Nada se ha modificado para ocultarlos.
- Hipótesis de causa raíz (keystore aleatorio por run) aún sin confirmar con certificados de APK reales.

## Siguiente
1. Propietario: keystore en Termux, Secrets en el environment, huella pública, rescate de datos (docs/runbooks).
2. Autorizar dispatch de APK A; ejecutar autoprueba Android; decidir JavaClassWrapper vs plugin.
3. Campaña A→B (docs/diagnostic-export.md).
