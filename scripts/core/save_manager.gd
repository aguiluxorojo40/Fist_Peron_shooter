extends Node
## Versioned JSON save storage with a temporary file and rollback-safe replacement.

const SAVE_PATH := "user://saves/slot_0.json"
const SAVE_SCHEMA_VERSION := 1


func save_game(payload: Dictionary) -> Error:
	var destination := ProjectSettings.globalize_path(SAVE_PATH)
	var directory := destination.get_base_dir()
	var directory_error := DirAccess.make_dir_recursive_absolute(directory)
	if directory_error != OK and directory_error != ERR_ALREADY_EXISTS:
		return directory_error

	var temporary := destination + ".tmp"
	var backup := destination + ".bak"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()

	file.store_string(encode_document(payload))
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		_remove_if_present(temporary)
		return write_error

	var had_previous_save := FileAccess.file_exists(destination)
	if had_previous_save:
		_remove_if_present(backup)
		var backup_error := DirAccess.rename_absolute(destination, backup)
		if backup_error != OK:
			_remove_if_present(temporary)
			return backup_error

	var commit_error := DirAccess.rename_absolute(temporary, destination)
	if commit_error != OK:
		if had_previous_save:
			DirAccess.rename_absolute(backup, destination)
		_remove_if_present(temporary)
		return commit_error

	if had_previous_save:
		_remove_if_present(backup)
	return OK


func load_game() -> Dictionary:
	var absolute_path := ProjectSettings.globalize_path(SAVE_PATH)
	if not FileAccess.file_exists(absolute_path):
		return {}

	var file := FileAccess.open(absolute_path, FileAccess.READ)
	if file == null:
		push_error("Unable to open save file: %s" % FileAccess.get_open_error())
		return {}

	return decode_document(file.get_as_text())


func has_save() -> bool:
	return FileAccess.file_exists(ProjectSettings.globalize_path(SAVE_PATH))


func delete_save() -> Error:
	var absolute_path := ProjectSettings.globalize_path(SAVE_PATH)
	if not FileAccess.file_exists(absolute_path):
		return OK
	return DirAccess.remove_absolute(absolute_path)


static func encode_document(payload: Dictionary) -> String:
	var document := {
		"schema_version": SAVE_SCHEMA_VERSION,
		"saved_at": Time.get_datetime_string_from_system(true),
		"payload": payload.duplicate(true),
	}
	return JSON.stringify(document, "\t")


static func decode_document(serialized: String) -> Dictionary:
	var parser := JSON.new()
	if parser.parse(serialized) != OK:
		return {}
	var parsed: Variant = parser.data
	if not parsed is Dictionary:
		return {}
	if parsed.get("schema_version", -1) != SAVE_SCHEMA_VERSION:
		return {}
	var payload: Variant = parsed.get("payload", {})
	if not payload is Dictionary:
		return {}
	return payload.duplicate(true)


func _remove_if_present(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
