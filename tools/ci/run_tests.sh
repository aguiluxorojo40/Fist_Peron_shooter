#!/usr/bin/env bash
# Runs the headless Godot test scene and fails on anything a plain exit code would miss.
# Usage: tools/ci/run_tests.sh [minimum_assertions]
set -uo pipefail

GODOT_BIN="${GODOT_BIN:-godot}"
MIN_ASSERTIONS="${1:-28}"
LOG_FILE="$(mktemp)"
trap 'rm -f "$LOG_FILE"' EXIT

"$GODOT_BIN" --headless --path . res://tests/test_runner.tscn 2>&1 | tee "$LOG_FILE"
status=${PIPESTATUS[0]}

if [ "$status" -ne 0 ]; then
	echo "::error::Godot test run exited with status $status"
	exit "$status"
fi
if grep -qE "SCRIPT ERROR|Parse Error|Compile Error" "$LOG_FILE"; then
	echo "::error::Script errors were reported during the test run"
	exit 1
fi
summary="$(grep -E '^Tests: [0-9]+ assertions, [0-9]+ failures\.' "$LOG_FILE" | tail -n 1)"
if [ -z "$summary" ]; then
	echo "::error::Test summary line not found; the runner did not finish"
	exit 1
fi
count="$(sed -E 's/^Tests: ([0-9]+) assertions.*/\1/' <<<"$summary")"
if [ "$count" -lt "$MIN_ASSERTIONS" ]; then
	echo "::error::Only $count assertions ran; expected at least $MIN_ASSERTIONS"
	exit 1
fi
echo "OK: $summary"
