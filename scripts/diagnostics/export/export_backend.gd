class_name ExportBackend
extends RefCounted
## Storage abstraction for Download/FPS/. All methods are synchronous and are called from the export worker thread.
## Implementations: FilesystemExportBackend (desktop, tests) and AndroidMediaStoreBackend (MediaStore.Downloads).
## Results are dictionaries {ok: bool, error: String, ...}; error codes: "no_space", "cancelled", "collision",
## "verify_failed", "io", "unavailable".

func backend_name() -> String:
	return "base"


func is_available() -> bool:
	return false


## Files this installation can see under Download/FPS/<dir>: Array of {name, size}. On Android only files created by this
## installation are visible; others need the SAF import.
func list_public(_dir: String) -> Array:
	return []


## Copies `source_path` to <dir>/<name> without ever exposing a partial file, then reads the destination back and
## compares SHA-256 with `expected_sha`. Returns {ok, error, sha256, size, name} (name may differ on collision -> error "collision").
func write_file(_dir: String, _name: String, _source_path: String, _mime: String, _expected_sha: String, _cancel: Callable) -> Dictionary:
	return {"ok": false, "error": "unavailable"}


func write_text(_dir: String, _name: String, _text: String, _mime: String) -> Dictionary:
	return {"ok": false, "error": "unavailable"}


func read_public_sha(_dir: String, _name: String) -> String:
	return ""


## Like read_public_sha but tells WHY there is no hash: {ok, sha256, error} with error "not_found" (no such published
## file), "pending" (a row exists but was never published) or a storage error ("io", "permission", ...). The default
## derives it from read_public_sha, so simple backends need not override it.
func read_public_sha_ex(dir: String, name: String) -> Dictionary:
	var sha := read_public_sha(dir, name)
	if sha != "":
		return {"ok": true, "sha256": sha, "error": ""}
	return {"ok": false, "sha256": "", "error": "not_found"}


func read_public_text(_dir: String, _name: String) -> String:
	return ""


## Asks a write in progress on the worker thread to stop (called from the main thread). Default: nothing to do.
func request_cancel() -> void:
	pass


## Removes unpublished leftovers of interrupted writes. Returns how many were removed.
func cleanup_pending() -> int:
	return 0


func share(_dir: String, _name: String, _mime: String) -> Dictionary:
	return {"ok": false, "error": "unavailable"}


## Opens the public folder `dir` (e.g. "FPS/visual_audit") in the system file manager. {ok, error}; ok only means the
## request was dispatched.
func open_location(_dir: String) -> Dictionary:
	return {"ok": false, "error": "unavailable"}


func location_hint() -> String:
	return "Download/FPS/"
