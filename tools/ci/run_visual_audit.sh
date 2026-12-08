#!/usr/bin/env bash
# Runs the FULL VISUAL AUDIT on desktop with software OpenGL under Xvfb (ADR-0011).
# This validates the audit pipeline and gives a desktop baseline. It is NOT an Android result.
# Usage: tools/ci/run_visual_audit.sh [output_dir]
set -euo pipefail

GODOT_BIN="${GODOT_BIN:-godot}"
OUT_DIR="${1:-$PWD/visual-audit-out}"
TIMEOUT_SECONDS="${AUDIT_TIMEOUT:-600}"
mkdir -p "$OUT_DIR"

LOG="$OUT_DIR/godot-visual-audit.log"
set +e
LIBGL_ALWAYS_SOFTWARE=1 timeout "$TIMEOUT_SECONDS" xvfb-run -a -s "-screen 0 1280x720x24" \
	"$GODOT_BIN" --rendering-driver opengl3 --path . res://scenes/diagnostics/visual_audit_cli.tscn -- "--out=$OUT_DIR" \
	>"$LOG" 2>&1
STATUS=$?
set -e

tail -n 40 "$LOG" || true
if [ "$STATUS" -ne 0 ]; then
	echo "Visual audit failed to run (exit $STATUS)" >&2
	exit "$STATUS"
fi
if ! grep -q "VISUAL_AUDIT_REAL_RENDERER=true" "$LOG"; then
	echo "Visual audit ran but captured no real renderer output" >&2
	exit 3
fi
if grep -E "SCRIPT ERROR|Parse Error|Compile Error" "$LOG" >/dev/null; then
	echo "Script errors during the visual audit" >&2
	exit 4
fi
ls -l "$OUT_DIR"/*.zip
