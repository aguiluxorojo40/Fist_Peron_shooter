class_name RuntimeMonitor
extends RefCounted
## Scans structured log lines for engine/script errors. Pure function over lines: injectable and testable.

const DResult = preload("res://scripts/diagnostics/core/diagnostic_result.gd")


## lines: JSON log lines (LogService). Counts level ERROR records (and engine events). An empty log is SKIP, not PASS.
static func scan(lines: PackedStringArray, since_marker := "") -> Dictionary:
	var errors: Array = []
	var seen := 0
	var started := since_marker == ""
	for line in lines:
		var j := JSON.new()
		if j.parse(line) != OK or not (j.data is Dictionary):
			continue
		var rec: Dictionary = j.data
		if not started:
			started = String(rec.get("message", "")) == since_marker
			continue
		seen += 1
		var lvl := String(rec.get("level", "")).to_upper()
		if lvl == "ERROR" or lvl == "ENGINE_ERROR" or lvl == "SCRIPT_ERROR":
			errors.append(String(rec.get("message", "")))
	var verdict := DResult.PASS
	var cause := ""
	if seen == 0:
		verdict = DResult.SKIP
		cause = "no_log_records"
	elif not errors.is_empty():
		verdict = DResult.FAIL
		cause = "%d errores en el log" % errors.size()
	return DResult.make("ENG", "Errores del motor", verdict, {"samples": seen, "measured": "%d errores en %d registros" % [errors.size(), seen],
		"expected": "0 errores", "threshold": "0", "evidence": errors.slice(0, 20) if not errors.is_empty() else ["%d registros revisados" % seen],
		"cause": cause, "limitations": ["Solo ve lo que LogService registró; errores previos a su arranque no aparecen."]})
