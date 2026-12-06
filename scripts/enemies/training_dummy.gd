class_name TrainingDummy
extends CharacterBody3D
signal health_changed(current: float, maximum: float)
@export var maximum_health := 120.0
@export var movement_speed := 2.4
@export var detection_range := 18.0
@export var attack_range := 1.8
@export var attack_damage := 8.0
@export var attack_interval := 1.2
var current_health: float
var _attack_cooldown := 0.0
var _player: PlayerController

func _ready() -> void:
 add_to_group("enemies")
 current_health = maximum_health
 _player = get_tree().get_first_node_in_group("player") as PlayerController
 health_changed.emit(current_health, maximum_health)

func _physics_process(delta: float) -> void:
 if current_health <= 0.0:
  return
 _attack_cooldown = maxf(_attack_cooldown - delta, 0.0)
 if not is_instance_valid(_player):
  _player = get_tree().get_first_node_in_group("player") as PlayerController
  velocity.x = move_toward(velocity.x, 0.0, movement_speed * delta)
  velocity.z = move_toward(velocity.z, 0.0, movement_speed * delta)
  move_and_slide()
  return
 var offset := _player.global_position - global_position
 offset.y = 0.0
 var distance := offset.length()
 if distance <= detection_range and distance > attack_range:
  var direction := offset.normalized()
  velocity.x = direction.x * movement_speed
  velocity.z = direction.z * movement_speed
  look_at(Vector3(_player.global_position.x, global_position.y, _player.global_position.z))
 elif distance <= attack_range:
  velocity.x = move_toward(velocity.x, 0.0, movement_speed * delta * 2.0)
  velocity.z = move_toward(velocity.z, 0.0, movement_speed * delta * 2.0)
  if _attack_cooldown <= 0.0:
   _player.take_damage(attack_damage)
   _attack_cooldown = attack_interval
 else:
  velocity.x = move_toward(velocity.x, 0.0, movement_speed * delta)
  velocity.z = move_toward(velocity.z, 0.0, movement_speed * delta)
 velocity.y = velocity.y - 22.0 * delta if not is_on_floor() else 0.0
 move_and_slide()

func take_damage(amount: float) -> void:
 if amount <= 0.0 or current_health <= 0.0:
  return
 current_health = maxf(current_health - amount, 0.0)
 health_changed.emit(current_health, maximum_health)
 if current_health <= 0.0:
  queue_free()
