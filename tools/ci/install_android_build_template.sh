#!/usr/bin/env bash
# Instala la plantilla de compilación Gradle de Android del proyecto (equivale a "Proyecto > Instalar plantilla de
# compilación Android" del editor): descomprime android_source.zip de las plantillas de exportación de Godot en
# android/build y escribe android/.build_version, que Godot compara con su propia versión antes de exportar.
set -euo pipefail

version="${GODOT_VERSION:-4.7.2}"
templates="${HOME}/.local/share/godot/export_templates/${version}.stable"
zip="${templates}/android_source.zip"

if [ ! -f "$zip" ]; then
  echo "::error::No existe ${zip}: instala las plantillas de exportación de Godot ${version} primero." >&2
  exit 1
fi

rm -rf android
mkdir -p android/build
unzip -q "$zip" -d android/build
# Mismo contenido que escribe el editor (GODOT_VERSION_FULL_CONFIG para la plantilla por defecto).
printf '%s\n' "${version}.stable" > android/.build_version
: > android/build/.gdignore
chmod +x android/build/gradlew
test -f android/build/build.gradle
test -f android/build/app/build.gradle || test -f android/build/build.gradle
echo "Plantilla Android instalada: $(cat android/.build_version)"
