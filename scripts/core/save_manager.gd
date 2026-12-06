extends Node
## Versioned JSON save storage with a temporary file and rollback-safe replacement.

const SAVE_DIRECTORY := "user://saves"
const SAVE_SCHEMA_VERSION := 1


func save_game(payload: Dictionary, slot: StringName = &"slot_0") -> Error:
	var relative_path := _get_save_path(slot)
	if relative_path.is_empty():
		return ERR_INVALID_PARAMETER

	var destination := ProjectSettings.globalize_path(relative_path)
	var directory_error := DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
	if directory_error != OK and directory_error != ERR_ALREADY_EXISTS:
		LogService.error("Save directory creation failed", {"error_code": directory_error})
		return directory_error

	var temporary := destination + ".tmp"
	var backup := destination + ".bak"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		var open_error := FileAccess.get_open_error()
		LogService.error("Save file could not be opened", {"path": temporary, "error_code": open_error})
		return open_error

	file.store_string(encode_document(payload))
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		LogService.error("Save file write failed", {"path": temporary, "error_code": write_error})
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
		LogService.error("Save commit failed", {"path": destination, "error_code": commit_error})
		if had_previous_save:
			DirAccess.rename_absolute(backup, destination)
		_remove_if_present(temporary)
		return commit_error

	if had_previous_save:
		_remove_if_present(backup)
	return OK


func load_game(slot: StringName = &"slot_0") -> Dictionary:
	var relative_path := _get_save_path(slot)
	if relative_path.is_empty():
		return {}

	var absolute_path := ProjectSettings.globalize_path(relative_path)
	if not FileAccess.file_exists(absolute_path):
		return {}

	var file := FileAccess.open(absolute_path, FileAccess.READ)
	if file == null:
		LogService.error("Unable to open save file", {"error_code": FileAccess.get_open_error()})
		push_error("Unable to open save file: %s" % FileAccess.get_open_error())
		return {}

	return decode_document(file.get_as_text())


func has_save(slot: StringName = &"slot_0") -> bool:
	var relative_path := _get_save_path(slot)
	return not relative_path.is_empty() and FileAccess.file_exists(
		ProjectSettings.globalize_path(relative_path)
	)


func delete_save(slot: StringName = &"slot_0") -> Error:
	var relative_path := _get_save_path(slot)
	if relative_path.is_empty():
		return ERR_INVALID_PARAMETER

	var absolute_path := ProjectSettings.globalize_path(relative_path)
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


func _get_save_path(slot: StringName) -> String:
	var slot_name := String(slot)
	if not slot_name.is_valid_identifier():
		return ""
	return "%s/%s.json" % [SAVE_DIRECTORY, slot_name]


func _remove_if_present(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
