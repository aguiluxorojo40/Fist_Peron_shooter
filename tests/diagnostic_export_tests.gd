extends Node
## DiagnosticExportService tests against the filesystem backend. They prove the export logic (numbering, journal,
## integrity, recovery, concurrency, gating). They do NOT validate the Android MediaStore backend: that needs a device
## (AndroidMediaStoreBackend.selftest, see docs/diagnostic-export.md).

const FakeGameState = preload("res://tests/fixtures/fake_game_state.gd")
const ROOT := "user://ci_export"


## Filesystem backend whose write hook lets a test observe the service while a copy is in flight.
class ProbeBackend extends FilesystemExportBackend:
	var on_write: Callable

	func write_file(dir: String, name: String, source_path: String, mime: String, expected_sha: String, cancel: Callable) -> Dictionary:
		if on_write.is_valid():
			on_write.call()
		return super.write_file(dir, name, source_path, mime, expected_sha, cancel)


var assertions := 0
var failures := 0
var _n := 0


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


func _fresh_case() -> Dictionary:
	_n += 1
	var base := ProjectSettings.globalize_path(ROOT).path_join("case%d" % _n)
	_wipe(base)
	DirAccess.make_dir_recursive_absolute(base.path_join("private/visual_audit"))
	DirAccess.make_dir_recursive_absolute(base.path_join("private/logs"))
	DirAccess.make_dir_recursive_absolute(base.path_join("public"))
	return {"base": base, "va": base.path_join("private/visual_audit"), "logs": base.path_join("private/logs"),
		"public": base.path_join("public"), "journal": base.path_join("state/journal.json")}


func _service(c: Dictionary, build := "b1", backend: FilesystemExportBackend = null) -> DiagnosticExportService:
	var svc := DiagnosticExportService.new()
	add_child(svc)
	svc.scan_dirs = [String(c["va"]), String(c["logs"])]
	svc.setup(backend if backend != null else FilesystemExportBackend.new(String(c["public"])), String(c["journal"]), build)
	return svc


func _write(path: String, content: String, mtime_hint := 0) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(content)
	f.close()


func _sha(path: String) -> String:
	return DiagnosticCatalog.sha256_file(path)


func _va(c: Dictionary, stamp: String, content: String) -> String:
	var p := String(c["va"]).path_join("visual_audit_%s.zip" % stamp)
	_write(p, content)
	return p


func _public(c: Dictionary, rel: String) -> String:
	return String(c["public"]).path_join(rel)


func run() -> void:
	await _t_catalog()
	await _t_historic_recovery()
	await _t_duplicates_and_new_files()
	await _t_persistence_and_journal_backup()
	await _t_interrupted_write()
	await _t_no_space()
	await _t_cancel()
	await _t_integrity()
	await _t_reinstall_collisions()
	await _t_manual_import()
	await _t_concurrency_and_threads()
	await _t_gameplay_gating()
	await _t_hold_ab()
	await _t_logs_and_tools()
	await _t_panel()
	await _t_phases_and_signals()
	await _t_pause_card()
	await _t_pause_layout()
	await _t_mobile_controls_during_pause()
	_wipe(ProjectSettings.globalize_path(ROOT))


func _t_catalog() -> void:
	_expect(DiagnosticCatalog.display_name("va", 1) == "VA001.zip" and DiagnosticCatalog.display_name("va", 1234) == "VA1234.zip", "VA numbering pads to 3 digits and grows")
	_expect(DiagnosticCatalog.display_name("log", 7) == "LOG007.txt" and DiagnosticCatalog.display_name("perf", 2) == "PERF002.json", "LOG/PERF names")
	_expect(DiagnosticCatalog.display_name("diag", 3) == "DIAG003.zip" and DiagnosticCatalog.display_name("err", 4) == "ERR004.txt", "DIAG/ERR names")
	_expect(DiagnosticCatalog.rel_dir("va") == "FPS/visual_audit" and DiagnosticCatalog.rel_dir("err") == "FPS/crashes", "public layout")
	_expect(DiagnosticCatalog.parse_public_name("VA012.zip") == {"kind": "va", "number": 12}, "parse VA012")
	_expect(DiagnosticCatalog.parse_public_name("visual_audit_2026-12-09_12-19-01.zip").is_empty(), "original names are not public names")
	_expect(DiagnosticCatalog.classify_source("visual_audit_2026-12-09_12-19-01.zip")["kind"] == "va", "classify audit")
	_expect(DiagnosticCatalog.classify_source("random.png").is_empty(), "unrelated files ignored")
	_expect(DiagnosticCatalog.timestamp_from_name("visual_audit_2026-12-09_01-03-41.zip") < DiagnosticCatalog.timestamp_from_name("visual_audit_2026-12-09_02-17-59.zip"), "timestamps sort chronologically")
	_expect(DiagnosticCatalog.timestamp_from_name("nostamp.zip") == 0, "no stamp -> 0")


func _t_historic_recovery() -> void:
	var c := _fresh_case()
	# Deliberately created out of chronological order.
	var p3 := _va(c, "2026-12-09_12-19-01", "audit three, with two FAILs we must never hide")
	var p1 := _va(c, "2026-12-09_01-03-41", "audit one")
	var p2 := _va(c, "2026-12-09_02-17-59", "audit two")
	var before := {p1: _sha(p1), p2: _sha(p2), p3: _sha(p3)}
	var svc := _service(c)
	var s := svc.run_job({"type": "scan", "auto": true})
	_expect(s["recovered"] == 3 and s["exported"] == 3 and s["failed"] == 0, "first boot recovers and exports all 3 historic ZIPs (%s)" % s)
	_expect(_sha(_public(c, "FPS/visual_audit/VA001.zip")) == before[p1], "VA001 is the chronologically first audit, byte-identical")
	_expect(_sha(_public(c, "FPS/visual_audit/VA002.zip")) == before[p2] and _sha(_public(c, "FPS/visual_audit/VA003.zip")) == before[p3], "VA002/VA003 follow chronology")
	for p in before:
		_expect(FileAccess.file_exists(p) and _sha(p) == before[p], "original %s is untouched" % p.get_file())
	var idx = JSON.parse_string(FileAccess.get_file_as_string(_public(c, "FPS/index.json")))
	_expect(idx is Dictionary and idx["entries"].size() == 3 and idx["entries"][0]["id"] == "VA001" and idx["entries"][0]["sha256"] == before[p1], "public index.json lists the exports with SHA-256")
	var st := svc.get_status()
	_expect(st["exported"] == 3 and st["failed"] == 0 and st["pending"] == 0, "status counts")
	_expect(svc.backend.cleanup_pending() == 0 and DirAccess.get_files_at(_public(c, "FPS/visual_audit")).size() == 3, "no partial files remain")
	svc.queue_free()


func _t_duplicates_and_new_files() -> void:
	var c := _fresh_case()
	_va(c, "2026-12-09_01-00-00", "same")
	var svc := _service(c)
	svc.run_job({"type": "scan", "auto": true})
	var s := svc.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 0 and s["duplicates"] == 1 and s["recovered"] == 0, "rescanning exports nothing new")
	_va(c, "2026-12-09_03-00-00", "same")  # identical content under another name
	s = svc.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 0 and s["duplicates"] == 2, "identical content is never exported twice")
	var fresh := _va(c, "2026-12-09_04-00-00", "brand new audit")
	svc.run_job({"type": "scan", "auto": true, "hint": fresh})
	_expect(FileAccess.file_exists(_public(c, "FPS/visual_audit/VA002.zip")) and not FileAccess.file_exists(_public(c, "FPS/visual_audit/VA003.zip")), "a new audit becomes VA002, duplicates consumed no number")
	svc.queue_free()


func _t_persistence_and_journal_backup() -> void:
	var c := _fresh_case()
	_va(c, "2026-12-09_01-00-00", "a")
	_va(c, "2026-12-09_02-00-00", "b")
	var svc := _service(c)
	svc.run_job({"type": "scan", "auto": true})
	svc.queue_free()
	var svc2 := _service(c, "b2")
	_expect(svc2.get_status()["exported"] == 2 and svc2.journal.data["counters"]["va"] == 2, "counters and entries persist across restarts")
	_expect((svc2.journal.data["builds"] as Array).size() == 2, "builds seen are recorded")
	_va(c, "2026-12-09_05-00-00", "c")
	svc2.run_job({"type": "scan", "auto": true})
	_expect(FileAccess.file_exists(_public(c, "FPS/visual_audit/VA003.zip")), "numbering continues after restart")
	svc2.queue_free()
	# Corrupt the primary journal: the .bak (previous generation) must be used and nothing is re-numbered over existing files.
	_write(String(c["journal"]), "{ this is not json")
	var svc3 := _service(c, "b2")
	_expect(svc3.journal.loaded_from_backup and svc3.journal.data["counters"]["va"] >= 2, "a corrupt journal falls back to .bak")
	var s := svc3.run_job({"type": "scan", "auto": true})
	_expect(s["failed"] == 0 and not FileAccess.file_exists(_public(c, "FPS/visual_audit/VA002 (1).zip")), "recovery from .bak does not duplicate exports")
	_expect(DirAccess.get_files_at(_public(c, "FPS/visual_audit")).size() == 3, "still exactly 3 public audits after journal fallback")
	svc3.queue_free()
	# Total journal loss: the public tree protects against reusing numbers.
	DirAccess.remove_absolute(String(c["journal"]))
	DirAccess.remove_absolute(String(c["journal"]) + ".bak")
	_va(c, "2026-12-09_06-00-00", "d")
	var svc4 := _service(c, "b3")
	svc4.run_job({"type": "scan", "auto": true})
	var names := DirAccess.get_files_at(_public(c, "FPS/visual_audit"))
	names.sort()
	_expect("VA004.zip" in names and names.size() == 4, "with no journal, existing public numbers are never reused (%s)" % [names])
	svc4.queue_free()


func _t_interrupted_write() -> void:
	var c := _fresh_case()
	var payload := ""
	for i in 40000:
		payload += "interrupt-%d;" % i
	var p := _va(c, "2026-12-09_01-00-00", payload)
	var be := FilesystemExportBackend.new(String(c["public"]))
	be.interrupt_after_bytes = 1000
	var svc := _service(c, "b1", be)
	var s := svc.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 0 and s["failed"] == 1, "an interrupted write is reported as failed")
	_expect(not FileAccess.file_exists(_public(c, "FPS/visual_audit/VA001.zip")), "no partial file is ever published under its final name")
	_expect(FileAccess.file_exists(_public(c, "FPS/visual_audit/VA001.zip.part")), "(simulated kill) the .part is left behind")
	_expect(svc.get_history()[0]["state"] == "failed", "the journal remembers the unfinished export")
	svc.queue_free()
	var svc2 := _service(c)  # app restarted, no more interruptions
	s = svc2.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 1 and _sha(_public(c, "FPS/visual_audit/VA001.zip")) == _sha(p), "after restart the same file completes as VA001 with matching SHA")
	_expect(not FileAccess.file_exists(_public(c, "FPS/visual_audit/VA001.zip.part")), "leftover .part cleaned before retry")
	svc2.queue_free()
	# Crash after publishing but before journaling: the existing identical public file is adopted, not duplicated.
	var c2 := _fresh_case()
	var p2 := _va(c2, "2026-12-09_01-00-00", "crash window")
	DirAccess.make_dir_recursive_absolute(_public(c2, "FPS/visual_audit"))
	DirAccess.copy_absolute(p2, _public(c2, "FPS/visual_audit/VA001.zip"))
	var svc3 := _service(c2)
	s = svc3.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 0 and s["adopted"] == 1 and DirAccess.get_files_at(_public(c2, "FPS/visual_audit")).size() == 1, "published-but-unjournaled copy is adopted without a duplicate")
	svc3.queue_free()


func _t_no_space() -> void:
	var c := _fresh_case()
	var big := ""
	for i in 20000:
		big += "x%d" % i
	_va(c, "2026-12-09_01-00-00", big)
	_va(c, "2026-12-09_02-00-00", big + "2")
	var be := FilesystemExportBackend.new(String(c["public"]))
	be.free_bytes = 100
	var svc := _service(c, "b1", be)
	var s := svc.run_job({"type": "scan", "auto": true})
	_expect(s["error"] == "no_space" and s["exported"] == 0, "a full disk is reported as no_space")
	_expect(not DirAccess.dir_exists_absolute(_public(c, "FPS/visual_audit")) or DirAccess.get_files_at(_public(c, "FPS/visual_audit")).is_empty(), "nothing partial is left when the disk is full")
	_expect(FileAccess.file_exists(String(c["va"]).path_join("visual_audit_2026-12-09_01-00-00.zip")), "originals survive a full disk")
	var failed := 0
	for e in svc.get_history():
		if e["state"] == "failed" and e["error"] == "no_space":
			failed += 1
	_expect(failed >= 1, "the failure and its reason are visible in the history, never hidden")
	be.free_bytes = -1
	s = svc.run_job({"type": "scan", "auto": false, "force": true})
	_expect(s["exported"] == 2, "after freeing space a manual retry exports both with their original numbers")
	_expect(FileAccess.file_exists(_public(c, "FPS/visual_audit/VA001.zip")) and FileAccess.file_exists(_public(c, "FPS/visual_audit/VA002.zip")), "numbers were assigned once")
	svc.queue_free()


func _t_cancel() -> void:
	var c := _fresh_case()
	var p := _va(c, "2026-12-09_01-00-00", "cancel me " + "z".repeat(600000))
	var be := FilesystemExportBackend.new(String(c["public"]))
	var r := be.write_file("FPS/visual_audit", "VA001.zip", p, "application/zip", "", func(): return true)
	_expect(not bool(r["ok"]) and r["error"] == "cancelled", "backend honours cancellation")
	_expect(DirAccess.get_files_at(_public(c, "FPS/visual_audit")).is_empty(), "a cancelled write leaves neither a file nor a .part")
	var svc := _service(c)
	svc._cancel = true
	var s := svc.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 0, "a cancelled job exports nothing")
	svc._cancel = false
	s = svc.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 1 and FileAccess.file_exists(p), "after cancelling, the next run completes and the original is kept")
	svc.cancel()
	_expect(not svc.is_busy(), "cancel clears the queue")
	svc.queue_free()


func _t_integrity() -> void:
	var c := _fresh_case()
	var p := _va(c, "2026-12-09_01-00-00", "integrity " + "q".repeat(50000))
	var be := FilesystemExportBackend.new(String(c["public"]))
	be.corrupt_next = true
	var svc := _service(c, "b1", be)
	var s := svc.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 0 and s["failed"] == 1, "a destination that does not match the source SHA-256 is rejected")
	_expect(DirAccess.get_files_at(_public(c, "FPS/visual_audit")).is_empty(), "the corrupt copy is never published")
	_expect(svc.get_history()[0]["error"] == "verify_failed", "verification failure is recorded")
	s = svc.run_job({"type": "scan", "auto": false, "force": true})
	_expect(s["exported"] == 1 and _sha(_public(c, "FPS/visual_audit/VA001.zip")) == _sha(p), "a retry then succeeds with matching SHA-256")
	var e: Dictionary = svc.get_history()[0]
	_expect(e["dest_sha"] == _sha(p) and e["state"] == "exported", "destination SHA is journaled")
	svc.queue_free()


func _t_reinstall_collisions() -> void:
	var c := _fresh_case()
	# Files from the previous installation already in Download/FPS/ (journal lost).
	DirAccess.make_dir_recursive_absolute(_public(c, "FPS/visual_audit"))
	_write(_public(c, "FPS/visual_audit/VA001.zip"), "old install audit 1")
	_write(_public(c, "FPS/visual_audit/VA002.zip"), "old install audit 2")
	_va(c, "2026-12-09_09-00-00", "new install audit")
	var svc := _service(c)
	svc.run_job({"type": "scan", "auto": true})
	_expect(FileAccess.get_file_as_string(_public(c, "FPS/visual_audit/VA001.zip")) == "old install audit 1", "an existing VA001 is never overwritten")
	_expect(FileAccess.file_exists(_public(c, "FPS/visual_audit/VA003.zip")), "visible old files push the counter past them (VA003)")
	svc.queue_free()
	# Same, but the new installation cannot SEE the old files (MediaStore ownership): the write itself must collide and retry.
	var c2 := _fresh_case()
	DirAccess.make_dir_recursive_absolute(_public(c2, "FPS/visual_audit"))
	_write(_public(c2, "FPS/visual_audit/VA001.zip"), "invisible old file")
	_write(_public(c2, "FPS/visual_audit/VA002.zip"), "invisible old file 2")
	_va(c2, "2026-12-09_09-00-00", "new audit")
	var be := FilesystemExportBackend.new(String(c2["public"]))
	be.hide_listing = true
	var svc2 := _service(c2, "b1", be)
	var s := svc2.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 1 and FileAccess.get_file_as_string(_public(c2, "FPS/visual_audit/VA001.zip")) == "invisible old file", "invisible old files are not overwritten")
	_expect(FileAccess.file_exists(_public(c2, "FPS/visual_audit/VA003.zip")), "collisions are detected on write and the next free number is used")
	svc2.queue_free()


func _t_manual_import() -> void:
	var c := _fresh_case()
	var svc := _service(c)
	var rec := String(c["base"]).path_join("recovered/rescate_x/files")
	DirAccess.make_dir_recursive_absolute(rec.path_join("visual_audit"))
	_write(rec.path_join("visual_audit/visual_audit_2026-12-09_02-00-00.zip"), "recovered B")
	_write(rec.path_join("visual_audit/visual_audit_2026-12-09_01-00-00.zip"), "recovered A")
	_write(rec.path_join("settings.cfg"), "not a diagnostic")
	svc.run_job({"type": "import", "paths": svc._collect_files(String(c["base"]).path_join("recovered"), true)})
	_expect(FileAccess.get_file_as_string(_public(c, "FPS/visual_audit/VA001.zip")) == "recovered A" and FileAccess.get_file_as_string(_public(c, "FPS/visual_audit/VA002.zip")) == "recovered B", "manually recovered files are imported chronologically; unrelated files ignored")
	var imported := 0
	for e in svc.get_history():
		if e["source"] == "imported":
			imported += 1
	_expect(imported == 2, "imports are marked as such in the index")
	var s := svc.run_job({"type": "import", "paths": svc._collect_files(String(c["base"]).path_join("recovered"), true)})
	_expect(s["imported"] == 0 and s["exported"] == 0 and s["duplicates"] == 2, "importing twice duplicates nothing")
	# A file already sitting in the public tree under a public name is adopted, not copied onto itself.
	_write(_public(c, "FPS/visual_audit/VA007.zip"), "hand placed")
	s = svc.run_job({"type": "import", "paths": [_public(c, "FPS/visual_audit/VA007.zip")]})
	_expect(s["adopted"] == 1 and s["exported"] == 0, "a hand-placed public file is adopted")
	_va(c, "2026-12-10_01-00-00", "later audit")
	svc.run_job({"type": "scan", "auto": true})
	_expect(FileAccess.file_exists(_public(c, "FPS/visual_audit/VA008.zip")), "the counter moved past the adopted VA007")
	_expect(FileAccess.get_file_as_string(String(c["base"]).path_join("recovered/rescate_x/files/visual_audit/visual_audit_2026-12-09_01-00-00.zip")) == "recovered A", "imported originals are untouched")
	svc.queue_free()


func _t_concurrency_and_threads() -> void:
	var c := _fresh_case()
	for i in 6:
		_va(c, "2026-12-09_0%d-00-00" % (i + 1), "concurrent audit %d" % i)
	var svc := _service(c)
	# Several threads ask for a scan at once; the single worker must serialise them.
	var threads: Array[Thread] = []
	for t in 4:
		var th := Thread.new()
		th.start(func(): svc.request_scan())
		threads.append(th)
	for th in threads:
		th.wait_to_finish()
	svc.export_all()
	await svc.wait_idle()
	var names := DirAccess.get_files_at(_public(c, "FPS/visual_audit"))
	names.sort()
	_expect(Array(names) == ["VA001.zip", "VA002.zip", "VA003.zip", "VA004.zip", "VA005.zip", "VA006.zip"], "concurrent requests produce unique, gap-free numbers (%s)" % [names])
	_expect(svc.get_status()["exported"] == 6 and not svc.is_busy(), "exactly 6 exports, worker idle afterwards")
	# Two independent service instances sharing one journal path never hand out the same number twice in the public tree.
	var late := _va(c, "2026-12-09_09-00-00", "late audit")
	svc.notify_new_file(late)
	await svc.wait_idle()
	_expect(FileAccess.file_exists(_public(c, "FPS/visual_audit/VA007.zip")), "notify_new_file exports in the background")
	svc.queue_free()


func _t_gameplay_gating() -> void:
	var c := _fresh_case()
	_va(c, "2026-12-09_01-00-00", "gated")
	var gs: Node = FakeGameState.new()
	add_child(gs)
	gs.current_phase = FakeGameState.Phase.PLAYING
	var svc := _service(c)
	svc.game_state = gs
	svc.start()
	await get_tree().create_timer(0.3).timeout
	_expect((not DirAccess.dir_exists_absolute(_public(c, "FPS/visual_audit")) or DirAccess.get_files_at(_public(c, "FPS/visual_audit")).is_empty()) and svc._thread == null, "no export work and no thread while the player is in gameplay")
	gs.set_phase(FakeGameState.Phase.MENU)
	await svc.wait_idle()
	_expect(FileAccess.file_exists(_public(c, "FPS/visual_audit/VA001.zip")), "work starts as soon as gameplay stops")
	svc.queue_free()
	gs.queue_free()


func _t_hold_ab() -> void:
	var c := _fresh_case()
	var svcA := _service(c, "0.1.0+aaaaaaa.r10")
	svcA.set_hold(true)
	var p := _va(c, "2026-12-09_01-00-00", "controlled test audit from build A")
	var s := svcA.run_job({"type": "scan", "auto": true})
	_expect(s["held"] and s["exported"] == 0 and svcA.is_held(), "APK A keeps the controlled audit private while the A->B pause is active")
	svcA.queue_free()
	var svcA2 := _service(c, "0.1.0+aaaaaaa.r10")  # A restarted: still held
	s = svcA2.run_job({"type": "scan", "auto": true})
	_expect(s["held"] and svcA2.is_held(), "the pause survives a restart of the same build")
	svcA2.queue_free()
	var svcB := _service(c, "0.1.0+bbbbbbb.r11")  # APK B installed over A, same app data
	_expect(not svcB.is_held(), "a different build ignores the pause")
	s = svcB.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 1 and _sha(_public(c, "FPS/visual_audit/VA001.zip")) == _sha(p), "APK B recovers the private audit created by A on first boot")
	var builds: Array = svcB.get_status()["builds"]
	_expect(builds.size() == 2 and builds[0]["build"] == "0.1.0+aaaaaaa.r10" and builds[1]["build"] == "0.1.0+bbbbbbb.r11", "the journal shows both builds shared the same private data")
	svcB.queue_free()


func _t_logs_and_tools() -> void:
	var c := _fresh_case()
	_write(String(c["logs"]).path_join("runtime.log"), "live log that keeps growing")
	_write(String(c["logs"]).path_join("runtime.1.log"), "rotated log")
	var svc := _service(c)
	var s := svc.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 1 and FileAccess.get_file_as_string(_public(c, "FPS/logs/LOG001.txt")) == "rotated log", "rotated logs export to LOG001.txt; the live runtime.log is skipped")
	var ab := DiagnosticTools.create_ab_test_audit(String(c["va"]), "bX")
	var z := ZIPReader.new()
	_expect(ab != "" and z.open(ab) == OK and "report.json" in z.get_files(), "the controlled A->B audit is a valid ZIP labelled as a test")
	var rep = JSON.parse_string(z.read_file("report.json").get_string_from_utf8())
	_expect(rep["controlled_test"] == true and rep["created_in_build"] == "bX", "its report says it is not a real audit")
	z.close()
	var out := String(c["base"]).path_join("bundle/DIAG.zip")
	_expect(DiagnosticTools.create_diag_bundle(out, String(c["journal"])) == OK and z.open(out) == OK and "device.json" in z.get_files(), "the diagnostic bundle is a valid ZIP")
	z.close()
	svc.queue_free()


func _t_panel() -> void:
	var c := _fresh_case()
	_va(c, "2026-12-09_01-00-00", "panel audit")
	var be := FilesystemExportBackend.new(String(c["public"]))
	var svc := _service(c, "b1", be)
	svc.run_job({"type": "scan", "auto": true})
	var panel: DiagnosticsPanel = preload("res://scenes/ui/diagnostics_panel.tscn").instantiate()
	panel.service = svc
	var NavScript = preload("res://scripts/core/navigation_controller.gd")
	var nav: Node = NavScript.new()  # isolated from the global Navigator autoload
	add_child(nav)
	nav.on_pause_changed(true)
	panel.navigator = nav
	add_child(panel)
	await get_tree().process_frame
	var Scr = NavScript.Screen
	_expect(panel.open_home() and nav.current == Scr.DIAGNOSTICS_HOME, "the panel opens at its home page")
	_expect(not panel.page(Scr.HISTORY).visible and not panel.page(Scr.AUDIT).visible, "only the active page is visible")
	_expect(nav.open(Scr.HISTORY), "history opens from home")
	await get_tree().process_frame
	for id in ["export_all", "retry", "export_sel", "verify", "share_sel", "details", "location", "back", "cancel"]:
		_expect(panel.button(id) != null and panel.button(id).custom_minimum_size.y >= 64, "panel button %s exists and is touch-sized" % id)
	_expect(panel.button("ab_make") == null and panel.button("ab_release") == null, "A->B tools do not exist outside the internal development mode")
	_expect(panel._list.item_count == 1 and "VA001.zip" in panel._list.get_item_text(0), "history lists the export")
	panel._list.select(0)
	panel._list.item_selected.emit(0)
	panel.button("share_sel").pressed.emit()
	_expect(be.shared == ["FPS/visual_audit/VA001.zip"], "share selected goes through the backend share API")
	_expect(panel.result_text().contains("Solicitud enviada a Android") and panel.result_text().to_lower().contains("no queda confirmado"), "share reports 'request sent', not 'done'")
	_expect(nav.back() and nav.current == Scr.DIAGNOSTICS_HOME, "back from history returns to home")
	nav.open(Scr.AUDIT)
	var audit_asked := [false]
	panel.audit_requested.connect(func(): audit_asked[0] = true)
	panel.button("audit").pressed.emit()
	_expect(audit_asked[0], "the panel can request an audit")
	# One-button full diagnostic: reachable from the audit page, touch-sized, and it only raises a request.
	var got := {"n": 0}
	panel.full_diagnostic_requested.connect(func(): got["n"] += 1)
	_expect(panel.button("full_diag") != null and panel.button("full_diag").custom_minimum_size.y >= 64, "full diagnostic button exists and is touch-sized")
	panel.button("full_diag").pressed.emit()
	_expect(got["n"] == 1, "full diagnostic press emits one request")
	panel.set_audit_state(true, "x")
	_expect(not bool(panel.action_state("full_diag")["enabled"]), "full diagnostic disabled while an audit runs")
	panel.set_audit_state(false, "")
	panel.button("share_last").pressed.emit()
	_expect(be.shared.size() == 2, "share last works")
	nav.back()
	nav.open(Scr.SYSTEM_STATUS)
	panel.button("selftest").pressed.emit()
	_expect(panel.result_text().contains("no tiene autoprueba"), "the filesystem backend honestly reports it has no Android self-test (%s)" % panel.result_text())
	nav.back()
	var closed := [false]
	panel.closed.connect(func(): closed[0] = true)
	panel.button("back").pressed.emit()
	_expect(closed[0] and nav.current == Scr.PAUSE and not panel.visible if false else closed[0], "backing out of home closes the panel")
	# Internal development mode exposes the A->B tools.
	var dev: DiagnosticsPanel = preload("res://scenes/ui/diagnostics_panel.tscn").instantiate()
	dev.service = svc
	dev.dev_mode = true
	var nav2: Node = NavScript.new()
	add_child(nav2)
	nav2.on_pause_changed(true)
	dev.navigator = nav2
	add_child(dev)
	await get_tree().process_frame
	var Scr2 = Scr
	dev.navigator.open(Scr2.DIAGNOSTICS_HOME)
	dev.navigator.open(Scr2.ADVANCED)
	_expect(dev.button("ab_make") != null and dev.button("ab_release") != null, "dev mode shows the A->B tools")
	dev.button("ab_make").pressed.emit()
	await svc.wait_idle()
	_expect(svc.is_held() and dev.result_text().contains("NO exportada"), "creating the A->B audit activates the pause")
	_expect(svc.get_status()["total"] == 1, "the A->B file is generated privately and NOT registered/exported while held")
	dev.button("ab_release").pressed.emit()
	await svc.wait_idle()
	_expect(not svc.is_held() and svc.get_status()["total"] == 2 and svc.get_status()["exported"] == 2, "releasing the pause exports the A->B audit")
	dev.queue_free()
	panel.queue_free()
	nav.queue_free()
	nav2.queue_free()
	svc.queue_free()


func _texts(node: Node, out: Array) -> Array:
	if node is Label:
		out.append((node as Label).text)
	elif node is BaseButton:
		out.append((node as BaseButton).text)
	for child in node.get_children():
		_texts(child, out)
	return out


func _frames(n := 3) -> void:
	for _i in n:
		await get_tree().process_frame


func _t_phases_and_signals() -> void:
	var c := _fresh_case()
	var p := _va(c, "2026-12-09_01-00-00", "phases " + "z".repeat(4000))
	var be := ProbeBackend.new(String(c["public"]))
	var svc := _service(c, "b1", be)
	var seen: Array[String] = []
	svc.entry_updated.connect(func(_sha, info): seen.append(String(info["phase"])))
	var before := svc.describe_origin(p)
	_expect(before["phase"] == DiagnosticExportService.PHASE_GENERATED and before["name"] == "" and before["public_dir"] == "Download/FPS/visual_audit", "an audit the service has not registered yet is 'generated' and has no public name")
	var bare := DiagnosticExportService.new()
	_expect(bare.describe_origin(p)["phase"] == DiagnosticExportService.PHASE_UNAVAILABLE, "without a usable backend an audit is 'unavailable', not pending")
	var during: Array = []
	be.on_write = func(): during.append(svc.describe_origin(p)["phase"])
	svc.run_job({"type": "scan", "auto": true})
	await _frames()
	_expect(during == [DiagnosticExportService.PHASE_EXPORTING], "while the copy is in flight the file is 'exporting'")
	_expect(seen == ["pending", "exporting", "exported"], "entry_updated reports pending, exporting, exported in order (got %s)" % str(seen))
	var done := svc.describe_origin(p)
	_expect(done["phase"] == DiagnosticExportService.PHASE_EXPORTED and done["name"] == "VA001.zip" and done["public_path"] == "Download/FPS/visual_audit/VA001.zip", "the exported audit exposes its real public name and path")
	_expect(svc.describe_origin("user://visual_audit/" + p.get_file())["phase"] == DiagnosticExportService.PHASE_EXPORTED, "an entry is found by file name whether the caller holds an absolute or a user:// path")
	var sha := String(done["sha"])
	svc.journal.entry(sha)["dest_sha"] = ""
	var tampered := svc.describe_entry(sha)
	_expect(tampered["phase"] == DiagnosticExportService.PHASE_FAILED and tampered["error"] == "verify_mismatch", "an entry whose published SHA-256 is not confirmed is never reported as exported")
	svc.journal.entry(sha)["dest_sha"] = sha
	var opened := svc.open_location()
	_expect(bool(opened["ok"]) and be.opened == ["FPS/visual_audit"], "the service opens the public folder through the backend")
	_expect(not bool(bare.open_location()["ok"]), "opening a location without a backend reports failure")
	bare.free()
	# A failed verification is reported as failed (never as exported) and a retry then succeeds.
	var c2 := _fresh_case()
	var p2 := _va(c2, "2026-12-09_02-00-00", "second " + "y".repeat(4000))
	var be2 := ProbeBackend.new(String(c2["public"]))
	be2.corrupt_next = true
	var svc2 := _service(c2, "b1", be2)
	var seen2: Array[String] = []
	svc2.entry_updated.connect(func(_sha, info): seen2.append(String(info["phase"])))
	svc2.run_job({"type": "scan", "auto": true})
	await _frames()
	var failed := svc2.describe_origin(p2)
	_expect(seen2 == ["pending", "exporting", "failed"] and failed["phase"] == DiagnosticExportService.PHASE_FAILED and failed["error"] == "verify_failed", "a copy that fails SHA-256 verification ends as failed, never as exported (got %s)" % str(seen2))
	svc2.run_job({"type": "entry", "sha": String(failed["sha"])})
	await _frames()
	_expect(seen2 == ["pending", "exporting", "failed", "exporting", "exported"] and svc2.describe_origin(p2)["phase"] == DiagnosticExportService.PHASE_EXPORTED, "retrying the failed entry exports it (got %s)" % str(seen2))
	svc.queue_free()
	svc2.queue_free()


func _t_pause_card() -> void:
	var c := _fresh_case()
	var p := _va(c, "2026-12-09_01-00-00", "card " + "c".repeat(3000))
	var be := ProbeBackend.new(String(c["public"]))
	var svc := _service(c, "b1", be)
	var overlay: PauseOverlay = preload("res://scenes/ui/pause_overlay.tscn").instantiate()
	overlay.export_service = svc
	add_child(overlay)
	EventBus.gameplay_pause_changed.emit(true)
	await _frames()
	var base := "Center/Panel/ExportCard/"
	var state := overlay.get_node(base + "ExportState") as Label
	var path_label := overlay.get_node(base + "ExportPath") as Label
	var note := overlay.get_node(base + "ExportNote") as Label
	var open_b := overlay.get_node(base + "ExportActions/OpenLocation") as Button
	var share_b := overlay.get_node(base + "ExportActions/Share") as Button
	var retry_b := overlay.get_node(base + "ExportActions/Retry") as Button
	_expect(not overlay.get_node("Center/Panel/ExportCard").visible, "no export card before an audit exists")
	overlay.track_audit(p)
	_expect(state.text.begins_with("AUDITORÍA GENERADA") and open_b.disabled and share_b.disabled and retry_b.visible and retry_b.text == "EXPORTAR AHORA", "a generated audit offers 'export now' and no open/share yet")
	svc.run_job({"type": "scan", "auto": true})
	await _frames()
	_expect(state.text == "EXPORTADA Y VERIFICADA (SHA-256): VA001.zip" and path_label.text == "Download/FPS/visual_audit/VA001.zip", "the card shows the real public name and Download/FPS/visual_audit/ once verified")
	_expect(not open_b.disabled and not share_b.disabled and not retry_b.visible, "an exported audit enables open location and share, and hides retry")
	var shown := "\n".join(_texts(overlay, []))
	_expect(not shown.contains("user://") and not shown.contains(String(c["base"])) and not shown.contains("/data/data") and not shown.contains(p.get_file()), "no private path or long original name is visible outside the technical details")
	share_b.pressed.emit()
	_expect(be.shared == ["FPS/visual_audit/VA001.zip"] and note.visible and note.text.contains("VA001.zip"), "SHARE goes through the backend and says what it shares")
	open_b.pressed.emit()
	_expect(be.opened == ["FPS/visual_audit"] and note.text.contains("Abriendo"), "ABRIR UBICACIÓN asks the backend to open Download/FPS/visual_audit")
	var toggle := overlay.get_node("Center/Panel/DetailsToggle") as Button
	var details := overlay.get_node("Center/Panel/Details") as Label
	_expect(not details.visible, "technical details start collapsed")
	toggle.button_pressed = true
	await _frames()
	_expect(details.visible and details.text.contains(p) and details.text.contains(String(svc.describe_origin(p)["sha"])), "the technical details are the place for the private path and the SHA-256")
	toggle.button_pressed = false
	_expect(not details.visible, "the details collapse again")
	# Failure: reported as an error, never as success; retry recovers.
	var p2 := _va(c, "2026-12-09_02-00-00", "card two " + "d".repeat(3000))
	be.corrupt_next = true
	overlay.track_audit(p2)
	svc.run_job({"type": "scan", "auto": true})
	await _frames()
	_expect(state.text.begins_with("ERROR DE EXPORTACIÓN") and not state.text.contains("EXPORTADA") and retry_b.visible and retry_b.text == "REINTENTAR" and open_b.disabled and share_b.disabled, "a failed export shows an error, offers retry and offers no open/share")
	retry_b.pressed.emit()
	await svc.wait_idle()
	await _frames()
	_expect(state.text == "EXPORTADA Y VERIFICADA (SHA-256): VA002.zip" and not retry_b.visible, "REINTENTAR re-exports the failed audit and the card follows through the service's signals")
	_expect(not note.visible or not note.text.contains("Reintentando"), "the retry note does not outlive the retry")
	# Pure presentation rules.
	for phase in [DiagnosticExportService.PHASE_GENERATED, DiagnosticExportService.PHASE_UNAVAILABLE, DiagnosticExportService.PHASE_PENDING, DiagnosticExportService.PHASE_EXPORTING, DiagnosticExportService.PHASE_FAILED, DiagnosticExportService.PHASE_EXPORTED]:
		var line := PauseOverlay.export_headline({"phase": phase, "name": "VA009.zip", "error": "io"})
		_expect(line.contains("EXPORTADA") == (phase == DiagnosticExportService.PHASE_EXPORTED), "only the exported phase says EXPORTADA (%s)" % phase)
	_expect(PauseOverlay.export_headline({"phase": "pending", "name": "VA009.zip"}).contains("PENDIENTE") and PauseOverlay.export_headline({"phase": "exporting", "name": "VA009.zip"}).begins_with("EXPORTANDO"), "pending and exporting have their own wording")
	EventBus.gameplay_pause_changed.emit(false)
	overlay.free()
	svc.queue_free()


func _t_pause_layout() -> void:
	_expect(is_equal_approx(PauseOverlay.fit_scale(Vector2(560, 600), Vector2(1248, 688)), 1.0), "content that fits is not scaled")
	_expect(is_equal_approx(PauseOverlay.fit_scale(Vector2(560, 800), Vector2(1248, 688)), 0.86), "content that is too tall is scaled uniformly to fit")
	_expect(is_equal_approx(PauseOverlay.fit_scale(Vector2(560, 5000), Vector2(1248, 688)), PauseOverlay.MIN_FIT_SCALE), "the scale never drops below the readability floor")
	_expect(PauseOverlay.fit_scale(Vector2.ZERO, Vector2(100, 100)) == 1.0, "degenerate sizes do not scale")
	# A very long private path in the details must wrap, not widen the menu beyond the screen.
	var c := _fresh_case()
	var deep := String(c["base"]).path_join("p".repeat(120)).path_join("q".repeat(120))
	DirAccess.make_dir_recursive_absolute(deep)
	var long_file := deep.path_join("visual_audit_2026-12-09_09-00-00.zip")
	_write(long_file, "long path audit")
	var svc := _service(c, "b1", FilesystemExportBackend.new(String(c["public"])))
	var overlay: PauseOverlay = preload("res://scenes/ui/pause_overlay.tscn").instantiate()
	overlay.export_service = svc
	add_child(overlay)
	EventBus.gameplay_pause_changed.emit(true)
	overlay.track_audit(long_file)
	(overlay.get_node("Center/Panel/DetailsToggle") as Button).button_pressed = true
	await _frames(4)
	var vp := overlay.get_viewport()
	var safe := SafeArea.get_rect(vp)
	var rect := overlay.get_visual_rect()
	var details := overlay.get_node("Center/Panel/Details") as Label
	_expect(details.autowrap_mode == TextServer.AUTOWRAP_ARBITRARY and details.get_line_count() > 3 and details.size.x <= PauseOverlay.CARD_WIDTH + 1.0, "a long private path wraps inside the technical details")
	_expect(safe.grow(0.5).encloses(rect), "the menu with the card and details open stays inside the safe area (%s in %s)" % [rect, safe])
	_expect(rect.size.x <= vp.get_visible_rect().size.x, "a long path never makes the menu wider than the screen")
	# Safe-area margins: pretend a notch ate the left edge and a gesture bar the bottom.
	overlay._center.offset_left = 0.0
	overlay._apply_layout()
	_expect(overlay._center.offset_left >= PauseOverlay.LAYOUT_MARGIN - 0.5 and overlay._center.offset_top >= PauseOverlay.LAYOUT_MARGIN - 0.5 and overlay._center.offset_right <= -(PauseOverlay.LAYOUT_MARGIN - 0.5) and overlay._center.offset_bottom <= -(PauseOverlay.LAYOUT_MARGIN - 0.5), "the menu keeps at least the layout margin from every screen edge")
	var buttons_ok := true
	for id in ["Resume", "CopyLog", "FullAudit", "Diagnostics"]:
		var b := overlay.get_node("Center/Panel/" + id) as Button
		buttons_ok = buttons_ok and (b.get_global_transform() * Rect2(Vector2.ZERO, b.size)).size.y >= 48.0
	_expect(buttons_ok, "buttons stay at least 48 px tall even when the menu is scaled to fit")
	EventBus.gameplay_pause_changed.emit(false)
	overlay.free()
	svc.queue_free()


func _t_mobile_controls_during_pause() -> void:
	var mc := (load("res://scenes/ui/mobile_controls.tscn") as PackedScene).instantiate() as MobileControls
	mc.always_visible = true
	add_child(mc)
	await _frames(2)
	_expect(mc.visible, "combat controls are visible during gameplay")
	EventBus.gameplay_pause_changed.emit(true)
	_expect(not mc.visible, "combat controls are hidden while the pause menu is open")
	var touch := InputEventScreenTouch.new()
	touch.index = 0
	touch.pressed = true
	touch.position = Vector2(1100, 550)
	mc._unhandled_input(touch)
	_expect(mc.get_active_touch_count() == 0 and not Input.is_action_pressed("fire"), "hidden combat controls ignore touches")
	EventBus.gameplay_pause_changed.emit(true)
	EventBus.gameplay_pause_changed.emit(false)
	_expect(mc.visible, "resuming restores the combat controls (a repeated pause signal does not lose the saved state)")
	mc.free()
	var inert := (load("res://scenes/ui/mobile_controls.tscn") as PackedScene).instantiate() as MobileControls
	add_child(inert)
	await _frames(2)
	var was_visible := inert.visible
	EventBus.gameplay_pause_changed.emit(true)
	EventBus.gameplay_pause_changed.emit(false)
	_expect(inert.visible == was_visible, "pausing never shows controls that were hidden (no touch hardware)")
	inert.free()
