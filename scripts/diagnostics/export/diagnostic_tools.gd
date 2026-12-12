class_name DiagnosticTools
extends RefCounted
## Generators for the manual diagnostics: the controlled A->B campaign audit and the full diagnostic bundle.


const MAX_BUNDLE_FILE_BYTES := 16 * 1024 * 1024
static var _uniq := 0


## A path in `dir` that does not exist yet: millisecond stamp + a process-wide counter, so two files generated in the
## same second (or the same millisecond) can never collide or overwrite each other.
static func unique_path(dir: String, prefix: String, ext: String) -> String:
	var abs_dir := ProjectSettings.globalize_path(dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	while true:
		_uniq += 1
		var ms := Time.get_ticks_msec() % 1000
		var path := abs_dir.path_join("%s_%s-%03d-%02d.%s" % [prefix, stamp, ms, _uniq % 100, ext])
		if not FileAccess.file_exists(path):
			return path
	return ""


## Writes a ZIP transactionally: `files` maps in-zip names to PackedByteArray; everything goes to <path>.part, every
## ZIPPacker result is checked, and only a complete archive is renamed to its final name. Returns an Error code.
static func write_zip_atomic(path: String, files: Dictionary) -> int:
	var part := path + ".part"
	var zip := ZIPPacker.new()
	var err := zip.open(part)
	if err != OK:
		return err
	for n in files:
		err = zip.start_file(String(n))
		if err == OK:
			err = zip.write_file(files[n] as PackedByteArray)
		if err == OK:
			err = zip.close_file()
		if err != OK:
			zip.close()
			DirAccess.remove_absolute(part)
			return err
	err = zip.close()
	if err != OK:
		DirAccess.remove_absolute(part)
		return err
	err = DirAccess.rename_absolute(part, path)
	if err != OK:
		DirAccess.remove_absolute(part)  # never leave a half-published file behind
	return err


## A tiny, clearly labelled private audit ZIP (no rendering involved) used to prove that an update-over install keeps
## and then exports private audits. Never mixes with real results: report.json says what it is.
static func create_ab_test_audit(dir: String, build_id: String) -> String:
	var path := unique_path(dir, "visual_audit", "zip")
	var nonce := "%d-%d" % [Time.get_unix_time_from_system(), randi()]
	var report := {"controlled_test": true, "purpose": "A->B update-over validation", "created_in_build": build_id, "nonce": nonce, "overall": "N/A (not a real audit)"}
	if write_zip_atomic(path, {"report.json": JSON.stringify(report, "\t").to_utf8_buffer()}) != OK:
		return ""
	return path


## Logs + settings + saves + journal as {files: {zip path: bytes}, skipped: PackedStringArray}. Reads originals only.
## Files over MAX_BUNDLE_FILE_BYTES are listed instead of being loaded whole into memory; missing folders are optional.
static func collect_bundle_files(journal_path: String) -> Dictionary:
	var files := {}
	var skipped := PackedStringArray()
	var sources := {"logs": "user://logs", "saves": "user://saves", "diagnostics": journal_path.get_base_dir()}
	for folder in sources:
		if not DirAccess.dir_exists_absolute(sources[folder]):
			continue
		for n in DirAccess.get_files_at(sources[folder]):
			if n.ends_with(".tmp") or n.ends_with(".part"):
				continue
			var src: String = String(sources[folder]).path_join(n)
			var f := FileAccess.open(src, FileAccess.READ)
			if f == null:
				skipped.append("%s (open error %s)" % [src, error_string(FileAccess.get_open_error())])
				continue
			if f.get_length() > MAX_BUNDLE_FILE_BYTES:
				skipped.append("%s (%d bytes > limit)" % [src, f.get_length()])
				continue
			files["%s/%s" % [folder, n]] = f.get_buffer(f.get_length())
	if FileAccess.file_exists("user://settings.cfg"):
		files["settings.cfg"] = FileAccess.get_file_as_bytes("user://settings.cfg")
	files["device.json"] = JSON.stringify({"os": OS.get_name(), "model": OS.get_model_name(), "godot": Engine.get_version_info()["string"],
		"created": Time.get_datetime_string_from_system()}, "\t").to_utf8_buffer()
	if not skipped.is_empty():
		files["skipped.txt"] = "\n".join(skipped).to_utf8_buffer()
	return {"files": files, "skipped": skipped}


## The bundle as one ZIP (kind DIAG), written atomically to `out_path`.
static func create_diag_bundle(out_path: String, journal_path: String) -> int:
	var parent := ProjectSettings.globalize_path(out_path.get_base_dir())
	var mk := DirAccess.make_dir_recursive_absolute(parent)
	if mk != OK and not DirAccess.dir_exists_absolute(parent):
		return mk
	return write_zip_atomic(ProjectSettings.globalize_path(out_path), collect_bundle_files(journal_path)["files"])


## Snapshot of the live runtime.log (it keeps growing, so the automatic scan skips it). "" on any failure.
static func snapshot_log(dir: String) -> String:
	var log_service: Node = Engine.get_main_loop().root.get_node_or_null("LogService") if Engine.get_main_loop() is SceneTree else null
	if log_service != null and log_service.has_method("flush_now"):
		log_service.flush_now()  # the live log is buffered: make it complete before copying it
	if not FileAccess.file_exists("user://logs/runtime.log"):
		return ""
	var path := unique_path(dir, "runtime", "log")
	var part := path + ".part"
	if DirAccess.copy_absolute(ProjectSettings.globalize_path("user://logs/runtime.log"), part) != OK:  # native copy
		DirAccess.remove_absolute(part)
		return ""
	if DirAccess.rename_absolute(part, path) != OK:
		DirAccess.remove_absolute(part)
		return ""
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
