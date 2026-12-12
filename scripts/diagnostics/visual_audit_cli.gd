extends Node
## Desktop/CI entry point for the FULL VISUAL AUDIT (ADR-0011).
## Usage: godot --path . res://scenes/diagnostics/visual_audit_cli.tscn -- --out=/abs/dir
## Exit code: 0 when a ZIP was written, 2 when it was not. Verdicts never change the exit code: the ZIP is the result.


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	var out_dir := "user://visual_audit"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_dir = arg.trim_prefix("--out=")
	var audit := VisualAudit.new()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--only="):
			audit.only_ids = PackedStringArray(arg.trim_prefix("--only=").split(","))
		elif arg.begins_with("--max-fps="):
			Engine.max_fps = int(arg.trim_prefix("--max-fps="))  # real frame-rate cap for calibration runs
	add_child(audit)
	var result: Dictionary = await audit.run(out_dir)
	for r in audit.report.results:
		print("AUDIT %s %s %s ms=%s evidence=%s" % [r["id"], r["verdict"], r["title"], r["duration_ms"], r["evidence_kind"]])
	print("VISUAL_AUDIT_ZIP=", result["zip_path"])
	print("VISUAL_AUDIT_REAL_RENDERER=", result["real_renderer"])
	print(result["clipboard"])
	get_tree().quit(0 if int(result["write_error"]) == OK else 2)
