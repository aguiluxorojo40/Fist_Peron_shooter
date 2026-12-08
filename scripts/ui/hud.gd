extends CanvasLayer
## Displays player health and ammunition. It only listens to EventBus: it holds no reference to
## the player or the weapon and uses no node paths to them (ADR-0008).

const SND_DIE := preload("res://assets/audio/enemy_die.wav")
const SND_HURT := preload("res://assets/audio/player_hurt.wav")

@onready var health_label: Label = $MarginContainer/VBoxContainer/Health
@onready var ammo_label: Label = $MarginContainer/VBoxContainer/Ammo


static func format_health(current: float, maximum: float) -> String:
	return "HEALTH  %03d / %03d" % [roundi(current), roundi(maximum)]


static func format_ammo(magazine: int, reserve: int) -> String:
	return "AMMO  %02d / %03d" % [magazine, reserve]


var hit_marker: Label
var damage_flash: ColorRect
var _sfx: SfxPool
var _marker_tween: Tween
var _flash_tween: Tween


func _ready() -> void:
	_build_combat_feedback()
	EventBus.hit_confirmed.connect(_on_hit_confirmed)
	EventBus.player_damaged.connect(_on_player_damaged)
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


## Combat feedback built in code (one label, one rect, one audio pool); animated only while visible.
func _build_combat_feedback() -> void:
	damage_flash = ColorRect.new()
	damage_flash.name = "DamageFlash"
	damage_flash.color = Color(0.85, 0.05, 0.03, 0.0)
	damage_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	damage_flash.visible = false  # nothing is drawn while there is no damage flash
	damage_flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(damage_flash)
	move_child(damage_flash, 0)  # behind the readouts and the touch controls
	hit_marker = Label.new()
	hit_marker.name = "HitMarker"
	hit_marker.text = "x"
	hit_marker.modulate.a = 0.0
	hit_marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hit_marker.add_theme_font_size_override("font_size", 30)
	hit_marker.set_anchors_preset(Control.PRESET_CENTER)
	hit_marker.offset_left = -12.0
	hit_marker.offset_right = 12.0
	hit_marker.offset_top = -24.0
	hit_marker.offset_bottom = 24.0
	hit_marker.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hit_marker.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(hit_marker)
	_sfx = SfxPool.new()
	_sfx.name = "Sfx"
	_sfx.voices = 3
	add_child(_sfx)


func _on_hit_confirmed(killed: bool) -> void:
	hit_marker.modulate = Color(1.0, 0.25, 0.2, 1.0) if killed else Color(1.0, 1.0, 1.0, 1.0)
	hit_marker.scale = Vector2.ONE * (1.5 if killed else 1.0)
	hit_marker.pivot_offset = hit_marker.size * 0.5
	if _marker_tween != null and _marker_tween.is_valid():
		_marker_tween.kill()
	_marker_tween = create_tween()
	_marker_tween.tween_property(hit_marker, "modulate:a", 0.0, 0.22 if killed else 0.14)
	if killed:
		_sfx.play(SND_DIE, -3.0)


func _on_player_damaged(amount: float) -> void:
	damage_flash.visible = true
	damage_flash.color.a = clampf(0.25 + amount * 0.02, 0.25, 0.55)
	if _flash_tween != null and _flash_tween.is_valid():
		_flash_tween.kill()
	_flash_tween = create_tween()
	_flash_tween.tween_property(damage_flash, "color:a", 0.0, 0.35)
	_flash_tween.tween_callback(func() -> void: damage_flash.visible = false)
	_sfx.play(SND_HURT, -2.0)
