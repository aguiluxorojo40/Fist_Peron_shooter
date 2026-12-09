# ADR: firma persistente de APK en CI

- Estado: propuesto (rama `ci/persistent-signing`).
- Contexto: Godot crea un keystore de depuración aleatorio por runner; cada APK tiene certificado distinto, no se puede actualizar encima y se pierden datos privadas.
- Decisión: keystore PKCS12 generado por el propietario en local; secretos `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`; variables `GODOT_ANDROID_KEYSTORE_DEBUG_*`; huella pública anclada en `tools/ci/signing_cert_sha256.txt`; verificación con `apksigner` en cada build.
- Consecuencias: sin secretos o con huella distinta el build falla (nunca firma aleatoria); builds desde forks sin secretos fallan; perder la clave impide actualizar encima (solo se puede instalar desinstalando, lo que destruye los datos privados); la rotación v3 no es automática y exige cambiar la huella anclada.
- Alternativas descartadas: keystore en el repo (clave expuesta); fallback a debug aleatorio (rompe la actualización en silencio).
