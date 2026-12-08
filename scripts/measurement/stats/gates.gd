extends RefCounted
## Layer L1: exact statistics and gates G1..G8 over a list of intervals (integer microseconds).
## Port of reference_model/model/gates.py evaluate() with the decisive/informative split of decision.py.
## Thresholds are PROVISIONAL [P] (decision A1/A3/A4): they are constants of this file, not calibrated values.
## Pure static functions; no Node, no Engine.

const Windows := preload("res://scripts/measurement/stats/windows.gd")
const Decision := preload("res://scripts/measurement/stats/decision.gd")

const BUDGET_US := 34330
const G3_PASS_US := 41700
const G3_FAIL_US := 50000
const G4_LIM_US := 50000
const G4_PER_MILLE := 5
const G5_LIM_US := 100000
const G6_PASS_RUN := 3
const G6_REVIEW_RUN := 5
const W1_US := 1000000
const W5_US := 5000000
const G7A_MIN := 24
const G7B_MIN := 28
const G7B_PCT := 95
const G7C_MIN := 140
const G8_PCT := 3
const FPS_MIN := 30


## Nearest rank (1-based) = ceil(p*n/100), integers only.
static func rank(p: int, n: int) -> int:
	@warning_ignore("integer_division")
	return (p * n + 99) / 100


static func percentile(sorted_vals: PackedInt64Array, p: int) -> int:
	return sorted_vals[rank(p, sorted_vals.size()) - 1]


static func marks_from(dts: PackedInt64Array, s0: int = 0) -> PackedInt64Array:
	var m := PackedInt64Array()
	m.resize(dts.size() + 1)
	m[0] = s0
	for i in dts.size():
		m[i + 1] = m[i] + dts[i]
	return m


## dts: positive integers. Returns {metrics, decisive, informative, verdict_decisive}; metrics use the
## golden/2 encoding (integers, w1/w5 as exact text or null).
static func evaluate(dts: PackedInt64Array) -> Dictionary:
	var n := dts.size()
	var total := 0
	var c50 := 0
	var c100 := 0
	var run := 0
	var cur := 0
	var excess := 0
	for d in dts:
		total += d
		if d > G4_LIM_US:
			c50 += 1
		if d > G5_LIM_US:
			c100 += 1
		if d > BUDGET_US:
			cur += 1
			excess += d - BUDGET_US
			run = maxi(run, cur)
		else:
			cur = 0
	var sorted_dts := dts.duplicate()
	sorted_dts.sort()
	var p50 := percentile(sorted_dts, 50)
	var p95 := percentile(sorted_dts, 95)
	var p99 := percentile(sorted_dts, 99)
	var marks := marks_from(dts)
	var w1 := Windows.sliding_min(marks, W1_US)
	var w5 := Windows.sliding_min(marks, W5_US)
	var tum := Windows.tumbling(marks, W1_US, G7B_MIN)
	var windows_n: int = tum["W"]
	var ok: int = tum["ok"]

	var g := {}
	g["G1"] = "PASS" if n * 1000000 >= FPS_MIN * total else "FAIL"
	g["G2"] = "PASS" if p95 <= BUDGET_US else "FAIL"
	g["G3"] = "PASS" if p99 <= G3_PASS_US else ("REVIEW" if p99 <= G3_FAIL_US else "FAIL")
	g["G4"] = "PASS" if c50 * 1000 <= G4_PER_MILLE * n else "FAIL"
	g["G5"] = "PASS" if c100 == 0 else "FAIL"
	g["G6"] = "PASS" if run <= G6_PASS_RUN else ("REVIEW" if run <= G6_REVIEW_RUN else "FAIL")
	g["G7a"] = "NOT_MEASURED" if w1.is_empty() else ("PASS" if Windows.at_least(w1, G7A_MIN) else "FAIL")
	g["G7b"] = "NOT_MEASURED" if windows_n == 0 else ("PASS" if ok * 100 >= G7B_PCT * windows_n else "FAIL")
	g["G7c"] = "NOT_MEASURED" if w5.is_empty() else ("PASS" if Windows.at_least(w5, G7C_MIN) else "FAIL")
	g["G8"] = "PASS" if 100 * excess <= G8_PCT * total else "FAIL"

	var metrics := {
		"n": n, "T": total, "P50": p50, "P95": p95, "P99": p99, "c50": c50, "c100": c100, "run": run,
		"E": excess, "W": windows_n, "ok": ok, "bad": windows_n - ok, "tail_us": tum["tail_us"],
		"g1_lhs": n * 1000000, "g1_rhs": FPS_MIN * total, "g1_slack_x30": n * 1000000 - FPS_MIN * total,
		"w1": Windows.to_text(w1), "w5": Windows.to_text(w5),
	}
	var decisive := Decision.pick(g, Decision.DECISIVE)
	return {
		"metrics": metrics,
		"decisive": decisive,
		"informative": Decision.pick(g, Decision.INFORMATIVE),
		"verdict_decisive": Decision.combine(decisive.values()),
	}
