class_name EngineErrorLogger
extends Logger
## Forwards engine and script errors/warnings to LogService so they survive on a phone (ADR-0010).
## Called by the engine, possibly from any thread.

var sink: Object


func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	if sink == null or not is_instance_valid(sink):
		return
	var backtrace: Array[String] = []
	for trace in script_backtraces:
		backtrace.append(trace.format())
	sink.record_engine_event(error_type, function, file, line, code, rationale, backtrace)


func _log_message(_message: String, _error: bool) -> void:
	pass
