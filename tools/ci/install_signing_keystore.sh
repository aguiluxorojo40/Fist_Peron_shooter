#!/usr/bin/env bash
# Installs the persistent signing keystore from GitHub secrets for Godot's debug export and refuses to continue
# unless it is the pinned identity. There is NO fallback to a generated key, ever.
#
# Required environment (all from secrets): KEYSTORE_BASE64, KEYSTORE_PASSWORD, KEY_ALIAS.
# Godot signs with `apksigner --ks-pass <pw> --ks-key-alias <alias>` and never passes --key-pass, so the key password
# must equal the store password. That is verified here before the build, not after.
# Optional: SIGNING_DIR (default $RUNNER_TEMP/signing), PINNED_FINGERPRINT_FILE, GITHUB_ENV.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/ci/signing_lib.sh
source "$here/signing_lib.sh"

fail() { echo "::error::$1" >&2; exit 1; }

[ -n "${KEYSTORE_BASE64:-}" ] || fail "Signing secret ANDROID_KEYSTORE_BASE64 is not configured; refusing to build with a random key"
[ -n "${KEYSTORE_PASSWORD:-}" ] || fail "Signing secret ANDROID_KEYSTORE_PASSWORD is not configured; refusing to build with a random key"
[ -n "${KEY_ALIAS:-}" ] || fail "Signing secret ANDROID_KEY_ALIAS is not configured; refusing to build with a random key"

echo "::add-mask::$KEYSTORE_PASSWORD"
echo "::add-mask::$KEY_ALIAS"

pinned="$(read_pinned_fingerprint "${PINNED_FINGERPRINT_FILE:-$here/signing_cert_sha256.txt}")" || exit 1

dir="${SIGNING_DIR:-${RUNNER_TEMP:?RUNNER_TEMP or SIGNING_DIR must be set}/signing}"
umask 077
rm -rf "$dir"
mkdir -p "$dir"
keystore="$dir/fps-signing.keystore"
if ! printf '%s' "$KEYSTORE_BASE64" | base64 -d > "$keystore" 2>/dev/null || [ ! -s "$keystore" ]; then
	rm -rf "$dir"
	fail "ANDROID_KEYSTORE_BASE64 is not valid base64"
fi

export KEYSTORE_PASSWORD KEY_ALIAS
listing="$(keytool -list -v -keystore "$keystore" -alias "$KEY_ALIAS" -storepass:env KEYSTORE_PASSWORD 2>&1)" || {
	rm -rf "$dir"
	fail "The keystore could not be opened with the configured alias and store password"
}
# The private key must open with the store password too (Godot cannot pass a separate key password).
if ! keytool -certreq -alias "$KEY_ALIAS" -keystore "$keystore" -storepass:env KEYSTORE_PASSWORD -keypass:env KEYSTORE_PASSWORD -file "$dir/probe.csr" >/dev/null 2>&1; then
	rm -rf "$dir"
	fail "The key password differs from the store password; Godot's apksigner call needs them to be identical"
fi
rm -f "$dir/probe.csr"

actual="$(printf '%s\n' "$listing" | sed -n -E 's/^[[:space:]]*SHA-?256: *//p' | head -n 1)"
actual="$(normalize_fingerprint "$actual")" || { rm -rf "$dir"; fail "Could not read the keystore certificate fingerprint"; }
if [ "$actual" != "$pinned" ]; then
	rm -rf "$dir"
	fail "Keystore certificate $actual does not match the pinned fingerprint $pinned"
fi

if [ -n "${GITHUB_ENV:-}" ]; then
	{
		echo "GODOT_ANDROID_KEYSTORE_DEBUG_PATH=$keystore"
		echo "GODOT_ANDROID_KEYSTORE_DEBUG_USER=$KEY_ALIAS"
		echo "GODOT_ANDROID_KEYSTORE_DEBUG_PASSWORD=$KEYSTORE_PASSWORD"
	} >> "$GITHUB_ENV"
fi
echo "Signing keystore installed; certificate SHA-256 matches the pinned identity ($actual)."
