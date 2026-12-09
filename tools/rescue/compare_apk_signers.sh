#!/usr/bin/env bash
# Antes de instalar: compara el/los certificados del APK instalado con los del APK nuevo, contemplando rotacion de claves
# (APK Signature Scheme v3: varios firmantes por rango de SDK / linaje) y multifirma.
# Termux: pkg install apksigner  (APKSIGNER=apksigner por defecto).
# Instalado:  adb shell pm path com.aguiluxorojo.fistperon  -> usa la linea base.apk ; adb pull <ruta> instalado.apk
# Codigos de salida: 0 mismo conjunto de firmantes | 1 conjuntos DISJUNTOS | 3 INDETERMINADO (comparten alguno pero no son
# iguales: posible rotacion; solo Android lo decide, `adb install -r` es no destructivo) | 2 no se pudo leer.
set -uo pipefail
APKSIGNER="${APKSIGNER:-apksigner}"
digests() { "$APKSIGNER" verify --print-certs "$1" 2>&1 | sed -n -E 's/^Signer .*certificate SHA-256 digest: *//p' | tr -d ': ' | tr 'a-f' 'A-F' | sort -u; }
a="$(digests "${1:?instalado.apk}")"; b="$(digests "${2:?nuevo.apk}")"
[ -n "$a" ] && [ -n "$b" ] || { echo "FALLO: no se pudo leer algun certificado (APK corrupto, sin firmar o apksigner ausente)"; exit 2; }
echo "instalado: $(echo $a)"; echo "nuevo:     $(echo $b)"
common="$(comm -12 <(echo "$a") <(echo "$b") | wc -l)"
if [ "$a" = "$b" ]; then echo "MISMO CONJUNTO DE FIRMANTES: la firma no deberia impedir la actualizacion"; exit 0; fi
if [ "$common" -gt 0 ]; then
	echo "INDETERMINADO: comparten algun certificado pero los conjuntos difieren (posible rotacion de clave o multifirma)."
	echo "Android decide segun el linaje v3. No concluyas: prueba 'adb install -r nuevo.apk' (no borra datos si falla) y clasifica con diagnose_install.sh."
	exit 3
fi
echo "FIRMANTES DISJUNTOS: sin linaje comun visible; Android rechazara la actualizacion (INSTALL_FAILED_UPDATE_INCOMPATIBLE) salvo rotacion v3 que este APK no expone."
exit 1
