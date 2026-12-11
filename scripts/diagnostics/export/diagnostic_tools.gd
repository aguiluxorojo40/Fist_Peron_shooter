class_name DiagnosticTools
extends RefCounted
## Generators for the manual diagnostics: the controlled A->B campaign audit and the full diagnostic bundle.


## A tiny, clearly labelled private audit ZIP (no rendering involved) used to prove that an update-over install keeps
## and then exports private audits. Never mixes with real results: report.json says what it is.
static func create_ab_test_audit(dir: String, build_id: String) -> String:
	var abs_dir := ProjectSettings.globalize_path(dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var path := abs_dir.path_join("visual_audit_%s.zip" % stamp)
	var zip := ZIPPacker.new()
	if zip.open(path) != OK:
		return ""
	var nonce := "%d-%d" % [Time.get_unix_time_from_system(), randi()]
	zip.start_file("report.json")
	zip.write_file(JSON.stringify({"controlled_test": true, "purpose": "A->B update-over validation", "created_in_build": build_id, "nonce": nonce, "overall": "N/A (not a real audit)"}, "\t").to_utf8_buffer())
	zip.close_file()
	zip.close()
	return path


## Logs + settings + saves + journal in one ZIP (kind DIAG). Reads originals, writes only to `out_path`.
static func create_diag_bundle(out_path: String, journal_path: String) -> int:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_path.get_base_dir()))
	var zip := ZIPPacker.new()
	var err := zip.open(ProjectSettings.globalize_path(out_path))
	if err != OK:
		return err
	var sources := {"logs": "user://logs", "saves": "user://saves", "diagnostics": journal_path.get_base_dir()}
	for folder in sources:
		if not DirAccess.dir_exists_absolute(sources[folder]):
			continue  # e.g. user://saves before the first save exists
		for n in DirAccess.get_files_at(sources[folder]):
			if n.ends_with(".tmp") or n.ends_with(".part"):
				continue
			zip.start_file("%s/%s" % [folder, n])
			zip.write_file(FileAccess.get_file_as_bytes(String(sources[folder]).path_join(n)))
			zip.close_file()
	if FileAccess.file_exists("user://settings.cfg"):
		zip.start_file("settings.cfg")
		zip.write_file(FileAccess.get_file_as_bytes("user://settings.cfg"))
		zip.close_file()
	zip.start_file("device.json")
	zip.write_file(JSON.stringify({"os": OS.get_name(), "model": OS.get_model_name(), "godot": Engine.get_version_info()["string"],
		"data_dir": OS.get_user_data_dir(), "created": Time.get_datetime_string_from_system()}, "\t").to_utf8_buffer())
	zip.close_file()
	zip.close()
	return OK


## Snapshot of the live runtime.log (it keeps growing, so the automatic scan skips it).
static func snapshot_log(dir: String) -> String:
	if not FileAccess.file_exists("user://logs/runtime.log"):
		return ""
	var abs_dir := ProjectSettings.globalize_path(dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var path := abs_dir.path_join("runtime_%s.log" % stamp)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_buffer(FileAccess.get_file_as_bytes("user://logs/runtime.log"))
	f.close()
	return path


const AUDIT_REQUIRED_FILES := ["report.json", "report.md", "measurements.csv", "screenshots/index.csv"]


## Provenance of one private diagnostic file, read from the file itself. Only facts the file states are recorded:
## anything unknown stays "" (never invented). For visual-audit ZIPs it also says whether the ZIP is a COMPLETE audit
## (all report files + a non-empty result list) or merely structurally valid, and whether it is a synthetic A->B
## test file (report.json has `controlled_test`). Safe to call from the worker thread.
static func provenance_for(path: String, kind: String) -> Dictionary:
	var out := {"synthetic": false, "origin_build": "", "origin_device": "", "graphics": "", "result": "", "session": "", "audit_complete": false, "zip_valid": false}
	if kind != "va" or not path.to_lower().ends_with(".zip") or path.begins_with("content:"):
		return out
	var zr := ZIPReader.new()
	if zr.open(path) != OK:
		return out
	out["zip_valid"] = true
	var names := zr.get_files()
	var has_all := true
	for req in AUDIT_REQUIRED_FILES:
		if not names.has(req):
			has_all = false
	if names.has("report.json"):
		var json := JSON.new()
		if json.parse(zr.read_file("report.json").get_string_from_utf8()) == OK and json.data is Dictionary:
			var d: Dictionary = json.data
			if bool(d.get("controlled_test", false)):
				out["synthetic"] = true
				out["origin_build"] = str(d.get("created_in_build", ""))
				out["result"] = str(d.get("overall", ""))
				has_all = false
			else:
				var meta: Dictionary = d.get("meta", {}) if d.get("meta", {}) is Dictionary else {}
				var summ: Dictionary = d.get("summary", {}) if d.get("summary", {}) is Dictionary else {}
				var res: Array = d.get("results", []) if d.get("results", []) is Array else []
				out["origin_build"] = "%s %s" % [str(meta.get("version_name", meta.get("project_version", ""))), str(meta.get("commit_sha", ""))] if meta.has("version_name") or meta.has("project_version") or meta.has("commit_sha") else ""
				out["origin_build"] = String(out["origin_build"]).strip_edges()
				out["origin_device"] = str(meta.get("model", ""))
				out["graphics"] = ("%s / %s" % [str(meta.get("adapter", "")), str(meta.get("rendering_driver", ""))]) if meta.has("adapter") else ""
				out["session"] = str(meta.get("timestamp", ""))
				out["result"] = str(summ.get("overall", ""))
				if res.is_empty() or int(summ.get("tests", 0)) <= 0:
					has_all = false
		else:
			has_all = false
	out["audit_complete"] = has_all and not bool(out["synthetic"])
	zr.close()
	return out
