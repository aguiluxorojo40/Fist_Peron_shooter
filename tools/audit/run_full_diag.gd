extends Node
## Runs the FULL diagnostic with REAL collaborators (real VisualAudit, real export service + filesystem backend, real
## PerfMonitor/LogService) and verifies the published result. Usage (needs a renderer, e.g. Xvfb + Mesa):
##   godot --path . --rendering-driver opengl3 res://tools/audit/run_full_diag.tscn -- OUT_DIR [--play=SECONDS]
## --play=N first plays N seconds of the real scripted gameplay loop so the performance step has real samples (>=115 s
## are needed for a verdict; otherwise PERF is reported SKIP, never PASS).

const Orchestrator = preload("res://scripts/diagnostics/core/diagnostic_orchestrator.gd")


func _ready() -> void:
	_go.call_deferred()


func _go() -> void:
	var out := "user://fulldiag_cli"
	var play := 0.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--play="):
			play = float(a.trim_prefix("--play="))
		else:
			out = a
	var abs_out := ProjectSettings.globalize_path(out)
	DirAccess.make_dir_recursive_absolute(abs_out)
	var public := abs_out.path_join("public")
	var svc := DiagnosticExportService.new()
	add_child(svc)
	svc.scan_dirs = [abs_out.path_join("work/bundles")]
	svc.work_dir = abs_out.path_join("work")
	svc.setup(FilesystemExportBackend.new(public), abs_out.path_join("state/journal.json"), "cli")
	if play > 0.0:
		var probe: Node = (load("res://scripts/diagnostics/perf_probe_cli.gd") as GDScript).new()
		probe.quit_when_done = false
		probe.seconds = play
		add_child(probe)
		await probe.finished
		probe.queue_free()  # also frees the real main scene it instantiated
		for i in 5:
			await get_tree().process_frame
	var orch = Orchestrator.new()
	orch.out_dir = abs_out.path_join("work/bundles")
	orch.deps = Orchestrator.real_deps(self, svc)
	var result: Dictionary = await orch.run_all()
	for r in result["results"]:
		print("FULLDIAG %s %s %s | %s" % [r["id"], r["verdict"], r["measured"], r["cause"]])
	print("FULLDIAG overall=%s duration_ms=%s" % [result["overall"], result["duration_ms"]])
	var pub_zip := public.path_join("FPS/diagnostics/DIAG001.zip")
	print("FULLDIAG published=%s" % FileAccess.file_exists(pub_zip))
	if FileAccess.file_exists(pub_zip):
		var zr := ZIPReader.new()
		if zr.open(pub_zip) == OK:
			var names := zr.get_files()
			print("FULLDIAG zip_files=%d has_report=%s has_steps=%s has_audit=%s has_device=%s" % [names.size(), "REPORT.md" in names, "steps.json" in names,
				Array(names).any(func(n): return n.begins_with("audit/")), "device.json" in names])
			print("FULLDIAG --- REPORT.md ---\n" + zr.read_file("REPORT.md").get_string_from_utf8())
			zr.close()
	print("FULLDIAG state=%s" % JSON.stringify(svc.get_status()))
	remove_child(svc)
	svc.free()
	get_tree().quit(0)
