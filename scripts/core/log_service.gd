extends Node
## Structured runtime diagnostics persisted inside the app's user data directory.
## Records are newline-delimited JSON so they can be parsed by scripts and support tools.

const LOG_DIRECTORY := "user://logs"
const LOG_FILE := LOG_DIRECTORY + "/runtime.log"
const MAX_LOG_BYTES := 1_048_576
const BACKUP_LOG_FILE := LOG_FILE + ".1"
const EngineErrorLoggerScript := preload("res://scripts/core/engine_error_logger.gd")
const MAX_BACKTRACE_CHARS := 2000

enum Level {
	DEBUG,
	INFO,
	WARNING,
	ERROR,
}

var _session_id := ""
var _write_lock := Mutex.new()
var _engine_logger: Logger
## Thread currently echoing a LogService record through push_error/push_warning (-1: none).
var _echo_thread_id := -1
## Persistent append handle and its tracked size: the old implementation re-opened the file and re-read it whole
## (`get_file_as_bytes`) before EVERY record just to measure it, and flushed every record.
var _file: FileAccess
var _size := 0
## Thread currently inside _append_record (-1: none). A Logger callback raised by our own file I/O on that thread is
## dropped instead of re-entering the writer.
var _append_thread_id := -1
var dropped_reentrant := 0
## In-memory tally of what the engine Logger and our own API reported this session (errors/warnings and the last few
## messages): lets a diagnostic ask "did anything go wrong during my run?" without re-reading and parsing the log file.
const RECENT_ERRORS_MAX := 20
var _error_count := 0
var _warning_count := 0
var _recent_errors: Array[String] = []


func _ready() -> void:
	_session_id = "%d-%d" % [Time.get_unix_time_from_system(), OS.get_process_id()]
	_install_engine_logger()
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


func get_session_id() -> String:
	return _session_id


## Last `count` log lines (continues into the rotated backup when the current file is short).
func get_recent_lines(count: int = 200, current_session_only: bool = false) -> PackedStringArray:
	var lines := PackedStringArray()
	_write_lock.lock()
	if _file != null:
		_file.flush()
	for path in [BACKUP_LOG_FILE, LOG_FILE]:
		if FileAccess.file_exists(path):
			for line in FileAccess.get_file_as_string(path).split("\n", false):
				lines.append(line)
	_write_lock.unlock()
	if current_session_only:
		var current_lines := PackedStringArray()
		for line in lines:
			var json := JSON.new()  # JSON.parse_string would report an engine ERROR for every torn line
			if json.parse(line) == OK and json.data is Dictionary and String((json.data as Dictionary).get("session_id", "")) == _session_id:
				current_lines.append(line)
		lines = current_lines
	if count > 0 and lines.size() > count:
		return lines.slice(lines.size() - count)
	return lines


## Called by EngineErrorLogger (any thread). Writes to the file only: the engine already printed it.
func record_engine_event(error_type: int, function: String, file: String, line: int, code: String, rationale: String, backtrace: Array[String]) -> void:
	if _echo_thread_id == OS.get_thread_caller_id():
		return # our own push_error/push_warning echo; already in the file
	var is_warning := error_type == Logger.ERROR_TYPE_WARNING
	var text := rationale if not rationale.is_empty() else code
	var trace := "\n".join(backtrace)
	_append_record(Level.WARNING if is_warning else Level.ERROR, text, {
		"source": "engine",
		"error_type": error_type,
		"function": function,
		"file": file,
		"line": line,
		"code": code,
		"backtrace": trace.substr(0, MAX_BACKTRACE_CHARS),
	})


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
	var serialized := _append_record(level, message, context)

	_echo_thread_id = OS.get_thread_caller_id()
	match level:
		Level.DEBUG:
			print("[DEBUG] ", serialized)
		Level.INFO:
			print("[INFO] ", serialized)
		Level.WARNING:
			push_warning(serialized)
		Level.ERROR:
			push_error(serialized)
	_echo_thread_id = -1


## Serializes and appends one record to the log file; returns the serialized line.
func _append_record(level: Level, message: String, context: Dictionary) -> String:
	var record := {
		"timestamp": Time.get_datetime_string_from_system(true),
		"unix_time": Time.get_unix_time_from_system(),
		"session_id": _session_id,
		"level": Level.keys()[level],
		"message": message,
		"context": context.duplicate(true),
	}
	var serialized := JSON.stringify(record)
	var me := OS.get_thread_caller_id()
	_write_lock.lock()
	if _append_thread_id == me:
		_write_lock.unlock()
		dropped_reentrant += 1  # engine error raised by our own I/O: never recurse into the writer
		return serialized
	_append_thread_id = me
	if level == Level.ERROR:
		_error_count += 1
		_recent_errors.append(message.substr(0, 300))
		if _recent_errors.size() > RECENT_ERRORS_MAX:
			_recent_errors.remove_at(0)
	elif level == Level.WARNING:
		_warning_count += 1
	var incoming := serialized.length() + 1  # JSON.stringify escapes non-ASCII: the length is exact for ASCII, a lower bound otherwise
	if _file == null:
		_open_log()
	elif _size + incoming > MAX_LOG_BYTES:
		_rotate()
	if _file != null:
		_file.store_line(serialized)
		_size += incoming
		if level >= Level.WARNING:
			_file.flush()  # errors must survive a crash; routine records ride the stdio buffer
	_append_thread_id = -1
	_write_lock.unlock()
	return serialized


## {errors, warnings, recent}: cumulative for this session; callers diff two snapshots to scope a time window.
func error_summary() -> Dictionary:
	_write_lock.lock()
	var s := {"errors": _error_count, "warnings": _warning_count, "recent": _recent_errors.duplicate()}
	_write_lock.unlock()
	return s


## Makes everything written so far visible to other readers of the file (reports, snapshots, tests).
func flush_now() -> void:
	_write_lock.lock()
	if _file != null:
		_file.flush()
	_write_lock.unlock()


func _open_log() -> void:
	_ensure_log_directory()
	_file = FileAccess.open(LOG_FILE, FileAccess.READ_WRITE)
	if _file == null:
		_file = FileAccess.open(LOG_FILE, FileAccess.WRITE)
	if _file != null:
		_file.seek_end()
		_size = _file.get_position()
		if _size > 0:
			# A process killed mid-write (buffered records) leaves a torn last line: seal it so it cannot corrupt the next record.
			_file.seek(_size - 1)
			var last := _file.get_8()
			_file.seek_end()
			if last != 10:
				_file.store_8(10)
				_size += 1
		if _size + 1 > MAX_LOG_BYTES:
			_rotate()


func _rotate() -> void:
	if _file != null:
		_file.close()
		_file = null
	var absolute_log := ProjectSettings.globalize_path(LOG_FILE)
	var absolute_backup := ProjectSettings.globalize_path(BACKUP_LOG_FILE)
	if FileAccess.file_exists(absolute_backup):
		DirAccess.remove_absolute(absolute_backup)
	var result := DirAccess.rename_absolute(absolute_log, absolute_backup)
	if result != OK:
		push_warning("Unable to rotate runtime log: %s" % result)  # re-entrancy guard drops its engine echo
	_file = FileAccess.open(LOG_FILE, FileAccess.WRITE)
	_size = 0


func _install_engine_logger() -> void:
	var engine_logger := EngineErrorLoggerScript.new() as Logger
	engine_logger.set("sink", self)
	_engine_logger = engine_logger
	OS.add_logger(_engine_logger)


func _exit_tree() -> void:
	if _engine_logger != null:
		OS.remove_logger(_engine_logger)
		_engine_logger = null
	flush_now()


func _ensure_log_directory() -> void:
	var absolute_directory := ProjectSettings.globalize_path(LOG_DIRECTORY)
	var result := DirAccess.make_dir_recursive_absolute(absolute_directory)
	if result != OK and result != ERR_ALREADY_EXISTS:
		push_error("Unable to create diagnostics directory: %s" % result)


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
			flush_now()  # the OS may kill a backgrounded app without warning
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
