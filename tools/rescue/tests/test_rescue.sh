#!/usr/bin/env bash
# Pruebas en Linux de termux_rescue.sh y verify_manifest.sh con un adb SIMULADO. No prueban Android real.
here="$(cd "$(dirname "$0")" && pwd)"; tools="$(cd "$here/.." && pwd)"; pass=0; bad=0
ok() { pass=$((pass+1)); }; ko() { bad=$((bad+1)); echo "FAIL: $1"; }
t() { local name="$1"; shift; if "$@"; then ok; else ko "$name"; fi; }
mkzip() { python3 - "$1" <<'PY'
import sys,zipfile,os
with zipfile.ZipFile(sys.argv[1],'w') as z:
    z.writestr('report.json','{"i":1}'); z.writestr('measurements.csv', os.urandom(4000).hex())
PY
}
new() {
	W="$(mktemp -d "${TMPDIR:-/tmp}/rescue-test.XXXXXX")"
	export FAKE_DATA="$W/data" FAKE_CTL="$W/ctl" FAKE_EXT_DATA="$W/extdata" FAKE_EXT_MEDIA="$W/extmedia" DEST="$W/dest" ADB="$here/fake_adb.sh" PKG=com.aguiluxorojo.fistperon
	for var in $(env | grep -o '^FAKE_[A-Z_]*' | grep -v -E '^FAKE_(DATA|CTL|EXT_DATA|EXT_MEDIA)$'); do unset "$var"; done
	unset ALLOW_SAME_LOCATION ACK_EXTERNAL_EXCLUDED EXPECT_AUDIT_ZIPS FORCE_STOP
	mkdir -p "$FAKE_DATA/files/visual_audit" "$FAKE_DATA/files/logs" "$FAKE_DATA/files/saves" "$FAKE_DATA/shared_prefs" "$FAKE_DATA/cache" "$FAKE_EXT_DATA/files" "$FAKE_EXT_MEDIA"
	for i in 1 2 3; do mkzip "$FAKE_DATA/files/visual_audit/visual_audit_2026-12-09_0$i-00-00.zip"; done
	head -c 300000 /dev/urandom > "$FAKE_DATA/files/logs/runtime.log"; echo "[video]" > "$FAKE_DATA/files/settings.cfg"; echo '{}' > "$FAKE_DATA/files/saves/slot1.json"; echo x > "$FAKE_DATA/cache/tmp.bin"
}
run() { "$tools/termux_rescue.sh" > "$W/out.txt" 2>&1; echo $? > "$W/rc"; }
v() { sed -n "s/^$1=\([A-Z_]*\).*/\1/p" "$DEST/meta/RESULT.txt" | head -n1; }
vi() { v PASS_INTEGRITY; }; vr() { v PASS_RECOVERY; }; rc() { cat "$W/rc"; }
snap() { (cd "$FAKE_DATA" && find . -type f -not -path './cache/*' | sort | xargs sha256sum | sha256sum); }
fresh_copy() { rm -rf "${COPY:?}"; cp -a "$DEST" "$COPY"; }
IN="$DEST/data/int"
export TMPDIR="${TMPDIR:-/tmp}"

echo "== A. veredictos separados =="
new; before="$(snap)"; IN="$DEST/data/int"; run
t "feliz: integridad PASS" test "$(vi)" = PASS
t "feliz: recuperacion PASS" test "$(vr)" = PASS
t "feliz: off-device PENDING" grep -q '^PASS_OFF_DEVICE=PENDING' "$DEST/meta/RESULT.txt"
t "feliz: no existe linea PASS global" test -z "$(grep -x -E 'PASS|RESULT=PASS|PASS_GLOBAL=PASS' "$DEST/meta/RESULT.txt")"
t "feliz: advierte NO_HAY_PASS_GLOBAL" grep -q NO_HAY_PASS_GLOBAL "$DEST/meta/RESULT.txt"
t "feliz: salida 0" test "$(rc)" = 0
t "feliz: originales intactos" test "$before" = "$(snap)"
t "feliz: cache no copiada" test ! -e "$IN/cache/tmp.bin"
t "feliz: exclusion de cache documentada" grep -q "EXCLUSION DOCUMENTADA" "$DEST/meta/RESULT.txt"
t "feliz: manifiesto con 6 archivos" grep -q "^files=6 " "$DEST/MANIFEST.meta"
t "feliz: manifiesto verifica con sha256sum -c" bash -c "cd '$DEST' && sha256sum -c --quiet MANIFEST.sha256"
t "feliz: manifiesto usa hashes del origen" bash -c "cd '$FAKE_DATA' && sha256sum files/settings.cfg | cut -d' ' -f1 | grep -q -f - '$DEST/MANIFEST.sha256'"
m1="$(stat -c %Y "$IN/files/settings.cfg")"; sleep 1.1; run
t "idempotente: integridad y recuperacion PASS" test "$(vi)$(vr)" = PASSPASS
t "idempotente: nada recopiado" grep -q "Copiados: 0" "$W/out.txt"
t "idempotente: mtime intacto" test "$m1" = "$(stat -c %Y "$IN/files/settings.cfg")"

echo "== B. almacenamiento externo =="
new; IN="$DEST/data/int"; echo "ext data" > "$FAKE_EXT_DATA/files/notas.txt"; echo "media" > "$FAKE_EXT_MEDIA/foto.dat"; export FAKE_EXT_MEDIA_STATE=ok; run
t "externo accesible: copiado" cmp -s "$FAKE_EXT_DATA/files/notas.txt" "$DEST/data/extdata/files/notas.txt"
t "externo media copiado" cmp -s "$FAKE_EXT_MEDIA/foto.dat" "$DEST/data/extmedia/foto.dat"
t "externo en el manifiesto" grep -q "data/extdata/files/notas.txt" "$DEST/MANIFEST.sha256"
t "externo accesible: PASS/PASS" test "$(vi)$(vr)" = PASSPASS
new; export FAKE_EXT_DATA_STATE=denied; run
t "externo inaccesible: integridad PASS" test "$(vi)" = PASS
t "externo inaccesible: recuperacion INCOMPLETE (no PASS)" test "$(vr)" = INCOMPLETE
t "externo inaccesible: salida distinta de 0" test "$(rc)" != 0
t "externo inaccesible: exclusion registrada" grep -q "extdata: INACCESIBLE" "$DEST/meta/exclusiones.txt"
export ACK_EXTERNAL_EXCLUDED=1; run
t "exclusion aceptada explicitamente: PASS y nota" test "$(vr)" = PASS -a -n "$(grep 'EXCLUSION ACEPTADA' "$DEST/meta/RESULT.txt")"
new; run
t "externo ausente: documentado y PASS" test "$(vr)" = PASS -a -n "$(grep 'no existe' "$DEST/meta/exclusiones.txt")"
new; export FAKE_EXT_DATA_STATE=empty; run
t "respuesta vacia al sondear externo: INCOMPLETE" test "$(vr)" = INCOMPLETE
new; echo "ext" > "$FAKE_EXT_DATA/files/e.bin"; head -c 5000 /dev/urandom > "$FAKE_EXT_DATA/files/big.bin"; export FAKE_CORRUPT=./files/big.bin; run
t "corrupcion en fichero externo: integridad FAIL" test "$(vi)" = FAIL
t "corrupcion externa no publicada" test ! -e "$DEST/data/extdata/files/big.bin"

echo "== C. corrupcion en origen vs en transferencia =="
new; IN="$DEST/data/int"; export FAKE_CORRUPT=./files/visual_audit/visual_audit_2026-12-09_01-00-00.zip; run
t "transferencia: integridad FAIL" test "$(vi)" = FAIL
t "transferencia: motivo CORRUPCION_EN_TRANSFERENCIA" grep -q CORRUPCION_EN_TRANSFERENCIA "$DEST/meta/RESULT.txt"
t "transferencia: no publicada" test ! -e "$IN/files/visual_audit/visual_audit_2026-12-09_01-00-00.zip"
unset FAKE_CORRUPT; run; t "transferencia: reintento PASS/PASS" test "$(vi)$(vr)" = PASSPASS
new; echo "no es zip" > "$FAKE_DATA/files/visual_audit/visual_audit_2026-12-09_09-00-00.zip"; run
t "origen corrupto: integridad PASS (copia identica)" test "$(vi)" = PASS
t "origen corrupto: recuperacion FAIL" test "$(vr)" = FAIL
t "origen corrupto: motivo ZIP_CORRUPTO_EN_ORIGEN" grep -q ZIP_CORRUPTO_EN_ORIGEN "$DEST/meta/RESULT.txt"
t "origen corrupto: copia conservada" test -e "$DEST/data/int/files/visual_audit/visual_audit_2026-12-09_09-00-00.zip"
t "origen corrupto no se confunde con transferencia" test -z "$(grep CORRUPCION_EN_TRANSFERENCIA "$DEST/meta/RESULT.txt")"
new; python3 -c "
import zipfile;z=zipfile.ZipFile('$FAKE_DATA/files/visual_audit/visual_audit_2026-12-09_08-00-00.zip','w');z.writestr('otro.txt','x');z.close()"; run
t "auditoria sin report.json: recuperacion FAIL" test "$(vr)" = FAIL
new; export EXPECT_AUDIT_ZIPS=5; run
t "faltan auditorias esperadas: recuperacion FAIL, integridad PASS" test "$(vi)$(vr)" = PASSFAIL

echo "== D. interrupcion, reanudacion, parciales =="
new; IN="$DEST/data/int"; export FAKE_TRUNC_RC=./files/logs/runtime.log; run
t "interrumpida: recuperacion FAIL" test "$(vr)" = FAIL
t "interrumpida: sin archivo final parcial" test ! -e "$IN/files/logs/runtime.log"
t "interrumpida: sin .partial" test -z "$(find "$DEST/data" -name '*.partial')"
unset FAKE_TRUNC_RC; run
t "reanudacion: PASS/PASS" test "$(vi)$(vr)" = PASSPASS
t "reanudado: log completo" cmp -s "$FAKE_DATA/files/logs/runtime.log" "$IN/files/logs/runtime.log"
new; IN="$DEST/data/int"; export FAKE_TRUNC_SILENT=./files/logs/runtime.log; run
t "truncado silencioso: integridad FAIL" test "$(vi)" = FAIL
t "truncado silencioso: no publicado" test ! -e "$IN/files/logs/runtime.log"
unset FAKE_TRUNC_SILENT; run; t "truncado: reanuda PASS/PASS" test "$(vi)$(vr)" = PASSPASS
new; IN="$DEST/data/int"; mkdir -p "$IN/files/logs"; head -c 100 "$FAKE_DATA/files/logs/runtime.log" > "$IN/files/logs/runtime.log"; echo junk > "$IN/files/settings.cfg.partial"; run
t "restos previos: PASS/PASS" test "$(vi)$(vr)" = PASSPASS
t "restos previos: final reparado" cmp -s "$FAKE_DATA/files/logs/runtime.log" "$IN/files/logs/runtime.log"
t "restos previos: sin .partial" test -z "$(find "$DEST/data" -name '*.partial')"

echo "== E. inventario y errores de ADB =="
new; export FAKE_EMPTY=1; run; t "inventario vacio simulado: ambas FAIL" test "$(vi)$(vr)" = FAILFAIL; t "vacio: mensaje" grep -q VACIO "$W/out.txt"; t "vacio: salida distinta de 0" test "$(rc)" != 0
new; find "${FAKE_DATA:?}" -mindepth 1 -delete; mkdir -p "$FAKE_DATA/files"; run; t "arbol sin archivos: FAIL" test "$(vi)" = FAIL
new; export FAKE_LIST_ERR=1; run; t "stderr en listado: FAIL" test "$(vi)" = FAIL
new; export FAKE_LIST_TRUNC=1; run; t "listado sin marca final: FAIL" test "$(vi)" = FAIL
new; export FAKE_NOTDEBUG=1; run; t "not debuggable: FAIL" test "$(vi)$(vr)" = FAILFAIL
t "not debuggable: dice que desinstalar NO recupera" grep -q "desinstalar NO recupera nada" "$W/out.txt"
new; export FAKE_OFFLINE=1; run; t "adb offline: FAIL" test "$(vi)" = FAIL
new; export FAKE_NO_CAP=1; run; t "toybox sin sha256sum/stat: FAIL con diagnostico" grep -q "no soporta stat" "$W/out.txt"
new; echo x > "$FAKE_DATA/files/bad name.txt"; run; t "nombre no soportado: recuperacion FAIL" test "$(vr)" = FAIL
new; export FAKE_MUTATE_AFTER_CAT=2; run; t "cambio durante la copia: FAIL" test "$(vi)" = FAIL
unset FAKE_MUTATE_AFTER_CAT; run; t "app quieta: PASS/PASS" test "$(vi)$(vr)" = PASSPASS
new; export FAKE_MUTATE_ON_INV2=1; run; t "cambio antes del inventario final: FAIL" test "$(vi)" = FAIL
unset FAKE_MUTATE_ON_INV2; run; t "reejecucion converge" test "$(vi)$(vr)" = PASSPASS

echo "== F. la app debe permanecer detenida =="
new; export FAKE_RUNNING=1; run; t "app en ejecucion al inicio: FAIL" test "$(vi)" = FAIL; t "mensaje de cierre" grep -q "esta en ejecucion" "$W/out.txt"
t "sin FORCE_STOP no se ejecuta am force-stop" test ! -e "$W/ctl/forcestop"
new; export FAKE_RUN_APP_DURING=2; run; t "app arrancada a mitad de copia: integridad FAIL" test "$(vi)" = FAIL; t "motivo APP_INICIADA" grep -q APP_INICIADA_DURANTE_RESCATE "$DEST/meta/RESULT.txt"
new; export FAKE_RUNNING_AFTER=9; run; t "app arrancada tras el inventario final: FAIL" test "$(vi)" = FAIL
new; export FORCE_STOP=1; run; t "FORCE_STOP ejecuta am force-stop" grep -q "force-stop com.aguiluxorojo.fistperon" "$W/ctl/forcestop"

echo "== G. verificacion FUERA del dispositivo =="
new; run; COPY="$W/offdevice/copia"; mkdir -p "$W/offdevice"; cp -a "$DEST" "$COPY"; MH="$(sha256sum "$DEST/MANIFEST.sha256" | cut -d' ' -f1)"
vm() { "$tools/verify_manifest.sh" "$@" > "$W/vm.txt" 2>&1; echo $? > "$W/vmrc"; }
vm "$COPY" "$MH"; t "copia fiel: PASS_OFF_DEVICE" grep -q '^PASS_OFF_DEVICE=PASS' "$W/vm.txt"; t "copia fiel: salida 0" test "$(cat "$W/vmrc")" = 0
t "resultado off-device guardado" test -s "$COPY/OFF_DEVICE_RESULT.txt"
vm "$DEST" "$MH"; t "verificar la carpeta original: FAIL LA_COPIA_ES_LA_ORIGINAL" grep -q LA_COPIA_ES_LA_ORIGINAL "$W/vm.txt"
ALLOW_SAME_LOCATION=1 vm "$DEST" "$MH"; t "ALLOW_SAME_LOCATION solo para pruebas" grep -q '^PASS_OFF_DEVICE=PASS' "$W/vm.txt"
fresh_copy; f="$COPY/data/int/files/logs/runtime.log"; python3 -c "
d=bytearray(open('$f','rb').read());d[100]^=1;open('$f','wb').write(d)"; vm "$COPY"
t "un bit alterado en el traslado: FAIL" grep -q CORRUPCION_EN_TRASLADO "$W/vm.txt"
fresh_copy; rm "$COPY/data/int/files/settings.cfg"; vm "$COPY"; t "archivo ausente en la copia: FAIL" grep -q "FALTA en la copia" "$W/vm.txt"
fresh_copy; head -c 10 "$FAKE_DATA/files/logs/runtime.log" > "$COPY/data/int/files/logs/runtime.log"; vm "$COPY"; t "archivo truncado en la copia: FAIL" test "$(cat "$W/vmrc")" != 0
fresh_copy; echo extra > "$COPY/data/int/files/extra.txt"; vm "$COPY"; t "archivo extra: aviso, no fallo" grep -q '^W:' "$W/vm.txt"
fresh_copy; sed -i '1d' "$COPY/MANIFEST.sha256"; vm "$COPY"; t "manifiesto recortado: recuento distinto" grep -q "recuento distinto" "$W/vm.txt"
fresh_copy; vm "$COPY" "$(printf '0%.0s' $(seq 64))"; t "manifiesto distinto del anotado por otro canal: FAIL" grep -q "distinto del anotado" "$W/vm.txt"
fresh_copy; echo x > "$COPY/data/int/files/y.partial"; vm "$COPY"; t ".partial en la copia: FAIL" grep -q "hay .partial" "$W/vm.txt"
fresh_copy; rm "$COPY/MANIFEST.sha256"; vm "$COPY"; t "sin manifiesto: FAIL" test "$(cat "$W/vmrc")" != 0
new; echo "no es zip" > "$FAKE_DATA/files/visual_audit/visual_audit_2026-12-09_09-00-00.zip"; run; mkdir -p "$W/o"; cp -a "$DEST" "$W/o/c"; vm "$W/o/c"
t "ZIP corrupto en origen tambien se senala fuera del dispositivo" grep -q "ya estaba corrupto en origen" "$W/vm.txt"

echo "== H. compatibilidad estatica (Termux/Bash/toybox) =="
for s in termux_rescue.sh verify_manifest.sh compare_apk_signers.sh diagnose_install.sh keystore_restore_check.sh; do
	t "$s: sintaxis bash" bash -n "$tools/$s"
	t "$s: shebang portable" test "$(head -n1 "$tools/$s")" = "#!/usr/bin/env bash"
	t "$s: sin construcciones no portables" bash -c "! grep -n -E 'find .*-printf|grep -[a-zA-Z]*P |readlink -f|mapfile|readarray|date -d' '$tools/$s'"
done
new; run; t "comandos enviados al dispositivo: solo utilidades de toybox" bash -c "test -s '$W/ctl/cmdlog' && ! grep -E '\\b(awk|sed|xargs|perl|python3?|grep|sort|unzip|head|tail|tr|diff)\\b' '$W/ctl/cmdlog'"
if command -v shellcheck >/dev/null; then t "shellcheck sin errores" shellcheck -S error "$tools"/*.sh; fi
echo "rescue tests: $pass passed, $bad failed"; [ "$bad" = 0 ]
