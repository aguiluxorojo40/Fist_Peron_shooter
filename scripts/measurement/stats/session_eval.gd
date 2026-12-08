extends RefCounted
## Layer L2: session marks -> STEADY interval set (boundary policy A) -> L1 statistics -> decisive verdict.
## Port of reference_model/model/session.py (policy A only) with decision.py post-processing (golden/2).
##
## Policy A: STEADY = [S0, E], E = S0 + D. fs = last mark <= S0, le = first mark >= E; the interval set is
## every interval between marks[fs] and marks[le]; T = marks[le] - marks[fs] >= D. The IN and CLIP policies of
## the oracle exist only to prove they hide boundary hitches and are intentionally not ported.
## Events: an invalidating event in (marks[fs], marks[le]] makes the session INVALID; within 2 s before
## marks[fs] it makes it REVIEW. An interval >= 5 s -> REVIEW (SUSPECT_LONG).
## GDScript-only safety code (not in golden): INVALID_INTERVAL_TOO_LARGE for an interval above 2^31 us.

const Gates := preload("res://scripts/measurement/stats/gates.gd")
const Windows := preload("res://scripts/measurement/stats/windows.gd")
const Decision := preload("res://scripts/measurement/stats/decision.gd")

const INVALIDATING: Array[String] = ["PAUSE", "RESUME", "FOCUS_LOST", "FOCUS_GAINED", "PROFILE_CHANGE", "APP_BACKGROUND"]
const ENTRY_GUARD_US := 2000000
const SUSPECT_LONG_US := 5000000


static func _invalid(codes: Array) -> Dictionary:
	return {"validity": "INVALID", "codes": codes, "verdict_decisive": "INVALID", "decisive": null,
		"informative": null, "metrics": null, "boundary": null}


## marks: strictly increasing microsecond timestamps. events: Array of [t_us, type] (any order is accepted;
## events are examined individually). Returns the golden/2 expectation shape.
static func evaluate(marks: PackedInt64Array, s0: int, e: int, events: Array = []) -> Dictionary:
	var inv: Array = []
	var nonpos := false
	for i in range(1, marks.size()):
		if marks[i] <= marks[i - 1]:
			nonpos = true
			break
	if nonpos:
		inv.append("INVALID_NONPOS")
	if e <= s0:
		inv.append("INVALID_WINDOW")
	if not inv.is_empty():
		return _invalid(inv)
	# policy A selection
	var fs := marks.bsearch(s0, false) - 1
	var le := marks.bsearch(e, true)
	if fs < 0:
		return _invalid(["INVALID_DURATION:NO_ENTRY_MARK"])
	if le >= marks.size():
		return _invalid(["INVALID_DURATION:NO_EXIT_MARK"])
	var start := marks[fs]
	var end := marks[le]
	if end - start < e - s0:
		inv.append("INVALID_INCONSISTENT")
	var rev: Array = []
	for ev in events:
		var t: int = ev[0]
		var typ: String = ev[1]
		if INVALIDATING.has(typ):
			if t > start and t <= end:
				inv.append("INVALID_EVENT:%s@%d" % [typ, t])
			elif t >= start - ENTRY_GUARD_US and t <= start:
				rev.append("EVENT_NEAR_ENTRY:%s@%d" % [typ, t])
	if not inv.is_empty():
		return _invalid(inv)
	var count := le - fs
	var dts := PackedInt64Array()
	dts.resize(count)
	var longest := 0
	for i in count:
		var d := marks[fs + 1 + i] - marks[fs + i]
		dts[i] = d
		longest = maxi(longest, d)
	if longest > Windows.MAX_INTERVAL_US:
		return _invalid(["INVALID_INTERVAL_TOO_LARGE"])
	var res := Gates.evaluate(dts)
	if longest >= SUSPECT_LONG_US:
		rev.append("SUSPECT_LONG")
	var decisive: Dictionary = res["decisive"]
	if decisive.values().has("REVIEW"):
		rev.append("GATE_REVIEW")
	if decisive.values().has("NOT_MEASURED"):
		rev.append("GATE_NOT_MEASURED")
	var validity := "REVIEW" if not rev.is_empty() else "VALID"
	return {
		"validity": validity,
		"codes": rev,
		"verdict_decisive": Decision.verdict_decisive(decisive, validity),
		"decisive": decisive,
		"informative": res["informative"],
		"metrics": res["metrics"],
		"boundary": {"entry_dt": dts[0], "exit_dt": dts[count - 1], "entry_overhang": s0 - start, "exit_overhang": end - e},
	}
