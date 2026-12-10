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

# Android build-tools version whose apksigner verifies the APK in CI (the workflow installs exactly this one).
# The highest installed version is deliberately NOT picked: its output format may differ and change without notice.
REQUIRED_BUILD_TOOLS_VERSION="35.0.0"

# Path of the pinned apksigner under an Android SDK root; fails when that exact version is not installed.
resolve_apksigner() {
	local sdk="$1" path
	path="$sdk/build-tools/$REQUIRED_BUILD_TOOLS_VERSION/apksigner"
	if [ -z "$sdk" ] || [ ! -x "$path" ]; then
		echo "::error::apksigner from build-tools $REQUIRED_BUILD_TOOLS_VERSION not found at '$path' (installed: $(ls -1 "$sdk/build-tools" 2>/dev/null | tr '\n' ' '))" >&2
		return 1
	fi
	printf '%s\n' "$path"
}

# From `apksigner verify --verbose --print-certs` output: the APK signer's SHA-256 digest (upper-case hex).
# Every line that carries "certificate SHA-256 digest:" (except Source Stamp lines, which are never the APK signer)
# must match one of the recognised label grammars; an unknown label is an error even if another line is recognised.
#   "Signer #N certificate SHA-256 digest: <hex>"                     numbered (N must be 1)
#   "Signer (minSdkVersion=..., ...) certificate SHA-256 digest: <hex>"  SDK-range form (no rotation/lineage fields)
#   "Signer #N (minSdkVersion=..., ...) certificate SHA-256 digest: <hex>"
#   "V3.0 Signer: certificate SHA-256 digest: <hex>"                  build-tools 37 (observed in CI run 18)
# Fails closed unless ALL hold:
#   - exactly one "Number of signers: N" line, with N == 1 (several independent signers are rejected even when
#     their fingerprints are identical);
#   - at least one signer line, all well formed (64 hex digits);
#   - every signer line carries the same digest (repeated representations of ONE identity are fine; a second
#     certificate, i.e. a rotation or extra signer, is not). V3.1/V3.2 signer lines and rotation/lineage
#     descriptors are not recognised, hence rejected.
extract_apk_signer_sha256() {
	local output="$1" line digest range num has_num has_range first="" declared="" declared_lines=0 entries=0
	local re='^Signer( #([0-9]+))?( \(([^)]*)\))? certificate SHA-256 digest: *(.*)$'
	local re_v3='^V3\.0 Signer: certificate SHA-256 digest: *(.*)$'
	while IFS= read -r line || [ -n "$line" ]; do
		line="${line%$'\r'}"
		if [[ "$line" == "Number of signers:"* ]]; then
			declared_lines=$((declared_lines + 1))
			declared="${line#Number of signers:}"
			declared="${declared//[[:space:]]/}"
			continue
		fi
		[[ "$line" == *"certificate SHA-256 digest:"* ]] || continue
		[[ "$line" == "Source Stamp Signer"* ]] && continue
		if [[ "$line" =~ $re_v3 ]]; then
			digest="${BASH_REMATCH[1]}"
		elif [[ "$line" =~ $re ]] && { [ -n "${BASH_REMATCH[1]}" ] || [ -n "${BASH_REMATCH[3]}" ]; }; then
			num="${BASH_REMATCH[2]}"; has_num="${BASH_REMATCH[1]}"; has_range="${BASH_REMATCH[3]}"
			range="${BASH_REMATCH[4]}"; digest="${BASH_REMATCH[5]}"
			if [ -n "$has_num" ] && [ "$num" != "1" ]; then
				echo "::error::apksigner reports a signer other than #1" >&2
				return 1
			fi
			if [ -n "$has_range" ] && { [[ ! "$range" =~ ^minSdkVersion=[0-9]+[A-Za-z0-9=,\ _.-]*$ ]] || [[ "$range" == *[Rr]otation* ]] || [[ "$range" == *[Ll]ineage* ]]; }; then
				echo "::error::Unrecognised or unauthorised SDK-range/rotation descriptor in apksigner signer line" >&2
				return 1
			fi
		else
			echo "::error::Unrecognised signer certificate line format in apksigner output" >&2
			return 1
		fi
		digest="${digest%"${digest##*[![:space:]]}"}"
		if [[ ! "$digest" =~ ^[0-9A-Fa-f]{64}$ ]]; then
			echo "::error::Malformed signer SHA-256 digest in apksigner output" >&2
			return 1
		fi
		digest="$(printf '%s' "$digest" | tr 'a-f' 'A-F')"
		if [ -n "$first" ] && [ "$digest" != "$first" ]; then
			echo "::error::apksigner reports more than one distinct signer certificate (rotation or extra signer)" >&2
			return 1
		fi
		first="$digest"
		entries=$((entries + 1))
	done <<< "$output"
	if [ "$declared_lines" != "1" ] || [[ ! "$declared" =~ ^[0-9]+$ ]]; then
		echo "::error::Expected exactly one numeric 'Number of signers' line in apksigner output" >&2
		return 1
	fi
	if [ "$declared" != "1" ]; then
		echo "::error::Expected exactly one APK signer, apksigner declares $declared" >&2
		return 1
	fi
	if [ "$entries" -lt 1 ]; then
		echo "::error::Expected exactly one APK signer, found no signer certificate line" >&2
		return 1
	fi
	printf '%s\n' "$first"
}

# True when the apksigner output says the v2 or v3 scheme verified (v1 alone is not enough on Android 11+).
apk_has_modern_signature() {
	printf '%s\n' "$1" | grep -q -E '^Verified using v[23] scheme .*: true'
}

# True when the output claims verification with the rotation-capable v3.1/v3.2 schemes: not authorised (fail closed).
apk_uses_unauthorised_scheme() {
	printf '%s\n' "$1" | grep -q -E '^Verified using v3\.[1-9][0-9]* scheme .*: true'
}
