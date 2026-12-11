extends Node
## Runs the real visual audit with whatever renderer the process has (CI: Xvfb + Mesa software GL) and prints one line
## per result. Usage: godot --path . --rendering-driver opengl3 res://tools/audit/run_audit.tscn -- OUT_DIR

func _ready() -> void:
	_go.call_deferred()


func _go() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0] if args.size() > 0 else "user://audit_cli"
	var audit := VisualAudit.new()
	add_child(audit)
	var res: Dictionary = await audit.run(out)
	for r in audit.report.results:
		print("AUDIT %s %s %s ms=%s evidence=%s" % [r["id"], r["verdict"], r["title"], r["duration_ms"], r["evidence_kind"]])
	print("AUDIT overall=%s zip=%s write_error=%s" % [res["summary"]["overall"], res["zip_path"], res["write_error"]])
	get_tree().quit(0)
