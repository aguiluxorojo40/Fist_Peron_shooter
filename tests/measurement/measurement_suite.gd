extends RefCounted
## Measurement-suite checks executed by tests/run_tests.gd (one hook line).
## Scope (T1/T6a): integrity of the preserved Python oracle and golden vectors, frozen schema files,
## example documents, canonical-form prerequisites and the R01-R43 traceability matrix.
## Pure data checks: no gameplay node, autoload or scene is touched. Requirements: R17-R20, R29, R36, R38.

const BASE := "res://tools/measurement/"
const TRACE := "res://docs/measurement/TRACEABILITY.md"
const GOLDEN_FORMAT := "fist_peron.measurement.golden/1"
const REQUIRED_TOP_KEYS := ["build", "campaign", "device", "device_results", "display", "events", "frames",
	"limitations", "role", "schema", "session_id", "timing"]
const LIMITATION_KEYS := ["battery", "gpu_time", "presentation", "surfaceflinger", "temperature"]
const STATES := ["DONE", "PARTIAL", "PENDING", "EXCLUDED"]
const V1_SHA256 := "8785c02a42272910391a4208fd3b3642cc91cd49a2cdaee50464b39f5e3b9032"
const DECISIVE := ["G1", "G2", "G3", "G4", "G5", "G6"]
const INFORMATIVE := ["G7a", "G7b", "G7c", "G8"]
const AUDITED_CASES := ["E7b", "E8b", "E8c", "E9b", "E10b"]

var _expect: Callable


func run(expect: Callable) -> void:
	_expect = expect
	_check_hash_list(BASE + "reference_model/results/SHA256SUMS", BASE + "reference_model/", "oracle", 13)
	_check_hash_list(BASE + "schema/schema.sha256", BASE + "schema/", "schema", 2)
	_check_hash_list(BASE + "golden/v2/SHA256SUMS", BASE, "golden2", 7)
	_check_golden()
	_check_golden_v2()
	_check_schema_files()
	_check_examples()
	_check_traceability()
	preload("res://tests/measurement/test_capture_core.gd").new().run(expect)
	preload("res://tests/measurement/test_golden2_conformance.gd").new().run(expect)
	preload("res://tests/measurement/test_steady_path.gd").new().run(expect)


func _read(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func _check_hash_list(list_path: String, root: String, label: String, expected_entries: int) -> void:
	var text := _read(list_path)
	_expect.call(text != "", "%s hash list exists" % label)
	var entries := 0
	for line in text.split("\n", false):
		var parts := line.strip_edges().split("  ", false)
		if parts.size() != 2:
			_expect.call(false, "%s hash list line is '<sha256>  <path>': %s" % [label, line])
			continue
		entries += 1
		var actual := FileAccess.get_sha256(root + parts[1])
		_expect.call(actual == parts[0], "%s file hash matches: %s" % [label, parts[1]])
	_expect.call(entries == expected_entries, "%s hash list has exactly %d entries (%d)" % [label, expected_entries, entries])


func _check_golden() -> void:
	var expected := _read(BASE + "golden/golden.sha256").strip_edges()
	_expect.call(expected.length() == 64, "golden hash file holds one SHA-256")
	_expect.call(FileAccess.get_sha256(BASE + "golden/cases.json") == expected, "golden vectors match golden.sha256")
	var data = JSON.parse_string(_read(BASE + "golden/cases.json"))
	_expect.call(data is Dictionary, "golden vectors parse as a JSON object")
	if data is Dictionary:
		_expect.call(data.get("format") == GOLDEN_FORMAT, "golden format tag is %s" % GOLDEN_FORMAT)


func _worst(states: Array) -> String:
	for worst in ["FAIL", "REVIEW", "NOT_MEASURED"]:
		if states.has(worst):
			return worst
	return "PASS"


func _check_golden_v2() -> void:
	## Functional rule over data: verdict_decisive depends on validity + G1..G6 only.
	_expect.call(FileAccess.get_sha256(BASE + "golden/cases.json") == V1_SHA256, "golden/1 historical vectors are byte-identical")
	var v1 = JSON.parse_string(_read(BASE + "golden/cases.json"))
	var v2 = JSON.parse_string(_read(BASE + "golden/v2/expectations.json"))
	_expect.call(v1 is Dictionary and v2 is Dictionary, "golden/1 and golden/2 parse")
	if not (v1 is Dictionary and v2 is Dictionary):
		return
	_expect.call(v2.get("format") == "fist_peron.measurement.golden/2", "golden/2 format tag")
	_expect.call(v2["inputs"]["sha256"] == V1_SHA256, "golden/2 pins the golden/1 inputs")
	_expect.call(v2["cases"].size() == 70 and v1["cases"].size() == 70, "golden/1 and golden/2 hold 70 cases")
	var v1_by := {}
	for c in v1["cases"]:
		v1_by[c["id"]] = c
	var consistent := true
	var informative_only := 0
	var decisive_fail := 0
	var by_id := {}
	for c in v2["cases"]:
		by_id[c["id"]] = c["expected"]
		var e: Dictionary = c["expected"]
		if e["verdict_decisive"] == "INVALID":
			consistent = consistent and e["validity"] == "INVALID" and not e.has("decisive")
			continue
		var states: Array = []
		for k in DECISIVE:
			states.append(e["decisive"][k])
		var want := _worst(states)
		if want == "PASS" and e.get("validity", "VALID") == "REVIEW":
			want = "REVIEW"
		consistent = consistent and e["verdict_decisive"] == want
		if want == "PASS":
			for k in INFORMATIVE:
				if e["informative"][k] != "PASS":
					informative_only += 1
					break
		if want == "FAIL":
			decisive_fail += 1
	_expect.call(consistent, "golden/2 verdict_decisive = worst(G1..G6) (+REVIEW validity), informative gates excluded")
	_expect.call(informative_only >= 5, "golden/2 holds informative-only failures that stay PASS (%d)" % informative_only)
	_expect.call(decisive_fail >= 5, "golden/2 holds decisive failures that are FAIL (%d)" % decisive_fail)
	for id in AUDITED_CASES:
		_expect.call(v1_by[id]["expected"]["verdict"] == "FAIL", "golden/1 keeps the historical verdict of %s" % id)
		_expect.call(by_id[id]["verdict_decisive"] == "PASS", "golden/2 %s: informative failure leaves the decisive verdict PASS" % id)
		var any_fail := false
		for k in INFORMATIVE:
			any_fail = any_fail or by_id[id]["informative"][k] == "FAIL"
		_expect.call(any_fail, "golden/2 %s still reports its informative FAIL" % id)


func _parse(path: String) -> Variant:
	return JSON.parse_string(_read(path))


func _check_schema_files() -> void:
	var session = _parse(BASE + "schema/session.schema.json")
	var manifest = _parse(BASE + "schema/manifest.schema.json")
	_expect.call(session is Dictionary and manifest is Dictionary, "both schemas parse as JSON objects")
	if not (session is Dictionary and manifest is Dictionary):
		return
	_expect.call(session.get("$id") == "fist_peron.measurement.session/1", "session schema id is frozen v1")
	_expect.call(manifest.get("$id") == "fist_peron.measurement.manifest/1", "manifest schema id is frozen v1")
	var required: Array = session.get("required", [])
	for key in REQUIRED_TOP_KEYS:
		_expect.call(required.has(key), "session schema requires '%s'" % key)


func _is_integral(value: Variant) -> bool:
	## JSON.parse_string yields float for every number; a canonical document only holds whole numbers.
	match typeof(value):
		TYPE_FLOAT:
			return is_equal_approx(value, round(value)) and absf(value) < 9007199254740992.0
		TYPE_DICTIONARY:
			for key in value:
				if not _is_integral(value[key]):
					return false
			return true
		TYPE_ARRAY:
			for item in value:
				if not _is_integral(item):
					return false
			return true
	return true


func _no_fraction_in_text(text: String) -> bool:
	## Canonical JSON never contains a decimal point or exponent outside of strings.
	var in_string := false
	var escaped := false
	for i in text.length():
		var c := text[i]
		if in_string:
			if escaped:
				escaped = false
			elif c == "\\":
				escaped = true
			elif c == "\"":
				in_string = false
		elif c == "\"":
			in_string = true
		elif (c == "." or c == "e" or c == "E") and i > 0 and text[i - 1] >= "0" and text[i - 1] <= "9":
			return false
	return true


func _check_examples() -> void:
	for name in ["session_official.json", "session_pilot_segments.json"]:
		var path: String = BASE + "schema/examples/" + name
		var text := _read(path)
		var doc = JSON.parse_string(text)
		_expect.call(doc is Dictionary, "example parses: %s" % name)
		if not (doc is Dictionary):
			continue
		for key in REQUIRED_TOP_KEYS:
			_expect.call(doc.has(key), "%s has '%s'" % [name, key])
		_expect.call(_is_integral(doc) and _no_fraction_in_text(text), "%s holds integers only (R19)" % name)
		var limitations: Dictionary = doc.get("limitations", {})
		var keys := limitations.keys()
		keys.sort()
		_expect.call(keys == LIMITATION_KEYS, "%s declares the five platform limitations (R18)" % name)
		var all_not_measured := true
		for k in limitations:
			all_not_measured = all_not_measured and limitations[k].get("status") == "NOT_MEASURED"
		_expect.call(all_not_measured, "%s limitations are all NOT_MEASURED (R18)" % name)
		_expect.call(doc.get("device_results", {}).get("authority") == "PROVISIONAL_DEVICE", "%s device results are provisional" % name)
	var official = _parse(BASE + "schema/examples/session_official.json")
	if official is Dictionary:
		_expect.call(official["build"]["build_flags"]["pilot_tools"] == false, "official example carries no pilot tools")
	var dir := DirAccess.open(BASE + "schema/examples/invalid")
	var invalid_count := 0
	if dir != null:
		for f in dir.get_files():
			if f.ends_with(".json"):
				invalid_count += 1
				_expect.call(JSON.parse_string(_read(BASE + "schema/examples/invalid/" + f)) is Dictionary, "invalid example is well-formed JSON: %s" % f)
	_expect.call(invalid_count >= 11, "at least 11 invalid session examples are kept (%d)" % invalid_count)


func _check_traceability() -> void:
	var seen := {}
	var states := {}
	var states_ok := true
	for line in _read(TRACE).split("\n", false):
		if not (line.begins_with("| R") and line.substr(3, 2).is_valid_int()):
			continue
		var cells := line.split("|", false)
		var rid := cells[0].strip_edges()
		seen[rid] = true
		states[rid] = cells[6].strip_edges() if cells.size() > 6 else ""
		if cells.size() < 8 or not STATES.has(cells[6].strip_edges()):
			states_ok = false
	for r in ["R10", "R12", "R20"]:
		_expect.call(states.get(r, "") == "PENDING", "%s is PENDING in the traceability matrix" % r)
	var done: Array = []
	for r in states:
		if states[r] == "DONE":
			done.append(r)
	done.sort()
	_expect.call(done == ["R04", "R06", "R07", "R08", "R09", "R28", "R29", "R32", "R41"], "exactly the nine evidenced requirements are DONE")
	_expect.call(seen.size() == 43, "traceability matrix has 43 unique requirements (%d)" % seen.size())
	var complete := true
	for i in range(1, 44):
		complete = complete and seen.has("R%02d" % i)
	_expect.call(complete, "traceability matrix covers R01..R43 without gaps")
	_expect.call(states_ok, "every traceability row has a valid state")
