extends CanvasLayer
@onready var health_label: Label = $MarginContainer/VBoxContainer/Health
@onready var ammo_label: Label = $MarginContainer/VBoxContainer/Ammo
var _player: PlayerController
var _weapon: HitscanWeapon
func _ready() -> void:
 _player = get_tree().get_first_node_in_group("player") as PlayerController
 if is_instance_valid(_player):
  _player.health_changed.connect(_on_health_changed)
  _on_health_changed(_player.current_health, _player.maximum_health)
  _weapon = _player.get_node_or_null("Head/Camera3D/PulseRifle") as HitscanWeapon
 if is_instance_valid(_weapon):
  _weapon.ammunition_changed.connect(_on_ammunition_changed)
  _on_ammunition_changed(_weapon.magazine_ammo, _weapon.reserve_ammo)
func _on_health_changed(current: float, maximum: float) -> void:
 health_label.text = "HEALTH  %03d / %03d" % [roundi(current), roundi(maximum)]
func _on_ammunition_changed(magazine: int, reserve: int) -> void:
 ammo_label.text = "AMMO  %02d / %03d" % [magazine, reserve]
