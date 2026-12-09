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
	f.store_buffer(FileAccess.get_file_as_bytes("user://logs/runtime.log"))
	f.close()
	return path
