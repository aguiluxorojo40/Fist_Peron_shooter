#!/usr/bin/env bash
# MODO INGENIERÍA (Android): genera, FUERA del repositorio, una copia de export_presets.cfg para una APK de depuración
# remota (editor <-> teléfono). No toca export_presets.cfg del repositorio, ni la identidad de firma ni los permisos de la
# APK autónoma: la copia usa otro id de paquete (nunca sustituye la APK instalada) y añade INTERNET, que el depurador remoto
# de Godot necesita para conectarse al editor.
#   Uso: tools/dev/engineering_preset.sh /ruta/destino/export_presets.cfg
set -euo pipefail
OUT="${1:?uso: engineering_preset.sh <destino>}"
SRC="$(dirname "$0")/../../export_presets.cfg"
sed -e 's|^package/unique_name="\(.*\)"|package/unique_name="\1.eng"|' \
    -e 's|^package/name="\(.*\)"|package/name="\1 (ENG)"|' \
    -e 's|^permissions/internet=false|permissions/internet=true|' \
    -e 's|^export_path=.*|export_path="build/android/FistPeron-engineering-debug.apk"|' "$SRC" >"$OUT"
grep -q '^package/unique_name=".*\.eng"' "$OUT" || { echo "id de paquete no modificado" >&2; exit 1; }
grep -q '^permissions/internet=true' "$OUT" || { echo "INTERNET no activado" >&2; exit 1; }
# Nada más cambia: el diff debe tocar solo esas cuatro líneas.
changed="$(diff <(cat "$SRC") "$OUT" | grep -c '^>' || true)"
[ "$changed" -eq 4 ] || { echo "se esperaban 4 líneas cambiadas, hay $changed" >&2; exit 1; }
echo "Preset de ingeniería escrito en $OUT (paquete .eng, INTERNET=true). Uso: copiarlo a un checkout temporal y exportar con --export-debug \"Android\"."
echo "Depuración remota: Debug > Deploy with Remote Debug en el editor, o --remote-debug tcp://IP:6007 en la APK."
