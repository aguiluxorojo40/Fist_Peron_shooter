#!/usr/bin/env bash
# Rescate verificable y reanudable de los datos de com.aguiluxorojo.fistperon sin root y sin desinstalar.
# SOLO LEE de la app. Escribe unicamente bajo $DEST. Reejecutable e idempotente.
#
# Tres veredictos INDEPENDIENTES (no existe un PASS global):
#   PASS_INTEGRITY   las copias publicadas coinciden byte a byte (tamano + SHA-256) con el origen, la app no se movio
#                    durante el rescate y los inventarios inicial/final coinciden.
#   PASS_RECOVERY    ademas, NO queda dato relevante sin recuperar (ni inaccesible, ni ilegible, ni ZIP corrupto en origen).
#   PASS_OFF_DEVICE  siempre PENDING aqui: solo lo puede conceder verify_manifest.sh sobre una copia FUERA del movil.
#
# Variables: ADB, PKG, DEST (fijo para poder reanudar), INCLUDE_CACHE=0|1, MIN_FILES (1), EXPECT_AUDIT_ZIPS (0),
#            FORCE_STOP=0|1 (am force-stop al inicio), ACK_EXTERNAL_EXCLUDED=0|1 (acepto explicitamente que el
#            almacenamiento externo inaccesible NO se ha respaldado), EXTERNAL_ROOT (/sdcard/Android).
# Compatibilidad: Bash >= 4 (Termux), coreutils (stat, sha256sum, sort, mktemp), awk, unzip. En el dispositivo solo se usa
# sh (mksh), find, stat -c, sha256sum, cut, cat, ls, pidof: todo presente en toybox. Se comprueba al inicio.
set -uo pipefail
export LC_ALL=C
ADB="${ADB:-adb}"
PKG="${PKG:-com.aguiluxorojo.fistperon}"
DEST="${DEST:-$HOME/storage/downloads/FPS/rescate}"
INCLUDE_CACHE="${INCLUDE_CACHE:-0}"
MIN_FILES="${MIN_FILES:-1}"
EXPECT_AUDIT_ZIPS="${EXPECT_AUDIT_ZIPS:-0}"
FORCE_STOP="${FORCE_STOP:-0}"
ACK_EXTERNAL_EXCLUDED="${ACK_EXTERNAL_EXCLUDED:-0}"
EXTERNAL_ROOT="${EXTERNAL_ROOT:-/sdcard/Android}"
DATA="$DEST/data"; META="$DEST/meta"
mkdir -p "$DATA" "$META"
I_FAIL=(); R_FAIL=(); R_INCOMPLETE=(); NOTES=()
ifail() { I_FAIL+=("$1"); echo "FALLO[integridad]: $1" >&2; }
rfail() { R_FAIL+=("$1"); echo "FALLO[recuperacion]: $1" >&2; }
rinc()  { R_INCOMPLETE+=("$1"); echo "INCOMPLETO: $1" >&2; }
note()  { NOTES+=("$1"); echo "NOTA: $1"; }
both()  { ifail "$1"; rfail "$1"; }

finish() {
	local vi=PASS vr=PASS
	[ "${#I_FAIL[@]}" -gt 0 ] && vi=FAIL
	if [ "${#R_FAIL[@]}" -gt 0 ] || [ "$vi" = FAIL ]; then vr=FAIL; elif [ "${#R_INCOMPLETE[@]}" -gt 0 ]; then vr=INCOMPLETE; fi
	{
		echo "PASS_INTEGRITY=$vi"
		echo "PASS_RECOVERY=$vr"
		echo "PASS_OFF_DEVICE=PENDING (ejecuta verify_manifest.sh sobre una copia fuera del dispositivo)"
		echo "ESTADO=NO_HAY_PASS_GLOBAL: no desinstales ni borres nada mientras PASS_OFF_DEVICE no sea PASS"
		for x in "${I_FAIL[@]:-}"; do [ -n "$x" ] && echo "I: $x"; done
		for x in "${R_FAIL[@]:-}"; do [ -n "$x" ] && echo "R: $x"; done
		for x in "${R_INCOMPLETE[@]:-}"; do [ -n "$x" ] && echo "R?: $x"; done
		for x in "${NOTES[@]:-}"; do [ -n "$x" ] && echo "N: $x"; done
	} > "$META/RESULT.txt"
	cat "$META/RESULT.txt"
	[ "$vi" = PASS ] && [ "$vr" = PASS ]; exit $?
}

# --- ejecucion remota con comprobacion explicita -----------------------------------------------------------
# rexec DOMINIO 'script sin comillas simples'  (int = run-as; extdata/extmedia = shell de adb)
extdir() { case "$1" in extdata) echo "$EXTERNAL_ROOT/data/$PKG";; extmedia) echo "$EXTERNAL_ROOT/media/$PKG";; esac; }
rexec() {
	if [ "$1" = int ]; then "$ADB" exec-out "run-as $PKG sh -c '$2'" < /dev/null
	else "$ADB" exec-out "sh -c 'cd $(extdir "$1") && $2'" < /dev/null; fi
}
app_running() { [ -n "$("$ADB" shell "pidof $PKG" 2>/dev/null < /dev/null | tr -d '\r')" ]; }
guard_stopped() { if app_running; then ifail "APP_INICIADA_DURANTE_RESCATE ($1): la app se ejecuto mientras se copiaba; los datos pueden haber cambiado"; return 1; fi; }

inventory() {   # $1 dominio, $2 salida. 0 = inventario fiable (puede estar vacio solo en dominios externos)
	local dom="$1" out="$2" excl=""; local raw="$out.raw" err="$out.err"
	[ "$dom" = int ] && [ "$INCLUDE_CACHE" != 1 ] && excl='! -path "./cache/*" ! -path "./code_cache/*"'
	local script="find . -type f $excl | while IFS= read -r f; do echo \"\$(stat -c \"%s %Y\" \"\$f\") \$(sha256sum \"\$f\" | cut -d\" \" -f1) \$f\"; done; echo __END_OK"
	rexec "$dom" "$script" > "$raw" 2> "$err"; local rc=$?
	if [ "$rc" -ne 0 ]; then both "inventario[$dom]: adb/shell devolvio $rc ($(head -c 200 "$err" "$raw" | tr '\n' ' '))"; return 1; fi
	if [ -s "$err" ]; then both "inventario[$dom]: errores en stderr: $(head -c 200 "$err" | tr '\n' ' ')"; return 1; fi
	tr -d '\r' < "$raw" > "$raw.clean"
	if [ "$(tail -n 1 "$raw.clean")" != "__END_OK" ]; then both "inventario[$dom]: respuesta incompleta (sin marca final): $(head -c 200 "$raw.clean" | tr '\n' ' ')"; return 1; fi
	sed '$d' "$raw.clean" | sort -k4 > "$out"
	local bad; bad="$(grep -v -E '^[0-9]+ [0-9]+ [0-9a-f]{64} \./[A-Za-z0-9._/@+=,:-]+$' "$out" | head -n 3)"
	if [ -n "$bad" ]; then both "inventario[$dom]: nombres con caracteres no soportados o lineas invalidas (NO se recuperan): $bad"; return 1; fi
	if [ ! -s "$out" ] && [ "$dom" = int ]; then both "inventario[int] VACIO: no se encontro ningun archivo privado (rescate no valido)"; return 1; fi
	return 0
}
totals() { awk '{n++; b+=$1} END {printf "%d %d", n+0, b+0}' "$1"; }
lsha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
lsize() { stat -c %s "$1" 2>/dev/null; }

# --- 0. preflight --------------------------------------------------------------------------------------------
for c in "$ADB" unzip sha256sum stat awk sort mktemp; do command -v "$c" >/dev/null 2>&1 || { both "falta el comando local '$c' (pkg install android-tools coreutils unzip)"; finish; }; done
[ "$("$ADB" get-state 2>/dev/null < /dev/null | tr -d '\r')" = "device" ] || { both "adb no tiene un dispositivo en estado 'device' (reconecta la depuracion inalambrica)"; finish; }
chk="$("$ADB" exec-out "run-as $PKG id" 2>&1 < /dev/null)"; rc=$?
if [ "$rc" -ne 0 ] || ! echo "$chk" | grep -q "uid="; then
	both "run-as NO disponible ($(echo "$chk" | head -c 160 | tr '\n' ' ')). Este metodo no puede rescatar nada; desinstalar NO recupera nada y destruye los datos. Ver docs/runbooks/android-data-rescue.md"
	finish
fi
cap="$(rexec int 'stat -c %s . >/dev/null && echo x | sha256sum >/dev/null && find . -maxdepth 0 -type d >/dev/null && echo CAP_OK' 2>&1)"
echo "$cap" | grep -q CAP_OK || { both "el sh/toybox del dispositivo no soporta stat -c / sha256sum / find ($(echo "$cap" | head -c 120))"; finish; }
[ "$FORCE_STOP" = 1 ] && "$ADB" shell "am force-stop $PKG" < /dev/null >/dev/null 2>&1
if app_running; then
	both "la app esta en ejecucion: cierrala (Ajustes > Apps > Forzar detencion; o FORCE_STOP=1) y repite"; finish
fi
echo "run-as OK. DEST=$DEST"

# --- 1. dominios: privado (obligatorio) y externo (si es accesible) ------------------------------------------
DOMS=(int)
for d in extdata extmedia; do
	probe="$("$ADB" shell "ls -d $(extdir "$d") 2>&1" < /dev/null | tr -d '\r' | head -n 3)"
	if echo "$probe" | grep -q "Permission denied\|Operation not permitted"; then
		echo "$d: INACCESIBLE ($probe)" >> "$META/exclusiones.txt"
		if [ "$ACK_EXTERNAL_EXCLUDED" = 1 ]; then note "EXCLUSION ACEPTADA por el usuario: $d inaccesible, NO respaldado"
		else rinc "almacenamiento externo $d inaccesible para adb shell: su contenido NO se ha respaldado (revisalo en el gestor de archivos; si esta vacio o es irrelevante, reejecuta con ACK_EXTERNAL_EXCLUDED=1)"; fi
	elif echo "$probe" | grep -q "No such file"; then
		echo "$d: no existe (nada que respaldar)" >> "$META/exclusiones.txt"; note "$d no existe: nada que respaldar"
	elif [ -n "$probe" ]; then DOMS+=("$d")
	else rinc "no se pudo determinar si existe $d (respuesta vacia de adb)"; fi
done
[ "$INCLUDE_CACHE" = 1 ] || note "EXCLUSION DOCUMENTADA: cache/ y code_cache/ (regenerables, no son datos del usuario; INCLUDE_CACHE=1 para incluirlos)"

# --- 2. inventario inicial -------------------------------------------------------------------------------------
declare -A NA BA
for d in "${DOMS[@]}"; do
	inventory "$d" "$META/inventario_A_$d.tsv" || finish
	read -r NA[$d] BA[$d] < <(totals "$META/inventario_A_$d.tsv")
	echo "Inventario inicial[$d]: ${NA[$d]} archivos, ${BA[$d]} bytes"
done
[ "${NA[int]}" -ge "$MIN_FILES" ] || rfail "solo ${NA[int]} archivos privados (< MIN_FILES=$MIN_FILES)"
rexec int 'ls -laR .; echo __END_OK' > "$META/arbol_privado_A.txt" 2>/dev/null
guard_stopped "tras inventario inicial" || finish

# --- 3. copia: .partial -> verificar -> publicar ----------------------------------------------------------------
find "$DATA" -name '*.partial' -type f -delete
copied=0; skipped=0
for d in "${DOMS[@]}"; do
	while read -r size mtime sha path; do
		rel="${path#./}"; final="$DATA/$d/$rel"; part="$final.partial"
		if [ -f "$final" ] && [ "$(lsize "$final")" = "$size" ] && [ "$(lsha "$final")" = "$sha" ]; then skipped=$((skipped+1)); continue; fi
		[ -e "$final" ] && { echo "copia previa invalida, se rehace: $d/$rel"; rm -f "$final"; }
		guard_stopped "antes de copiar $d/$rel" || { finish; }
		mkdir -p "$(dirname "$final")"
		if ! rexec "$d" "cat \"$path\"" > "$part" 2> "$META/cat.err"; then rfail "copia $d/$rel: adb devolvio error ($(head -c 120 "$META/cat.err"))"; rm -f "$part"; continue; fi
		if [ "$(lsize "$part")" != "$size" ] || [ "$(lsha "$part")" != "$sha" ]; then
			both "CORRUPCION_EN_TRANSFERENCIA o archivo cambiado: $d/$rel no coincide con el origen (tamano/SHA-256)"; rm -f "$part"; continue
		fi
		now="$(rexec "$d" "stat -c \"%s %Y\" \"$path\"" 2>/dev/null | tr -d '\r')"
		if [ "$now" != "$size $mtime" ]; then both "$d/$rel se modifico durante el rescate"; rm -f "$part"; continue; fi
		mv -f "$part" "$final" && copied=$((copied+1))
	done < "$META/inventario_A_$d.tsv"
done
echo "Copiados: $copied; ya verificados (omitidos): $skipped"

# --- 4. inventario final y comparacion ---------------------------------------------------------------------------
guard_stopped "antes del inventario final" || finish
declare -A NB BB
for d in "${DOMS[@]}"; do
	inventory "$d" "$META/inventario_B_$d.tsv" || finish
	read -r NB[$d] BB[$d] < <(totals "$META/inventario_B_$d.tsv")
	diff -q "$META/inventario_A_$d.tsv" "$META/inventario_B_$d.tsv" >/dev/null || \
		both "contenido de $d cambio durante el rescate (A: ${NA[$d]}/${BA[$d]}, B: ${NB[$d]}/${BB[$d]}). diff meta/inventario_A_$d.tsv meta/inventario_B_$d.tsv; cierra la app y reejecuta"
done
guard_stopped "tras el inventario final" || finish

# --- 5. verificacion independiente contra el inventario FINAL y manifiesto --------------------------------------
: > "$DEST/MANIFEST.sha256"; : > "$DEST/MANIFEST.tsv"
okn=0; okb=0; totn=0; totb=0
for d in "${DOMS[@]}"; do
	while read -r size mtime sha path; do
		totn=$((totn+1)); totb=$((totb+size)); rel="data/$d/${path#./}"
		if [ -f "$DEST/$rel" ] && [ "$(lsize "$DEST/$rel")" = "$size" ] && [ "$(lsha "$DEST/$rel")" = "$sha" ]; then
			okn=$((okn+1)); okb=$((okb+size)); echo "$sha  $rel" >> "$DEST/MANIFEST.sha256"; printf '%s %s %s\n' "$sha" "$size" "$rel" >> "$DEST/MANIFEST.tsv"
		else ifail "no verificado frente al inventario final: $rel"; rfail "no recuperado: $rel"; fi
	done < "$META/inventario_B_$d.tsv"
done
[ "$okn" -eq "$totn" ] && [ "$okb" -eq "$totb" ] || ifail "recuento: verificados $okn/$totn archivos, $okb/$totb bytes"
[ -z "$(find "$DATA" -name '*.partial' -print -quit)" ] || ifail "quedan .partial sin publicar"
LC_ALL=C sort -k2 -o "$DEST/MANIFEST.sha256" "$DEST/MANIFEST.sha256"
echo "files=$okn bytes=$okb" > "$DEST/MANIFEST.meta"
echo "$(hostname 2>/dev/null || echo unknown) $(cd "$DEST" && pwd -P)" > "$DEST/.rescue_origin"

# --- 6. ZIP estructuralmente validos: corrupcion en ORIGEN (la copia es byte a byte igual) --------------------------
nz=0
while IFS= read -r z; do
	nz=$((nz+1)); rel="${z#$DEST/}"
	if ! unzip -tq "$z" >/dev/null 2>&1; then rfail "ZIP_CORRUPTO_EN_ORIGEN: $rel (la copia coincide byte a byte con el origen; el fichero ya estaba danado en el movil)"; continue; fi
	case "$z" in */visual_audit_*) unzip -l "$z" | grep -q 'report.json' || rfail "auditoria sin report.json (incompleta en origen): $rel";; esac
done < <(find "$DATA" -name '*.zip' -type f | sort)
audits="$(find "$DATA" -name 'visual_audit_*.zip' -type f | wc -l)"
[ "$audits" -ge "$EXPECT_AUDIT_ZIPS" ] || rfail "se esperaban >= $EXPECT_AUDIT_ZIPS ZIP de auditoria y hay $audits"

{ echo "dominios=${DOMS[*]} A_int=${NA[int]}/${BA[int]} verificados=$okn/$okb zips=$nz auditorias=$audits"; echo "manifest_sha256=$(sha256sum "$DEST/MANIFEST.sha256" | cut -d' ' -f1)"; } > "$META/resumen.txt"
cat "$META/resumen.txt"
finish
