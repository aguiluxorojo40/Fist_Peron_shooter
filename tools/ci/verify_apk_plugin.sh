#!/usr/bin/env bash
# Comprueba que el APK exportado contiene el plugin nativo FpsExport: registro v2 en el manifiesto y las clases en el
# dex. Falla si falta cualquiera (una APK sin exportador nativo NO debe publicarse).
set -euo pipefail

apk="${1:?uso: verify_apk_plugin.sh <apk>}"
aapt2="${AAPT2:-${ANDROID_HOME:-}/build-tools/35.0.0/aapt2}"
test -s "$apk"
test -x "$aapt2" || { echo "::error::aapt2 no encontrado en $aapt2" >&2; exit 1; }

manifest="$("$aapt2" dump xmltree --file AndroidManifest.xml "$apk")"
if ! grep -q 'org.godotengine.plugin.v2.FpsExport' <<<"$manifest"; then
  echo "::error::El manifiesto del APK no registra org.godotengine.plugin.v2.FpsExport" >&2
  exit 1
fi
if ! grep -q 'com.aguiluxorojo.fistperon.export.FpsExportPlugin' <<<"$manifest"; then
  echo "::error::El registro del plugin no apunta a FpsExportPlugin" >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
unzip -q -o "$apk" 'classes*.dex' -d "$tmp"
for cls in \
  'Lcom/aguiluxorojo/fistperon/export/FpsExportPlugin;' \
  'Lcom/aguiluxorojo/fistperon/export/MediaStoreDownloads;' \
  'Lcom/aguiluxorojo/fistperon/export/core/ExportEngine;'; do
  if ! grep -qa -F "$cls" "$tmp"/classes*.dex; then
    echo "::error::El dex del APK no contiene $cls" >&2
    exit 1
  fi
done
echo "Plugin FpsExport presente en el APK (manifiesto v2 + clases en dex)."
