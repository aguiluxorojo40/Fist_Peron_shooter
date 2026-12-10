class_name AndroidMediaStoreBackend
extends ExportBackend
## Publishes to Download/FPS/ through the native Android plugin "FpsExport" (android_plugin/, Java, Godot plugin v2).
## The plugin streams every file through ContentResolver into MediaStore.Downloads, verifies the SHA-256 by reading the
## row back, only then clears IS_PENDING (checking the update's affected-row count) and reports every failure with an
## explicit code. GDScript never touches MediaStore, URIs, file descriptors or Java types: the bridge exchanges
## Strings/ints/bools and receives JSON, so it cannot be broken by Java overload resolution or null arguments.
##
## The plugin object is injectable (tests pass a fake with the same methods); by default it is the engine singleton.

const PLUGIN_NAME := "FpsExport"
const CODE_BRIDGE_EMPTY := "bridge_empty"
const CODE_BRIDGE_MALFORMED := "bridge_malformed"
const CODE_NO_PLUGIN := "plugin_missing"

var _plugin = null
var _last_error := ""
var _supported := -1  # -1 unknown, 0 no, 1 yes


func _init(p_plugin = null) -> void:
	_plugin = p_plugin if p_plugin != null else find_plugin()


static func find_plugin():
	if not OS.has_feature("android") or not Engine.has_singleton(PLUGIN_NAME):
		return null
	return Engine.get_singleton(PLUGIN_NAME)


func backend_name() -> String:
	return "android-plugin"


func last_error() -> String:
	return _last_error


func is_available() -> bool:
	if _plugin == null:
		_last_error = CODE_NO_PLUGIN
		return false
	if _supported < 0:
		var v := _call("version", [])
		_supported = 1 if bool(v.get("ok", false)) and bool(v.get("supported", false)) else 0
		if _supported == 0:
			_last_error = String(v.get("error", "unsupported_api")) if not bool(v.get("ok", false)) else "unsupported_api"
	return _supported == 1


## Calls one plugin method and ALWAYS returns a dictionary with at least {ok: bool, error: String}: an empty, malformed
## or non-object answer becomes an explicit bridge error instead of an exception or a silent success.
func _call(method: String, args: Array) -> Dictionary:
	if _plugin == null:
		return {"ok": false, "error": CODE_NO_PLUGIN, "detail": method}
	var raw = _plugin.callv(method, args)
	return parse_reply(raw, method)


static func parse_reply(raw, context := "") -> Dictionary:
	if raw == null or typeof(raw) != TYPE_STRING or String(raw).strip_edges() == "":
		return {"ok": false, "error": CODE_BRIDGE_EMPTY, "detail": context}
	var json := JSON.new()
	if json.parse(String(raw)) != OK or not (json.data is Dictionary):
		return {"ok": false, "error": CODE_BRIDGE_MALFORMED, "detail": context}
	var d: Dictionary = json.data
	d["ok"] = bool(d.get("ok", false))
	if not d.has("error"):
		d["error"] = ""
	return d


func _remember(r: Dictionary) -> Dictionary:
	if not bool(r.get("ok", false)):
		_last_error = "%s %s" % [r.get("error", "?"), r.get("detail", "")]
	return r


func list_public(dir: String) -> Array:
	var r := _remember(_call("listPublic", [dir]))
	var out: Array = []
	if not bool(r["ok"]):
		return out
	for f in r.get("files", []):
		if f is Dictionary and not bool(f.get("pending", false)):
			out.append({"name": String(f.get("name", "")), "size": int(f.get("size", 0))})
	return out


static func native_source(path: String) -> String:
	if path.begins_with("user://") or path.begins_with("res://"):
		return ProjectSettings.globalize_path(path)
	return path


func write_file(dir: String, name: String, source_path: String, mime: String, expected_sha: String, cancel: Callable) -> Dictionary:
	if cancel.is_valid() and bool(cancel.call()):
		return {"ok": false, "error": "cancelled"}
	_call("resetCancel", [])
	var r := _remember(_call("publishFile", [native_source(source_path), dir, name, mime, expected_sha]))
	if not bool(r["ok"]):
		return {"ok": false, "error": String(r["error"]), "detail": String(r.get("detail", ""))}
	# Defence in depth: the native side already compared hashes, but "ok" is never trusted blindly here.
	var sha := String(r.get("sha256", ""))
	if sha == "" or (expected_sha != "" and sha != expected_sha):
		return {"ok": false, "error": "verify_failed", "detail": "sha256 reported by the plugin differs"}
	return {"ok": true, "error": "", "sha256": sha, "size": int(r.get("size", 0)), "name": name,
		"already_published": bool(r.get("already_published", false))}


func write_text(dir: String, name: String, text: String, _mime: String) -> Dictionary:
	return _remember(_call("writeText", [dir, name, text]))


func read_public_sha_ex(dir: String, name: String) -> Dictionary:
	var r := _call("readPublicSha", [dir, name])
	if bool(r["ok"]) and String(r.get("sha256", "")) == "":
		return {"ok": false, "sha256": "", "error": CODE_BRIDGE_MALFORMED}
	return {"ok": bool(r["ok"]), "sha256": String(r.get("sha256", "")), "error": String(r["error"])}


func read_public_sha(dir: String, name: String) -> String:
	var r := read_public_sha_ex(dir, name)
	return String(r["sha256"]) if bool(r["ok"]) else ""


func read_public_text(dir: String, name: String) -> String:
	var r := _call("readPublicText", [dir, name])
	return String(r.get("text", "")) if bool(r["ok"]) else ""


func cleanup_pending() -> int:
	var r := _remember(_call("cleanupPending", [DiagnosticCatalog.PUBLIC_ROOT]))
	return int(r.get("removed", 0)) if bool(r["ok"]) else 0


func request_cancel() -> void:
	if _plugin != null:
		_plugin.requestCancel()


func share(dir: String, name: String, _mime: String) -> Dictionary:
	return _remember(_call("share", [dir, name]))


func open_location(dir: String) -> Dictionary:
	return _remember(_call("openLocation", [dir]))


## On-device proof of the whole chain, run from the diagnostics panel. Returns {step: {ok, detail}}.
## Writes only a temporary file under Download/FPS/selftest/ and removes it.
func selftest() -> Dictionary:
	var out := {}
	out["plugin_present"] = {"ok": _plugin != null, "detail": "" if _plugin != null else CODE_NO_PLUGIN}
	if _plugin == null:
		return out
	var v := _call("version", [])
	out["plugin_version"] = {"ok": bool(v["ok"]), "detail": "v%s api %s" % [v.get("version", "?"), v.get("api", "?")]}
	out["api_supported"] = {"ok": bool(v.get("supported", false)), "detail": "MediaStore.Downloads needs Android 10+"}
	if not bool(v.get("supported", false)):
		return out
	var r := _call("selftest", [])
	var steps = r.get("steps", {})
	if steps is Dictionary:
		for k in steps:
			var s = steps[k]
			if s is Dictionary:
				out["native_" + String(k)] = {"ok": bool(s.get("ok", false)), "detail": String(s.get("detail", ""))}
	out["native_selftest"] = {"ok": bool(r["ok"]), "detail": String(r.get("error", ""))}
	return out
