class_name DiagnosticResult
extends RefCounted
## One measurement/check result with a fixed schema. PASS requires evidence: absence of evidence is SKIP, never PASS.

const PASS := "PASS"
const WARN := "WARN"
const FAIL := "FAIL"
const SKIP := "SKIP"
const ERROR := "ERROR"
const CANCELLED := "CANCELLED"
const VERDICTS := [PASS, WARN, FAIL, SKIP, ERROR, CANCELLED]
const PROTOCOL := "diag/1"
const KEYS := ["id", "title", "protocol_version", "config", "preconditions", "duration_ms", "samples", "expected", "measured", "threshold",
	"verdict", "evidence", "cause", "limitations"]


## `fields` may carry any schema key. A PASS without evidence (and without samples) is downgraded to SKIP with a cause.
static func make(id: String, title: String, verdict: String, fields := {}) -> Dictionary:
	var r := {"id": id, "title": title, "protocol_version": PROTOCOL, "config": {}, "preconditions": [], "duration_ms": 0, "samples": 0,
		"expected": "", "measured": "", "threshold": "", "verdict": verdict, "evidence": [], "cause": "", "limitations": []}
	for k in fields:
		r[k] = fields[k]
	if not VERDICTS.has(String(r["verdict"])):
		r["verdict"] = ERROR
		r["cause"] = "invalid_verdict:%s" % verdict
	if r["verdict"] == PASS and (r["evidence"] as Array).is_empty() and int(r["samples"]) <= 0:
		r["verdict"] = SKIP
		r["cause"] = "pass_without_evidence_rejected"
	return r


static func is_valid(r: Dictionary) -> bool:
	for k in KEYS:
		if not r.has(k):
			return false
	return VERDICTS.has(String(r["verdict"])) and not (r["verdict"] == PASS and (r["evidence"] as Array).is_empty() and int(r["samples"]) <= 0)


## Overall verdict of a set of results. PASS only when every result passed; SKIPs make it INCONCLUSIVE, not PASS.
static func overall(results: Array) -> String:
	var seen := {}
	for r in results:
		seen[String(r["verdict"])] = true
	if seen.has(CANCELLED):
		return CANCELLED
	if seen.has(ERROR):
		return ERROR
	if seen.has(FAIL):
		return FAIL
	if seen.has(WARN):
		return WARN
	if seen.has(SKIP) or not seen.has(PASS):
		return "INCONCLUSIVE"
	return PASS
