class_name PauseOverlay
extends CanvasLayer
## Full-screen pause panel. Works while the tree is paused and is large enough for touch.

const LOG_LINES_TO_COPY := 200

@onready var _resume_button: Button = $Center/Panel/Resume
@onready var _copy_button: Button = $Center/Panel/CopyLog
@onready var _log_info: Label = $Center/Panel/LogInfo


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_resume_button.pressed.connect(_on_resume_pressed)
	_copy_button.pressed.connect(copy_log_to_clipboard)
	EventBus.gameplay_pause_changed.connect(_on_pause_changed)


func _on_pause_changed(is_paused: bool) -> void:
	visible = is_paused
	if is_paused:
		_log_info.text = "session %s\n%s" % [LogService.get_session_id(), LogService.get_log_file_path()]
	if is_paused:
		_resume_button.grab_focus()


func _on_resume_pressed() -> void:
	AppLifecycle.request_resume()


## Copies the tail of runtime.log to the clipboard so a tester can paste it from a phone (ADR-0010).
func copy_log_to_clipboard() -> int:
	var lines := LogService.get_recent_lines(LOG_LINES_TO_COPY)
	DisplayServer.clipboard_set("\n".join(lines))
	_log_info.text = "Copied %d log lines" % lines.size()
	return lines.size()
