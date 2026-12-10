#!/usr/bin/env bash
# Compila el plugin Android v2 "FpsExport" (android_plugin/) y copia los AAR a addons/fps_export/bin/.
# Ejecuta antes las pruebas unitarias JVM del algoritmo de publicación (RUN_UNIT_TESTS=0 para omitirlas).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root/android_plugin"

tasks=(":fps_export:assembleDebug" ":fps_export:assembleRelease")
if [ "${RUN_UNIT_TESTS:-1}" = "1" ]; then
  tasks=(":fps_export:testDebugUnitTest" "${tasks[@]}")
fi
./gradlew --no-daemon --console=plain "${tasks[@]}"

out="$root/addons/fps_export/bin"
mkdir -p "$out"
for variant in debug release; do
  aar="fps_export/build/outputs/aar/fps_export-${variant}.aar"
  test -s "$aar" || { echo "::error::falta $aar" >&2; exit 1; }
  cp "$aar" "$out/FpsExport.${variant}.aar"
done
ls -l "$out"
