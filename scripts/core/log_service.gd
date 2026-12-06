extends Node
## Structured runtime diagnostics persisted inside the app's user data directory.
## Records are newline-delimited JSON so they can be parsed by scripts and support tools.

const LOG_DIRECTORY := "user://logs"
const LOG_FILE := LOG_DIRECTORY + "/runtime.log"
const MAX_LOG_BYTES := 1_048_576
const BACKUP_LOG_FILE := LOG_FILE + ".1"

enum Level {
	DEBUG,
	INFO,
	WARNING,
	ERROR,
}

var _session_id := ""
var _write_lock := Mutex.new()


func _ready() -> void:
	_session_id = "%d-%d" % [Time.get_unix_time_from_system(), OS.get_process_id()]
	_connect_runtime_signals()
	info("Runtime logging initialized", {
		"session_id": _session_id,
		"engine": Engine.get_version_info().get("string", "unknown"),
		"os": OS.get_name(),
		"model": OS.get_model_name(),
		"data_directory": OS.get_user_data_dir(),
		"log_file": ProjectSettings.globalize_path(LOG_FILE),
	})
	_log_runtime_snapshot()


func debug(message: String, context: Dictionary = {}) -> void:
	_write(Level.DEBUG, message, context)


func info(message: String, context: Dictionary = {}) -> void:
	_write(Level.INFO, message, context)


func warning(message: String, context: Dictionary = {}) -> void:
	_write(Level.WARNING, message, context)


func error(message: String, context: Dictionary = {}) -> void:
	_write(Level.ERROR, message, context)


func get_log_file_path() -> String:
	return ProjectSettings.globalize_path(LOG_FILE)


func get_diagnostics() -> Dictionary:
	var scene_path := ""
	if get_tree() != null and get_tree().current_scene != null:
		scene_path = get_tree().current_scene.scene_file_path

	return {
		"session_id": _session_id,
		"timestamp": Time.get_datetime_string_from_system(true),
		"engine_version": Engine.get_version_info().get("string", "unknown"),
		"os": OS.get_name(),
		"device_model": OS.get_model_name(),
		"scene": scene_path,
		"game_phase": _get_game_phase_name(),
		"fps": Engine.get_frames_per_second(),
		"static_memory_bytes": Performance.get_monitor(Performance.MEMORY_STATIC),
		"object_count": Performance.get_monitor(Performance.OBJECT_COUNT),
		"log_file": get_log_file_path(),
	}


func _write(level: Level, message: String, context: Dictionary) -> void:
	var record := {
		"timestamp": Time.get_datetime_string_from_system(true),
		"unix_time": Time.get_unix_time_from_system(),
		"session_id": _session_id,
		"level": Level.keys()[level],
		"message": message,
		"context": context.duplicate(true),
	}
	var serialized := JSON.stringify(record)

	_write_lock.lock()
	_ensure_log_directory()
	_rotate_log_if_needed(serialized.to_utf8_buffer().size() + 1)

	var file := FileAccess.open(LOG_FILE, FileAccess.READ_WRITE)
	if file == null:
		file = FileAccess.open(LOG_FILE, FileAccess.WRITE)
	if file != null:
		file.seek_end()
		file.store_line(serialized)
		file.flush()
		file.close()
	_write_lock.unlock()

	match level:
		Level.DEBUG:
			print("[DEBUG] ", serialized)
		Level.INFO:
			print("[INFO] ", serialized)
		Level.WARNING:
			push_warning(serialized)
		Level.ERROR:
			push_error(serialized)


func _ensure_log_directory() -> void:
	var absolute_directory := ProjectSettings.globalize_path(LOG_DIRECTORY)
	var result := DirAccess.make_dir_recursive_absolute(absolute_directory)
	if result != OK and result != ERR_ALREADY_EXISTS:
		push_error("Unable to create diagnostics directory: %s" % result)


func _rotate_log_if_needed(incoming_bytes: int) -> void:
	var absolute_log := ProjectSettings.globalize_path(LOG_FILE)
	if not FileAccess.file_exists(absolute_log):
		return
	if FileAccess.get_file_as_bytes(absolute_log).size() + incoming_bytes <= MAX_LOG_BYTES:
		return

	var absolute_backup := ProjectSettings.globalize_path(BACKUP_LOG_FILE)
	if FileAccess.file_exists(absolute_backup):
		DirAccess.remove_absolute(absolute_backup)
	var result := DirAccess.rename_absolute(absolute_log, absolute_backup)
	if result != OK:
		push_warning("Unable to rotate runtime log: %s" % result)


func _connect_runtime_signals() -> void:
	EventBus.scene_transition_started.connect(_on_scene_transition_started)
	EventBus.scene_transition_completed.connect(_on_scene_transition_completed)
	EventBus.scene_transition_failed.connect(_on_scene_transition_failed)
	GameState.phase_changed.connect(_on_game_phase_changed)


func _on_scene_transition_started(target_path: String) -> void:
	info("Scene transition started", {"target": target_path})


func _on_scene_transition_completed(active_path: String) -> void:
	info("Scene transition completed", {"active_scene": active_path})


func _on_scene_transition_failed(target_path: String, error_code: int) -> void:
	error("Scene transition failed", {
		"target": target_path,
		"error_code": error_code,
		"error_text": error_string(error_code),
	})


func _on_game_phase_changed(previous_phase: GameState.Phase, current_phase: GameState.Phase) -> void:
	info("Game phase changed", {
		"from": GameState.Phase.keys()[previous_phase],
		"to": GameState.Phase.keys()[current_phase],
	})


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			info("Application moved to background", _get_lifecycle_context())
		NOTIFICATION_APPLICATION_RESUMED:
			info("Application resumed", _get_lifecycle_context())
		NOTIFICATION_WM_CLOSE_REQUEST:
			info("Application close requested", _get_lifecycle_context())


func _get_lifecycle_context() -> Dictionary:
	return {
		"scene": get_tree().current_scene.scene_file_path if get_tree().current_scene != null else "",
		"phase": _get_game_phase_name(),
	}


func _get_game_phase_name() -> String:
	if not is_instance_valid(GameState):
		return "unavailable"
	return GameState.Phase.keys()[GameState.current_phase]


func _log_runtime_snapshot() -> void:
	info("Runtime snapshot", get_diagnostics())
