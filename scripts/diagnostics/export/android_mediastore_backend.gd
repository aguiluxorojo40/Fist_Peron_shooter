class_name AndroidMediaStoreBackend
extends ExportBackend
## Publishes to Download/FPS/ through MediaStore.Downloads (scoped storage, no storage permissions) using
## JavaClassWrapper. Rows are inserted with IS_PENDING=1, filled, verified by SHA-256 read-back and only then
## published with IS_PENDING=0. Nothing here has been validated on a device yet: `selftest()` exists to prove each
## capability on the real phone, and docs/diagnostic-export.md lists the fallback (native Gradle plugin) if it fails.
##
## Java byte[] arguments are passed BY VALUE by JavaClassWrapper, so reading through InputStream.read(byte[]) cannot
## work. Reads/writes therefore go through a ParcelFileDescriptor's fd exposed as /proc/self/fd/<n>.

const DOWNLOADS_URI := "content://media/external_primary/downloads"
const CHUNK := 262144

var _activity = null
var _resolver = null
var _uri_cls = null
var _values_cls = null
var _last_error := ""
var _wrap_cache := {}


func backend_name() -> String:
	return "android-mediastore"


func is_available() -> bool:
	if not OS.has_feature("android"):
		return false
	if _resolver != null:
		return true
	var rt = Engine.get_singleton("AndroidRuntime") if Engine.has_singleton("AndroidRuntime") else null
	if rt == null:
		_last_error = "AndroidRuntime singleton missing"
		return false
	_activity = rt.getActivity()
	_uri_cls = JavaClassWrapper.wrap("android.net.Uri")
	_values_cls = JavaClassWrapper.wrap("android.content.ContentValues")
	if _activity == null or _uri_cls == null or _values_cls == null:
		_last_error = "JavaClassWrapper could not wrap Android classes"
		return false
	_resolver = _activity.getContentResolver()
	return _resolver != null


func last_error() -> String:
	return _last_error


func _new_values():
	# The constructor exposure differs between Godot builds: probe instead of assuming.
	for ctor in ["new", "ContentValues"]:
		if _values_cls.has_java_method(ctor):
			return _values_cls.call(ctor)
	_last_error = "ContentValues constructor not callable"
	return null


func _collection():
	return _uri_cls.parse(DOWNLOADS_URI)


func _values(map: Dictionary):
	var v = _new_values()
	if v == null:
		return null
	for k in map:
		v.put(String(k), String(map[k]))  # strings only: avoids Integer/Long/Short overload ambiguity
	return v


func list_public(dir: String) -> Array:
	var out: Array = []
	if not is_available():
		return out
	var cursor = _resolver.query(_collection(), PackedStringArray(["_display_name", "_size"]),
		"relative_path = ? AND is_pending = 0", PackedStringArray([_rel(dir)]), null)
	if cursor == null:
		return out
	while cursor.moveToNext():
		out.append({"name": cursor.getString(0), "size": cursor.getLong(1)})
	cursor.close()
	return out


func _rel(dir: String) -> String:
	return "Download/%s/" % dir


func _find_uri(dir: String, name: String, pending_ok := false):
	var cursor = _resolver.query(_collection(), PackedStringArray(["_id"]),
		"relative_path = ? AND _display_name = ?" + ("" if pending_ok else " AND is_pending = 0"),
		PackedStringArray([_rel(dir), name]), null)
	if cursor == null:
		return null
	var uri = null
	if cursor.moveToFirst():
		uri = _uri_cls.parse("%s/%d" % [DOWNLOADS_URI, cursor.getLong(0)])
	cursor.close()
	return uri


func _open_fd_path(uri, mode: String):
	var pfd = _resolver.openFileDescriptor(uri, mode)
	if pfd == null:
		return null
	return {"pfd": pfd, "path": "/proc/self/fd/%d" % int(pfd.getFd())}


func write_file(dir: String, name: String, source_path: String, mime: String, expected_sha: String, cancel: Callable) -> Dictionary:
	if not is_available():
		return {"ok": false, "error": "unavailable"}
	if _find_uri(dir, name, true) != null:
		return {"ok": false, "error": "collision", "name": name}
	var src := FileAccess.open(source_path, FileAccess.READ)
	if src == null:
		return {"ok": false, "error": "io"}
	var total := src.get_length()
	var uri = _resolver.insert(_collection(), _values({"_display_name": name, "mime_type": mime, "relative_path": _rel(dir), "is_pending": "1"}))
	if uri == null:
		return {"ok": false, "error": "io", "detail": "insert returned null"}
	# MediaStore silently renames to "VA001 (1).zip" when a file the app cannot see already uses the name.
	var shown := _display_name_of(uri)
	if shown != "" and shown != name:
		_resolver.delete(uri, null, null)
		return {"ok": false, "error": "collision", "name": shown}
	var fd = _open_fd_path(uri, "w")
	if fd == null:
		_resolver.delete(uri, null, null)
		return {"ok": false, "error": "io", "detail": "openFileDescriptor(w) null"}
	var dst := FileAccess.open(fd["path"], FileAccess.WRITE)
	if dst == null:
		fd["pfd"].close()
		_resolver.delete(uri, null, null)
		return {"ok": false, "error": "io", "detail": "fd path not writable: %d" % FileAccess.get_open_error()}
	var written := 0
	while written < total:
		if cancel.is_valid() and bool(cancel.call()):
			dst.close()
			fd["pfd"].close()
			_resolver.delete(uri, null, null)
			return {"ok": false, "error": "cancelled"}
		var chunk := src.get_buffer(CHUNK)
		if chunk.is_empty():
			break
		dst.store_buffer(chunk)
		if dst.get_error() != OK:
			var no_space := dst.get_error() == ERR_FILE_CANT_WRITE
			dst.close()
			fd["pfd"].close()
			_resolver.delete(uri, null, null)
			return {"ok": false, "error": "no_space" if no_space else "io"}
		written += chunk.size()
	dst.flush()
	dst.close()
	fd["pfd"].close()
	var got := _sha_of_uri(uri)
	if got != expected_sha or written != total:
		_resolver.delete(uri, null, null)
		return {"ok": false, "error": "verify_failed", "sha256": got}
	_resolver.update(uri, _values({"is_pending": "0"}), null, null)
	return {"ok": true, "error": "", "sha256": got, "size": total, "name": name}


func _display_name_of(uri) -> String:
	var cursor = _resolver.query(uri, PackedStringArray(["_display_name"]), null, null, null)
	if cursor == null:
		return ""
	var n := ""
	if cursor.moveToFirst():
		n = cursor.getString(0)
	cursor.close()
	return n


func _sha_of_uri(uri) -> String:
	var fd = _open_fd_path(uri, "r")
	if fd == null:
		return ""
	var sha := DiagnosticCatalog.sha256_file(fd["path"])
	fd["pfd"].close()
	return sha


func write_text(dir: String, name: String, text: String, mime: String) -> Dictionary:
	if not is_available():
		return {"ok": false, "error": "unavailable"}
	var existing = _find_uri(dir, name)
	if existing != null:
		_resolver.delete(existing, null, null)  # only our own derived index is ever replaced
	var uri = _resolver.insert(_collection(), _values({"_display_name": name, "mime_type": mime, "relative_path": _rel(dir)}))
	if uri == null:
		return {"ok": false, "error": "io"}
	var fd = _open_fd_path(uri, "w")
	if fd == null:
		return {"ok": false, "error": "io"}
	var f := FileAccess.open(fd["path"], FileAccess.WRITE)
	if f == null:
		fd["pfd"].close()
		return {"ok": false, "error": "io"}
	f.store_string(text)
	f.close()
	fd["pfd"].close()
	return {"ok": true, "error": ""}


func read_public_sha(dir: String, name: String) -> String:
	if not is_available():
		return ""
	var uri = _find_uri(dir, name)
	return _sha_of_uri(uri) if uri != null else ""


func read_public_text(dir: String, name: String) -> String:
	if not is_available():
		return ""
	var uri = _find_uri(dir, name)
	if uri == null:
		return ""
	var fd = _open_fd_path(uri, "r")
	if fd == null:
		return ""
	var t := FileAccess.get_file_as_string(fd["path"])
	fd["pfd"].close()
	return t


func cleanup_pending() -> int:
	if not is_available():
		return 0
	var removed := 0
	for kind in DiagnosticCatalog.kind_ids():
		var cursor = _resolver.query(_collection(), PackedStringArray(["_id"]),
			"relative_path = ? AND is_pending = 1", PackedStringArray([_rel(DiagnosticCatalog.rel_dir(kind))]), null)
		if cursor == null:
			continue
		while cursor.moveToNext():
			removed += int(_resolver.delete(_uri_cls.parse("%s/%d" % [DOWNLOADS_URI, cursor.getLong(0)]), null, null))
		cursor.close()
	return removed


func share(dir: String, name: String, mime: String) -> Dictionary:
	if not is_available():
		return {"ok": false, "error": "unavailable"}
	var uri = _find_uri(dir, name)
	if uri == null:
		return {"ok": false, "error": "not_found"}
	var intent_cls = JavaClassWrapper.wrap("android.content.Intent")
	var intent = null
	for ctor in ["new", "Intent"]:
		if intent_cls.has_java_method(ctor):
			intent = intent_cls.call(ctor)
			break
	if intent == null:
		return {"ok": false, "error": "io", "detail": "Intent constructor not callable"}
	intent.setAction("android.intent.action.SEND")
	intent.setType(mime)
	intent.putExtra("android.intent.extra.STREAM", uri)
	intent.addFlags(1)  # FLAG_GRANT_READ_URI_PERMISSION
	var chooser = intent_cls.createChooser(intent, "Compartir diagnostico")
	_activity.startActivity(chooser)
	return {"ok": true, "error": ""}


func _new_intent(intent_cls):
	for ctor in ["new", "Intent"]:
		if intent_cls.has_java_method(ctor):
			return intent_cls.call(ctor)
	return null


## Intents that show the public folder, best first. Both are plain system intents (no permission, no storage access):
##  1. VIEW on the folder's document URI with the directory MIME type, understood by the system Files/DocumentsUI app;
##  2. DownloadManager.ACTION_VIEW_DOWNLOADS, the system "Downloads" screen (always present, but not inside FPS/).
func _location_intents(dir: String) -> Array:
	var intent_cls = JavaClassWrapper.wrap("android.content.Intent")
	var out: Array = []
	var folder = _new_intent(intent_cls)
	if folder != null:
		var doc := "content://com.android.externalstorage.documents/document/%s" % ("primary:Download/%s" % dir).uri_encode()
		folder.setAction("android.intent.action.VIEW")
		folder.setDataAndType(_uri_cls.parse(doc), "vnd.android.document/directory")
		folder.addFlags(1)  # FLAG_GRANT_READ_URI_PERMISSION
		out.append({"name": "folder", "intent": folder})
	var downloads = _new_intent(intent_cls)
	if downloads != null:
		downloads.setAction("android.intent.action.VIEW_DOWNLOADS")
		out.append({"name": "downloads", "intent": downloads})
	return out


func _resolves(intent) -> bool:
	var pm = _activity.getPackageManager()
	return pm != null and intent.resolveActivity(pm) != null


## Java exceptions cannot be caught from GDScript, so a handler is looked up first (resolveActivity). Android 11+
## package visibility can hide a handler from that query even though startActivity would work: if nothing resolves, the
## Downloads screen is started anyway and the result is flagged `unverified` so the UI keeps the textual path visible.
func open_location(dir: String) -> Dictionary:
	if not is_available():
		return {"ok": false, "error": "unavailable"}
	var candidates := _location_intents(dir)
	if candidates.is_empty():
		return {"ok": false, "error": "io", "detail": "Intent constructor not callable"}
	for c in candidates:
		if _resolves(c["intent"]):
			_activity.startActivity(c["intent"])
			return {"ok": true, "error": "", "via": c["name"], "unverified": false}
	var last: Dictionary = candidates[candidates.size() - 1]
	_activity.startActivity(last["intent"])
	return {"ok": true, "error": "", "via": last["name"], "unverified": true}


## On-device proof of every capability the exporter depends on. Writes only to Download/FPS/diagnostics/ and cleans up.
## Returns {name: {ok, detail}}; the panel shows it and the log records it. THIS is what decides JavaClassWrapper vs plugin.
func selftest() -> Dictionary:
	var out := {}
	out["android_runtime"] = {"ok": is_available(), "detail": _last_error}
	if not bool(out["android_runtime"]["ok"]):
		return out
	var tmp := "user://selftest_payload.bin"
	var payload := PackedByteArray()
	for i in 300000:
		payload.append(i % 251)
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	f.store_buffer(payload)
	f.close()
	var sha := DiagnosticCatalog.sha256_file(tmp)
	var name := "SELFTEST_%d.bin" % Time.get_unix_time_from_system()
	var r := write_file("FPS/diagnostics", name, tmp, "application/octet-stream", sha, Callable())
	out["write_verify_publish"] = {"ok": bool(r["ok"]), "detail": JSON.stringify(r)}
	out["readback_sha"] = {"ok": read_public_sha("FPS/diagnostics", name) == sha, "detail": ""}
	var listed := false
	for e in list_public("FPS/diagnostics"):
		if e["name"] == name:
			listed = true
	out["list_public"] = {"ok": listed, "detail": ""}
	var dup := write_file("FPS/diagnostics", name, tmp, "application/octet-stream", sha, Callable())
	out["collision_detected"] = {"ok": String(dup.get("error", "")) == "collision", "detail": JSON.stringify(dup)}
	var intents := _location_intents("FPS/visual_audit")
	var resolved := []
	for c in intents:
		resolved.append("%s=%s" % [c["name"], str(_resolves(c["intent"]))])
	# Informational: shows which "open location" intent the phone can resolve; the button is what proves it.
	out["open_location_intents"] = {"ok": not intents.is_empty(), "detail": ", ".join(resolved)}
	var uri = _find_uri("FPS/diagnostics", name)
	out["delete_own_file"] = {"ok": uri != null and int(_resolver.delete(uri, null, null)) == 1, "detail": ""}
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	return out
