#!/usr/bin/env bash
# Prueba de restauracion del backup cifrado del keystore, sin dejar rastro.
# Uso: KS_PASS (en el entorno, via read -rs) ; keystore_restore_check.sh <backup.gpg> <huella_esperada_SHA256> [alias]
# GPG_ARGS permite pasar --batch/--pinentry-mode en pruebas automaticas; en uso real gpg pregunta la frase por pinentry.
set -uo pipefail
backup="${1:?backup.gpg}"; want="$(printf '%s' "${2:?huella}" | tr -d ': \n' | tr 'a-f' 'A-F')"; alias="${3:-fps}"
: "${KS_PASS:?exporta KS_PASS con: read -rs -p 'Contrasena: ' KS_PASS; export KS_PASS}"
umask 077
base="${TMPDIR:-${PREFIX:-/tmp}/tmp}"; mkdir -p "$base"
R="$(mktemp -d "$base/fps-restore.XXXXXX")" || { echo "no se pudo crear un directorio temporal"; exit 1; }
cleanup() { rm -rf "$R"; unset KS_PASS; }
trap cleanup EXIT INT TERM HUP
# shellcheck disable=SC2086
gpg ${GPG_ARGS:-} -d -o "$R/k.keystore" "$backup" || { echo "FALLO: no se pudo descifrar el backup"; exit 1; }
[ -s "$R/k.keystore" ] || { echo "FALLO: keystore restaurado vacio"; exit 1; }
got="$(keytool -list -v -keystore "$R/k.keystore" -alias "$alias" -storepass:env KS_PASS 2>/dev/null | sed -n -E 's/^[[:space:]]*SHA-?256: *//p' | head -n1 | tr -d ': ' | tr 'a-f' 'A-F')"
[ -n "$got" ] || { echo "FALLO: no se pudo leer la huella (contrasena o alias incorrectos)"; exit 1; }
[ "$got" = "$want" ] || { echo "FALLO: la huella restaurada ($got) no coincide con la esperada"; exit 1; }
echo "OK: backup restaurable; huella coincide ($got). Temporales eliminados."
