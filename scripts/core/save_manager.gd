extends Node
## Versioned JSON save storage with a temporary file and rollback-safe replacement.

const SAVE_DIRECTORY := "user://saves"
const SAVE_SCHEMA_VERSION := 1
const TEMP_SUFFIX := ".tmp"
const BACKUP_SUFFIX := ".bak"
const CORRUPT_SUFFIX := ".corrupt"


func save_game(payload: Dictionary, slot: StringName = &"slot_0") -> Error:
	var relative_path := _get_save_path(slot)
	if relative_path.is_empty():
		return ERR_INVALID_PARAMETER

	var destination := ProjectSettings.globalize_path(relative_path)
	var directory_error := DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
	if directory_error != OK and directory_error != ERR_ALREADY_EXISTS:
		LogService.error("Save directory creation failed", {"error_code": directory_error})
		return directory_error

	var temporary := destination + TEMP_SUFFIX
	var backup := destination + BACKUP_SUFFIX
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

	# A truncated or unreadable temporary file must never replace a working save.
	if not is_valid_document(_read_text(temporary)):
		LogService.error("Save verification failed; keeping the previous save", {"path": temporary})
		_remove_if_present(temporary)
		return ERR_FILE_CORRUPT

	# Only a valid current save may become the backup; a corrupt one must not overwrite a good backup.
	var had_previous_save := false
	if FileAccess.file_exists(destination):
		if is_valid_document(_read_text(destination)):
			had_previous_save = true
			_remove_if_present(backup)
			var backup_error := DirAccess.rename_absolute(destination, backup)
			if backup_error != OK:
				_remove_if_present(temporary)
				return backup_error
		else:
			LogService.warning("Current save is corrupt; preserving it as .corrupt", {"path": destination})
			_quarantine(destination)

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


## Loads the slot, recovering from the backup or a complete temporary file if the main file is
## missing or corrupt (e.g. the process was killed mid-save). Returns {} when nothing valid exists.
func load_game(slot: StringName = &"slot_0") -> Dictionary:
	var relative_path := _get_save_path(slot)
	if relative_path.is_empty():
		return {}

	var destination := ProjectSettings.globalize_path(relative_path)
	var main_exists := FileAccess.file_exists(destination)
	if main_exists:
		var main_text := _read_text(destination)
		if is_valid_document(main_text):
			return decode_document(main_text)

	for suffix in [BACKUP_SUFFIX, TEMP_SUFFIX]:
		var candidate: String = destination + suffix
		if not FileAccess.file_exists(candidate):
			continue
		var text := _read_text(candidate)
		if not is_valid_document(text):
			continue
		LogService.warning("Recovered save from fallback file", {"slot": String(slot), "source": candidate.get_file(), "main_file_present": main_exists})
		if main_exists:
			_quarantine(destination)
		if DirAccess.rename_absolute(candidate, destination) != OK:
			LogService.error("Could not restore recovered save", {"slot": String(slot)})
		return decode_document(text)

	if main_exists:
		LogService.error("Save file is unreadable and no valid backup exists", {"slot": String(slot)})
	return {}


## True when a main save or a backup exists for the slot.
func has_save(slot: StringName = &"slot_0") -> bool:
	var path := get_save_file_path(slot)
	return not path.is_empty() and (FileAccess.file_exists(path) or FileAccess.file_exists(path + BACKUP_SUFFIX))


## Removes the main file and every recovery variant so a deleted slot cannot come back.
func delete_save(slot: StringName = &"slot_0") -> Error:
	var path := get_save_file_path(slot)
	if path.is_empty():
		return ERR_INVALID_PARAMETER

	var result := OK
	for suffix in ["", TEMP_SUFFIX, BACKUP_SUFFIX, CORRUPT_SUFFIX]:
		var target: String = path + suffix
		if FileAccess.file_exists(target):
			var error := DirAccess.remove_absolute(target)
			if error != OK:
				result = error
	return result


## Absolute path of the main file of a slot, or "" for an invalid slot name.
func get_save_file_path(slot: StringName) -> String:
	var relative_path := _get_save_path(slot)
	return "" if relative_path.is_empty() else ProjectSettings.globalize_path(relative_path)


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


## True if the text is a complete, supported save document (an empty payload is valid).
static func is_valid_document(serialized: String) -> bool:
	var parser := JSON.new()
	if serialized.is_empty() or parser.parse(serialized) != OK:
		return false
	var parsed: Variant = parser.data
	return parsed is Dictionary and parsed.get("schema_version", -1) == SAVE_SCHEMA_VERSION and parsed.get("payload", null) is Dictionary


func _read_text(absolute_path: String) -> String:
	var file := FileAccess.open(absolute_path, FileAccess.READ)
	if file == null:
		LogService.error("Unable to open save file", {"path": absolute_path, "error_code": FileAccess.get_open_error()})
		return ""
	return file.get_as_text()


func _quarantine(absolute_path: String) -> void:
	var target := absolute_path + CORRUPT_SUFFIX
	_remove_if_present(target)
	DirAccess.rename_absolute(absolute_path, target)


func _get_save_path(slot: StringName) -> String:
	var slot_name := String(slot)
	if not slot_name.is_valid_identifier():
		return ""
	return "%s/%s.json" % [SAVE_DIRECTORY, slot_name]


func _remove_if_present(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
