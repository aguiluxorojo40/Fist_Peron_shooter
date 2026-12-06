extends "res://scripts/core/app_lifecycle.gd"
## AppLifecycle with an in-memory mouse mode (the headless DisplayServer ignores real mouse modes).

var fake_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_VISIBLE


func _get_mouse_mode() -> Input.MouseMode:
	return fake_mouse_mode


func _set_mouse_mode(mode: Input.MouseMode) -> void:
	fake_mouse_mode = mode
