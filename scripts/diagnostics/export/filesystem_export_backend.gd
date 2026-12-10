class_name FilesystemExportBackend
extends ExportBackend
## Directory-backed implementation used on desktop and by the tests. Publishes with write-to-`.part`-then-rename so a
## partial file is never visible under its final name. Test hooks simulate full disks and interruptions.

var root := ""
## Simulated free space in bytes (-1 = unlimited).
var free_bytes := -1
## Interrupt a write after this many bytes (-1 = never); leaves the `.part` file behind like a killed process.
var interrupt_after_bytes := -1
## Flip one byte of the next write so the SHA-256 read-back must reject it.
var corrupt_next := false
## Pretend files from other installations are invisible (what MediaStore does): listings and reads come back empty,
## but creating a name that exists still collides.
var hide_listing := false
var shared: Array[String] = []
var opened: Array[String] = []


func _init(p_root: String = "") -> void:
	root = p_root


func backend_name() -> String:
	return "filesystem"


func is_available() -> bool:
	return root != ""


func _path(dir: String, name: String) -> String:
	return root.path_join(dir).path_join(name)


func list_public(dir: String) -> Array:
	var out: Array = []
	if hide_listing or not DirAccess.dir_exists_absolute(root.path_join(dir)):
		return out
	for n in DirAccess.get_files_at(root.path_join(dir)):
		if n.ends_with(".part"):
			continue
		out.append({"name": n, "size": _size_of(_path(dir, n))})
	return out


func _size_of(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_length() if f != null else -1


func write_file(dir: String, name: String, source_path: String, _mime: String, expected_sha: String, cancel: Callable) -> Dictionary:
	if FileAccess.file_exists(_path(dir, name)):
		return {"ok": false, "error": "collision", "name": name}
	var src := FileAccess.open(source_path, FileAccess.READ)
	if src == null:
		return {"ok": false, "error": "io"}
	var total := src.get_length()
	if free_bytes >= 0 and total > free_bytes:
		return {"ok": false, "error": "no_space"}
	DirAccess.make_dir_recursive_absolute(root.path_join(dir))
	var part := _path(dir, name) + ".part"
	var dst := FileAccess.open(part, FileAccess.WRITE)
	if dst == null:
		return {"ok": false, "error": "io"}
	var written := 0
	while not src.eof_reached():
		if cancel.is_valid() and bool(cancel.call()):
			dst.close()
			DirAccess.remove_absolute(part)
			return {"ok": false, "error": "cancelled"}
		var chunk := src.get_buffer(262144)
		if chunk.is_empty():
			break
		dst.store_buffer(chunk)
		written += chunk.size()
		if interrupt_after_bytes >= 0 and written >= interrupt_after_bytes:
			dst.close()  # process "dies": the .part stays
			return {"ok": false, "error": "interrupted"}
	dst.close()
	if corrupt_next:
		corrupt_next = false
		var cf := FileAccess.open(part, FileAccess.READ_WRITE)
		cf.seek(0)
		var b := cf.get_8()
		cf.seek(0)
		cf.store_8(b ^ 0xFF)
		cf.close()
	var got := DiagnosticCatalog.sha256_file(part)
	if (expected_sha != "" and got != expected_sha) or _size_of(part) != total:
		DirAccess.remove_absolute(part)
		return {"ok": false, "error": "verify_failed", "sha256": got}
	if DirAccess.rename_absolute(part, _path(dir, name)) != OK:
		DirAccess.remove_absolute(part)
		return {"ok": false, "error": "io"}
	if free_bytes >= 0:
		free_bytes -= total
	return {"ok": true, "error": "", "sha256": got, "size": total, "name": name}


func write_text(dir: String, name: String, text: String, _mime: String) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(root.path_join(dir))
	var part := _path(dir, name) + ".part"
	var f := FileAccess.open(part, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "io"}
	f.store_string(text)
	f.close()
	if FileAccess.file_exists(_path(dir, name)):
		DirAccess.remove_absolute(_path(dir, name))
	if DirAccess.rename_absolute(part, _path(dir, name)) != OK:
		return {"ok": false, "error": "io"}
	return {"ok": true, "error": ""}


func read_public_sha(dir: String, name: String) -> String:
	if hide_listing:
		return ""
	return DiagnosticCatalog.sha256_file(_path(dir, name))


func read_public_text(dir: String, name: String) -> String:
	if hide_listing:
		return ""
	return FileAccess.get_file_as_string(_path(dir, name)) if FileAccess.file_exists(_path(dir, name)) else ""


func cleanup_pending() -> int:
	var removed := 0
	for kind in DiagnosticCatalog.kind_ids():
		var dir := DiagnosticCatalog.rel_dir(kind)
		if not DirAccess.dir_exists_absolute(root.path_join(dir)):
			continue
		for n in DirAccess.get_files_at(root.path_join(dir)):
			if n.ends_with(".part"):
				DirAccess.remove_absolute(_path(dir, n))
				removed += 1
	return removed


func share(dir: String, name: String, _mime: String) -> Dictionary:
	shared.append(dir + "/" + name)
	return {"ok": true, "error": ""}


func open_location(dir: String) -> Dictionary:
	opened.append(dir)
	return {"ok": true, "error": ""}
