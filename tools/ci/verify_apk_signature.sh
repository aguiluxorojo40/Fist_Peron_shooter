#!/usr/bin/env bash
# Permanent CI requirement: the APK must be signed by the pinned certificate (and only by it) using a modern scheme.
# Usage: verify_apk_signature.sh <apk>   (APKSIGNER overrides the tool; PINNED_FINGERPRINT_FILE the pin)
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tools/ci/signing_lib.sh
source "$here/signing_lib.sh"

apk="${1:?usage: verify_apk_signature.sh <apk>}"
[ -s "$apk" ] || { echo "::error::APK $apk is missing or empty" >&2; exit 1; }

# APKSIGNER is an explicit override (tests). Otherwise exactly build-tools $REQUIRED_BUILD_TOOLS_VERSION is used.
apksigner="${APKSIGNER:-}"
if [ -z "$apksigner" ]; then
	apksigner="$(resolve_apksigner "${ANDROID_HOME:-}")" || exit 1
fi
[ -n "$apksigner" ] && [ -x "$apksigner" ] || { echo "::error::apksigner not found or not executable: '$apksigner'" >&2; exit 1; }

pinned="$(read_pinned_fingerprint "${PINNED_FINGERPRINT_FILE:-$here/signing_cert_sha256.txt}")" || exit 1
apksigner_version="$("$apksigner" --version 2>&1 | head -n 1 || true)"
echo "apksigner: $apksigner (required build-tools: $REQUIRED_BUILD_TOOLS_VERSION; tool version: ${apksigner_version:-unknown})"
# Public diagnostics only (certificate data from apksigner); never credentials.
diagnose() {
	{
		echo "::group::apksigner diagnostics"
		echo "apksigner path: $apksigner"
		echo "apksigner version: ${apksigner_version:-unknown}"
		echo "$output"
		echo "::endgroup::"
	} >&2
}
output="$("$apksigner" verify --verbose --print-certs "$apk" 2>&1)" || { diagnose; echo "::error::apksigner could not verify the APK" >&2; exit 1; }
apk_uses_unauthorised_scheme "$output" && { diagnose; echo "::error::APK reports v3.1/v3.2 signing (rotation-capable); not authorised" >&2; exit 1; }
apk_has_modern_signature "$output" || { diagnose; echo "::error::APK is not verified by signature scheme v2/v3" >&2; exit 1; }
actual="$(extract_apk_signer_sha256 "$output")" || { diagnose; exit 1; }
if [ "$actual" != "$pinned" ]; then
	diagnose
	echo "::error::APK signer $actual does not match the pinned fingerprint $pinned; an install-over update would be rejected" >&2
	exit 1
fi
echo "APK signer SHA-256: $actual (matches the pinned identity)"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
	{
		echo "### APK signing identity"
		echo "- signer SHA-256: \`$actual\` (pinned, matches)"
		echo "- file: \`$(basename "$apk")\`, sha256 \`$(sha256sum "$apk" | cut -d' ' -f1)\`"
	} >> "$GITHUB_STEP_SUMMARY"
fi
