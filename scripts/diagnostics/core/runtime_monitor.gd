class_name RuntimeMonitor
extends RefCounted
## Engine/script errors raised WHILE a diagnostic ran: difference between two LogService.error_summary() snapshots.
## (The engine Logger feeds those counters; nothing here reads or parses the log file.)

const DResult = preload("res://scripts/diagnostics/core/diagnostic_result.gd")


static func evaluate(before: Dictionary, after: Dictionary) -> Dictionary:
	if before.is_empty() or after.is_empty():
		return DResult.make("ENGINE", "Errores del motor", DResult.SKIP, {"cause": "logger_unavailable"})
	var errors: int = int(after["errors"]) - int(before["errors"])
	var warnings: int = int(after["warnings"]) - int(before["warnings"])
	var recent: Array = (after.get("recent", []) as Array).slice(maxi((after.get("recent", []) as Array).size() - maxi(errors, 0), 0))
	var verdict := DResult.PASS
	var cause := ""
	if errors > 0:
		verdict = DResult.FAIL
		cause = "%d errores durante el diagnóstico" % errors
	elif warnings > 0:
		verdict = DResult.WARN
		cause = "%d avisos durante el diagnóstico" % warnings
	return DResult.make("ENGINE", "Errores del motor", verdict, {"samples": 1, "measured": "%d errores, %d avisos" % [errors, warnings],
		"expected": "0 errores", "threshold": "0", "evidence": recent if errors > 0 else ["sin errores nuevos desde el inicio del diagnóstico"],
		"cause": cause, "limitations": ["Solo cuenta lo notificado por el Logger tras el arranque de LogService."]})
