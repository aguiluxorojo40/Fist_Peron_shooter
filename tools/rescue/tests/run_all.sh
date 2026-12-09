#!/usr/bin/env bash
# Ejecuta todas las pruebas de los guiones de rescate (Linux, adb simulado). No se ejecutan en CI (no se tocan workflows)
# y NO validan Android real. Uso: TMPDIR=<dir con espacio> tools/rescue/tests/run_all.sh
set -u
here="$(cd "$(dirname "$0")" && pwd)"; rc=0
"$here/test_rescue.sh" | grep -v '^==' || rc=1
"$here/test_misc.sh" || rc=1
exit $rc
