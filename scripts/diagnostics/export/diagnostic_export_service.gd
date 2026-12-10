class_name DiagnosticExportService
extends Node
## Autonomous export of diagnostics to Download/FPS/ (no ADB, PC or root). Detects historic private files on first boot,
## exports new audits as they are produced, imports manually recovered files, never modifies or deletes an original,
## and never touches storage while the player is in gameplay. All I/O runs on one low-priority worker thread.

signal changed
signal job_finished(summary: Dictionary)
## One diagnostic file changed phase (registered, exporting, exported, failed). `info` is describe_entry(sha).
## Always emitted on the main thread, so UI code can react to it directly.
signal entry_updated(sha: String, info: Dictionary)

## Phases shown to the player for one diagnostic file. "exported" is only reported once the published copy has been
## read back and its SHA-256 equals the original's (see describe_entry).
const PHASE_GENERATED := "generated"      # the file exists but the service has not registered it yet
const PHASE_UNAVAILABLE := "unavailable"  # generated, and this platform/backend cannot publish it
const PHASE_PENDING := "pending"
const PHASE_EXPORTING := "exporting"
const PHASE_EXPORTED := "exported"
const PHASE_FAILED := "failed"

const MAX_AUTO_ATTEMPTS := 5
## Journal generation of the storage backend. Journals written by a build whose backend could mark a file exported
## without a verified publication (APK B) are re-verified once, against the real public tree, by `_migrate_journal`.
const BACKEND_GEN := 2
const MAX_COLLISION_RETRIES := 25

var backend: ExportBackend
var journal: ExportJournal
var build_id := ""
## Private directories scanned for exportable originals (never modified).
var scan_dirs: Array[String] = ["user://visual_audit", "user://logs"]
var game_state: Node = null  # injected in the game; null in tests (always allowed to run)

var _mutex := Mutex.new()
var _thread: Thread
var _queue: Array[Dictionary] = []
var _cancel := false
var _busy := false
var _last_summary := {}
var _exporting_sha := ""


func setup(p_backend: ExportBackend, journal_path: String, p_build_id: String) -> void:
	backend = p_backend
	build_id = p_build_id
	journal = ExportJournal.new(journal_path)
	journal.load_from_disk()
	var builds: Array = journal.data["builds"]
	if builds.is_empty() or String((builds[builds.size() - 1] as Dictionary)["build"]) != build_id:
		builds.append({"build": build_id, "at": Time.get_datetime_string_from_system()})
	var hold := String(journal.data.get("hold_build", ""))
	if hold != "" and hold != build_id:
		journal.data["hold_build"] = ""  # a different build ignores the pause and recovers everything
	journal.save()


## Game wiring: start background recovery as soon as gameplay is not running.
func start() -> void:
	if game_state != null and game_state.has_signal("phase_changed") and not game_state.phase_changed.is_connected(_on_phase_changed):
		game_state.phase_changed.connect(_on_phase_changed)
	request_scan()


func _on_phase_changed(_previous, _current) -> void:
	_pump()


func _gameplay_active() -> bool:
	return game_state != null and "current_phase" in game_state and int(game_state.current_phase) == int(game_state.Phase.PLAYING)


# --- public API (main thread) ---------------------------------------------------------------------------

func request_scan() -> void:
	_enqueue({"type": "scan", "auto": true})


func notify_new_file(path: String) -> void:
	_enqueue({"type": "scan", "auto": true, "hint": path})


## Manual "export all": rescans and also retries failed entries regardless of the automatic attempt limit.
func export_all() -> void:
	_enqueue({"type": "scan", "auto": false, "force": true})


func retry_failed() -> void:
	_enqueue({"type": "scan", "auto": false, "force": true})


func import_paths(paths: Array) -> void:
	_enqueue({"type": "import", "paths": paths.duplicate()})


func import_directory(abs_dir: String) -> void:
	_enqueue({"type": "import", "paths": _collect_files(abs_dir, true)})


func export_entry(sha: String) -> void:
	_enqueue({"type": "entry", "sha": sha})


func cancel() -> void:
	_mutex.lock()
	_queue.clear()
	_cancel = true
	_mutex.unlock()
	if backend != null:
		backend.request_cancel()  # a native copy in progress polls its own flag


func is_busy() -> bool:
	return _busy or not _queue.is_empty()


func set_hold(enabled: bool) -> void:
	_mutex.lock()
	journal.data["hold_build"] = build_id if enabled else ""
	journal.save()
	_mutex.unlock()
	changed.emit()


func is_held() -> bool:
	return String(journal.data.get("hold_build", "")) == build_id


func get_history() -> Array:
	_mutex.lock()
	var out: Array = []
	for sha in journal.entries():
		var e: Dictionary = (journal.entries()[sha] as Dictionary).duplicate()
		e["sha"] = sha
		out.append(e)
	_mutex.unlock()
	out.sort_custom(func(a, b): return String(a["kind"]) + "%06d" % int(a["number"]) < String(b["kind"]) + "%06d" % int(b["number"]))
	return out


func get_status() -> Dictionary:
	_mutex.lock()
	var s := journal.status_counts()
	s["busy"] = is_busy()
	s["held"] = is_held()
	s["build"] = build_id
	s["last_run"] = journal.data.get("last_run", {}).duplicate()
	s["builds"] = (journal.data["builds"] as Array).duplicate()
	s["backend"] = backend.backend_name()
	_mutex.unlock()
	return s


func share_entry(sha: String) -> Dictionary:
	var e := journal.entry(sha)
	if e.is_empty() or String(e["state"]) != ExportJournal.STATE_EXPORTED:
		return {"ok": false, "error": "not_exported"}
	return backend.share(DiagnosticCatalog.rel_dir(String(e["kind"])), String(e["name"]), DiagnosticCatalog.mime(String(e["kind"])))


func share_last() -> Dictionary:
	var best := {}
	for e in get_history():
		if String(e["state"]) == ExportJournal.STATE_EXPORTED and (best.is_empty() or String(e.get("exported_at", "")) >= String(best.get("exported_at", ""))):
			best = e
	return share_entry(String(best["sha"])) if not best.is_empty() else {"ok": false, "error": "nothing_exported"}


## Opens the public folder of a kind in the system file manager through the backend (Android: Intent). The result
## only says whether the request was dispatched; the UI always keeps the textual path visible as well.
func open_location(rel_dir := "FPS/visual_audit") -> Dictionary:
	if backend == null:
		return {"ok": false, "error": "unavailable"}
	return backend.open_location(rel_dir)


## Player-facing description of one journal entry. `phase` is "exported" ONLY when the journal says exported AND the
## SHA-256 read back from the published copy (dest_sha) equals the original's: no success without verification.
func describe_entry(sha: String) -> Dictionary:
	if journal == null:
		return {}
	_mutex.lock()
	var e: Dictionary = journal.entry(sha).duplicate()
	var exporting := _exporting_sha == sha
	_mutex.unlock()
	if e.is_empty():
		return {}
	var kind := String(e["kind"])
	var dir := DiagnosticCatalog.rel_dir(kind)
	var phase := PHASE_PENDING
	var error := String(e.get("error", ""))
	match String(e["state"]):
		ExportJournal.STATE_EXPORTED:
			if String(e.get("dest_sha", "")) == sha:
				phase = PHASE_EXPORTED
			else:
				phase = PHASE_FAILED
				error = "verify_mismatch"
		ExportJournal.STATE_FAILED:
			phase = PHASE_FAILED
	if exporting and phase != PHASE_EXPORTED:
		phase = PHASE_EXPORTING
	return {"sha": sha, "phase": phase, "kind": kind, "name": String(e["name"]), "dir": dir, "public_dir": "Download/" + dir,
		"public_path": "Download/%s/%s" % [dir, e["name"]], "error": error, "size": int(e.get("size", 0)),
		"private_path": String(e.get("origin", "")), "original_name": String(e.get("original_name", "")),
		"attempts": int(e.get("attempts", 0)), "backend": backend.backend_name() if backend != null else "none", "build": String(e.get("build", ""))}


## Same as describe_entry for the journal entry created from a given audit file (matched by file name, because the
## caller may hold an absolute path while the journal keeps the user:// one). A file the service has not registered
## yet is reported as "generated" (or "unavailable" when nothing can be published on this platform).
func describe_origin(path: String) -> Dictionary:
	var file := path.get_file()
	var found := ""
	if journal != null:
		_mutex.lock()
		for sha in journal.entries():
			var e: Dictionary = journal.entries()[sha]
			if String(e.get("original_name", "")) == file or String(e.get("origin", "")).get_file() == file:
				found = String(sha)
				break
		_mutex.unlock()
	if found != "":
		return describe_entry(found)
	var cls := DiagnosticCatalog.classify_source(file)
	var kind := String(cls["kind"]) if not cls.is_empty() else "va"
	var dir := DiagnosticCatalog.rel_dir(kind)
	var available := backend != null and backend.is_available()
	return {"sha": "", "phase": PHASE_GENERATED if available else PHASE_UNAVAILABLE, "kind": kind, "name": "", "dir": dir,
		"public_dir": "Download/" + dir, "public_path": "", "error": "", "size": _file_size(path) if FileAccess.file_exists(path) else 0,
		"private_path": path, "original_name": file, "attempts": 0, "backend": backend.backend_name() if backend != null else "none", "build": build_id}


## Safe from the worker thread: the phase is captured NOW (so listeners see every step in order) and the signal is
## delivered on the main thread.
func _notify_entry(sha: String) -> void:
	call_deferred("_emit_entry", sha, describe_entry(sha))


func _emit_entry(sha: String, info: Dictionary) -> void:
	entry_updated.emit(sha, info)


## Test/diagnostic helper: blocks until the queue is drained and the worker is idle.
func wait_idle() -> void:
	while true:
		_mutex.lock()
		var done := _queue.is_empty() and not _busy and _thread == null
		_mutex.unlock()
		if done:
			return
		if _thread != null and not _thread.is_alive() and _thread.is_started():
			_reap()
		await get_tree().process_frame


# --- queue / worker ---------------------------------------------------------------------------------------

func _enqueue(job: Dictionary) -> void:
	_mutex.lock()
	_queue.append(job)
	_mutex.unlock()
	_pump()


func _pump() -> void:
	if not is_inside_tree() or _gameplay_active():
		return
	_mutex.lock()
	if _thread == null and not _queue.is_empty():
		_busy = true
		_cancel = false
		_thread = Thread.new()
		_thread.start(_worker, Thread.PRIORITY_LOW)
	_mutex.unlock()


func _worker() -> void:
	while true:
		_mutex.lock()
		if _queue.is_empty() or _gameplay_active():
			_busy = false
			_mutex.unlock()
			break
		var job: Dictionary = _queue.pop_front()
		_mutex.unlock()
		var summary := _run_job(job)
		call_deferred("_emit_finished", summary)
	call_deferred("_reap")


func _emit_finished(summary: Dictionary) -> void:
	_last_summary = summary
	job_finished.emit(summary)
	changed.emit()


func _reap() -> void:
	_mutex.lock()
	var t := _thread
	var idle := not _busy
	_mutex.unlock()
	if t != null and idle:
		t.wait_to_finish()
		_mutex.lock()
		_thread = null
		var again := not _queue.is_empty()
		_mutex.unlock()
		if again:
			_pump()


## Synchronous entry used by the worker (and directly by tests that need determinism).
func run_job(job: Dictionary) -> Dictionary:
	return _run_job(job)


func _run_job(job: Dictionary) -> Dictionary:
	var summary := {"type": job["type"], "recovered": 0, "exported": 0, "duplicates": 0, "failed": 0, "adopted": 0, "imported": 0, "held": false, "error": ""}
	if backend == null or not backend.is_available():
		summary["error"] = "unavailable"
		return summary
	if job["type"] == "scan" and bool(job.get("auto", false)) and is_held():
		summary["held"] = true
		return summary
	backend.cleanup_pending()
	_migrate_journal(summary)
	_sync_counters_with_public()
	var candidates: Array = []
	match String(job["type"]):
		"scan":
			candidates = _scan_private()
		"import":
			for p in job["paths"]:
				var c := _candidate_from_path(String(p), "imported")
				if not c.is_empty():
					candidates.append(c)
		"entry":
			pass
	_register(candidates, summary)
	var force := bool(job.get("force", false)) or String(job["type"]) != "scan"
	_export_pending(summary, force, String(job.get("sha", "")))
	var index_error := _write_public_index()
	if index_error != "":
		summary["index_error"] = index_error
	_mutex.lock()
	journal.data["last_run"] = {"at": Time.get_datetime_string_from_system(), "summary": summary.duplicate()}
	journal.save()
	_mutex.unlock()
	return summary


func _scan_private() -> Array:
	var out: Array = []
	for dir in scan_dirs:
		if not DirAccess.dir_exists_absolute(dir):
			continue  # e.g. user://visual_audit before the first audit exists
		for n in DirAccess.get_files_at(dir):
			var cls := DiagnosticCatalog.classify_source(n)
			if cls.is_empty():
				continue
			# The live runtime.log keeps growing: only rotated copies/snapshots are exported automatically.
			if n == "runtime.log":
				continue
			var c := _candidate_from_path(dir.path_join(n), "private")
			if not c.is_empty():
				out.append(c)
	return out


func _collect_files(abs_dir: String, recursive: bool) -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(abs_dir):
		return out
	for n in DirAccess.get_files_at(abs_dir):
		out.append(abs_dir.path_join(n))
	if recursive:
		for d in DirAccess.get_directories_at(abs_dir):
			out.append_array(_collect_files(abs_dir.path_join(d), true))
	return out


func _candidate_from_path(path: String, source: String) -> Dictionary:
	var name := path.get_file()
	var cls := DiagnosticCatalog.classify_source(name)
	if cls.is_empty():
		return {}
	var ts := int(cls["timestamp"])
	if ts == 0:
		ts = FileAccess.get_modified_time(path) if not path.begins_with("content:") else 0
	return {"path": path, "name": name, "kind": cls["kind"], "timestamp": ts, "source": source}


## Phase A: hash every candidate, drop duplicates, assign identifiers chronologically and journal them BEFORE copying.
func _register(candidates: Array, summary: Dictionary) -> void:
	candidates.sort_custom(func(a, b): return [int(a["timestamp"]), String(a["name"])] < [int(b["timestamp"]), String(b["name"])])
	for c in candidates:
		if _cancel:
			return
		var sha := DiagnosticCatalog.sha256_file(String(c["path"]), func(): return _cancel)
		if sha == "":
			summary["failed"] += 1
			continue
		_mutex.lock()
		if journal.has_entry(sha):
			summary["duplicates"] += 1
			_mutex.unlock()
			continue
		var kind := String(c["kind"])
		var pub := _find_public_duplicate(kind, sha, _file_size(String(c["path"])))
		var entry := {"kind": kind, "original_name": c["name"], "origin": c["path"], "timestamp": c["timestamp"],
			"source": c["source"], "state": ExportJournal.STATE_PENDING, "attempts": 0, "error": "",
			"size": _file_size(String(c["path"])), "build": build_id, "adopted": false}
		var parsed := DiagnosticCatalog.parse_public_name(String(c["name"]))
		if not pub.is_empty():
			# The same bytes are already published (journal lost, or a crash between publishing and journaling).
			entry["number"] = int(pub["number"])
			entry["name"] = pub["name"]
			entry["state"] = ExportJournal.STATE_EXPORTED
			entry["adopted"] = true
			entry["dest_sha"] = sha
			entry["exported_at"] = Time.get_datetime_string_from_system()
			summary["adopted"] += 1
		elif not parsed.is_empty() and String(c["path"]).contains("/%s/" % DiagnosticCatalog.rel_dir(kind)):
			# Already a published file recovered by hand: register it, do not copy it onto itself.
			entry["number"] = int(parsed["number"])
			entry["name"] = c["name"]
			entry["state"] = ExportJournal.STATE_EXPORTED
			entry["adopted"] = true
			entry["dest_sha"] = sha
			entry["exported_at"] = Time.get_datetime_string_from_system()
			journal.raise_counter(kind, int(parsed["number"]))
			summary["adopted"] += 1
		else:
			entry["number"] = journal.next_number(kind)
			entry["name"] = DiagnosticCatalog.display_name(kind, int(entry["number"]))
		journal.entries()[sha] = entry
		if String(c["source"]) == "private":
			summary["recovered"] += 1
		else:
			summary["imported"] += 1
		journal.save()
		_mutex.unlock()
		_notify_entry(sha)


## A published file of the same kind and size whose SHA-256 equals `sha` ({} if none is visible to this installation).
func _find_public_duplicate(kind: String, sha: String, size: int) -> Dictionary:
	for f in backend.list_public(DiagnosticCatalog.rel_dir(kind)):
		var p := DiagnosticCatalog.parse_public_name(String(f["name"]))
		if p.is_empty() or int(f["size"]) != size:
			continue
		if backend.read_public_sha(DiagnosticCatalog.rel_dir(kind), String(f["name"])) == sha:
			return {"name": f["name"], "number": p["number"]}
	return {}


func _file_size(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_length() if f != null else -1


## Phase B: publish each pending (and, when forced, failed) entry. Originals are only ever read.
func _export_pending(summary: Dictionary, force: bool, only_sha: String) -> void:
	var shas: Array = []
	_mutex.lock()
	for sha in journal.entries():
		var e: Dictionary = journal.entries()[sha]
		if only_sha != "" and sha != only_sha:
			continue
		var st := String(e["state"])
		if st == ExportJournal.STATE_PENDING or (st == ExportJournal.STATE_FAILED and (force or int(e["attempts"]) < MAX_AUTO_ATTEMPTS)):
			shas.append(sha)
		elif only_sha != "" and st == ExportJournal.STATE_EXPORTED:
			shas.append(sha)  # explicit re-export request: verify that the public file is still there
	_mutex.unlock()
	shas.sort_custom(func(a, b): return _entry_key(a) < _entry_key(b))
	for sha in shas:
		if _cancel or _gameplay_active():
			return
		_mutex.lock()
		_exporting_sha = String(sha)
		_mutex.unlock()
		_notify_entry(String(sha))
		var result := _export_one(String(sha))
		_mutex.lock()
		_exporting_sha = ""
		_mutex.unlock()
		_notify_entry(String(sha))
		if result == "exported":
			summary["exported"] += 1
		elif result == "no_space":
			summary["failed"] += 1
			summary["error"] = "no_space"
			return  # every remaining copy would fail the same way
		elif result == "cancelled":
			return
		elif result != "skipped":
			summary["failed"] += 1


func _entry_key(sha: String) -> String:
	var e := journal.entry(sha)
	return "%s%06d" % [e["kind"], int(e["number"])]


func _export_one(sha: String) -> String:
	_mutex.lock()
	var e: Dictionary = journal.entry(sha).duplicate()
	_mutex.unlock()
	var kind := String(e["kind"])
	var dir := DiagnosticCatalog.rel_dir(kind)
	var source := String(e["origin"])
	if not FileAccess.file_exists(source) and not source.begins_with("content:"):
		return _mark(sha, ExportJournal.STATE_FAILED, "source_missing", e)
	for _i in MAX_COLLISION_RETRIES:
		var name := String(e["name"])
		# Crash between publishing and journaling: the file may already be there with the right content.
		if backend.read_public_sha(dir, name) == sha:
			return _mark(sha, ExportJournal.STATE_EXPORTED, "", e, sha)
		var r := backend.write_file(dir, name, source, DiagnosticCatalog.mime(kind), sha, func(): return _cancel)
		if bool(r.get("ok", false)):
			# "ok" alone is never enough: the backend must report the SHA-256 it read back, and it must be ours.
			var got := String(r.get("sha256", ""))
			if got != sha:
				return _mark(sha, ExportJournal.STATE_FAILED, "verify_failed", e)
			return _mark(sha, ExportJournal.STATE_EXPORTED, "", e, got)
		var code := String(r.get("error", "io"))
		if code == "":
			code = "io"
		if code == "collision":
			_mutex.lock()
			e["number"] = journal.next_number(kind)
			e["name"] = DiagnosticCatalog.display_name(kind, int(e["number"]))
			journal.entry(sha)["number"] = e["number"]
			journal.entry(sha)["name"] = e["name"]
			journal.save()
			_mutex.unlock()
			continue
		if code == "cancelled":
			return "cancelled"
		_mark(sha, ExportJournal.STATE_FAILED, code, e)
		return code if code == "no_space" else "failed"
	return _mark(sha, ExportJournal.STATE_FAILED, "collision_limit", e)


func _mark(sha: String, state: String, error: String, _e: Dictionary, dest_sha := "") -> String:
	_mutex.lock()
	var cur: Dictionary = journal.entry(sha)
	cur["state"] = state
	cur["error"] = error
	if state == ExportJournal.STATE_EXPORTED:
		cur["dest_sha"] = dest_sha
		cur["exported_at"] = Time.get_datetime_string_from_system()
	else:
		cur["attempts"] = int(cur["attempts"]) + 1
	journal.save()
	_mutex.unlock()
	return "exported" if state == ExportJournal.STATE_EXPORTED else (error if error != "" else "failed")


## Never reuse an identifier that already exists in the public tree (e.g. after a reinstall lost the private journal).
## Backend I/O happens outside the mutex; an empty/missing/malformed public index is simply ignored.
func _sync_counters_with_public() -> void:
	var seen: Array = []  # [kind, number]
	for kind in DiagnosticCatalog.kind_ids():
		for f in backend.list_public(DiagnosticCatalog.rel_dir(kind)):
			var p := DiagnosticCatalog.parse_public_name(String(f["name"]))
			if not p.is_empty():
				seen.append([String(kind), int(p["number"])])
	var idx = _parse_index(backend.read_public_text(DiagnosticCatalog.PUBLIC_ROOT, DiagnosticCatalog.INDEX_NAME))
	if idx is Dictionary and idx.get("entries", []) is Array:
		for item in idx["entries"]:
			if not (item is Dictionary):
				continue
			var p2 := DiagnosticCatalog.parse_public_name(str(item.get("file", "")).get_file())
			if not p2.is_empty():
				seen.append([String(p2["kind"]), int(p2["number"])])
	_mutex.lock()
	for s2 in seen:
		if (journal.data["counters"] as Dictionary).has(s2[0]):
			journal.raise_counter(s2[0], s2[1])
	_mutex.unlock()


## Parses public index text without engine error spam: "" (missing/unreadable) and malformed JSON both give null.
static func _parse_index(text: String):
	if text.strip_edges() == "":
		return null
	var json := JSON.new()
	if json.parse(text) != OK:
		return null
	return json.data


## One-time re-verification of a journal written before BACKEND_GEN. Every entry that claims "exported" is checked
## against the real public file (SHA-256 read back through the backend): if the copy is missing, still pending or
## different, the entry goes back to "pending" (same identifier, so a half-published row is replaced, never duplicated);
## failed/pending entries get their attempt counters reset so the automatic limit does not block the recovery.
## The generation is only recorded once every entry could be checked (a transient storage error retries next run).
func _migrate_journal(summary: Dictionary) -> void:
	if int(journal.data.get("backend_gen", 1)) >= BACKEND_GEN:
		return
	var shas: Array = []
	_mutex.lock()
	shas = journal.entries().keys()
	_mutex.unlock()
	var complete := true
	var demoted := 0
	for sha in shas:
		_mutex.lock()
		var e: Dictionary = journal.entry(String(sha)).duplicate()
		_mutex.unlock()
		if e.is_empty():
			continue
		var st := String(e.get("state", ""))
		if st != ExportJournal.STATE_EXPORTED:
			_mutex.lock()
			var cur: Dictionary = journal.entry(String(sha))
			cur["attempts"] = 0
			if st == ExportJournal.STATE_FAILED and String(cur.get("error", "")) not in ["source_missing"]:
				cur["error"] = ""
			_mutex.unlock()
			continue
		var r := backend.read_public_sha_ex(DiagnosticCatalog.rel_dir(String(e["kind"])), String(e["name"]))
		var code := String(r.get("error", ""))
		var good := bool(r.get("ok", false)) and String(r.get("sha256", "")) == String(sha)
		if good:
			continue
		if bool(r.get("ok", false)) or code in ["not_found", "pending"]:
			_mutex.lock()
			var c2: Dictionary = journal.entry(String(sha))
			c2["state"] = ExportJournal.STATE_PENDING
			c2["error"] = ""
			c2["attempts"] = 0
			c2.erase("dest_sha")
			c2.erase("exported_at")
			_mutex.unlock()
			demoted += 1
			_notify_entry(String(sha))
		else:
			complete = false  # storage error: not a verdict, try again on the next run
	if complete:
		journal.data["backend_gen"] = BACKEND_GEN
	summary["reverified_demoted"] = demoted
	_mutex.lock()
	journal.save()
	_mutex.unlock()


func _write_public_index() -> String:
	_mutex.lock()
	var items: Array = []
	for sha in journal.entries():
		var e: Dictionary = journal.entries()[sha]
		if String(e["state"]) != ExportJournal.STATE_EXPORTED or String(e.get("dest_sha", "")) != String(sha):
			continue  # the index only lists files whose publication was verified
		items.append({"id": String(e["name"]).get_basename(), "kind": e["kind"], "file": "%s/%s" % [DiagnosticCatalog.KINDS[e["kind"]]["dir"], e["name"]],
			"sha256": sha, "size": e["size"], "original_name": e["original_name"], "timestamp": e["timestamp"],
			"source": e["source"], "exported_at": e.get("exported_at", "")})
	_mutex.unlock()
	items.sort_custom(func(a, b): return String(a["id"]) < String(b["id"]))
	var r := backend.write_text(DiagnosticCatalog.PUBLIC_ROOT, DiagnosticCatalog.INDEX_NAME,
		JSON.stringify({"schema": 1, "generated": Time.get_datetime_string_from_system(), "build": build_id, "entries": items}, "\t"), "application/json")
	return "" if bool(r.get("ok", false)) else String(r.get("error", "io"))
