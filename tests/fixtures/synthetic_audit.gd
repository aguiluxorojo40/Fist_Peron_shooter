extends RefCounted
## Test fixture (never shipped): a tiny ZIP labelled `controlled_test`, like the A->B probes of earlier builds.
## Production code only DETECTS such files (DiagnosticTools.provenance_for); it no longer generates them.


static func make(dir: String, build_id: String) -> String:
	var path := DiagnosticTools.unique_path(dir, "visual_audit", "zip")
	var report := {"controlled_test": true, "purpose": "synthetic fixture", "created_in_build": build_id,
		"nonce": "%d-%d" % [Time.get_unix_time_from_system(), randi()], "overall": "N/A (not a real audit)"}
	if DiagnosticTools.write_zip_atomic(path, {"report.json": JSON.stringify(report, "\t").to_utf8_buffer()}) != OK:
		return ""
	return path
