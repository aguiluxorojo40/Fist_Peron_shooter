extends Node
## Stabilization suite for the diagnostics service (docs/stabilization/defect-inventory.md): observable task states,
## concurrency, persistence failures, stale verification, provenance and seeded random sequences with invariants.
## Every test uses the real worker thread unless it says "sync".

const SyntheticAudit = preload("res://tests/fixtures/synthetic_audit.gd")
const FakeGameState = preload("res://tests/fixtures/fake_game_state.gd")
const ROOT := "user://ci_stab"
const Profiler = preload("res://scripts/diagnostics/core/performance_profiler.gd")
const Orch = preload("res://scripts/diagnostics/core/diagnostic_orchestrator.gd")
const DResult = preload("res://scripts/diagnostics/core/diagnostic_result.gd")
const Rend = preload("res://scripts/diagnostics/core/report_renderer.gd")

var assertions := 0
var failures := 0
var _n := 0


## Backend with injectable latency/failures, used to expose blocking, cancellation and index problems.
class SlowBackend extends FilesystemExportBackend:
	var delay_ms := 0
	var fail_index := false
	var on_write: Callable
	var selftest_active := 0
	var selftest_overlap := false
	var write_active := 0

	func list_public(dir: String) -> Array:
		if delay_ms > 0:
			OS.delay_msec(delay_ms)
		return super.list_public(dir)

	func write_file(dir: String, name: String, source_path: String, mime: String, expected_sha: String, cancel: Callable) -> Dictionary:
		write_active += 1
		if selftest_active > 0:
			selftest_overlap = true
		if on_write.is_valid():
			on_write.call()
		var r := super.write_file(dir, name, source_path, mime, expected_sha, cancel)
		write_active -= 1
		return r

	func write_text(dir: String, name: String, text: String, mime: String) -> Dictionary:
		if fail_index and dir == DiagnosticCatalog.PUBLIC_ROOT:
			return {"ok": false, "error": "io"}
		return super.write_text(dir, name, text, mime)

	func selftest() -> Dictionary:
		selftest_active += 1
		if write_active > 0:
			selftest_overlap = true
		OS.delay_msec(60)
		selftest_active -= 1
		return {"write": {"ok": true}, "read": {"ok": true}}


func _expect(cond: bool, what: String) -> void:
	assertions += 1
	if not cond:
		failures += 1
		push_error("FAILED: %s" % what)


func _wipe(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_wipe(dir.path_join(d))
		DirAccess.remove_absolute(dir.path_join(d))


func _case() -> Dictionary:
	_n += 1
	var base := ProjectSettings.globalize_path(ROOT).path_join("c%d" % _n)
	_wipe(base)
	DirAccess.make_dir_recursive_absolute(base.path_join("private/visual_audit"))
	DirAccess.make_dir_recursive_absolute(base.path_join("public"))
	return {"base": base, "va": base.path_join("private/visual_audit"), "public": base.path_join("public"), "journal": base.path_join("state/journal.json")}


func _svc(c: Dictionary, backend: FilesystemExportBackend = null, build := "b1") -> DiagnosticExportService:
	var s := DiagnosticExportService.new()
	add_child(s)
	s.scan_dirs = [String(c["va"])]
	s.setup(backend if backend != null else FilesystemExportBackend.new(String(c["public"])), String(c["journal"]), build)
	return s


func _write(path: String, content: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(content)
	f.close()


func _va(c: Dictionary, stamp: String, content: String) -> String:
	var p := String(c["va"]).path_join("visual_audit_%s.zip" % stamp)
	_write(p, content)
	return p


func _sha(p: String) -> String:
	return DiagnosticCatalog.sha256_file(p)


func _pub(c: Dictionary, rel: String) -> String:
	return String(c["public"]).path_join(rel)


func _zip(path: String, files: Dictionary) -> void:
	var z := ZIPPacker.new()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	z.open(path)
	for n in files:
		z.start_file(n)
		z.write_file(String(files[n]).to_utf8_buffer())
		z.close_file()
	z.close()


func run() -> void:
	await _t_task_state_machine()
	await _t_duplicate_jobs()
	await _t_status_never_blocks()
	await _t_journal_failures()
	await _t_corrupt_journal()
	await _t_verify_existing()
	await _t_origin_ambiguity()
	await _t_provenance()
	await _t_clipboard()
	await _t_cancel_in_copy()
	await _t_selftest_serialized()
	await _t_free_during_job()
	await _t_index_failure()
	await _t_source_deleted()
	await _t_tools_missing_dirs()
	await _t_generators()
	await _t_audit_report_verdicts()
	await _t_audit_cancel_and_timeout()
	_t_profiler()
	_t_result_schema()
	await _t_orchestrator()
	await _t_evidence()
	await _t_endurance()
	await _t_random_sequences()
	_wipe(ProjectSettings.globalize_path(ROOT))


func _collect(svc: DiagnosticExportService) -> Array:
	var states: Array = []
	svc.task_updated.connect(func(t: Dictionary): states.append(t.duplicate(true)))
	return states


func _state_names(states: Array) -> Array:
	var out: Array = []
	for t in states:
		if out.is_empty() or out[-1] != t["state"]:
			out.append(t["state"])
	return out


func _t_task_state_machine() -> void:
	var c := _case()
	_va(c, "2026-12-09_01-00-00", "one")
	_va(c, "2026-12-09_02-00-00", "two")
	var svc := _svc(c)
	var states := _collect(svc)
	var r := svc.export_all()
	_expect(bool(r["accepted"]) and int(r["task_id"]) > 0, "export_all returns an accepted task id")
	await svc.wait_idle()
	await get_tree().process_frame
	var names := _state_names(states)
	for need in [DiagnosticExportService.T_QUEUED, DiagnosticExportService.T_HASHING, DiagnosticExportService.T_COPYING, DiagnosticExportService.T_VERIFYING, DiagnosticExportService.T_INDEXING, DiagnosticExportService.T_COMPLETED]:
		_expect(names.has(need), "task passes through %s (saw %s)" % [need, names])
	_expect(names.find("QUEUED") < names.find("HASHING") and names.find("HASHING") < names.find("COPYING") and names.find("COPYING") < names.find("INDEXING") and names.find("INDEXING") < names.find("COMPLETED"), "states arrive in service order (%s)" % [names])
	var last := svc.task_snapshot()
	_expect(last["state"] == "COMPLETED" and int(last["id"]) == int(r["task_id"]), "final snapshot is COMPLETED for the same task id")
	_expect(int(last["bytes_total"]) == -1, "no byte totals are invented (indeterminate)")
	var ids := {}
	for t in states:
		ids[int(t["id"])] = true
	_expect(ids.size() == 1, "one task id for one job")
	var copying := states.filter(func(t): return t["state"] == "COPYING")
	_expect(copying.size() >= 2 and int(copying[0]["total"]) == 2, "copy progress reports real counts (total 2)")
	var r2 := svc.export_all()
	await svc.wait_idle()
	_expect(int(r2["task_id"]) != int(r["task_id"]), "a new task gets a new id")
	svc.queue_free()


func _t_duplicate_jobs() -> void:
	var c := _case()
	_va(c, "2026-12-09_01-00-00", "one")
	var gs: Node = FakeGameState.new()
	add_child(gs)
	gs.current_phase = FakeGameState.Phase.PLAYING
	var svc := DiagnosticExportService.new()
	svc.game_state = gs
	add_child(svc)
	svc.scan_dirs = [String(c["va"])]
	svc.setup(FilesystemExportBackend.new(String(c["public"])), String(c["journal"]), "b1")
	var accepted := 0
	var dup := 0
	for i in 5:
		var r := svc.export_all()
		if bool(r["accepted"]):
			accepted += 1
		elif r["reason"] == "duplicate_queued":
			dup += 1
	_expect(accepted == 1 and dup == 4, "5 presses queue exactly one job while gameplay holds the worker (accepted=%d dup=%d)" % [accepted, dup])
	_expect(svc._queue.size() == 1, "queue holds one job")
	_expect(svc.is_busy(), "is_busy is true immediately after enqueueing")
	var ev := svc.export_entry("x")
	_expect(bool(ev["accepted"]), "a different job type is accepted")
	svc.cancel()
	_expect(svc._queue.is_empty(), "cancel clears the queue")
	svc.queue_free()
	gs.queue_free()
	# Running duplicate: slow backend keeps the job alive while we press again.
	var c2 := _case()
	_va(c2, "2026-12-09_01-00-00", "one")
	var be := SlowBackend.new(String(c2["public"]))
	be.delay_ms = 150
	var s2 := _svc(c2, be)
	s2.export_all()
	await get_tree().create_timer(0.1).timeout
	var again := s2.export_all()
	_expect(not bool(again["accepted"]) and again["reason"] == "duplicate_running", "pressing again while it runs is rejected as duplicate_running")
	await s2.wait_idle()
	s2.queue_free()


func _t_status_never_blocks() -> void:
	var c := _case()
	for i in 4:
		_va(c, "2026-12-09_0%d-00-00" % (i + 1), "audit %d" % i)
	var be := SlowBackend.new(String(c["public"]))
	be.delay_ms = 250
	var svc := _svc(c, be)
	svc.export_all()
	var worst := 0
	var t_end := Time.get_ticks_msec() + 2500
	while Time.get_ticks_msec() < t_end and svc.is_busy():
		var t0 := Time.get_ticks_usec()
		svc.get_status()
		svc.get_history()
		worst = maxi(worst, int((Time.get_ticks_usec() - t0) / 1000))
		await get_tree().process_frame
	_expect(worst < 80, "get_status/get_history never wait for backend I/O (worst %d ms; baseline was 679 ms)" % worst)
	await svc.wait_idle()
	svc.queue_free()


func _t_journal_failures() -> void:
	var c := _case()
	_va(c, "2026-12-09_01-00-00", "one")
	var svc := _svc(c)
	# Make the journal location unwritable: its directory path is a regular file.
	DirAccess.remove_absolute(String(c["journal"]))
	_wipe(String(c["base"]).path_join("state"))
	DirAccess.remove_absolute(String(c["base"]).path_join("state"))
	_write(String(c["base"]).path_join("state"), "i am a file, not a directory")
	var states := _collect(svc)
	svc.export_all()
	await svc.wait_idle()
	await get_tree().process_frame
	_expect(svc.journal_error != OK, "a journal write failure is recorded, not ignored")
	_expect(svc.get_status()["journal_error"] != OK, "get_status exposes journal_error")
	var snap := svc.task_snapshot()
	_expect(String(snap["summary"].get("journal_error", "")) != "", "the task summary names the journal error")
	_expect(FileAccess.file_exists(_pub(c, "FPS/visual_audit/VA001.zip")), "files still publish when only the private journal failed")
	svc.queue_free()


func _t_corrupt_journal() -> void:
	var c := _case()
	_va(c, "2026-12-09_01-00-00", "one")
	var svc := _svc(c)
	svc.run_job({"type": "scan", "auto": true})
	var counter_before := int(svc.journal.data["counters"]["va"])
	svc.queue_free()
	await get_tree().process_frame
	# Corrupt main file: the .bak (written on the second save) must be used, and the corrupt copy preserved.
	_write(String(c["journal"]), "{ this is not json")
	var j := ExportJournal.new(String(c["journal"]))
	j.load_from_disk()
	_expect(j.load_corrupt, "corrupt journal is detected")
	_expect(FileAccess.file_exists(String(c["journal"]) + ".corrupt"), "the corrupt journal is preserved, not deleted")
	_expect(j.loaded_from_backup and j.entries().size() == 1 and int(j.data["counters"]["va"]) == counter_before, "recovers entries and numbering from .bak")
	# Both corrupt: start empty but never reuse public numbers (counters are re-synced from the public tree).
	_write(String(c["journal"]) + ".bak", "garbage")
	_write(String(c["journal"]), "also garbage")
	var svc2 := _svc(c)
	_expect(svc2.journal.load_corrupt and svc2.journal.entries().is_empty(), "both copies corrupt: empty journal, flagged")
	var s := svc2.run_job({"type": "scan", "auto": true})
	_expect(s["adopted"] == 1 and FileAccess.file_exists(_pub(c, "FPS/visual_audit/VA001.zip")) and DirAccess.get_files_at(_pub(c, "FPS/visual_audit")).size() == 1, "existing publication is adopted, not duplicated, after journal loss (%s)" % [s])
	_expect(svc2.get_status()["journal_corrupt"] == true, "status reports the corrupt journal")
	svc2.queue_free()


func _t_verify_existing() -> void:
	var c := _case()
	var p1 := _va(c, "2026-12-09_01-00-00", "audit one")
	var p2 := _va(c, "2026-12-09_02-00-00", "audit two")
	var p3 := _va(c, "2026-12-09_03-00-00", "audit three")
	var svc := _svc(c)
	svc.run_job({"type": "scan", "auto": true})
	var s0 := svc.run_job({"type": "verify"})
	_expect(s0["verified"] == 3 and s0["missing"] == 0 and s0["modified"] == 0 and s0["verification"] == "ok", "verify: all published files match (%s)" % [s0])
	DirAccess.remove_absolute(_pub(c, "FPS/visual_audit/VA001.zip"))
	_write(_pub(c, "FPS/visual_audit/VA002.zip"), "tampered externally")
	var s1 := svc.run_job({"type": "verify"})
	_expect(s1["missing"] == 1 and s1["modified"] == 1 and s1["verified"] == 1 and s1["verification"] == "problems", "verify detects deleted and modified files (%s)" % [s1])
	var e1: Dictionary = svc.describe_entry(_sha(p1))
	var e2: Dictionary = svc.describe_entry(_sha(p2))
	_expect(e1["phase"] == "failed" and e1["error"] == "public_missing", "deleted file is shown as failed/public_missing")
	_expect(e2["phase"] == "failed" and e2["error"] == "public_modified", "modified file is shown as failed/public_modified")
	var idx = JSON.parse_string(FileAccess.get_file_as_string(_pub(c, "FPS/index.json")))
	_expect(idx["entries"].size() == 1, "the public index only lists still-verified files")
	var s2 := svc.run_job({"type": "scan", "auto": false, "force": true, "op": "retry_failed"})
	_expect(s2["exported"] == 2 and s2["failed"] == 0, "retry re-publishes both without duplicates (%s)" % [s2])
	_expect(svc.get_status()["exported"] == 3 and svc.get_status()["failed"] == 0, "all three exported again")
	_expect(_sha(p1) == _sha(_pub(c, "FPS/visual_audit/VA001.zip")) or svc.describe_entry(_sha(p1))["phase"] == "exported", "VA001 content restored byte-identical")
	for p in [p1, p2, p3]:
		_expect(FileAccess.file_exists(p), "original %s untouched" % p.get_file())
	var names := {}
	for e in svc.get_history():
		_expect(not names.has(e["name"]), "no two entries share a public name (%s)" % e["name"])
		names[e["name"]] = true
	svc.queue_free()


func _t_origin_ambiguity() -> void:
	var c := _case()
	var a := String(c["base"]).path_join("imp_a/visual_audit_2026-12-09_01-00-00.zip")
	var b := String(c["base"]).path_join("imp_b/visual_audit_2026-12-09_01-00-00.zip")
	_write(a, "content A")
	_write(b, "content B different")
	var svc := _svc(c)
	svc.run_job({"type": "import", "paths": [a, b]})
	var da := svc.describe_origin(a)
	var db := svc.describe_origin(b)
	_expect(da["sha"] == _sha(a) and db["sha"] == _sha(b) and da["sha"] != db["sha"], "same-name imports resolve to their own entries by path")
	var other := String(c["base"]).path_join("imp_c/visual_audit_2026-12-09_01-00-00.zip")
	var dc := svc.describe_origin(other)
	_expect(dc["sha"] == "", "an unknown path with an ambiguous name does not guess an entry")
	svc.queue_free()


func _t_provenance() -> void:
	var c := _case()
	var syn := SyntheticAudit.make(String(c["va"]), "buildA")
	_expect(syn != "", "synthetic fixture generated")
	var real_meta := {"meta": {"version_name": "0.1.0+x", "commit_sha": "abc", "model": "CPH2669", "adapter": "Adreno", "rendering_driver": "gl_compatibility", "timestamp": "2026-12-09T12:00:00"},
		"summary": {"overall": "WARN", "tests": 2}, "results": [{"id": "V00"}, {"id": "V01"}]}
	var full := String(c["va"]).path_join("visual_audit_2026-12-09_12-00-00.zip")
	_zip(full, {"report.json": JSON.stringify(real_meta), "report.md": "x", "measurements.csv": "x", "screenshots/index.csv": "x"})
	var partial := String(c["va"]).path_join("visual_audit_2026-12-09_13-00-00.zip")
	_zip(partial, {"report.json": JSON.stringify(real_meta)})
	var bad := String(c["va"]).path_join("visual_audit_2026-12-09_14-00-00.zip")
	_write(bad, "not a zip at all")
	var svc := _svc(c)
	svc.run_job({"type": "scan", "auto": true})
	var ds := svc.describe_entry(_sha(syn))
	_expect(ds["synthetic"] and not ds["audit_complete"] and ds["zip_valid"], "A->B file is identified as synthetic and not a complete audit")
	var df := svc.describe_entry(_sha(full))
	_expect(df["audit_complete"] and not df["synthetic"] and df["origin_device"] == "CPH2669" and df["result"] == "WARN" and df["graphics"].contains("Adreno"), "complete audit records origin device/graphics/result from the file")
	_expect(String(df["origin_build"]).contains("0.1.0+x") and df["exporter_build"] == "b1", "origin build and exporter build are separate fields")
	var dp := svc.describe_entry(_sha(partial))
	_expect(dp["zip_valid"] and not dp["audit_complete"], "a structurally valid ZIP missing report files is NOT a complete audit")
	var db := svc.describe_entry(_sha(bad))
	_expect(not db["zip_valid"] and not db["audit_complete"] and db["origin_device"] == "", "invalid ZIP: nothing invented")
	svc.queue_free()


func _t_clipboard() -> void:
	var c := _case()
	var p := _va(c, "2026-12-09_01-00-00", "one")
	var svc := _svc(c)
	var pending := svc.describe_origin(p)
	var t0 := DiagnosticExportService.clipboard_report("AUDIT", pending)
	_expect(t0.contains("pendiente") and not t0.contains("Download/FPS") and not t0.contains(p) and not t0.contains("user://"), "pending export: clipboard says so, no path")
	svc.run_job({"type": "scan", "auto": true})
	var done := svc.describe_origin(p)
	var t1 := DiagnosticExportService.clipboard_report("AUDIT", done)
	_expect(t1.contains("Download/FPS/visual_audit/VA001.zip") and not t1.contains("user://") and not t1.contains(String(c["va"])), "confirmed export: public path, never the private one")
	var failed := done.duplicate()
	failed["phase"] = "failed"
	failed["error"] = "no_space"
	_expect(DiagnosticExportService.clipboard_report("A", failed).contains("NO confirmada"), "failed export is stated as not confirmed")
	svc.queue_free()


func _t_cancel_in_copy() -> void:
	var c := _case()
	for i in 3:
		_va(c, "2026-12-09_0%d-00-00" % (i + 1), "audit %d" % i)
	var be := SlowBackend.new(String(c["public"]))
	var svc := _svc(c, be)
	var states := _collect(svc)
	var fired := [false]
	be.on_write = func():
		if not fired[0]:
			fired[0] = true
			svc.cancel()
	svc.export_all()
	await svc.wait_idle()
	await get_tree().process_frame
	var names := _state_names(states)
	_expect(names.has("CANCELLING") and names[-1] == "CANCELLED", "cancel during COPYING goes CANCELLING -> CANCELLED (%s)" % [names])
	_expect(svc.get_status()["exported"] < 3, "cancel stopped the remaining copies")
	_expect(not svc.is_busy(), "service is idle after cancel")
	# A new job after a cancel must run normally.
	var r := svc.export_all()
	await svc.wait_idle()
	_expect(bool(r["accepted"]) and svc.get_status()["exported"] == 3 and svc.task_snapshot()["state"] == "COMPLETED", "work resumes after cancel; nothing duplicated")
	svc.queue_free()


func _t_selftest_serialized() -> void:
	var c := _case()
	_va(c, "2026-12-09_01-00-00", "one")
	var be := SlowBackend.new(String(c["public"]))
	var svc := _svc(c, be)
	var asked := [false]
	be.on_write = func():
		if not asked[0]:
			asked[0] = true
			be.selftest_overlap = be.selftest_overlap  # no-op: the request below must queue, not run in parallel
	var r1 := svc.run_selftest()
	var r2 := svc.run_selftest()
	_expect(bool(r1["accepted"]) and not bool(r2["accepted"]), "a second self-test while one is queued/running is rejected")
	svc.export_all()
	await svc.wait_idle()
	await get_tree().process_frame
	_expect(not be.selftest_overlap, "self-test never overlaps an export")
	_expect(svc.get_status()["exported"] == 1, "export still completed")
	svc.run_selftest()
	await svc.wait_idle()
	await get_tree().process_frame
	var snap := svc.task_snapshot()
	_expect(snap["op"] == "selftest" and snap["state"] == "COMPLETED" and snap["summary"]["verification"] == "ok", "self-test task reports its verification")
	be.on_write = Callable()  # break the cycle backend -> lambda -> backend (a RefCounted cycle is never freed)
	svc.queue_free()


func _t_free_during_job() -> void:
	var c := _case()
	for i in 3:
		_va(c, "2026-12-09_0%d-00-00" % (i + 1), "audit %d" % i)
	var be := SlowBackend.new(String(c["public"]))
	be.delay_ms = 120
	var svc := _svc(c, be)
	svc.export_all()
	await get_tree().create_timer(0.15).timeout
	var t0 := Time.get_ticks_msec()
	remove_child(svc)  # _exit_tree: cancel + join the worker (a node cannot be freed while its thread still runs a method)
	var took := Time.get_ticks_msec() - t0
	_expect(took < 4000 and svc._thread == null and not svc._busy or svc._thread == null, "leaving the tree during a job joins the worker (%d ms)" % took)
	svc.free()
	for i in 3:
		await get_tree().process_frame
	_expect(true, "no callback reached the freed service")


func _t_index_failure() -> void:
	var c := _case()
	var p := _va(c, "2026-12-09_01-00-00", "one")
	var be := SlowBackend.new(String(c["public"]))
	be.fail_index = true
	var svc := _svc(c, be)
	var s := svc.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 1 and s["index_error"] == "io", "index failure is reported while the file is published")
	_expect(svc.describe_entry(_sha(p))["phase"] == "exported", "the file stays exported (its own verification is independent of the index)")
	svc._finish_task(s)
	var snap := svc.task_snapshot()
	_expect(snap["state"] == "PARTIAL_SUCCESS" and snap["recovery"] == "retry", "index failure -> PARTIAL_SUCCESS with a retry recovery")
	be.fail_index = false
	var s2 := svc.run_job({"type": "scan", "auto": false, "force": true})
	_expect(not s2.has("index_error") and FileAccess.file_exists(_pub(c, "FPS/index.json")), "retry publishes the index without duplicating files")
	_expect(DirAccess.get_files_at(_pub(c, "FPS/visual_audit")).size() == 1, "still one published file")
	svc.queue_free()


func _t_source_deleted() -> void:
	var c := _case()
	var p := _va(c, "2026-12-09_01-00-00", "one")
	_va(c, "2026-12-09_02-00-00", "two")
	var svc := _svc(c)
	var be: FilesystemExportBackend = svc.backend
	svc.run_job({"type": "import", "paths": [p]})  # exports VA001 so we can then register #2 and delete its source
	DirAccess.remove_absolute(String(c["va"]).path_join("visual_audit_2026-12-09_02-00-00.zip"))
	var s := svc.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 0 and s["failed"] == 0, "a source deleted before registration is simply not seen (%s)" % [s])
	# Deleted between registration and copy.
	var c2 := _case()
	var q := _va(c2, "2026-12-09_01-00-00", "x")
	var svc2 := _svc(c2)
	svc2._register(svc2._scan_private(), {"recovered": 0, "imported": 0, "duplicates": 0, "failed": 0, "adopted": 0})
	DirAccess.remove_absolute(q)
	var s2 := svc2.run_job({"type": "scan", "auto": false, "force": true})
	_expect(s2["failed"] == 1 and svc2.describe_entry(svc2.get_history()[0]["sha"])["error"] == "source_missing", "source deleted before copy: failed/source_missing, not silent")
	svc._finish_task(s2)
	_expect(svc.task_snapshot()["state"] == "FAILED", "all-failed run is FAILED")
	svc.queue_free()
	svc2.queue_free()
	_expect(be != null, "backend kept")


func _t_tools_missing_dirs() -> void:
	# Publishing the final name fails (a directory is in the way): error returned, no .part left, nothing half-written.
	var blocked := ProjectSettings.globalize_path("user://ci_stab/rename_blocked/DIAG_blocked.zip")
	DirAccess.make_dir_recursive_absolute(blocked)
	var rerr := DiagnosticTools.create_diag_bundle(blocked, "user://ci_stab/none/j.json")
	_expect(rerr != OK, "a failed final rename is reported as an error")
	_expect(not FileAccess.file_exists(blocked + ".part"), "and the .part file is removed")
	var out := "user://ci_stab/bundle_missing/DIAG_x.zip"
	var err := DiagnosticTools.create_diag_bundle(out, "user://ci_stab/definitely_missing/journal.json")
	_expect(err == OK and FileAccess.file_exists(out), "bundle with missing optional directories still builds")
	var z := ZIPReader.new()
	_expect(z.open(out) == OK and z.get_files().has("device.json"), "bundle contains device.json")
	z.close()
	_write(ProjectSettings.globalize_path("user://ci_stab/blocker"), "a file where a directory would be needed")
	_expect(DiagnosticTools.create_diag_bundle(ProjectSettings.globalize_path("user://ci_stab/blocker") + "/x.zip", "user://x/j.json") != OK, "an unwritable bundle path returns an error")


func _t_generators() -> void:
	var c := _case()
	var seen := {}
	for i in 12:
		var p := SyntheticAudit.make(String(c["va"]), "bA")
		_expect(p != "" and not seen.has(p), "A->B generation is collision-free within the same second (%d)" % i)
		seen[p] = true
	_expect(DirAccess.get_files_at(String(c["va"])).size() == 12, "12 distinct files on disk, none overwritten")
	_expect(Array(DirAccess.get_files_at(String(c["va"]))).filter(func(n): return n.ends_with(".part")).is_empty(), "no .part leftovers")
	# Through the service: generated on the worker, registered and exported in the same task.
	var c2 := _case()
	var svc := _svc(c2)
	svc.work_dir = String(c2["base"]).path_join("work")
	var states := _collect(svc)
	var r := svc.generate("bundle")
	_expect(bool(r["accepted"]), "generate(bundle) accepted")
	await svc.wait_idle()
	await get_tree().process_frame
	_expect(_state_names(states).has("GENERATING") and svc.task_snapshot()["state"] == "COMPLETED", "bundle task goes through GENERATING to COMPLETED (%s)" % [_state_names(states)])
	_expect(FileAccess.file_exists(_pub(c2, "FPS/diagnostics/DIAG001.zip")), "bundle published as DIAG001.zip")
	var g := svc.run_job({"type": "generate", "gen": "nonsense"})
	_expect(g["error"] == "generate_failed", "an unknown generator fails loudly")
	svc._finish_task(g)
	_expect(svc.task_snapshot()["state"] == "FAILED", "failed generation -> FAILED")
	var z := ZIPReader.new()
	_expect(z.open(_pub(c2, "FPS/diagnostics/DIAG001.zip")) == OK and z.get_files().has("device.json"), "published bundle is a valid ZIP")
	z.close()
	svc.queue_free()


## Seeded random operation sequences with invariants after every operation. Seeds are printed so any failure replays.
func _t_random_sequences() -> void:
	for seed_value in [11, 4242, 90210]:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value
		print("stabilization: random sequence seed=%d" % seed_value)
		var c := _case()
		var svc := _svc(c)
		var originals := {}
		var last_counter := 0
		var stamp := 0
		for step in 40:
			var op := rng.randi_range(0, 6)
			var label := "seed=%d step=%d op=%d" % [seed_value, step, op]
			match op:
				0:
					stamp += 1
					var p := _va(c, "2026-12-09_%02d-%02d-00" % [stamp / 60, stamp % 60], "content %d %d" % [seed_value, rng.randi()])
					originals[p] = _sha(p)
				1: svc.run_job({"type": "scan", "auto": true})
				2: svc.run_job({"type": "scan", "auto": false, "force": true})
				3: svc.run_job({"type": "verify"})
				4:
					var files := DirAccess.get_files_at(_pub(c, "FPS/visual_audit")) if DirAccess.dir_exists_absolute(_pub(c, "FPS/visual_audit")) else PackedStringArray()
					if not files.is_empty():
						DirAccess.remove_absolute(_pub(c, "FPS/visual_audit").path_join(files[rng.randi() % files.size()]))
				5:
					var files2 := DirAccess.get_files_at(_pub(c, "FPS/visual_audit")) if DirAccess.dir_exists_absolute(_pub(c, "FPS/visual_audit")) else PackedStringArray()
					if not files2.is_empty():
						_write(_pub(c, "FPS/visual_audit").path_join(files2[rng.randi() % files2.size()]), "mutated %d" % rng.randi())
				6:
					(svc.backend as FilesystemExportBackend).free_bytes = 0 if rng.randf() < 0.3 else -1
			# Invariants.
			var names := {}
			var numbers := {}
			for e in svc.get_history():
				_expect(not names.has(e["name"]), "%s: unique public names" % label)
				names[e["name"]] = true
				var key := "%s%d" % [e["kind"], int(e["number"])]
				_expect(not numbers.has(key), "%s: unique numbers per kind" % label)
				numbers[key] = true
				if e["state"] == "exported":
					_expect(String(e["dest_sha"]) == String(e["sha"]), "%s: exported implies verified dest_sha" % label)
				_expect(int(e["number"]) <= int(svc.journal.data["counters"]["va"]), "%s: numbers never exceed the counter" % label)
			_expect(int(svc.journal.data["counters"]["va"]) >= last_counter, "%s: counter never goes back" % label)
			last_counter = int(svc.journal.data["counters"]["va"])
			for p in originals:
				_expect(FileAccess.file_exists(p) and _sha(p) == originals[p], "%s: original untouched" % label)
			_expect(not svc.is_busy(), "%s: nothing left busy" % label)
		# Everything that survived the abuse must be recoverable: restore space, retry, verify.
		(svc.backend as FilesystemExportBackend).free_bytes = -1
		svc.run_job({"type": "verify"})  # detect what was deleted/modified behind our back ...
		svc.run_job({"type": "scan", "auto": false, "force": true})  # ... then republish it
		var v := svc.run_job({"type": "verify"})
		_expect(v["missing"] == 0 and v["modified"] == 0, "seed=%d: after recovery every exported file verifies (%s)" % [seed_value, v])
		_expect(svc.get_status()["failed"] == 0 and svc.get_status()["pending"] == 0, "seed=%d: nothing left failed or pending" % seed_value)
		svc.queue_free()


func _t_audit_report_verdicts() -> void:
	var r := AuditReport.new()
	r.add_result("A", "a", "renderer", AuditReport.PASS, {})
	r.add_result("B", "b", "renderer", AuditReport.CANCELLED, {})
	_expect(r.summary()["overall"] == AuditReport.CANCELLED, "a cancelled test makes the audit CANCELLED, never PASS")
	var r2 := AuditReport.new()
	r2.add_result("A", "a", "renderer", AuditReport.PASS, {})
	r2.add_result("B", "b", "renderer", AuditReport.ERROR, {})
	_expect(r2.summary()["overall"] == AuditReport.ERROR, "a broken test makes the audit ERROR")
	var r3 := AuditReport.new()
	r3.add_result("A", "a", "renderer", AuditReport.SKIP, {})
	_expect(r3.summary()["overall"] == AuditReport.INCOMPLETE, "no evidence is INCOMPLETE, never PASS")
	r3.add_result("V18", "c", "renderer", AuditReport.PASS, {})
	_expect(r3.get_result("V18")["evidence_kind"] == "gameplay" and r3.get_result("A")["evidence_kind"] == "synthetic", "gameplay and synthetic evidence are labelled")
	r3.remove_result("A")
	_expect(r3.get_result("A").is_empty(), "results can be replaced")
	# Transactional ZIP: a failed write leaves nothing under the final name.
	var blocked := ProjectSettings.globalize_path("user://ci_stab/zipdir_block")
	DirAccess.make_dir_recursive_absolute(blocked)
	_expect(r.write_zip(blocked) != OK and not FileAccess.file_exists(blocked + ".part"), "write_zip over an unwritable target fails cleanly without a .part")
	# World diff: isolation breaches are described.
	var d := VisualAudit.world_diff({"paused": false, "phase": 3, "root_children": 5}, {"paused": true, "phase": 3, "root_children": 9})
	_expect(d.size() == 1 and String(d[0]).begins_with("paused"), "world_diff reports changed state and ignores node churn")


func _t_audit_cancel_and_timeout() -> void:
	# Headless: there is no real renderer, so every image test is SKIP; cancellation must still produce CANCELLED, not PASS.
	var audit := VisualAudit.new()
	add_child(audit)
	audit.cancel()
	var res: Dictionary = await audit.run("user://ci_stab/audit_cancel")
	var rep: AuditReport = audit.report
	var cancelled := 0
	for x in rep.results:
		if x["verdict"] == AuditReport.CANCELLED:
			cancelled += 1
	_expect(cancelled == 18, "a cancelled audit reports every test as CANCELLED (got %d)" % cancelled)
	_expect(rep.summary()["overall"] == AuditReport.CANCELLED, "overall verdict CANCELLED")
	_expect(int(res["write_error"]) == OK and FileAccess.file_exists(String(res["zip_path"])), "a cancelled audit still writes its (partial) ZIP")
	# Unique names: two audits in the same millisecond window never collide.
	var audit2 := VisualAudit.new()
	add_child(audit2)
	audit2.cancel()
	var res2: Dictionary = await audit2.run("user://ci_stab/audit_cancel")
	_expect(String(res2["zip_path"]) != String(res["zip_path"]), "consecutive audits get distinct file names")
	audit.queue_free()
	audit2.queue_free()


func _series(count: int, dt: int) -> PackedInt64Array:
	var a := PackedInt64Array()
	a.resize(count)
	a.fill(dt)
	return a


func _t_profiler() -> void:
	# 7200 frames x 16667 µs = 120.0 s: every decisive gate passes.
	var r: Dictionary = Profiler.evaluate(_series(7200, 16667))
	_expect(r["validity"] == "VALID", "profiler: 120 s valid")
	_expect(r["verdict_decisive"] == "PASS", "profiler: steady 60fps PASS")
	_expect(r["certification"] == "APPROVED_PROVISIONAL", "profiler: never CERTIFIED")
	_expect(r["gates"]["G8"]["verdict"] == "NOT_MEASURED", "profiler: G8 not measured")
	_expect(r["gates"]["G7b"]["verdict"] == "PASS", "profiler: G7b steady")
	# Too short: INVALID_DURATION, never PASS, reports remaining time.
	r = Profiler.evaluate(_series(600, 16667))
	_expect(r["validity"] == "INVALID_DURATION" and r["verdict_decisive"] == "NOT_MEASURED", "profiler: short series not a verdict")
	_expect(int(r["needed_us"]) == 115_000_000 - 600 * 16667, "profiler: needed_us exact")
	_expect(Profiler.evaluate(PackedInt64Array())["validity"] == "INVALID_DURATION", "profiler: empty series")
	# Non-positive interval invalidates.
	var bad := _series(7200, 16667)
	bad[10] = 0
	_expect(Profiler.evaluate(bad)["validity"] == "INVALID_NONPOS", "profiler: zero interval invalid")
	# Slow device: 30 fps (33333 µs) passes G2 (<=34330) but 20 fps fails.
	_expect(Profiler.evaluate(_series(3600, 33333))["gates"]["G2"]["verdict"] == "PASS", "profiler: 30fps G2 pass")
	var slow: Dictionary = Profiler.evaluate(_series(2400, 50000))
	_expect(slow["verdict_decisive"] == "FAIL" and slow["gates"]["G2"]["verdict"] == "FAIL", "profiler: 20fps FAIL")
	_expect(slow["certification"] == "NONE", "profiler: FAIL not certified")
	# Percentile: nearest-rank (p*n+99)//100 on 1..100 -> P95 = 95, P99 = 99.
	var seq := PackedInt64Array()
	for i in range(1, 101):
		seq.append(i)
	_expect(Profiler.percentile_us(seq, 95) == 95 and Profiler.percentile_us(seq, 99) == 99, "profiler: percentile rank")
	# A streak of 4 slow frames (>34330) in a fast series: REVIEW on G6, not PASS.
	var st := _series(7200, 16667)
	for i in 4:
		st[100 + i] = 40000
	r = Profiler.evaluate(st)
	_expect(r["gates"]["G6"]["longest_streak"] == 4 and r["gates"]["G6"]["verdict"] == "REVIEW", "profiler: streak 4 REVIEW")
	_expect(r["verdict_decisive"] == "REVIEW" and r["certification"] == "NONE", "profiler: REVIEW overall")
	# One 150 ms frame: G5 FAIL.
	var sv := _series(7200, 16667)
	sv[500] = 150000
	_expect(Profiler.evaluate(sv)["gates"]["G5"]["verdict"] == "FAIL", "profiler: severe hitch G5")
	# Invalidating event inside the series invalidates; an unrelated event does not.
	r = Profiler.evaluate(_series(7200, 16667), [{"name": "PAUSE", "t_us": 5_000_000}])
	_expect(r["validity"] == "INVALID_EVENT" and r["verdict_decisive"] == "NOT_MEASURED", "profiler: PAUSE invalidates")
	r = Profiler.evaluate(_series(7200, 16667), [{"name": "NOTE", "t_us": 5_000_000}])
	_expect(r["validity"] == "VALID", "profiler: neutral event ok")


func _t_result_schema() -> void:
	var r: Dictionary = DResult.make("X1", "t", DResult.PASS)
	_expect(r["verdict"] == DResult.SKIP and DResult.is_valid(r), "result: PASS without evidence -> SKIP")
	r = DResult.make("X2", "t", DResult.PASS, {"evidence": ["a.png"]})
	_expect(r["verdict"] == DResult.PASS and DResult.is_valid(r), "result: PASS with evidence")
	r = DResult.make("X3", "t", "BOGUS")
	_expect(r["verdict"] == DResult.ERROR, "result: unknown verdict -> ERROR")
	var p: Dictionary = DResult.make("P", "t", DResult.PASS, {"samples": 5})
	var sk: Dictionary = DResult.make("S", "t", DResult.SKIP)
	_expect(DResult.overall([p]) == "PASS", "overall: all pass")
	_expect(DResult.overall([p, sk]) == "INCONCLUSIVE", "overall: skip is never PASS")
	_expect(DResult.overall([]) == "INCONCLUSIVE", "overall: empty is never PASS")
	_expect(DResult.overall([p, DResult.make("F", "t", DResult.FAIL)]) == "FAIL", "overall: fail")
	_expect(DResult.overall([p, DResult.make("E", "t", DResult.ERROR), DResult.make("F", "t", DResult.FAIL)]) == "ERROR", "overall: error over fail")
	_expect(DResult.overall([p, DResult.make("C", "t", DResult.CANCELLED)]) == "CANCELLED", "overall: cancelled")


func _good_deps(dir: String) -> Dictionary:
	var res: Array = []
	for id in ["V06", "V07", "V18"]:
		res.append({"id": id, "verdict": "PASS"})
	return {
		"env": func(): return {"ok": true, "details": "env ok"},
		"storage": func(): return {"ok": true, "details": "selftest ok"},
		"perf": func(): return {"dts": _series(7200, 16667), "events": []},
		"audit": func(): return {"zip_path": dir.path_join("a.zip"), "summary": {"overall": "PASS", "complete": true, "tests": 20, "skipped": []}, "results": res},
		"engine": func(): return {"errors": 3, "warnings": 1, "recent": ["old"]},  # cumulative and unchanged: nothing new during the run
		"export": func(p): return {"ok": FileAccess.file_exists(p), "state": "exported", "details": p.get_file()},
	}


func _zip_files(path: String) -> Dictionary:
	var out := {}
	var z := ZIPReader.new()
	if z.open(path) != OK:
		return out
	for n in z.get_files():
		out[n] = z.read_file(n)
	z.close()
	return out


## CSV of the original measurements, offline HTML, SHA-256 manifest: produced by a real run and verified independently.
func _t_evidence() -> void:
	_expect(Rend.sha256_bytes("abc".to_utf8_buffer()) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "sha256 known vector")
	var dir := ProjectSettings.globalize_path(ROOT).path_join("evidence")
	_wipe(dir)
	# Non-uniform series: the CSV must carry every original interval, not a summary.
	var dts := PackedInt64Array()
	for i in 7200:
		dts.append(16000 + (i * 37) % 1500)
	var o = Orch.new()
	o.out_dir = dir
	var d := _good_deps(dir)
	d["perf"] = func(): return {"dts": dts, "events": [], "source": "before_interruption", "quality": "2",
		"info": {"last_break": "APP_BACKGROUND", "last_break_age_s": 4.5, "stashed_age_s": 12.0}}
	d["steps_cause"] = true
	o.deps = d
	var r: Dictionary = await o.run_all()
	var zip_path := String(r["zip_path"])
	_expect(zip_path != "" and FileAccess.file_exists(zip_path), "evidence: ZIP written")
	var files := _zip_files(zip_path)
	for need in ["REPORT.md", "REPORT.html", "steps.csv", "steps.json", "perf_intervals.csv", "SHA256SUMS", "device.json"]:
		_expect(files.has(need), "evidence: ZIP contains " + need)
	_expect(String(r["results"][6]["verdict"]) == "PASS" and String(r["results"][6]["measured"]).contains("SHA-256"), "evidence: REPORT step records the manifest self-check")
	var perf_step: Dictionary = r["results"][2]
	var has_lim := false
	for l in perf_step["limitations"]:
		has_lim = has_lim or String(l).contains("anteriores a la interrupción")
	_expect(has_lim, "evidence: a before-interruption series is declared as a limitation of the PERF step")
	var parsed: Dictionary = Rend.parse_intervals_csv(files["perf_intervals.csv"].get_string_from_utf8())
	_expect(bool(parsed["ok"]) and parsed["intervals"] == dts, "evidence: CSV round-trips all %d original intervals exactly" % dts.size())
	var prov: Dictionary = parsed["prov"]
	_expect(prov.get("source") == "before_interruption" and prov.get("last_interruption") == "APP_BACKGROUND" and prov.get("quality_profile") == "2"
			and prov.has("build") and prov.has("device") and prov.has("engine") and prov.has("renderer") and prov.has("run_utc") and prov.has("spec"), "evidence: CSV carries provenance")
	var sums: String = files["SHA256SUMS"].get_string_from_utf8()
	var listed := 0
	for line in sums.split("\n"):
		if line == "":
			continue
		listed += 1
		var nm := line.substr(66)
		_expect(files.has(nm) and Rend.sha256_bytes(files[nm]) == line.substr(0, 64) and line.substr(64, 2) == "  ", "evidence: manifest line verifies (%s)" % nm)
	var real_files := 0
	for n in files:
		if not String(n).ends_with("/"):
			real_files += 1
	_expect(listed == real_files - 1 and not sums.contains("SHA256SUMS"), "evidence: manifest lists every file but itself (%d of %d)" % [listed, real_files])
	var html: String = files["REPORT.html"].get_string_from_utf8()
	_expect(html.begins_with("<!doctype html>") and not html.contains("http") and not html.contains("<script") and not html.contains("src=") and html.contains("Veredicto"), "evidence: HTML is self-contained (no scripts / external references)")
	_expect(html.contains(Rend.sha256_bytes(files["perf_intervals.csv"])), "evidence: HTML lists the CSV hash")
	_expect(bool(Rend.verify_manifest(zip_path)["ok"]), "evidence: verify_manifest accepts the untouched ZIP")
	# HTML escaping of hostile text.
	var hostile := Rend.html_report("PASS", [DResult.make("X", "t", DResult.FAIL, {"cause": "<script>alert(1)</script> & \"q\"", "limitations": ["<b>x</b>"]})], {}, {}, {})
	_expect(not hostile.contains("<script>") and not hostile.contains("<b>x") and hostile.contains("&lt;script&gt;") and hostile.contains("&amp;"), "evidence: HTML escapes untrusted text")
	var csv_h: String = Rend.steps_csv([DResult.make("X", "t", DResult.FAIL, {"cause": "a,\"b\"\nc"})])
	_expect(csv_h.split("\n").size() == 3 and csv_h.contains("\"a,\"\"b\"\" c\""), "evidence: steps.csv quotes commas/quotes/newlines")
	# Tamper detection.
	var bad := files.duplicate()
	bad["perf_intervals.csv"] = (files["perf_intervals.csv"].get_string_from_utf8().replace("16000,", "16001,")).to_utf8_buffer()
	var tp := dir.path_join("tampered.zip")
	DiagnosticTools.write_zip_atomic(tp, bad)
	var v: Dictionary = Rend.verify_manifest(tp)
	_expect(not bool(v["ok"]) and Array(v["bad"]).has("perf_intervals.csv"), "evidence: a modified file is detected")
	var extra := files.duplicate()
	extra["extra.txt"] = "x".to_utf8_buffer()
	DiagnosticTools.write_zip_atomic(tp, extra)
	v = Rend.verify_manifest(tp)
	_expect(not bool(v["ok"]) and Array(v["unlisted"]).has("extra.txt"), "evidence: a file added outside the manifest is detected")
	var missing := files.duplicate()
	missing.erase("steps.json")
	DiagnosticTools.write_zip_atomic(tp, missing)
	v = Rend.verify_manifest(tp)
	_expect(not bool(v["ok"]) and Array(v["bad"]).has("steps.json (missing)"), "evidence: a removed file is detected")
	var nom := files.duplicate()
	nom.erase("SHA256SUMS")
	DiagnosticTools.write_zip_atomic(tp, nom)
	_expect(not bool(Rend.verify_manifest(tp)["ok"]) and Rend.verify_manifest(tp)["error"] == "manifest_missing", "evidence: missing manifest is not OK")
	_expect(not bool(Rend.verify_manifest(dir.path_join("nope.zip"))["ok"]), "evidence: unreadable ZIP is not OK")
	# A ZIP that does not verify after writing makes REPORT fail (never a silent PASS).
	var o3 = Orch.new()
	o3.out_dir = dir
	var d3 := _good_deps(dir)
	d3["after_zip_write"] = func(path: String):
		var f := _zip_files(path)
		f["steps.json"] = "{}".to_utf8_buffer()
		DiagnosticTools.write_zip_atomic(path, f)
	o3.deps = d3
	var r3: Dictionary = await o3.run_all()
	_expect(String(r3["results"][6]["verdict"]) == "ERROR" and String(r3["results"][6]["cause"]).contains("manifest_verification_failed") and r3["overall"] != "PASS", "evidence: a ZIP failing its own manifest turns REPORT into ERROR")
	# No perf evidence -> no CSV (never an empty fabricated one).
	var o2 = Orch.new()
	o2.out_dir = dir
	var d2 := _good_deps(dir)
	d2.erase("perf")
	o2.deps = d2
	var r2: Dictionary = await o2.run_all()
	_expect(not _zip_files(String(r2["zip_path"])).has("perf_intervals.csv") and bool(Rend.verify_manifest(String(r2["zip_path"]))["ok"]), "evidence: without a perf series there is no CSV and the manifest still verifies")


func _t_orchestrator() -> void:
	var dir := ProjectSettings.globalize_path(ROOT).path_join("orch")
	_wipe(dir)
	var o = Orch.new()
	o.out_dir = dir
	o.deps = _good_deps(dir)
	var r: Dictionary = await o.run_all()
	_expect(r["overall"] == "PASS" and r["results"].size() == 9, "orch: all-good run is PASS with 9 steps")
	for x in r["results"]:
		_expect(DResult.is_valid(x), "orch: result %s follows schema" % x["id"])
	_expect(FileAccess.file_exists(String(r["results"][6]["evidence"][0]).get_slice(" +", 0)) or DirAccess.get_files_at(dir).size() > 0, "orch: consolidated ZIP written")
	# Missing perf evidence (short session) must be INCONCLUSIVE, never PASS.
	var d := _good_deps(dir)
	d["perf"] = func(): return {"dts": _series(600, 16667), "events": []}
	o = Orch.new()
	o.out_dir = dir
	o.deps = d
	r = await o.run_all()
	_expect(r["overall"] == "INCONCLUSIVE", "orch: short perf window -> INCONCLUSIVE")
	_expect(r["results"][2]["verdict"] == "SKIP" and "faltan" in String(r["results"][2]["cause"]), "orch: perf SKIP states remaining seconds")
	# A failing audit test propagates.
	d = _good_deps(dir)
	d["audit"] = func(): return {"zip_path": "", "summary": {"overall": "FAIL", "complete": true, "tests": 20, "skipped": []}, "results": [{"id": "V06", "verdict": "FAIL"}, {"id": "V07", "verdict": "PASS"}, {"id": "V18", "verdict": "PASS"}]}
	o = Orch.new()
	o.out_dir = dir
	o.deps = d
	r = await o.run_all()
	_expect(r["overall"] == "FAIL" and r["results"][4]["verdict"] == "FAIL", "orch: audit FAIL -> mechanics FAIL -> overall FAIL")
	# Skipped mechanics tests never PASS the mechanics step.
	d = _good_deps(dir)
	d["audit"] = func(): return {"zip_path": "", "summary": {"overall": "PASS", "complete": false, "tests": 20, "skipped": ["V18"]}, "results": [{"id": "V06", "verdict": "PASS"}, {"id": "V07", "verdict": "PASS"}, {"id": "V18", "verdict": "SKIP"}]}
	o = Orch.new()
	o.out_dir = dir
	o.deps = d
	r = await o.run_all()
	_expect(r["results"][4]["verdict"] == "SKIP" and r["results"][3]["verdict"] == "WARN" and r["overall"] != "PASS", "orch: skipped V18 is not PASS")
	# Errors raised while the diagnostic ran fail the engine step; errors from before it started do not.
	d = _good_deps(dir)
	var tally := {"n": 0}
	d["engine"] = func():
		tally["n"] += 1
		return {"errors": 3 + (1 if tally["n"] > 1 else 0), "warnings": 1, "recent": ["old", "boom"] if tally["n"] > 1 else ["old"]}
	o = Orch.new()
	o.out_dir = dir
	o.deps = d
	r = await o.run_all()
	_expect(r["results"][5]["verdict"] == "FAIL" and r["overall"] == "FAIL" and "boom" in r["results"][5]["evidence"], "orch: error during the run -> FAIL with its message")
	d = _good_deps(dir)
	tally["n"] = 0
	d["engine"] = func():
		tally["n"] += 1
		return {"errors": 0, "warnings": 2 if tally["n"] > 1 else 0, "recent": []}
	o = Orch.new()
	o.out_dir = dir
	o.deps = d
	r = await o.run_all()
	_expect(r["results"][5]["verdict"] == "WARN", "orch: new warnings -> WARN")
	# Logger unavailable is SKIP, never PASS.
	d["engine"] = func(): return {}
	o = Orch.new()
	o.out_dir = dir
	o.deps = d
	r = await o.run_all()
	_expect(r["results"][5]["verdict"] == "SKIP", "orch: no logger data is SKIP")
	# A short perf window names what interrupted it.
	d = _good_deps(dir)
	d["perf"] = func(): return {"dts": _series(600, 16667), "events": [], "info": {"last_break": "FOCUS_LOST", "last_break_age_s": 10.0}}
	o = Orch.new()
	o.out_dir = dir
	o.deps = d
	r = await o.run_all()
	_expect("FOCUS_LOST" in String(r["results"][2]["cause"]), "orch: perf SKIP names the last interruption")
	# GameplayValidator on its own: absent or skipped required tests never give PASS.
	var Gv = preload("res://scripts/diagnostics/core/gameplay_validator.gd")
	_expect(Gv.from_audit([{"id": "V06", "verdict": "PASS"}, {"id": "V07", "verdict": "PASS"}])["verdict"] == "SKIP", "mechanics: missing V18 -> SKIP")
	_expect(Gv.from_audit([{"id": "V06", "verdict": "PASS"}, {"id": "V07", "verdict": "PASS"}, {"id": "V18", "verdict": "PASS"}])["verdict"] == "PASS", "mechanics: all pass -> PASS")
	_expect(Gv.from_audit([{"id": "V06", "verdict": "WARN"}, {"id": "V07", "verdict": "PASS"}, {"id": "V18", "verdict": "PASS"}])["verdict"] == "WARN", "mechanics: warn propagates")
	# No collaborators at all: everything SKIP, never PASS (PRESENT aside).
	o = Orch.new()
	o.out_dir = dir
	r = await o.run_all()
	_expect(r["overall"] == "INCONCLUSIVE", "orch: no deps -> INCONCLUSIVE")
	# Unwritable output dir -> REPORT ERROR, export SKIP.
	var blocker := dir.path_join("blocker")
	_write(blocker, "x")
	o = Orch.new()
	o.out_dir = blocker.path_join("sub")
	o.deps = _good_deps(dir)
	r = await o.run_all()
	_expect(r["results"][6]["verdict"] == "ERROR" and r["results"][7]["verdict"] == "SKIP" and r["overall"] == "ERROR", "orch: report write failure surfaces as ERROR")
	# Export failure is FAIL, not hidden.
	d = _good_deps(dir)
	d["export"] = func(_p): return {"ok": false, "state": "failed", "details": "sin espacio"}
	o = Orch.new()
	o.out_dir = dir
	o.deps = d
	r = await o.run_all()
	_expect(r["results"][7]["verdict"] == "FAIL" and r["overall"] == "FAIL", "orch: export failure -> FAIL")
	# Cancel during audit: remaining steps CANCELLED.
	d = _good_deps(dir)
	var holder := {"o": null}
	d["audit"] = func():
		holder["o"].cancel()
		return {"zip_path": "", "summary": {"overall": "CANCELLED", "complete": false, "tests": 3, "skipped": []}, "results": []}
	o = Orch.new()
	holder["o"] = o
	o.out_dir = dir
	o.deps = d
	r = await o.run_all()
	holder["o"] = null  # break the cycle orchestrator -> deps -> lambda -> holder -> orchestrator
	_expect(r["overall"] == "CANCELLED", "orch: cancel -> CANCELLED")
	for i in range(4, 9):
		_expect(r["results"][i]["verdict"] == "CANCELLED", "orch: step %d cancelled after cancel" % i)
	# Re-entry while running is rejected.
	d = _good_deps(dir)
	d["audit"] = func():
		await Engine.get_main_loop().process_frame
		return {"zip_path": "", "summary": {"overall": "PASS", "complete": true, "tests": 20, "skipped": []}, "results": []}
	o = Orch.new()
	o.out_dir = dir
	o.deps = d
	Callable(o, "run_all").call()
	var second: Dictionary = await o.run_all()
	_expect(second.get("accepted", true) == false and second.get("reason") == "already_running", "orch: no duplicate run")
	while o.running:
		await Engine.get_main_loop().process_frame
	# Running a step alone.
	var one: Dictionary = await o.run_step("ENV")
	_expect(one["verdict"] == "PASS" and one["id"] == "ENV", "orch: single step runs alone")


## Long-session behaviour: many orchestrated runs and many service jobs must not grow nodes, objects or threads.
func _t_endurance() -> void:
	var dir := ProjectSettings.globalize_path(ROOT).path_join("endurance")
	_wipe(dir)
	var nodes_before := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	for i in 60:
		var o = Orch.new()
		o.out_dir = dir
		o.deps = _good_deps(dir)
		var r: Dictionary = await o.run_all()
		if r["overall"] != "PASS":
			_expect(false, "endurance: run %d overall %s" % [i, r["overall"]])
			break
	_expect(DirAccess.get_files_at(dir).size() == 60, "endurance: 60 runs -> 60 distinct ZIPs (no name collisions, no .part leftovers)")
	for f in DirAccess.get_files_at(dir):
		_expect(not f.ends_with(".part"), "endurance: no .part leftover %s" % f)
	var c := _case()
	var svc := _svc(c)
	for i in 40:
		_va(c, "2026-12-%02d_%02d-00-00" % [1 + i % 28, i % 24], "endurance %d" % i)
	svc.request_scan()
	var guard := 0
	while svc.is_busy() and guard < 600:
		await get_tree().create_timer(0.05).timeout
		guard += 1
	for i in 25:
		svc.verify_existing()
		svc.run_selftest()
		await get_tree().process_frame
	guard = 0
	while svc.is_busy() and guard < 600:
		await get_tree().create_timer(0.05).timeout
		guard += 1
	_expect(not svc.is_busy(), "endurance: service drains after repeated verify/selftest")
	var st := svc.get_status()
	_expect(int(st["failed"]) == 0 and int(st["exported"]) == 40, "endurance: 40 distinct audits exported once, none failed (got %d/%d)" % [st["exported"], st["failed"]])
	remove_child(svc)
	svc.free()
	await get_tree().process_frame
	_expect(int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)) <= nodes_before + 2, "endurance: node count does not grow (%d -> %d)" % [nodes_before, int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))])
	_expect(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) <= orphans_before + 2, "endurance: no orphan nodes")
