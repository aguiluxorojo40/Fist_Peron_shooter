#!/usr/bin/env bash
# Verificacion INDEPENDIENTE de una copia del rescate hecha FUERA del dispositivo (PC, otro movil, nube descargada).
# Uso: verify_manifest.sh <carpeta_copiada> [SHA256_del_MANIFEST_anotado_por_otro_canal]
# Concede PASS_OFF_DEVICE solo si: el MANIFEST (generado con hashes del ORIGEN) verifica todos los archivos, el recuento
# de archivos y bytes coincide, no hay .partial, los ZIP son validos y la copia NO es la original en el movil.
set -uo pipefail
export LC_ALL=C
dir="${1:?carpeta copiada}"; expect="${2:-}"
cd "$dir" 2>/dev/null || { echo "PASS_OFF_DEVICE=FAIL (carpeta inexistente)"; exit 1; }
fails=(); warns=()
f() { fails+=("$1"); echo "FALLO: $1" >&2; }
[ -s MANIFEST.sha256 ] && [ -s MANIFEST.meta ] || { f "faltan MANIFEST.sha256/MANIFEST.meta (copia incompleta)"; }
if [ -s MANIFEST.sha256 ]; then
	if [ -n "$expect" ] && [ "$(sha256sum MANIFEST.sha256 | cut -d' ' -f1)" != "$expect" ]; then f "MANIFEST.sha256 distinto del anotado por otro canal (manifiesto alterado o de otro rescate)"; fi
	n=0; b=0
	while read -r sha path; do
		n=$((n+1))
		if [ ! -f "$path" ]; then f "FALTA en la copia: $path"; continue; fi
		got="$(sha256sum "$path" | cut -d' ' -f1)"
		if [ "$got" != "$sha" ]; then f "CORRUPCION_EN_TRASLADO_FUERA_DEL_DISPOSITIVO: $path (SHA-256 distinto del manifiesto del origen)"; continue; fi
		b=$((b+$(stat -c %s "$path")))
	done < <(sed 's/^\([0-9a-f]\{64\}\)  /\1 /' MANIFEST.sha256)
	want="$(cat MANIFEST.meta 2>/dev/null)"
	[ "$n" -gt 0 ] || f "manifiesto vacio"
	[ "files=$n bytes=$b" = "$want" ] || f "recuento distinto del origen: copia files=$n bytes=$b, origen $want"
	extra="$(find data -type f 2>/dev/null | sort | comm -13 <(awk '{print $2}' MANIFEST.sha256 | sort) - | head -n 5)"
	[ -z "$extra" ] || warns+=("archivos en la copia que NO estan en el manifiesto (no verificados): $(echo $extra)")
fi
[ -z "$(find . -name '*.partial' -print -quit 2>/dev/null)" ] || f "hay .partial en la copia"
if command -v unzip >/dev/null; then
	while IFS= read -r z; do unzip -tq "$z" >/dev/null 2>&1 || f "ZIP invalido en la copia (si coincide con el manifiesto, ya estaba corrupto en origen): $z"; done < <(find data -name '*.zip' -type f 2>/dev/null | sort)
else f "falta 'unzip'"; fi
if [ -f .rescue_origin ] && [ "$(cat .rescue_origin)" = "$(hostname 2>/dev/null || echo unknown) $(pwd -P)" ] && [ "${ALLOW_SAME_LOCATION:-0}" != 1 ]; then
	f "LA_COPIA_ES_LA_ORIGINAL: misma maquina y ruta que el rescate; copia la carpeta a otro dispositivo/PC/nube y verifica ALLI"
fi
{
	if [ "${#fails[@]}" -eq 0 ]; then echo "PASS_OFF_DEVICE=PASS"; else echo "PASS_OFF_DEVICE=FAIL"; fi
	for x in "${fails[@]:-}"; do [ -n "$x" ] && echo "F: $x"; done
	for x in "${warns[@]:-}"; do [ -n "$x" ] && echo "W: $x"; done
	echo "manifest_sha256=$(sha256sum MANIFEST.sha256 2>/dev/null | cut -d' ' -f1)"
} | tee OFF_DEVICE_RESULT.txt
[ "${#fails[@]}" -eq 0 ]
