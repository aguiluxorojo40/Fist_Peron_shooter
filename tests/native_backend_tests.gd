extends Node
## Regression tests for the native Android exporter bridge (AndroidMediaStoreBackend over the "FpsExport" plugin) and
## for the service fixes that came with it: every one of the original P0 review findings has a test here.
## The Java side has its own tests (android_plugin/: JVM unit tests for the algorithm, instrumented tests against the
## real MediaStore); here the plugin is replaced by a GDScript fake that speaks the same JSON-string protocol.

const ROOT := "user://ci_native"


## Same method names and JSON replies as FpsExportPlugin.java, backed by an in-memory "MediaStore".
class FakePlugin extends RefCounted:
	var calls: Array = []
	var files := {}  # "dir/name" -> {sha, size, pending}
	var overrides := {}  # method -> raw reply (String, null or anything) returned instead of the real behaviour
	var supported := true
	var cancel_requested := 0
	var text_files := {}

	func _reply(method: String, d: Dictionary):
		if overrides.has(method):
			return overrides[method]
		return JSON.stringify(d)

	func version():
		calls.append(["version"])
		return _reply("version", {"ok": true, "version": "2.0.0", "api": 34 if supported else 28, "supported": supported})

	func resetCancel() -> void:
		calls.append(["resetCancel"])

	func requestCancel() -> void:
		cancel_requested += 1

	func publishFile(source: String, dir: String, name: String, mime: String, expected: String):
		calls.append(["publishFile", source, dir, name, mime, expected])
		var sha := DiagnosticCatalog.sha256_file(source)
		return _reply("publishFile", {"ok": true, "sha256": sha, "size": 1, "name": name})

	func listPublic(dir: String):
		calls.append(["listPublic", dir])
		var out: Array = []
		for k in files:
			if String(k).get_base_dir() == dir:
				out.append({"name": String(k).get_file(), "size": files[k]["size"], "pending": files[k]["pending"]})
		return _reply("listPublic", {"ok": true, "files": out})

	func readPublicSha(dir: String, name: String):
		calls.append(["readPublicSha", dir, name])
		var k := dir + "/" + name
		if not files.has(k):
			return _reply("readPublicSha", {"ok": false, "error": "not_found", "detail": name})
		if files[k]["pending"]:
			return _reply("readPublicSha", {"ok": false, "error": "pending", "detail": name})
		return _reply("readPublicSha", {"ok": true, "sha256": files[k]["sha"], "size": files[k]["size"]})

	func readPublicText(dir: String, name: String):
		calls.append(["readPublicText", dir, name])
		var k := dir + "/" + name
		if not text_files.has(k):
			return _reply("readPublicText", {"ok": false, "error": "not_found"})
		return _reply("readPublicText", {"ok": true, "text": text_files[k]})

	func writeText(dir: String, name: String, text: String):
		calls.append(["writeText", dir, name])
		text_files[dir + "/" + name] = text
		return _reply("writeText", {"ok": true, "sha256": "x", "size": text.length()})

	func cleanupPending(prefix: String):
		calls.append(["cleanupPending", prefix])
		var removed := 0
		for k in files.keys():
			if files[k]["pending"] and String(k).begins_with(prefix):
				files.erase(k)
				removed += 1
		return _reply("cleanupPending", {"ok": true, "removed": removed, "failed": 0})

	func share(dir: String, name: String):
		calls.append(["share", dir, name])
		return _reply("share", {"ok": true, "via": "share"})

	func openLocation(dir: String):
		calls.append(["openLocation", dir])
		return _reply("openLocation", {"ok": true, "via": "folder"})

	func selftest():
		calls.append(["selftest"])
		return _reply("selftest", {"ok": true, "steps": {"publish": {"ok": true, "detail": ""}, "read_sha": {"ok": true, "detail": ""},
			"list": {"ok": true, "detail": ""}, "delete": {"ok": true, "detail": ""}, "gone": {"ok": true, "detail": ""}}})


## Filesystem backend with scriptable misbehaviour, to drive the service through the failure paths.
class ScriptedBackend extends FilesystemExportBackend:
	var write_reply = null  # Dictionary to return from write_file instead of the real write
	var text_override = null  # String returned by read_public_text
	var sha_ex_override = null  # Dictionary returned by read_public_sha_ex
	var text_write_result := {}  # Dictionary returned by write_text when non-empty (nothing is written)
	var cancel_calls := 0

	func write_file(dir: String, name: String, source_path: String, mime: String, expected_sha: String, cancel: Callable) -> Dictionary:
		if write_reply != null:
			return write_reply
		return super.write_file(dir, name, source_path, mime, expected_sha, cancel)

	func read_public_text(dir: String, name: String) -> String:
		if text_override != null:
			return String(text_override)
		return super.read_public_text(dir, name)

	func read_public_sha_ex(dir: String, name: String) -> Dictionary:
		if sha_ex_override != null:
			return sha_ex_override
		return super.read_public_sha_ex(dir, name)

	func write_text(dir: String, name: String, text: String, mime: String) -> Dictionary:
		if not text_write_result.is_empty():
			return text_write_result
		return super.write_text(dir, name, text, mime)

	func request_cancel() -> void:
		cancel_calls += 1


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


func _service(c: Dictionary, backend: FilesystemExportBackend, build := "b1") -> DiagnosticExportService:
	var svc := DiagnosticExportService.new()
	add_child(svc)
	svc.scan_dirs = [String(c["va"]), String(c["logs"])]
	svc.setup(backend, String(c["journal"]), build)
	return svc


func _write(path: String, content: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(content)
	f.close()


func _va(c: Dictionary, stamp: String, content: String) -> String:
	var p := String(c["va"]).path_join("visual_audit_%s.zip" % stamp)
	_write(p, content)
	return p


func _public(c: Dictionary, rel: String) -> String:
	return String(c["public"]).path_join(rel)


func _read(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func run() -> void:
	_t_source_guards()
	_t_parse_reply()
	_t_availability()
	_t_write_file()
	_t_reads_and_lists()
	_t_cleanup_cancel_share()
	_t_selftest_shape()
	_t_service_dictionary_access()
	_t_service_index_parsing()
	_t_service_missing_dirs()
	_t_service_index_integrity()
	_t_service_cancel_forwarding()
	await _t_migration_after_apk_b()
	_wipe(ProjectSettings.globalize_path(ROOT))


# --- the original review findings, as source-level guards ------------------------------------------------------------

func _t_source_guards() -> void:
	var backend_src := FileAccess.get_file_as_string("res://scripts/diagnostics/export/android_mediastore_backend.gd")
	_expect(backend_src != "", "backend source readable")
	for banned in ["/proc/self/fd", "JavaClassWrapper", "_resolver", ".query(", ".delete(", "ParcelFileDescriptor", "ContentValues"]:
		_expect(not backend_src.contains(banned), "android backend no longer contains %s" % banned)
	_expect(backend_src.contains("callv(") and backend_src.contains("FpsExport"), "android backend goes through the native plugin")
	var svc_src := FileAccess.get_file_as_string("res://scripts/diagnostics/export/diagnostic_export_service.gd")
	_expect(not svc_src.contains("JSON.parse_string(backend."), "the service never feeds backend text straight into JSON.parse_string")
	var unsafe := RegEx.create_from_string('(^|[^A-Za-z0-9_])r\\["(ok|error|sha256)"\\]')
	_expect(unsafe.search(svc_src) == null, "the service reads backend results with .get()")
	var panel_src := FileAccess.get_file_as_string("res://scripts/ui/diagnostics_panel.gd")
	_expect(not panel_src.contains('r[k]["ok"]') and not panel_src.contains('r[k]["detail"]'), "the panel reads selftest steps defensively")


# --- bridge ------------------------------------------------------------------------------------------------------------

func _t_parse_reply() -> void:
	for bad in [null, "", "   ", 42, "not json", "[1, 2]", "\"str\"", "{"]:
		var r := AndroidMediaStoreBackend.parse_reply(bad, "t")
		_expect(not bool(r["ok"]) and String(r["error"]) in [AndroidMediaStoreBackend.CODE_BRIDGE_EMPTY, AndroidMediaStoreBackend.CODE_BRIDGE_MALFORMED], "bridge rejects %s" % [str(bad)])
	var ok := AndroidMediaStoreBackend.parse_reply('{"ok":true}')
	_expect(bool(ok["ok"]) and ok.has("error") and String(ok["error"]) == "", "ok reply gets an empty error key")
	var no_ok := AndroidMediaStoreBackend.parse_reply('{"error":"x"}')
	_expect(not bool(no_ok["ok"]) and String(no_ok["error"]) == "x", "a reply without ok is a failure")


func _t_availability() -> void:
	var none := AndroidMediaStoreBackend.new(null)
	_expect(not none.is_available() and none.last_error() == AndroidMediaStoreBackend.CODE_NO_PLUGIN, "no plugin -> unavailable with a clear reason")
	_expect(not bool(none.write_file("FPS/x", "a", "", "x", "", Callable())["ok"]), "writes fail cleanly without a plugin")
	var old := FakePlugin.new()
	old.supported = false
	var b_old := AndroidMediaStoreBackend.new(old)
	_expect(not b_old.is_available() and b_old.last_error() == "unsupported_api", "Android < 10 is unavailable, not half-working")
	var good := AndroidMediaStoreBackend.new(FakePlugin.new())
	_expect(good.is_available() and good.backend_name() == "android-plugin", "supported plugin is available")
	var broken := FakePlugin.new()
	broken.overrides["version"] = ""
	_expect(not AndroidMediaStoreBackend.new(broken).is_available(), "an empty version reply means unavailable")


func _t_write_file() -> void:
	var c := _fresh_case()
	var p := _va(c, "2026-12-09_01-00-00", "payload")
	var sha := DiagnosticCatalog.sha256_file(p)
	var fake := FakePlugin.new()
	var be := AndroidMediaStoreBackend.new(fake)
	var r := be.write_file("FPS/visual_audit", "VA001.zip", p, "application/zip", sha, Callable())
	_expect(bool(r["ok"]) and r["sha256"] == sha and r["name"] == "VA001.zip", "plugin success is mapped")
	var pub: Array = fake.calls.filter(func(x): return x[0] == "publishFile")
	_expect(pub.size() == 1 and String(pub[0][1]) == p and String(pub[0][2]) == "FPS/visual_audit" and String(pub[0][5]) == sha, "plugin receives (source, dir, name, mime, sha)")
	var rs := AndroidMediaStoreBackend.native_source("user://x/y.zip")
	_expect(not rs.begins_with("user://") and rs.ends_with("x/y.zip"), "user:// sources are globalized for the native side")
	_expect(AndroidMediaStoreBackend.native_source("content://a/b") == "content://a/b", "content:// sources pass through")
	# A reply that says ok with someone else's hash must never become a success.
	fake.overrides["publishFile"] = JSON.stringify({"ok": true, "sha256": "00".repeat(32), "size": 1})
	r = be.write_file("FPS/visual_audit", "VA001.zip", p, "application/zip", sha, Callable())
	_expect(not bool(r["ok"]) and r["error"] == "verify_failed", "a mismatching sha256 from the plugin is verify_failed")
	fake.overrides["publishFile"] = JSON.stringify({"ok": true, "size": 1})
	r = be.write_file("FPS/visual_audit", "VA001.zip", p, "application/zip", sha, Callable())
	_expect(not bool(r["ok"]) and r["error"] == "verify_failed", "ok without any sha256 is not a success")
	for code in ["no_space", "collision", "cancelled", "permission", "stale_pending_stuck", "publish_failed"]:
		fake.overrides["publishFile"] = JSON.stringify({"ok": false, "error": code, "detail": "d"})
		r = be.write_file("FPS/visual_audit", "VA001.zip", p, "application/zip", sha, Callable())
		_expect(not bool(r["ok"]) and r["error"] == code, "error code %s is preserved" % code)
	for raw in ["", null, "garbage"]:
		fake.overrides["publishFile"] = raw
		r = be.write_file("FPS/visual_audit", "VA001.zip", p, "application/zip", sha, Callable())
		_expect(not bool(r["ok"]) and String(r["error"]) != "", "bridge failure %s is an explicit error" % str(raw))
	fake.overrides.erase("publishFile")
	fake.calls.clear()
	r = be.write_file("FPS/visual_audit", "VA001.zip", p, "application/zip", sha, func(): return true)
	_expect(not bool(r["ok"]) and r["error"] == "cancelled" and fake.calls.filter(func(x): return x[0] == "publishFile").is_empty(), "a cancel requested before the call never reaches the plugin")
	fake.calls.clear()
	be.write_file("FPS/visual_audit", "VA001.zip", p, "application/zip", sha, func(): return false)
	_expect(fake.calls.any(func(x): return x[0] == "resetCancel"), "the native cancel flag is reset before each copy")
	var tr := be.write_text("FPS", "index.json", "{}", "application/json")
	_expect(bool(tr["ok"]) and fake.text_files.has("FPS/index.json"), "write_text goes to the plugin")
	fake.overrides["writeText"] = JSON.stringify({"ok": false, "error": "write_failed"})
	_expect(not bool(be.write_text("FPS", "index.json", "{}", "application/json")["ok"]), "write_text failure is reported")


func _t_reads_and_lists() -> void:
	var fake := FakePlugin.new()
	var be := AndroidMediaStoreBackend.new(fake)
	fake.files["FPS/visual_audit/VA001.zip"] = {"sha": "ab".repeat(32), "size": 10, "pending": false}
	fake.files["FPS/visual_audit/VA002.zip"] = {"sha": "", "size": 0, "pending": true}
	var l := be.list_public("FPS/visual_audit")
	_expect(l.size() == 1 and l[0]["name"] == "VA001.zip" and l[0]["size"] == 10, "list_public hides pending rows")
	_expect(be.read_public_sha("FPS/visual_audit", "VA001.zip") == "ab".repeat(32), "read_public_sha returns the hash of a published row")
	_expect(be.read_public_sha("FPS/visual_audit", "VA002.zip") == "", "a pending row has no hash")
	_expect(String(be.read_public_sha_ex("FPS/visual_audit", "VA002.zip")["error"]) == "pending", "ex distinguishes pending")
	_expect(String(be.read_public_sha_ex("FPS/visual_audit", "VA009.zip")["error"]) == "not_found", "ex distinguishes not_found")
	_expect(bool(be.read_public_sha_ex("FPS/visual_audit", "VA001.zip")["ok"]), "ex ok for a published row")
	fake.overrides["readPublicSha"] = ""
	_expect(String(be.read_public_sha_ex("FPS/visual_audit", "VA001.zip")["error"]) == AndroidMediaStoreBackend.CODE_BRIDGE_EMPTY, "ex surfaces bridge errors")
	fake.overrides["readPublicSha"] = JSON.stringify({"ok": true})
	_expect(not bool(be.read_public_sha_ex("FPS/visual_audit", "VA001.zip")["ok"]), "ok without a hash is not ok")
	fake.overrides.erase("readPublicSha")
	fake.overrides["listPublic"] = "oops"
	_expect(be.list_public("FPS/visual_audit").is_empty(), "list_public survives a malformed reply")
	fake.text_files["FPS/index.json"] = '{"a":1}'
	_expect(be.read_public_text("FPS", "index.json") == '{"a":1}' and be.read_public_text("FPS", "missing.json") == "", "read_public_text: text or empty")


func _t_cleanup_cancel_share() -> void:
	var fake := FakePlugin.new()
	var be := AndroidMediaStoreBackend.new(fake)
	fake.files["FPS/visual_audit/VA001.zip"] = {"sha": "", "size": 0, "pending": true}
	fake.files["FPS/crashes/ERR001.txt"] = {"sha": "", "size": 0, "pending": true}
	fake.files["FPS/visual_audit/VA002.zip"] = {"sha": "ab", "size": 4, "pending": false}
	_expect(be.cleanup_pending() == 2 and fake.files.size() == 1, "cleanup_pending removes only pending rows, natively")
	fake.overrides["cleanupPending"] = ""
	_expect(be.cleanup_pending() == 0, "cleanup survives a bridge failure")
	be.request_cancel()
	_expect(fake.cancel_requested == 1, "request_cancel reaches the plugin")
	_expect(bool(be.share("FPS/visual_audit", "VA002.zip", "application/zip")["ok"]), "share goes through the plugin")
	_expect(bool(be.open_location("FPS/visual_audit")["ok"]), "open_location goes through the plugin")
	fake.overrides["openLocation"] = JSON.stringify({"ok": false, "error": "no_handler"})
	_expect(String(be.open_location("FPS/visual_audit")["error"]) == "no_handler", "open_location reports a missing handler")
	_expect(not bool(AndroidMediaStoreBackend.new(null).share("a", "b", "c")["ok"]), "share without plugin fails explicitly")


func _t_selftest_shape() -> void:
	var fake := FakePlugin.new()
	var be := AndroidMediaStoreBackend.new(fake)
	var r := be.selftest()
	var all_ok := true
	for k in r:
		all_ok = all_ok and r[k] is Dictionary and r[k].has("ok") and r[k].has("detail") and bool(r[k]["ok"])
	_expect(all_ok and r.has("native_publish") and r.has("native_gone") and r.has("plugin_version") and r.has("native_selftest"), "selftest reports each native step as {ok, detail}")
	fake.overrides["selftest"] = JSON.stringify({"ok": false, "error": "x", "steps": {"publish": {"ok": false, "detail": "publish_failed"}}})
	r = be.selftest()
	_expect(not bool(r["native_publish"]["ok"]) and not bool(r["native_selftest"]["ok"]), "a failing native step is a failing line")
	fake.overrides["selftest"] = ""
	r = be.selftest()
	_expect(not bool(r["native_selftest"]["ok"]), "an empty selftest reply fails")
	var none := AndroidMediaStoreBackend.new(null).selftest()
	_expect(not bool(none["plugin_present"]["ok"]) and none.size() == 1, "no plugin: one clear failing line")
	var old := FakePlugin.new()
	old.supported = false
	var o := AndroidMediaStoreBackend.new(old).selftest()
	_expect(not bool(o["api_supported"]["ok"]) and not o.has("native_selftest"), "unsupported API stops before touching storage")


# --- service ---------------------------------------------------------------------------------------------------------

func _t_service_dictionary_access() -> void:
	var c := _fresh_case()
	var p := _va(c, "2026-12-09_01-00-00", "needs a verified copy")
	var sha := DiagnosticCatalog.sha256_file(p)
	var be := ScriptedBackend.new(String(c["public"]))
	var svc := _service(c, be)
	for reply in [{}, {"ok": true}, {"ok": true, "sha256": "00".repeat(32)}, {"error": "x"}, {"ok": false}]:
		be.write_reply = reply
		var s := svc.run_job({"type": "scan", "auto": false, "force": true})
		var e: Dictionary = svc.journal.entry(sha)
		_expect(s["exported"] == 0 and String(e["state"]) == "failed", "incomplete backend reply %s never counts as exported" % [str(reply)])
		_expect(svc.describe_entry(sha)["phase"] == "failed", "and the UI shows it failed (%s)" % [str(reply)])
	_expect(String(svc.journal.entry(sha)["error"]) != "", "the failure carries an error code")
	be.write_reply = null
	var s2 := svc.run_job({"type": "scan", "auto": false, "force": true})
	_expect(s2["exported"] == 1 and svc.describe_entry(sha)["phase"] == "exported", "a real publication afterwards succeeds")
	svc.queue_free()


func _t_service_index_parsing() -> void:
	for text in ["", "   ", "{", "[1,2]", "null", '{"entries": 5}', '{"entries": [1, "x", null]}', '{"entries": [{"file": 7}]}']:
		var c := _fresh_case()
		var be := ScriptedBackend.new(String(c["public"]))
		be.text_override = text
		var svc := _service(c, be)
		_va(c, "2026-12-09_01-00-00", "audit for index %s" % text)
		var s := svc.run_job({"type": "scan", "auto": true})
		_expect(s["exported"] == 1 and svc.journal.entry(svc.journal.entries().keys()[0])["name"] == "VA001.zip", "public index %s is ignored safely" % [text.left(20)])
		svc.queue_free()
	var c2 := _fresh_case()
	var be2 := ScriptedBackend.new(String(c2["public"]))
	be2.text_override = JSON.stringify({"entries": [{"file": "visual_audit/VA007.zip"}, {"file": "visual_audit/VA003.zip"}]})
	var svc2 := _service(c2, be2)
	_va(c2, "2026-12-09_01-00-00", "numbering continues after the public index")
	svc2.run_job({"type": "scan", "auto": true})
	_expect(svc2.journal.entry(svc2.journal.entries().keys()[0])["name"] == "VA008.zip", "a valid public index still raises the counters")
	svc2.queue_free()


func _t_service_missing_dirs() -> void:
	var c := _fresh_case()
	var be := FilesystemExportBackend.new(String(c["public"]))
	var svc := _service(c, be)
	svc.scan_dirs = [String(c["base"]).path_join("does/not/exist"), String(c["base"]).path_join("private/never_created")]
	_expect(svc._scan_private().is_empty(), "scanning directories that do not exist yields nothing")
	_expect(svc._collect_files(String(c["base"]).path_join("nope"), true).is_empty(), "collecting from a missing directory yields nothing")
	var s := svc.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 0 and s["error"] == "", "a scan with only missing directories is a clean no-op")
	svc.queue_free()


func _t_service_index_integrity() -> void:
	var c := _fresh_case()
	var be := ScriptedBackend.new(String(c["public"]))
	var svc := _service(c, be)
	_va(c, "2026-12-09_01-00-00", "index candidate")
	svc.run_job({"type": "scan", "auto": true})
	var idx = JSON.parse_string(_read(_public(c, "FPS/index.json")))
	_expect(idx is Dictionary and idx["entries"].size() == 1, "index lists the verified export")
	# An export whose published copy was never confirmed must not appear in the public index.
	var sha: String = svc.journal.entries().keys()[0]
	svc.journal.entry(sha)["dest_sha"] = "00".repeat(32)
	svc._write_public_index()
	idx = JSON.parse_string(_read(_public(c, "FPS/index.json")))
	_expect(idx["entries"].is_empty(), "unverified entries are not advertised in the public index")
	# A failing index write is reported, and a previous index is not removed.
	svc.journal.entry(sha)["dest_sha"] = sha
	svc._write_public_index()
	var before := _read(_public(c, "FPS/index.json"))
	be.text_write_result = {"ok": false, "error": "write_failed"}
	_expect(svc._write_public_index() == "write_failed", "index write errors are returned, not swallowed")
	_expect(_read(_public(c, "FPS/index.json")) == before and before != "", "a failed index write leaves the previous index in place")
	be.text_write_result = {}
	svc.queue_free()
	var c2 := _fresh_case()
	var be2 := ScriptedBackend.new(String(c2["public"]))
	be2.text_write_result = {"ok": false, "error": "no_space"}
	var svc2 := _service(c2, be2)
	_va(c2, "2026-12-09_01-00-00", "index failure is surfaced")
	var s := svc2.run_job({"type": "scan", "auto": true})
	_expect(s["exported"] == 1 and s.get("index_error", "") == "no_space", "the job summary carries the index error")
	svc2.queue_free()


func _t_service_cancel_forwarding() -> void:
	var c := _fresh_case()
	var be := ScriptedBackend.new(String(c["public"]))
	var svc := _service(c, be)
	svc.cancel()
	_expect(be.cancel_calls == 1, "service.cancel() asks the backend to stop a native copy in progress")
	svc.queue_free()


func _t_migration_after_apk_b() -> void:
	# APK B era: the journal says "exported" but the public file is missing / still pending / different.
	var c := _fresh_case()
	var p1 := _va(c, "2026-12-09_01-00-00", "audit one")
	var p2 := _va(c, "2026-12-09_02-00-00", "audit two")
	var p3 := _va(c, "2026-12-09_03-00-00", "audit three")
	var be := FilesystemExportBackend.new(String(c["public"]))
	var svc := _service(c, be)
	svc.run_job({"type": "scan", "auto": true})
	var sha1 := DiagnosticCatalog.sha256_file(p1)
	var sha2 := DiagnosticCatalog.sha256_file(p2)
	var sha3 := DiagnosticCatalog.sha256_file(p3)
	_expect(int(svc.journal.data["backend_gen"]) == DiagnosticExportService.BACKEND_GEN, "a fresh journal is stamped with the current backend generation")
	# Simulate the journal written by B: no generation, VA001 never really published, VA003 corrupt, VA002 fine.
	DirAccess.remove_absolute(_public(c, "FPS/visual_audit/VA001.zip"))
	_write(_public(c, "FPS/visual_audit/VA003.zip"), "something else entirely")
	svc.journal.data.erase("backend_gen")
	svc.journal.entry(sha1)["attempts"] = 9
	svc.journal.save()
	svc.queue_free()
	var svc2 := _service(c, FilesystemExportBackend.new(String(c["public"])))
	# Corrupt VA003 is a collision on re-export, so it gets the next number; nothing is overwritten.
	var s := svc2.run_job({"type": "scan", "auto": true})
	_expect(int(s["reverified_demoted"]) == 2, "entries whose public copy is missing or different are demoted (%s)" % [str(s)])
	_expect(FileAccess.file_exists(_public(c, "FPS/visual_audit/VA001.zip")) and DiagnosticCatalog.sha256_file(_public(c, "FPS/visual_audit/VA001.zip")) == sha1, "the missing copy is re-exported from the private original under the same name")
	_expect(DiagnosticCatalog.sha256_file(_public(c, "FPS/visual_audit/VA002.zip")) == sha2, "a verified entry is left alone")
	_expect(_read(_public(c, "FPS/visual_audit/VA003.zip")) == "something else entirely", "a foreign file with the same name is never overwritten")
	_expect(svc2.describe_entry(sha3)["phase"] == "exported" and String(svc2.journal.entry(sha3)["name"]) != "VA003.zip", "the entry whose slot was taken is published under a new number")
	_expect(svc2.describe_entry(sha1)["phase"] == "exported" and int(svc2.journal.entry(sha1)["attempts"]) == 0, "attempt counters were reset by the migration")
	_expect(int(svc2.journal.data["backend_gen"]) == DiagnosticExportService.BACKEND_GEN, "the generation is recorded once everything could be checked")
	for pp in [p1, p2, p3]:
		_expect(FileAccess.file_exists(pp), "original %s untouched" % pp.get_file())
	var s2 := svc2.run_job({"type": "scan", "auto": true})
	_expect(not s2.has("reverified_demoted") or int(s2["reverified_demoted"]) == 0, "the migration does not run twice")
	svc2.queue_free()
	# A storage error is not a verdict: nothing is demoted and the migration is retried on the next run.
	var c2 := _fresh_case()
	var p4 := _va(c2, "2026-12-09_01-00-00", "storage error case")
	var sb := ScriptedBackend.new(String(c2["public"]))
	var svc3 := _service(c2, sb)
	svc3.run_job({"type": "scan", "auto": true})
	var sha4 := DiagnosticCatalog.sha256_file(p4)
	svc3.journal.data.erase("backend_gen")
	sb.sha_ex_override = {"ok": false, "sha256": "", "error": "io"}
	var s3 := svc3.run_job({"type": "scan", "auto": true})
	_expect(String(svc3.journal.entry(sha4)["state"]) == "exported" and int(s3["reverified_demoted"]) == 0, "an I/O error during verification demotes nothing")
	_expect(not svc3.journal.data.has("backend_gen"), "and the migration stays pending")
	sb.sha_ex_override = {"ok": false, "sha256": "", "error": "pending"}
	var s4 := svc3.run_job({"type": "scan", "auto": true})
	_expect(int(s4["reverified_demoted"]) == 1 and svc3.describe_entry(sha4)["phase"] == "exported", "a row still pending is demoted and republished")
	svc3.queue_free()
	# Failed entries that hit the automatic attempt limit become retryable again.
	var c3 := _fresh_case()
	var p5 := _va(c3, "2026-12-09_01-00-00", "stuck failure")
	var be3 := ScriptedBackend.new(String(c3["public"]))
	be3.write_reply = {"ok": false, "error": "io"}
	var svc4 := _service(c3, be3)
	for _i in DiagnosticExportService.MAX_AUTO_ATTEMPTS + 1:
		svc4.run_job({"type": "scan", "auto": true})
	var sha5 := DiagnosticCatalog.sha256_file(p5)
	_expect(int(svc4.journal.entry(sha5)["attempts"]) >= DiagnosticExportService.MAX_AUTO_ATTEMPTS, "automatic retries stop at the limit")
	be3.write_reply = null
	svc4.journal.data.erase("backend_gen")
	var s5 := svc4.run_job({"type": "scan", "auto": true})
	_expect(s5["exported"] == 1 and svc4.describe_entry(sha5)["phase"] == "exported", "after the backend change the stuck failure is retried automatically")
	svc4.queue_free()
