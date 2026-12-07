extends CanvasLayer
## Displays player health and ammunition. It only listens to EventBus: it holds no reference to
## the player or the weapon and uses no node paths to them (ADR-0008).

@onready var health_label: Label = $MarginContainer/VBoxContainer/Health
@onready var ammo_label: Label = $MarginContainer/VBoxContainer/Ammo


static func format_health(current: float, maximum: float) -> String:
	return "HEALTH  %03d / %03d" % [roundi(current), roundi(maximum)]


static func format_ammo(magazine: int, reserve: int) -> String:
	return "AMMO  %02d / %03d" % [magazine, reserve]


func _ready() -> void:
	_apply_safe_area()
	get_viewport().size_changed.connect(_apply_safe_area)
	EventBus.player_health_changed.connect(_on_health_changed)
	EventBus.weapon_ammo_changed.connect(_on_ammunition_changed)
	# Publishers may have emitted before this node existed; ask them to repeat.
	EventBus.hud_refresh_requested.emit()


func _on_health_changed(current: float, maximum: float) -> void:
	health_label.text = format_health(current, maximum)


func _on_ammunition_changed(magazine: int, reserve: int) -> void:
	ammo_label.text = format_ammo(magazine, reserve)


## Keeps the readouts inside the display safe area (notch / rounded corners) on any aspect ratio.
func _apply_safe_area() -> void:
	var safe := SafeArea.get_rect(get_viewport()) # offsets from the visible rect origin (0, 0)
	var margin := $MarginContainer as MarginContainer
	margin.add_theme_constant_override("margin_left", int(maxf(safe.position.x, 0.0)))
	margin.add_theme_constant_override("margin_top", int(maxf(safe.position.y, 0.0)))
