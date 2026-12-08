extends RefCounted
## Decisive / informative separation. Port of reference_model/model/decision.py (golden/2 contract).
## Decisive set = session validity + G1..G6 -> verdict_decisive. G7a/G7b/G7c/G8 (+S1) are informative:
## computed and reported, never combined into any verdict. The legacy gates.verdict() of golden/1 is NOT ported.
## verdict_decisive is a session verdict, not a certification state.

const DECISIVE: Array[String] = ["G1", "G2", "G3", "G4", "G5", "G6"]
const INFORMATIVE: Array[String] = ["G7a", "G7b", "G7c", "G8"]


## Worst state wins: FAIL > REVIEW > NOT_MEASURED > PASS.
static func combine(states: Array) -> String:
	for worst in ["FAIL", "REVIEW", "NOT_MEASURED"]:
		if states.has(worst):
			return worst
	return "PASS"


static func pick(all_gates: Dictionary, names: Array[String]) -> Dictionary:
	var out := {}
	for k in names:
		out[k] = all_gates[k]
	return out


## Verdict of a valid or REVIEW session: decisive gates only; REVIEW validity never reads as PASS (A2).
static func verdict_decisive(decisive: Dictionary, validity: String) -> String:
	var v := combine(decisive.values())
	if v == "PASS" and validity == "REVIEW":
		return "REVIEW"
	return v
