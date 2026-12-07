extends Node
## Player-facing presentation settings, persisted in user://settings.cfg. Presentation only: never touches physics.

signal changed

const PATH := "user://settings.cfg"

var vertical_fov := FovMath.DEFAULT_VERTICAL:
	set(value):
		vertical_fov = FovMath.clamp_vertical(value)
		changed.emit()


## Degrees turned by a swipe across the full screen height (resolution independent).
var quality: StringName = QualityProfile.default_for_platform():
	set(value):
		quality = value if QualityProfile.ALL.has(value) else QualityProfile.MEDIUM
		changed.emit()
var touch_degrees_x := 67.0
var touch_degrees_y := 54.0
## 0 = off (default). Higher = smoother but laggier.
var touch_smoothing := 0.0
var mouse_sensitivity := 0.0018


func _ready() -> void:
	load_settings()


func load_settings(path: String = PATH) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(path) == OK:
		vertical_fov = float(cfg.get_value("video", "vertical_fov", FovMath.DEFAULT_VERTICAL))
		quality = StringName(str(cfg.get_value("video", "quality", QualityProfile.default_for_platform())))
		touch_degrees_x = clampf(float(cfg.get_value("touch", "degrees_x", 67.0)), 10.0, 360.0)
		touch_degrees_y = clampf(float(cfg.get_value("touch", "degrees_y", 54.0)), 10.0, 360.0)
		touch_smoothing = clampf(float(cfg.get_value("touch", "smoothing", 0.0)), 0.0, 0.95)
		mouse_sensitivity = clampf(float(cfg.get_value("mouse", "sensitivity", 0.0018)), 0.0002, 0.02)


func save_settings(path: String = PATH) -> Error:
	var cfg := ConfigFile.new()
	cfg.set_value("video", "vertical_fov", vertical_fov)
	cfg.set_value("video", "quality", String(quality))
	cfg.set_value("touch", "degrees_x", touch_degrees_x)
	cfg.set_value("touch", "degrees_y", touch_degrees_y)
	cfg.set_value("touch", "smoothing", touch_smoothing)
	cfg.set_value("mouse", "sensitivity", mouse_sensitivity)
	return cfg.save(path)
