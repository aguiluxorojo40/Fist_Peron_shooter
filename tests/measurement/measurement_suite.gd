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

var _expect: Callable


func run(expect: Callable) -> void:
	_expect = expect
	_check_hash_list(BASE + "reference_model/results/SHA256SUMS", BASE + "reference_model/", "oracle")
	_check_hash_list(BASE + "schema/schema.sha256", BASE + "schema/", "schema")
	_check_golden()
	_check_schema_files()
	_check_examples()
	_check_traceability()


func _read(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func _check_hash_list(list_path: String, root: String, label: String) -> void:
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
	_expect.call(entries >= 2, "%s hash list has entries (%d)" % [label, entries])


func _check_golden() -> void:
	var expected := _read(BASE + "golden/golden.sha256").strip_edges()
	_expect.call(expected.length() == 64, "golden hash file holds one SHA-256")
	_expect.call(FileAccess.get_sha256(BASE + "golden/cases.json") == expected, "golden vectors match golden.sha256")
	var data = JSON.parse_string(_read(BASE + "golden/cases.json"))
	_expect.call(data is Dictionary, "golden vectors parse as a JSON object")
	if data is Dictionary:
		_expect.call(data.get("format") == GOLDEN_FORMAT, "golden format tag is %s" % GOLDEN_FORMAT)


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
	var states_ok := true
	for line in _read(TRACE).split("\n", false):
		if not (line.begins_with("| R") and line.substr(3, 2).is_valid_int()):
			continue
		var cells := line.split("|", false)
		var rid := cells[0].strip_edges()
		seen[rid] = true
		if cells.size() < 8 or not STATES.has(cells[6].strip_edges()):
			states_ok = false
	_expect.call(seen.size() == 43, "traceability matrix has 43 unique requirements (%d)" % seen.size())
	var complete := true
	for i in range(1, 44):
		complete = complete and seen.has("R%02d" % i)
	_expect.call(complete, "traceability matrix covers R01..R43 without gaps")
	_expect.call(states_ok, "every traceability row has a valid state")
