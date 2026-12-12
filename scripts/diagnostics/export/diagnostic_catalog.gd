class_name DiagnosticCatalog
extends RefCounted
## Pure naming/classification rules for exported diagnostics. Public layout under Download/FPS/:
##   visual_audit/VA001.zip, logs/LOG001.txt, performance/PERF001.json, diagnostics/DIAG001.zip, crashes/ERR001.txt, index.json

const PUBLIC_ROOT := "FPS"
const INDEX_NAME := "index.json"
const KINDS := {
	"va": {"prefix": "VA", "dir": "visual_audit", "ext": "zip", "mime": "application/zip"},
	"log": {"prefix": "LOG", "dir": "logs", "ext": "txt", "mime": "text/plain"},
	"perf": {"prefix": "PERF", "dir": "performance", "ext": "json", "mime": "application/json"},
	"diag": {"prefix": "DIAG", "dir": "diagnostics", "ext": "zip", "mime": "application/zip"},
	"err": {"prefix": "ERR", "dir": "crashes", "ext": "txt", "mime": "text/plain"},
}


static func kind_ids() -> Array:
	return KINDS.keys()


static func display_name(kind: String, number: int) -> String:
	var k: Dictionary = KINDS[kind]
	return "%s%03d.%s" % [k["prefix"], number, k["ext"]]


static func rel_dir(kind: String) -> String:
	return "%s/%s" % [PUBLIC_ROOT, KINDS[kind]["dir"]]


static func mime(kind: String) -> String:
	return KINDS[kind]["mime"]


## "VA012.zip" -> {kind:"va", number:12}; {} when the name is not one of ours.
static func parse_public_name(file_name: String) -> Dictionary:
	for kind in KINDS:
		var k: Dictionary = KINDS[kind]
		var re := RegEx.create_from_string("^%s(\\d{3,})\\.%s$" % [k["prefix"], k["ext"]])
		var m := re.search(file_name)
		if m != null:
			return {"kind": kind, "number": int(m.get_string(1))}
	return {}


## Classifies a private/recovered file by its original name. {} = not a diagnostic we export.
static func classify_source(file_name: String) -> Dictionary:
	var lower := file_name.to_lower()
	var public := parse_public_name(file_name.to_upper().replace(".ZIP", ".zip").replace(".TXT", ".txt").replace(".JSON", ".json"))
	if not public.is_empty():
		return {"kind": public["kind"], "timestamp": 0}
	if lower.begins_with("visual_audit_") and lower.ends_with(".zip"):
		return {"kind": "va", "timestamp": timestamp_from_name(file_name)}
	if lower.begins_with("perf") and lower.ends_with(".json"):
		return {"kind": "perf", "timestamp": timestamp_from_name(file_name)}
	if (lower.begins_with("crash") or lower.begins_with("err")) and (lower.ends_with(".txt") or lower.ends_with(".log")):
		return {"kind": "err", "timestamp": timestamp_from_name(file_name)}
	if lower.begins_with("diag") and lower.ends_with(".zip"):
		return {"kind": "diag", "timestamp": timestamp_from_name(file_name)}
	if lower.contains("runtime") and (lower.ends_with(".log") or ".log." in lower or lower.ends_with(".txt")):
		return {"kind": "log", "timestamp": 0}
	return {}


## "visual_audit_2026-12-09_12-19-01.zip" -> unix-like sortable seconds; 0 when the name carries no stamp.
static func timestamp_from_name(file_name: String) -> int:
	var m := RegEx.create_from_string("(\\d{4})-(\\d{2})-(\\d{2})[_T](\\d{2})-(\\d{2})-(\\d{2})").search(file_name)
	if m == null:
		return 0
	return Time.get_unix_time_from_datetime_dict({
		"year": int(m.get_string(1)), "month": int(m.get_string(2)), "day": int(m.get_string(3)),
		"hour": int(m.get_string(4)), "minute": int(m.get_string(5)), "second": int(m.get_string(6)),
	})


static func sha256_file(path: String, cancel: Callable = Callable()) -> String:
	if not cancel.is_valid():
		return FileAccess.get_sha256(path)  # native; the chunked loop below exists only to stay cancellable on big imports
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	while not f.eof_reached():
		if cancel.is_valid() and bool(cancel.call()):
			return ""
		var chunk := f.get_buffer(1048576)
		if chunk.size() > 0:
			ctx.update(chunk)
	return ctx.finish().hex_encode()
