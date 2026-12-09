#!/usr/bin/env bash
# Pruebas en Linux (sin Android) de diagnose_install.sh, compare_apk_signers.sh y keystore_restore_check.sh.
here="$(cd "$(dirname "$0")" && pwd)"; tools="$(cd "$here/.." && pwd)"; pass=0; bad=0
t() { local n="$1"; shift; if "$@"; then pass=$((pass+1)); else bad=$((bad+1)); echo "FAIL: $n"; fi; }
source "$tools/diagnose_install.sh"
has() { [[ "$(classify_install_error "$1")" == "$2"* ]]; }
t "firma" has "Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: Package com.x signatures do not match previously installed version]" FIRMA
t "downgrade no es firma" has "Failure [INSTALL_FAILED_VERSION_DOWNGRADE]" VERSIONCODE
t "espacio" has "Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]" ESPACIO
t "ColorOS" has "Failure [INSTALL_FAILED_USER_RESTRICTED: Install canceled by user]" POLITICA
t "abortada por el usuario no es firma" has "Failure [INSTALL_FAILED_ABORTED]" POLITICA
t "play protect" has "Failure [INSTALL_FAILED_VERIFICATION_FAILURE]" VERIFICACION
t "sin certificados" has "Failure [INSTALL_PARSE_FAILED_NO_CERTIFICATES]" "APK DANADO"
t "sdk" has "Failure [INSTALL_FAILED_OLDER_SDK]" SDK
t "abi" has "Failure [INSTALL_FAILED_NO_MATCHING_ABIS]" ABI
t "generico no concluye" has "App no instalada" DESCONOCIDO
t "exito" has "Success" OK
t "ningun mensaje no-firma menciona desinstalar como solucion" bash -c "source '$tools/diagnose_install.sh'; ! { classify_install_error 'INSTALL_FAILED_VERSION_DOWNGRADE'; classify_install_error 'INSTALL_FAILED_INSUFFICIENT_STORAGE'; } | grep -i 'desinstal'"
W="$(mktemp -d "${TMPDIR:-/tmp}/misc.XXXXXX")"
H1=AABBCCDDEEFF00112233445566778899AABBCCDDEEFF00112233445566778899; H2=0000000000000000000000000000000000000000000000000000000000000001; H3=1111111111111111111111111111111111111111111111111111111111111111
# apksigner simulado: segun el nombre del APK devuelve las lineas de $W/<nombre>.sig
printf '#!/usr/bin/env bash\nf="${@: -1}"; cat "%s/$(basename "$f").sig" 2>/dev/null || { echo "apksigner: error" >&2; exit 1; }\n' "$W" > "$W/apksigner"; chmod +x "$W/apksigner"
sig() { local n="$1"; shift; : > "$W/$n"; : > "$W/$n.sig"; for d in "$@"; do echo "$d" >> "$W/$n.sig"; done; }
fmt() { local i=0; while read -r d; do i=$((i+1)); echo "Signer #$i certificate SHA-256 digest: $d"; done < "$W/$1.sig" > "$W/$1.tmp"; mv "$W/$1.tmp" "$W/$1.sig"; }
mk() { local n="$1"; shift; sig "$n" "$@"; fmt "$n"; }
cmp_rc() { APKSIGNER="$W/apksigner" "$tools/compare_apk_signers.sh" "$W/$1" "$W/$2" > "$W/cmp.txt" 2>&1; echo $?; }
mk old.apk $H1; mk same.apk $(echo $H1 | tr A-F a-f); mk other.apk $H2; mk multi.apk $H1 $H2; mk multi2.apk $H1 $H2; mk multi3.apk $H2 $H3
t "misma firma (mayusculas/minusculas)" test "$(cmp_rc old.apk same.apk)" = 0
t "firma distinta (disjuntos): 1" test "$(cmp_rc old.apk other.apk)" = 1
t "firma distinta: avisa del rechazo" grep -q UPDATE_INCOMPATIBLE "$W/cmp.txt"
t "rotacion v3: instalado dentro del conjunto nuevo => INDETERMINADO (3), no 'distinta'" test "$(cmp_rc old.apk multi.apk)" = 3
t "indeterminado: recomienda adb install -r y no concluye" grep -q "adb install -r" "$W/cmp.txt"
t "rotacion al reves (nuevo es subconjunto): 3" test "$(cmp_rc multi.apk old.apk)" = 3
t "multifirma identica: 0" test "$(cmp_rc multi.apk multi2.apk)" = 0
t "multifirma con un solo certificado comun: 3" test "$(cmp_rc multi.apk multi3.apk)" = 3
t "multifirma sin ninguno comun: 1" test "$(cmp_rc old.apk multi3.apk)" = 1
printf 'Signer (minSdkVersion=24, maxSdkVersion=32) certificate SHA-256 digest: %s\nSigner (minSdkVersion=33, maxSdkVersion=2147483647) certificate SHA-256 digest: %s\n' $H1 $H2 > "$W/v3.apk.sig"; : > "$W/v3.apk"
t "formato v3 con rangos de SDK se interpreta" test "$(cmp_rc old.apk v3.apk)" = 3
: > "$W/broken.apk"; t "APK ilegible: 2" test "$(cmp_rc old.apk broken.apk)" = 2
t "apksigner ausente: 2" bash -c "APKSIGNER=/nonexistent '$tools/compare_apk_signers.sh' '$W/old.apk' '$W/old.apk' >/dev/null 2>&1; test \$? = 2"
# keystore
export TMPDIR="$W"; SENT="Sentinela-No-Real-7Q"; export KS_PASS="$SENT"
keytool -genkeypair -keystore "$W/k.p12" -storetype PKCS12 -alias fps -keyalg RSA -keysize 2048 -validity 100 -dname CN=t -storepass:env KS_PASS -keypass:env KS_PASS >/dev/null 2>&1
fp="$(keytool -list -v -keystore "$W/k.p12" -storepass:env KS_PASS 2>/dev/null | sed -n -E 's/^[[:space:]]*SHA-?256: *//p' | head -n1)"
echo -n "frase-gpg" | gpg --batch --pinentry-mode loopback --passphrase-fd 0 --symmetric --cipher-algo AES256 -o "$W/k.gpg" "$W/k.p12" 2>/dev/null
export GPG_ARGS="--batch --pinentry-mode loopback --passphrase frase-gpg"
leftover() { ls -d "$W"/fps-restore.* 2>/dev/null | wc -l; }
krc() { "$tools/keystore_restore_check.sh" "$@" > "$W/k.out" 2>&1; echo $?; }
t "restauracion OK" test "$(krc "$W/k.gpg" "$fp" fps)" = 0
t "sin temporales tras OK" test "$(leftover)" = 0
t "huella distinta falla" test "$(krc "$W/k.gpg" 00 fps)" != 0
t "sin temporales tras fallo de huella" test "$(leftover)" = 0
t "frase incorrecta falla" test "$(GPG_ARGS='--batch --pinentry-mode loopback --passphrase mala' krc "$W/k.gpg" "$fp" fps)" != 0
t "sin temporales tras frase incorrecta" test "$(leftover)" = 0
t "contrasena de keystore incorrecta falla" test "$(KS_PASS=otra krc "$W/k.gpg" "$fp" fps)" != 0
t "sin temporales final" test "$(leftover)" = 0
t "TMPDIR inexistente se crea (Termux sin /tmp)" bash -c "TMPDIR='$W/no/existe' KS_PASS='$SENT' GPG_ARGS='$GPG_ARGS' '$tools/keystore_restore_check.sh' '$W/k.gpg' '$fp' fps >/dev/null 2>&1"
t "TMPDIR inexistente: sin temporales" test -z "$(ls -d "$W"/no/existe/fps-restore.* 2>/dev/null)"
t "la contrasena nunca se imprime (exito)" bash -c "KS_PASS='$SENT' '$tools/keystore_restore_check.sh' '$W/k.gpg' '$fp' fps 2>&1 | grep -q '$SENT' && exit 1 || exit 0"
t "la contrasena nunca se imprime (fallo)" bash -c "KS_PASS='$SENT' '$tools/keystore_restore_check.sh' '$W/k.gpg' 00 fps 2>&1 | grep -q '$SENT' && exit 1 || exit 0"
t "ningun guion usa -storepass/-keypass con valor literal" bash -c "! grep -n -E -- '-(storepass|keypass)[ =][^:]|-(storepass|keypass) +[A-Za-z0-9\$\"]' '$tools'/*.sh"
t "ningun guion activa set -x" bash -c "! grep -n -E '^[[:space:]]*set .*-[a-z]*x' '$tools'/*.sh"
t "el guion elimina KS_PASS al terminar" grep -q "unset KS_PASS" "$tools/keystore_restore_check.sh"
t "el guion usa trap para limpiar" grep -q "trap cleanup EXIT" "$tools/keystore_restore_check.sh"
# permisos del directorio temporal durante la restauracion
printf '#!/usr/bin/env bash\nstat -c %%a "$(dirname "${@: -1}")" > "%s/mode.txt"; exec gpg "$@"\n' "$W" > "$W/gpgspy"; chmod +x "$W/gpgspy"
sed 's#^gpg #"${GPG_BIN:-gpg}" #' "$tools/keystore_restore_check.sh" > "$W/krc_spy.sh"; chmod +x "$W/krc_spy.sh"
GPG_BIN="$W/gpgspy" "$W/krc_spy.sh" "$W/k.gpg" "$fp" fps >/dev/null 2>&1; t "directorio temporal 700 durante el uso" test "$(cat "$W/mode.txt" 2>/dev/null)" = 700
rm -rf "${W:?}"
echo "misc tests: $pass passed, $bad failed"; [ "$bad" = 0 ]
