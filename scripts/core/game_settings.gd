extends Node
## Player-facing presentation settings, persisted in user://settings.cfg. Presentation only: never touches physics.

signal changed

const PATH := "user://settings.cfg"

var vertical_fov := FovMath.DEFAULT_VERTICAL:
	set(value):
		vertical_fov = FovMath.clamp_vertical(value)
		changed.emit()


func _ready() -> void:
	load_settings()


func load_settings(path: String = PATH) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(path) == OK:
		vertical_fov = float(cfg.get_value("video", "vertical_fov", FovMath.DEFAULT_VERTICAL))


func save_settings(path: String = PATH) -> Error:
	var cfg := ConfigFile.new()
	cfg.set_value("video", "vertical_fov", vertical_fov)
	return cfg.save(path)
