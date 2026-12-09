#!/usr/bin/env bash
# Pure helpers for the persistent Android signing checks. Sourced by the CI scripts and by their tests.
# Nothing here prints a secret.

# Upper-case, colon-free SHA-256 fingerprint; fails unless exactly 64 hex digits remain.
normalize_fingerprint() {
	local value
	value="$(printf '%s' "$1" | tr -d '[:space:]:' | tr 'a-f' 'A-F')"
	if [[ ! "$value" =~ ^[0-9A-F]{64}$ ]]; then
		return 1
	fi
	printf '%s\n' "$value"
}

# Reads the pinned fingerprint file (comments with '#', blank lines ignored). Fails if it is missing,
# still a placeholder, or malformed. Never falls back to anything.
read_pinned_fingerprint() {
	local file="$1" line
	if [ ! -f "$file" ]; then
		echo "::error::Pinned signing fingerprint file $file is missing" >&2
		return 1
	fi
	line="$(grep -v -E '^[[:space:]]*(#|$)' "$file" | head -n 1 || true)"
	if ! normalize_fingerprint "$line"; then
		echo "::error::$file does not contain a SHA-256 certificate fingerprint yet (see docs/runbooks/android-signing.md)" >&2
		return 1
	fi
}

# From `apksigner verify --print-certs` output: the single signer's SHA-256 digest. Fails with zero or several signers.
extract_apk_signer_sha256() {
	local output="$1" count digest
	count="$(printf '%s\n' "$output" | grep -c -E '^Signer #[0-9]+ certificate SHA-256 digest:' || true)"
	if [ "$count" != "1" ]; then
		echo "::error::Expected exactly one APK signer, found $count" >&2
		return 1
	fi
	digest="$(printf '%s\n' "$output" | sed -n -E 's/^Signer #[0-9]+ certificate SHA-256 digest: *//p' | head -n 1)"
	normalize_fingerprint "$digest"
}

# True when the apksigner output says the v2 or v3 scheme verified (v1 alone is not enough on Android 11+).
apk_has_modern_signature() {
	printf '%s\n' "$1" | grep -q -E '^Verified using v[23] scheme .*: true'
}
