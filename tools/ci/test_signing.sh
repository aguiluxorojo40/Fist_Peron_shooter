#!/usr/bin/env bash
# Offline tests for the signing-identity helpers and scripts. Uses a throwaway keystore created here (never a real key).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$here/signing_lib.sh"
pass=0; failn=0
ok() { pass=$((pass+1)); }
bad() { failn=$((failn+1)); echo "FAIL: $1"; }
expect_ok() { local n="$1"; shift; if "$@" >/dev/null 2>&1; then ok; else bad "$n"; fi; }
expect_fail() { local n="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$n"; else ok; fi; }

A="AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89"
Aflat="$(printf '%s' "$A" | tr -d ':')"
[ "$(normalize_fingerprint "$A")" = "$Aflat" ] && ok || bad "normalize colons"
[ "$(normalize_fingerprint "$(printf '%s' "$Aflat" | tr 'A-F' 'a-f')")" = "$Aflat" ] && ok || bad "normalize case"
expect_fail "short fingerprint" normalize_fingerprint "ABCD"
expect_fail "non-hex fingerprint" normalize_fingerprint "$(printf 'Z%.0s' $(seq 64))"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
printf '# c\nPENDING\n' > "$tmp/pending.txt"
printf '# c\n\n%s\n' "$A" > "$tmp/pin.txt"
expect_fail "placeholder pin rejected" read_pinned_fingerprint "$tmp/pending.txt"
expect_fail "missing pin rejected" read_pinned_fingerprint "$tmp/none.txt"
[ "$(read_pinned_fingerprint "$tmp/pin.txt")" = "$Aflat" ] && ok || bad "pin read"

good="Verifies
Verified using v1 scheme (JAR signing): true
Verified using v2 scheme (APK Signature Scheme v2): true
Number of signers: 1
Signer #1 certificate DN: CN=x
Signer #1 certificate SHA-256 digest: $(printf '%s' "$Aflat" | tr 'A-F' 'a-f')"
[ "$(extract_apk_signer_sha256 "$good")" = "$Aflat" ] && ok || bad "extract signer"
expect_ok "modern scheme detected" apk_has_modern_signature "$good"
expect_fail "v1-only rejected" apk_has_modern_signature "Verified using v1 scheme (JAR signing): true
Verified using v2 scheme (APK Signature Scheme v2): false"
expect_fail "two signers rejected" extract_apk_signer_sha256 "$good
Signer #2 certificate SHA-256 digest: $Aflat"
expect_fail "no signer rejected" extract_apk_signer_sha256 "Verifies"

# verify_apk_signature.sh with a fake apksigner
printf 'x' > "$tmp/a.apk"
printf '#!/usr/bin/env bash\ncat <<"E"\n%s\nE\n' "$good" > "$tmp/fake_ok"; chmod +x "$tmp/fake_ok"
other="$(printf '%s' "$good" | sed 's/Signer #1 certificate SHA-256 digest: .*/Signer #1 certificate SHA-256 digest: 00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff/')"
printf '#!/usr/bin/env bash\ncat <<"E"\n%s\nE\n' "$other" > "$tmp/fake_other"; chmod +x "$tmp/fake_other"
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/fake_bad"; chmod +x "$tmp/fake_bad"
expect_ok "matching signer accepted" env APKSIGNER="$tmp/fake_ok" PINNED_FINGERPRINT_FILE="$tmp/pin.txt" "$here/verify_apk_signature.sh" "$tmp/a.apk"
expect_fail "different signer rejected" env APKSIGNER="$tmp/fake_other" PINNED_FINGERPRINT_FILE="$tmp/pin.txt" "$here/verify_apk_signature.sh" "$tmp/a.apk"
expect_fail "unverifiable apk rejected" env APKSIGNER="$tmp/fake_bad" PINNED_FINGERPRINT_FILE="$tmp/pin.txt" "$here/verify_apk_signature.sh" "$tmp/a.apk"
expect_fail "placeholder pin fails build" env APKSIGNER="$tmp/fake_ok" PINNED_FINGERPRINT_FILE="$tmp/pending.txt" "$here/verify_apk_signature.sh" "$tmp/a.apk"

# --- Signer extraction regression suite (formats of apksigner, rotation, stamps, malformed output) ---
Dl="$(printf '%s' "$Aflat" | tr 'A-F' 'a-f')"
Bl="00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff"
V123="Verified using v1 scheme (JAR signing): true
Verified using v2 scheme (APK Signature Scheme v2): true
Verified using v3 scheme (APK Signature Scheme v3): true"
# out_with <N|-> <signer lines...>: "-" omits the Number of signers line.
out_with() { local n="$1"; shift; { printf '%s\n' "Verifies" "$V123"; [ "$n" = "-" ] || printf 'Number of signers: %s\n' "$n"; printf '%s\n' "$@"; }; }
accepts() { local n="$1"; shift; [ "$(extract_apk_signer_sha256 "$(out_with "$@")" 2>/dev/null)" = "$Aflat" ] && ok || bad "$n"; }
rejects() { local n="$1"; shift; if extract_apk_signer_sha256 "$(out_with "$@")" >/dev/null 2>&1; then bad "$n"; else ok; fi; }

accepts "numbered format" 1 "Signer #1 certificate SHA-256 digest: $Dl"
accepts "sdk range format" 1 "Signer (minSdkVersion=24, maxSdkVersion=2147483647) certificate SHA-256 digest: $Dl"
accepts "numbered + sdk range format" 1 "Signer #1 (minSdkVersion=24, maxSdkVersion=32) certificate SHA-256 digest: $Dl"
rejects "rotation/lineage descriptor is not authorised, even with the same certificate" 1 "Signer (minSdkVersion=24, maxSdkVersion=32, rotationMinSdkVersion=28, lineage-from-signer-index=0) certificate SHA-256 digest: $Dl"
accepts "repeated representation of one identity" 1 "Signer #1 certificate SHA-256 digest: $Dl" "Signer (minSdkVersion=24, maxSdkVersion=2147483647) certificate SHA-256 digest: $Dl"
accepts "same numbered line repeated" 1 "Signer #1 certificate SHA-256 digest: $Dl" "Signer #1 certificate SHA-256 digest: $Dl"
accepts "upper-case digest and CRLF" 1 "Signer #1 certificate SHA-256 digest: $Aflat"$'\r'
accepts "other certificate fields ignored" 1 "Signer #1 certificate DN: CN=x" "Signer #1 certificate SHA-256 digest: $Dl" "Signer #1 certificate SHA-1 digest: 00"
accepts "source stamp does not count as signer" 1 "Signer #1 certificate SHA-256 digest: $Dl" "Source Stamp Signer certificate SHA-256 digest: $Bl"
rejects "only a source stamp, no apk signer" 1 "Source Stamp Signer certificate SHA-256 digest: $Dl"
rejects "two independent signers, same fingerprint" 2 "Signer #1 certificate SHA-256 digest: $Dl" "Signer #2 certificate SHA-256 digest: $Dl"
rejects "second signer entry while declared 1" 1 "Signer #1 certificate SHA-256 digest: $Dl" "Signer #2 certificate SHA-256 digest: $Dl"
rejects "two different signers" 2 "Signer #1 certificate SHA-256 digest: $Dl" "Signer #2 certificate SHA-256 digest: $Bl"
rejects "two different certificates under one signer" 1 "Signer #1 certificate SHA-256 digest: $Dl" "Signer #1 certificate SHA-256 digest: $Bl"
rejects "rotation to another certificate" 1 "Signer (minSdkVersion=24, maxSdkVersion=32) certificate SHA-256 digest: $Bl" "Signer (minSdkVersion=33, rotationMinSdkVersion=33) certificate SHA-256 digest: $Dl"
rejects "counter says 2, one signer listed" 2 "Signer #1 certificate SHA-256 digest: $Dl"
rejects "counter says 0" 0 "Signer #1 certificate SHA-256 digest: $Dl"
rejects "counter missing" - "Signer #1 certificate SHA-256 digest: $Dl"
rejects "counter not numeric" x "Signer #1 certificate SHA-256 digest: $Dl"
rejects "counter declared twice" 1 "Number of signers: 1" "Signer #1 certificate SHA-256 digest: $Dl"
rejects "digest too short" 1 "Signer #1 certificate SHA-256 digest: ${Dl:0:63}"
rejects "digest not hex" 1 "Signer #1 certificate SHA-256 digest: ${Dl:0:63}Z"
rejects "digest empty" 1 "Signer #1 certificate SHA-256 digest: "
rejects "digest too long" 1 "Signer #1 certificate SHA-256 digest: ${Dl}00"
rejects "unknown format" 1 "Firmante 1 SHA-256: $Dl"
rejects "signer line without number or range" 1 "Signer certificate SHA-256 digest: $Dl"
rejects "garbage sdk range descriptor" 1 "Signer (weird) certificate SHA-256 digest: $Dl"
rejects "signer index zero" 1 "Signer #0 certificate SHA-256 digest: $Dl"
rejects "no signer lines" 1
expect_fail "empty output" extract_apk_signer_sha256 ""

# End to end through verify_apk_signature.sh with a fake apksigner (also checks path/version diagnostics).
mkfake() { # <name> <exit code> <output lines...>
	local f="$tmp/$1" code="$2"; shift 2
	{ printf '#!/usr/bin/env bash\n[ "${1:-}" = "--version" ] && { echo "9.9.9-fake"; exit 0; }\ncat <<"E"\n'; printf '%s\n' "$@"; printf 'E\nexit %s\n' "$code"; } > "$f"; chmod +x "$f"
}
e2e_ok() { env APKSIGNER="$tmp/$2" PINNED_FINGERPRINT_FILE="$tmp/pin.txt" "$here/verify_apk_signature.sh" "$tmp/a.apk"; }
mkfake f_num 0 "$(out_with 1 "Signer #1 certificate SHA-256 digest: $Dl")"
mkfake f_rng 0 "$(out_with 1 "Signer (minSdkVersion=24, maxSdkVersion=2147483647) certificate SHA-256 digest: $Dl")"
mkfake f_rep 0 "$(out_with 1 "Signer #1 certificate SHA-256 digest: $Dl" "Signer (minSdkVersion=24) certificate SHA-256 digest: $Dl")"
mkfake f_stamp 0 "$(out_with 1 "Signer #1 certificate SHA-256 digest: $Dl" "Source Stamp Signer certificate SHA-256 digest: $Bl")"
mkfake f_two_same 0 "$(out_with 2 "Signer #1 certificate SHA-256 digest: $Dl" "Signer #2 certificate SHA-256 digest: $Dl")"
mkfake f_two_diff 0 "$(out_with 2 "Signer #1 certificate SHA-256 digest: $Dl" "Signer #2 certificate SHA-256 digest: $Bl")"
mkfake f_wrongfp 0 "$(out_with 1 "Signer (minSdkVersion=24) certificate SHA-256 digest: $Bl")"
mkfake f_malformed 0 "$(out_with 1 "Signer #1 certificate SHA-256 digest: ${Dl:0:60}")"
mkfake f_unknown 0 "$(out_with 1 "Firmante 1 SHA-256: $Dl")"
mkfake f_none 0 "$(out_with 1)"
mkfake f_v1only 0 "Verifies
Verified using v1 scheme (JAR signing): true
Verified using v2 scheme (APK Signature Scheme v2): false
Verified using v3 scheme (APK Signature Scheme v3): false
Number of signers: 1
Signer #1 certificate SHA-256 digest: $Dl"
mkfake f_cryptofail 1 "DOES NOT VERIFY
ERROR: JAR_SIG_NO_SIGNATURES" "$(out_with 1 "Signer #1 certificate SHA-256 digest: $Dl")"
expect_ok "e2e numbered" e2e_ok x f_num
expect_ok "e2e sdk range" e2e_ok x f_rng
expect_ok "e2e repeated representations" e2e_ok x f_rep
expect_ok "e2e source stamp ignored" e2e_ok x f_stamp
expect_fail "e2e two independent signers, same fingerprint" e2e_ok x f_two_same
expect_fail "e2e two different signers" e2e_ok x f_two_diff
expect_fail "e2e wrong fingerprint" e2e_ok x f_wrongfp
expect_fail "e2e malformed fingerprint" e2e_ok x f_malformed
expect_fail "e2e unknown format" e2e_ok x f_unknown
expect_fail "e2e no signers" e2e_ok x f_none
expect_fail "e2e v1-only signature" e2e_ok x f_v1only
expect_fail "e2e cryptographic failure" e2e_ok x f_cryptofail
diag="$(e2e_ok x f_unknown 2>&1 || true)"
case "$diag" in *"apksigner path: $tmp/f_unknown"*"apksigner version: 9.9.9-fake"*"Firmante 1 SHA-256"*) ok ;; *) bad "failure prints path, version and output" ;; esac
printf '%s' "$diag" | grep -q -i -E "password|secret" && bad "diagnostics leak nothing sensitive" || ok

# --- build-tools 37 format (real apksigner output captured in CI run 18; fixture only, not a cryptographic check) ---
real37="Verifies
Verified using v1 scheme (JAR signing): false
Verified using v2 scheme (APK Signature Scheme v2): true
Verified using v3 scheme (APK Signature Scheme v3): true
Verified using v3.1 scheme (APK Signature Scheme v3.1): false
Verified using v3.2 scheme (APK Signature Scheme v3.2): false
Verified using v4 scheme (APK Signature Scheme v4): false
Verified for SourceStamp: false
Number of signers: 1
V3.0 Signer: certificate DN: CN=Fist Peron Shooter
V3.0 Signer: certificate SHA-256 digest: $Dl
V3.0 Signer: certificate SHA-1 digest: 6af4b217d031c9fb12a4eea005531bb252c882fb
V3.0 Signer: certificate MD5 digest: cc7c06bb19809af355833724f829a51b
V3.0 Signer: key algorithm: RSA
V3.0 Signer: key size (bits): 4096
V3.0 Signer: public key SHA-256 digest: 62c53d96f8a1af39518e78622ad5205dc9c3356d6372b3c000cb280f9b6a225a
V3.0 Signer: public key SHA-1 digest: aceeb89e2b99c0b8e7b70968c08c303acdcf449a
V3.0 Signer: public key MD5 digest: 2bc1392f9027dd13c03e5b449a45c32a"
[ "$(extract_apk_signer_sha256 "$real37" 2>/dev/null)" = "$Aflat" ] && ok || bad "real build-tools 37 output parsed"
expect_ok "real 37 output: modern scheme" apk_has_modern_signature "$real37"
expect_fail "real 37 output: no unauthorised scheme" apk_uses_unauthorised_scheme "$real37"
expect_ok "v3.1 true detected" apk_uses_unauthorised_scheme "Verified using v3.1 scheme (APK Signature Scheme v3.1): true"
expect_ok "v3.2 true detected" apk_uses_unauthorised_scheme "Verified using v3.2 scheme (APK Signature Scheme v3.2): true"
accepts "V3.0 label" 1 "V3.0 Signer: certificate SHA-256 digest: $Dl"
rejects "V3.0 label, other certificate than numbered line" 1 "Signer #1 certificate SHA-256 digest: $Dl" "V3.0 Signer: certificate SHA-256 digest: $Bl"
rejects "mixed formats, different certificate" 1 "V3.0 Signer: certificate SHA-256 digest: $Dl" "Signer (minSdkVersion=24) certificate SHA-256 digest: $Bl"
rejects "unknown certificate line next to a valid one" 1 "V3.0 Signer: certificate SHA-256 digest: $Dl" "V3.1 Signer: certificate SHA-256 digest: $Dl"
rejects "V3.1 signer alone" 1 "V3.1 Signer: certificate SHA-256 digest: $Dl"
rejects "V3.0 signer with index" 1 "V3.0 Signer #2: certificate SHA-256 digest: $Dl"
rejects "unknown label next to valid one" 1 "Signer #1 certificate SHA-256 digest: $Dl" "Firmante certificate SHA-256 digest: $Dl"
rejects "V3.0 digest malformed" 1 "V3.0 Signer: certificate SHA-256 digest: ${Dl:0:62}"
accepts "V3.0 with stamp separate" 1 "V3.0 Signer: certificate SHA-256 digest: $Dl" "Source Stamp Signer certificate SHA-256 digest: $Bl"
rejects "V3.0 two independent signers declared" 2 "V3.0 Signer: certificate SHA-256 digest: $Dl" "V3.0 Signer: certificate SHA-256 digest: $Dl"
mkfake f_real37 0 "$real37"
mkfake f_v31 0 "$(printf '%s\n' "$real37" | sed 's/^Verified using v3.1 scheme (APK Signature Scheme v3.1): false/Verified using v3.1 scheme (APK Signature Scheme v3.1): true/')"
mkfake f_mixed 0 "$(out_with 1 "V3.0 Signer: certificate SHA-256 digest: $Dl" "Signer #1 certificate SHA-256 digest: $Bl")"
mkfake f_unk_valid 0 "$(out_with 1 "V3.0 Signer: certificate SHA-256 digest: $Dl" "V3.1 Signer: certificate SHA-256 digest: $Dl")"
expect_ok "e2e real build-tools 37 format" e2e_ok x f_real37
expect_fail "e2e v3.1 scheme not authorised" e2e_ok x f_v31
expect_fail "e2e mixed formats, different certificate" e2e_ok x f_mixed
expect_fail "e2e unknown signer line beside a valid one" e2e_ok x f_unk_valid

# --- deterministic apksigner selection: exactly build-tools $REQUIRED_BUILD_TOOLS_VERSION, never the highest ---
[ "$REQUIRED_BUILD_TOOLS_VERSION" = "35.0.0" ] && ok || bad "required build-tools pinned to 35.0.0"
sdk="$tmp/sdk"
for v in 34.0.0 35.0.0 36.0.0 37.0.0; do mkdir -p "$sdk/build-tools/$v"; printf '#!/usr/bin/env bash\necho "from-%s"\n' "$v" > "$sdk/build-tools/$v/apksigner"; chmod +x "$sdk/build-tools/$v/apksigner"; done
[ "$(resolve_apksigner "$sdk")" = "$sdk/build-tools/35.0.0/apksigner" ] && ok || bad "picks 35.0.0 among newer versions"
rm "$sdk/build-tools/35.0.0/apksigner"
expect_fail "fails when build-tools 35.0.0 is missing even if newer exist" resolve_apksigner "$sdk"
expect_fail "fails with empty SDK root" resolve_apksigner ""
chmod -x "$sdk/build-tools/36.0.0/apksigner"; : > "$sdk/build-tools/35.0.0/apksigner"
expect_fail "fails when the pinned apksigner is not executable" resolve_apksigner "$sdk"
expect_fail "verify script fails without pinned build-tools" env -u APKSIGNER ANDROID_HOME="$sdk" PINNED_FINGERPRINT_FILE="$tmp/pin.txt" "$here/verify_apk_signature.sh" "$tmp/a.apk"
mkdir -p "$tmp/sdk2/build-tools/35.0.0" "$tmp/sdk2/build-tools/37.0.0"
cp "$tmp/f_real37" "$tmp/sdk2/build-tools/35.0.0/apksigner"
cp "$tmp/f_unknown" "$tmp/sdk2/build-tools/37.0.0/apksigner"
expect_ok "verify script uses 35.0.0, ignoring a newer one that would fail" env -u APKSIGNER ANDROID_HOME="$tmp/sdk2" PINNED_FINGERPRINT_FILE="$tmp/pin.txt" "$here/verify_apk_signature.sh" "$tmp/a.apk"
selected="$(env -u APKSIGNER ANDROID_HOME="$tmp/sdk2" PINNED_FINGERPRINT_FILE="$tmp/pin.txt" "$here/verify_apk_signature.sh" "$tmp/a.apk" 2>&1 || true)"
case "$selected" in *"apksigner: $tmp/sdk2/build-tools/35.0.0/apksigner (required build-tools: 35.0.0; tool version: 9.9.9-fake)"*) ok ;; *) bad "effective path and version are logged" ;; esac

# install_signing_keystore.sh: missing secrets / wrong pin / key!=store password / happy path
if command -v keytool >/dev/null 2>&1; then
	pw="throwaway-test-pw"
	keytool -genkeypair -keystore "$tmp/t.p12" -storetype PKCS12 -alias k -keyalg RSA -keysize 2048 -validity 100 -dname "CN=test" -storepass "$pw" -keypass "$pw" >/dev/null 2>&1
	fp="$(keytool -list -v -keystore "$tmp/t.p12" -storepass "$pw" 2>/dev/null | sed -n -E 's/^[[:space:]]*SHA-?256: *//p' | head -n1)"
	printf '%s\n' "$fp" > "$tmp/realpin.txt"
	b64="$(base64 -w0 "$tmp/t.p12")"
	run_install() { env SIGNING_DIR="$tmp/sg" GITHUB_ENV="$tmp/ghenv" PINNED_FINGERPRINT_FILE="$1" KEYSTORE_BASE64="$2" KEYSTORE_PASSWORD="$3" KEY_ALIAS="$4" "$here/install_signing_keystore.sh"; }
	: > "$tmp/ghenv"
	expect_ok "install happy path" run_install "$tmp/realpin.txt" "$b64" "$pw" k
	grep -q '^GODOT_ANDROID_KEYSTORE_DEBUG_PATH=' "$tmp/ghenv" && ok || bad "env exported"
	expect_fail "missing keystore secret" run_install "$tmp/realpin.txt" "" "$pw" k
	expect_fail "missing password secret" run_install "$tmp/realpin.txt" "$b64" "" k
	expect_fail "missing alias secret" run_install "$tmp/realpin.txt" "$b64" "$pw" ""
	expect_fail "wrong password" run_install "$tmp/realpin.txt" "$b64" "wrong" k
	expect_fail "wrong alias" run_install "$tmp/realpin.txt" "$b64" "$pw" nope
	expect_fail "fingerprint mismatch" run_install "$tmp/pin.txt" "$b64" "$pw" k
	expect_fail "placeholder pin" run_install "$tmp/pending.txt" "$b64" "$pw" k
	[ ! -e "$tmp/sg" ] && ok || bad "keystore removed after failure"
	# key password != store password (JKS allows it)
	keytool -genkeypair -keystore "$tmp/d.jks" -storetype JKS -alias k -keyalg RSA -keysize 2048 -validity 100 -dname "CN=d" -storepass "$pw" -keypass "other-key-pw" >/dev/null 2>&1
	fp2="$(keytool -list -v -keystore "$tmp/d.jks" -storepass "$pw" 2>/dev/null | sed -n -E 's/^[[:space:]]*SHA-?256: *//p' | head -n1)"
	printf '%s\n' "$fp2" > "$tmp/pin2.txt"
	expect_fail "key password differs from store password" run_install "$tmp/pin2.txt" "$(base64 -w0 "$tmp/d.jks")" "$pw" k
else
	echo "keytool not found: skipping keystore install tests"
fi
echo "signing tests: $pass passed, $failn failed"
[ "$failn" = 0 ]
