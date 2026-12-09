#!/usr/bin/env bash
# Clasifica el motivo de un fallo de instalacion Android a partir del texto de `adb install -r` / `pm install`.
# Solo la firma distinta (UPDATE_INCOMPATIBLE) justifica sospechar de la clave; el resto NO es un fallo de firma.
classify_install_error() {
	case "$1" in
		*INSTALL_FAILED_UPDATE_INCOMPATIBLE*|*"signatures do not match"*|*"signatures are inconsistent"*) echo "FIRMA: certificado distinto del instalado (o datos de otra firma). Comparar certificados; Instalar ese APK exigiria desinstalar y eso BORRA los datos privados: rescatalos antes (desinstalar no recupera nada).";;
		*INSTALL_FAILED_VERSION_DOWNGRADE*) echo "VERSIONCODE: el APK nuevo tiene versionCode menor o igual. Subir versionCode; la firma puede ser correcta.";;
		*INSTALL_FAILED_OLDER_SDK*) echo "SDK: el dispositivo es mas antiguo que minSdk del APK.";;
		*INSTALL_FAILED_INSUFFICIENT_STORAGE*) echo "ESPACIO: falta almacenamiento. Liberar espacio; los datos no se tocan.";;
		*INSTALL_FAILED_USER_RESTRICTED*|*INSTALL_FAILED_ABORTED*) echo "POLITICA/USUARIO: instalacion bloqueada por el sistema (ColorOS, 'instalar por USB/ADB', confirmacion rechazada).";;
		*INSTALL_FAILED_VERIFICATION_FAILURE*|*"Play Protect"*) echo "VERIFICACION: Play Protect/verificador rechazo el APK; no indica firma incompatible.";;
		*INSTALL_PARSE_FAILED_NO_CERTIFICATES*|*INSTALL_PARSE_FAILED_UNEXPECTED_EXCEPTION*|*INSTALL_PARSE_FAILED_MANIFEST_MALFORMED*) echo "APK DANADO O SIN FIRMA: descarga corrupta o APK sin firmar/malformado. Revisar sha256 del APK.";;
		*INSTALL_FAILED_TEST_ONLY*) echo "TEST_ONLY: el APK esta marcado testOnly; usar adb install -t.";;
		*INSTALL_FAILED_DUPLICATE_PERMISSION*|*INSTALL_FAILED_CONFLICTING_PROVIDER*) echo "CONFLICTO: permiso o provider duplicado con otra app instalada.";;
		*INSTALL_FAILED_NO_MATCHING_ABIS*) echo "ABI: el APK no incluye arm64-v8a/ABI del dispositivo.";;
		*Success*) echo "OK: instalacion correcta.";;
		*) echo "DESCONOCIDO: 'App no instalada' sin codigo no permite concluir. Reintentar con 'adb install -r' desde Termux para obtener el codigo exacto.";;
	esac
}
[ "${BASH_SOURCE[0]}" = "$0" ] && classify_install_error "$*"
