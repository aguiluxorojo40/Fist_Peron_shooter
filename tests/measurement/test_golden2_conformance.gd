extends RefCounted
## T2 CONFORMANCE: the GDScript decision logic against golden/2 (70 cases + d1 + soak). Class: CONFORMANCE.
## Inputs come from golden/1 (pinned by hash), expectations from golden/2 (pinned by hash). The golden files are
## only read: a failing case is a defect of the GDScript port, never a reason to edit the vectors.
## Requirements: R06, R07, R08, R09, R22, R30 (model-equivalent subset), R32 (validity rules), R41.

const Gates := preload("res://scripts/measurement/stats/gates.gd")
const SessionEval := preload("res://scripts/measurement/stats/session_eval.gd")
const S1Soak := preload("res://scripts/measurement/stats/s1_soak.gd")
const Decision := preload("res://scripts/measurement/stats/decision.gd")

const BASE := "res://tools/measurement/"
const V1_SHA256 := "8785c02a42272910391a4208fd3b3642cc91cd49a2cdaee50464b39f5e3b9032"
const V2_SHA256 := "b04bd7bbc7b12b03cce3feaa37269d9d7291e92705e6b440cd490e1e082863a1"
const STATES := ["PASS", "FAIL", "REVIEW", "NOT_MEASURED"]

var _expect: Callable


func run(expect: Callable) -> void:
	_expect = expect
	_expect.call(FileAccess.get_sha256(BASE + "golden/cases.json") == V1_SHA256, "[conformance] golden/1 inputs match their pinned hash before use")
	_expect.call(FileAccess.get_sha256(BASE + "golden/v2/expectations.json") == V2_SHA256, "[conformance] golden/2 expectations match their pinned hash before use")
	var v1 = JSON.parse_string(FileAccess.get_file_as_string(BASE + "golden/cases.json"))
	var v2 = JSON.parse_string(FileAccess.get_file_as_string(BASE + "golden/v2/expectations.json"))
	if not (v1 is Dictionary and v2 is Dictionary):
		_expect.call(false, "[conformance] golden files parse")
		return
	var expected_by_id := {}
	for c in v2["cases"]:
		expected_by_id[c["id"]] = c["expected"]
	var passed := 0
	var failed_ids: Array[String] = []
	var l1 := 0
	var l2 := 0
	for c in v1["cases"]:
		var exp: Dictionary = expected_by_id[c["id"]]
		var got: Dictionary
		if c["layer"] == "L1":
			l1 += 1
			got = Gates.evaluate(_unrle(c["intervals_us"]))
		else:
			l2 += 1
			var events: Array = []
			for ev in c["events"]:
				events.append([int(ev[0]), str(ev[1])])
			var marks := Gates.marks_from(_unrle(c["steps_us"]), int(c["marks0_us"]))
			got = SessionEval.evaluate(marks, int(c["S0_us"]), int(c["E_us"]), events)
		var diff := _diff(exp, got, "")
		if diff.is_empty():
			passed += 1
		else:
			failed_ids.append("%s:%s" % [c["id"], diff])
	_expect.call(l1 == 38 and l2 == 32, "[conformance] golden holds 38 L1 and 32 L2 cases (%d/%d)" % [l1, l2])
	_expect.call(failed_ids.is_empty(), "[conformance] all 70 golden/2 cases match field by field (%d ok) %s" % [passed, str(failed_ids.slice(0, 3))])
	_expect.call(passed == 70, "[conformance] 70 of 70 cases conform")
	_audited(v1, expected_by_id)
	_d1(v2)
	_soak(v2)


func _unrle(pairs: Array) -> PackedInt64Array:
	var out := PackedInt64Array()
	for p in pairs:
		var v := int(p[0])
		for i in int(p[1]):
			out.append(v)
	return out


## Field-by-field comparison of the golden expectation against the computed result; "" when equal.
## Numbers are compared as integers (JSON.parse_string returns every number as float).
func _diff(exp: Variant, got: Variant, path: String) -> String:
	if exp is Dictionary:
		if not (got is Dictionary):
			return path + " not a dictionary"
		for k in exp:
			if not got.has(k):
				return "%s.%s missing" % [path, k]
			var d := _diff(exp[k], got[k], path + "." + str(k))
			if not d.is_empty():
				return d
		return ""
	if exp is Array:
		if not (got is Array) or exp.size() != got.size():
			return path + " array size"
		for i in exp.size():
			var d := _diff(exp[i], got[i], "%s[%d]" % [path, i])
			if not d.is_empty():
				return d
		return ""
	if typeof(exp) == TYPE_FLOAT:
		return "" if typeof(got) == TYPE_INT and int(exp) == got and float(int(exp)) == exp else "%s %s != %s" % [path, str(exp), str(got)]
	return "" if exp == got and typeof(exp) == typeof(got) else "%s %s != %s" % [path, str(exp), str(got)]


func _audited(v1: Dictionary, expected_by_id: Dictionary) -> void:
	# E7b, E8b, E8c, E9b, E10b: only informative gates fail -> decisive verdict stays PASS; informative FAIL is kept.
	var by_id := {}
	for c in v1["cases"]:
		by_id[c["id"]] = c
	for id in ["E7b", "E8b", "E8c", "E9b", "E10b"]:
		var c: Dictionary = by_id[id]
		var marks := Gates.marks_from(_unrle(c["steps_us"]), int(c["marks0_us"]))
		var r := SessionEval.evaluate(marks, int(c["S0_us"]), int(c["E_us"]), [])
		var any_informative_fail: bool = r["informative"].values().has("FAIL")
		_expect.call(any_informative_fail and r["verdict_decisive"] == "PASS" and not r["decisive"].values().has("FAIL"),
			"[conformance] %s: an informative-only FAIL is reported and leaves the decisive verdict PASS" % id)
		# same property at layer L1, on exactly the STEADY interval set of the case
		var fs := marks.bsearch(int(c["S0_us"]), false) - 1
		var le := marks.bsearch(int(c["E_us"]), true)
		var dts := PackedInt64Array()
		for i in range(fs + 1, le + 1):
			dts.append(marks[i] - marks[i - 1])
		var l1 := Gates.evaluate(dts)
		_expect.call(l1["verdict_decisive"] == "PASS" and l1["informative"].values().has("FAIL"),
			"[conformance] %s (L1): informative FAIL does not change verdict_decisive" % id)
	# any decisive FAIL must change the verdict, whatever the informative gates say
	var decisive_fail_seen := 0
	for id in expected_by_id:
		var e: Dictionary = expected_by_id[id]
		if e.has("decisive") and e["decisive"] != null and e["decisive"].values().has("FAIL"):
			decisive_fail_seen += 1
			_expect.call(e["verdict_decisive"] == "FAIL", "[conformance] %s: a decisive FAIL gives verdict FAIL" % id)
	_expect.call(decisive_fail_seen >= 5, "[conformance] at least 5 golden cases exercise a decisive FAIL (%d)" % decisive_fail_seen)


func _d1(v2: Dictionary) -> void:
	var exact := true
	for v in v2["d1"]:
		var n := int(v["n"])
		var t := int(v["T_us"])
		var pass_exact: bool = n * 1000000 >= Gates.FPS_MIN * t
		exact = exact and (v["g1"] == "PASS") == pass_exact
	_expect.call(v2["d1"].size() == 13 and exact, "[conformance] the 13 D1 vectors reproduce G1 with exact integer arithmetic")


func _soak(v2: Dictionary) -> void:
	for s in v2["soak"]:
		var marks := Gates.marks_from(_unrle(s["intervals_us"]))
		var r := S1Soak.evaluate(marks)
		_expect.call(not r.is_empty() and r["f_first"] == s["f_first"] and r["f_last"] == s["f_last"], "[conformance] soak %s window frame counts" % s["id"])
		_expect.call(r["ok"] == (s["s1"] == "PASS"), "[conformance] soak %s S1 = %s (informative)" % [s["id"], s["s1"]])
