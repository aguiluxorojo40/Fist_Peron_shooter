class_name PauseOverlay
extends CanvasLayer
## Full-screen pause panel. Works while the tree is paused and is large enough for touch.

@onready var _resume_button: Button = $Center/Panel/Resume


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_resume_button.pressed.connect(_on_resume_pressed)
	EventBus.gameplay_pause_changed.connect(_on_pause_changed)


func _on_pause_changed(is_paused: bool) -> void:
	visible = is_paused
	if is_paused:
		_resume_button.grab_focus()


func _on_resume_pressed() -> void:
	AppLifecycle.request_resume()
