class_name ExportJournal
extends RefCounted
## Crash-safe journal of every diagnostic file seen and its export state. Stored privately (user://), written
## atomically (tmp -> rotate to .bak -> rename), loaded with .bak fallback. Entries are keyed by SHA-256 of the
## original so the same content is never exported twice. Identifiers are assigned once and never reused.

const SCHEMA := 1
const STATE_PENDING := "pending"
const STATE_EXPORTED := "exported"
const STATE_FAILED := "failed"

var path := ""
var data := {}
var loaded_from_backup := false


func _init(p_path: String = "") -> void:
	path = p_path
	data = _fresh()


static func _fresh() -> Dictionary:
	var counters := {}
	for k in DiagnosticCatalog.kind_ids():
		counters[k] = 0
	return {"schema": SCHEMA, "counters": counters, "entries": {}, "builds": [], "hold_build": "", "last_run": {}}


func load_from_disk() -> void:
	data = _fresh()
	loaded_from_backup = false
	for candidate in [path, path + ".bak"]:
		if not FileAccess.file_exists(candidate):
			continue
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(candidate))
		if parsed is Dictionary and parsed.has("entries") and parsed.has("counters"):
			data = parsed
			for k in DiagnosticCatalog.kind_ids():
				if not (data["counters"] as Dictionary).has(k):
					data["counters"][k] = 0
			loaded_from_backup = candidate != path
			return


func save() -> int:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(data, "\t"))
	f.close()
	if FileAccess.file_exists(path):
		if FileAccess.file_exists(path + ".bak"):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path + ".bak"))
		DirAccess.rename_absolute(ProjectSettings.globalize_path(path), ProjectSettings.globalize_path(path + ".bak"))
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))


func entries() -> Dictionary:
	return data["entries"]


func entry(sha: String) -> Dictionary:
	return (data["entries"] as Dictionary).get(sha, {})


func has_entry(sha: String) -> bool:
	return (data["entries"] as Dictionary).has(sha)


func raise_counter(kind: String, at_least: int) -> void:
	if int(data["counters"][kind]) < at_least:
		data["counters"][kind] = at_least


## Reserves the next identifier of a kind. Persisted by the caller via save().
func next_number(kind: String) -> int:
	data["counters"][kind] = int(data["counters"][kind]) + 1
	return int(data["counters"][kind])


func status_counts() -> Dictionary:
	var c := {"total": 0, "exported": 0, "pending": 0, "failed": 0, "imported": 0}
	for sha in data["entries"]:
		var e: Dictionary = data["entries"][sha]
		c["total"] += 1
		c[String(e["state"])] = int(c.get(String(e["state"]), 0)) + 1
		if String(e.get("source", "")) == "imported":
			c["imported"] += 1
	return c
