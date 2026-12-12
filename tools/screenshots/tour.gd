extends Node
## Renders every diagnostics screen to PNG with the real renderer (Xvfb + software GL on Linux CI, or an Android
## emulator build). Usage: godot --path . --rendering-driver opengl3 --resolution 1280x720 res://tools/screenshots/tour.tscn -- OUT_DIR
## It uses an isolated service/journal under user://tour and the real PauseOverlay/DiagnosticsPanel/Navigator.

const SyntheticAudit = preload("res://tests/fixtures/synthetic_audit.gd")
const Nav = preload("res://scripts/core/navigation_controller.gd")
var out_dir := "user://tour_out"


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	_run.call_deferred()


func _wipe(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_wipe(dir.path_join(d))
		DirAccess.remove_absolute(dir.path_join(d))


func _seed(base: String) -> DiagnosticExportService:
	_wipe(base)
	var va := base.path_join("private/visual_audit")
	DirAccess.make_dir_recursive_absolute(va)
	DirAccess.make_dir_recursive_absolute(base.path_join("public"))
	var meta := {"meta": {"version_name": "0.1.0+bb6fc6d.r21", "commit_sha": "bb6fc6d", "model": "CPH2669", "adapter": "Adreno (TM) 619", "rendering_driver": "gl_compatibility", "timestamp": "2026-12-09T12:19:01"},
		"summary": {"overall": "WARN", "tests": 18}, "results": [{"id": "V00"}]}
	for i in 3:
		DiagnosticTools.write_zip_atomic(va.path_join("visual_audit_2026-12-09_0%d-19-01.zip" % (i + 1)), {"report.json": JSON.stringify(meta).to_utf8_buffer(),
			"report.md": "x".to_utf8_buffer(), "measurements.csv": "x".to_utf8_buffer(), "screenshots/index.csv": "x".to_utf8_buffer()})
	SyntheticAudit.make(va, "bb6fc6d")
	DiagnosticTools.write_zip_atomic(va.path_join("visual_audit_2026-12-09_09-00-00.zip"), {"report.json": JSON.stringify(meta).to_utf8_buffer()})  # valid ZIP, incomplete
	var svc := DiagnosticExportService.new()
	add_child(svc)
	svc.scan_dirs = [va]
	svc.setup(FilesystemExportBackend.new(base.path_join("public")), base.path_join("state/journal.json"), "tour")
	var seeded := svc.run_job({"type": "scan", "auto": true})
	svc._task_set({"op": "export_all", "id": 1}, true)
	svc._finish_task(seeded)
	# One failed entry for the screenshot (source removed before its copy).
	var hist := svc.get_history()
	svc.journal.entries()[hist[hist.size() - 1]["sha"]]["state"] = "failed"
	svc.journal.entries()[hist[hist.size() - 1]["sha"]]["error"] = "no_space"
	svc.journal.entries()[hist[hist.size() - 1]["sha"]].erase("dest_sha")
	return svc


func _shot(name: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var img := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	var size := get_viewport().get_visible_rect().size
	var path := ProjectSettings.globalize_path(out_dir).path_join("%dx%d_%s.png" % [size.x, size.y, name])
	var err := img.save_png(path)
	print("TOUR %s -> %s (%s) %dx%d" % [name, path, error_string(err), img.get_width(), img.get_height()])


func _run() -> void:
	var svc := _seed(ProjectSettings.globalize_path("user://tour"))
	if GameState.current_phase == GameState.Phase.BOOT:
		GameState.transition_to(GameState.Phase.LOADING)
	if GameState.current_phase == GameState.Phase.LOADING:
		GameState.transition_to(GameState.Phase.PLAYING)
	var o: PauseOverlay = preload("res://scenes/ui/pause_overlay.tscn").instantiate()
	o.export_service = svc
	add_child(o)
	await get_tree().process_frame
	AppLifecycle.request_pause()
	await _shot("1_pause")
	var panel := o.open_diagnostics()
	await _shot("2_diag_home")
	for spec in [[Nav.Screen.AUDIT, "3_audit"], [Nav.Screen.HISTORY, "4_history"], [Nav.Screen.SYSTEM_STATUS, "6_status"], [Nav.Screen.ADVANCED, "7_advanced"]]:
		if Navigator.current != Nav.Screen.DIAGNOSTICS_HOME:
			Navigator.back()
		Navigator.open(spec[0])
		if spec[0] == Nav.Screen.HISTORY:
			await get_tree().process_frame
			panel.select_sha(String(svc.get_history()[0]["sha"]))
		await _shot(spec[1])
	Navigator.back()
	Navigator.open(Nav.Screen.HISTORY)
	await get_tree().process_frame
	panel.select_sha(String(svc.get_history()[0]["sha"]))
	Navigator.open(Nav.Screen.FILE_DETAILS, {"sha": panel.selected_sha()})
	await _shot("5_details")
	get_tree().quit(0)
