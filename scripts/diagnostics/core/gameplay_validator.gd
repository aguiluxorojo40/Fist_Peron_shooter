class_name GameplayValidator
extends RefCounted
## Mechanics validation = the REAL-gameplay audit tests (look chain, locomotion, combat). It does not run its own
## scenario: it reads the verdicts of the visual audit and refuses to say PASS when any is missing or skipped.

const DResult = preload("res://scripts/diagnostics/core/diagnostic_result.gd")
const REQUIRED := ["V06", "V07", "V18"]


static func from_audit(results: Array) -> Dictionary:
	var by_id := {}
	for r in results:
		by_id[String(r.get("id", r.get("test_id", "")))] = r
	var verdict := DResult.PASS
	var notes: Array = []
	for id in REQUIRED:
		if not by_id.has(id):
			verdict = _worse(verdict, DResult.SKIP)
			notes.append("%s ausente" % id)
			continue
		var v := String(by_id[id].get("verdict", ""))
		notes.append("%s=%s" % [id, v])
		match v:
			"PASS", "INFO":
				pass
			"WARN":
				verdict = _worse(verdict, DResult.WARN)
			"FAIL":
				verdict = _worse(verdict, DResult.FAIL)
			"ERROR":
				verdict = _worse(verdict, DResult.ERROR)
			"CANCELLED":
				verdict = _worse(verdict, DResult.CANCELLED)
			_:
				verdict = _worse(verdict, DResult.SKIP)
	return DResult.make("MECH", "Mecánicas (mirada, locomoción, combate)", verdict, {
		"samples": notes.size() if verdict != DResult.SKIP else 0, "expected": "V06, V07, V18 en PASS", "measured": ", ".join(notes),
		"evidence": notes if verdict != DResult.SKIP else [], "cause": "" if verdict == DResult.PASS else "ver detalle",
		"limitations": ["Escenario sintético de la auditoría; no sustituye una partida real."]})


static func _worse(a: String, b: String) -> String:
	const ORDER := ["PASS", "SKIP", "WARN", "FAIL", "ERROR", "CANCELLED"]
	return a if ORDER.find(a) >= ORDER.find(b) else b
