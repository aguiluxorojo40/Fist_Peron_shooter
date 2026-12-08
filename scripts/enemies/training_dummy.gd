class_name TrainingDummy
extends CharacterBody3D

signal health_changed(current: float, maximum: float)
signal damaged(amount: float)
signal died

const GRAVITY := 22.0

@export var maximum_health := 120.0
@export var movement_speed := 2.4
@export var detection_range := 18.0
@export var attack_range := 1.8
@export var attack_damage := 8.0
@export var attack_interval := 1.2

var current_health: float
var _attack_cooldown := 0.0
var _player: PlayerController
var _mesh: MeshInstance3D
var _material: StandardMaterial3D
var _flash_tween: Tween
var _dead := false


func _ready() -> void:
	add_to_group("enemies")
	maximum_health = maxf(maximum_health, 1.0)
	current_health = maximum_health
	_mesh = get_node_or_null("MeshInstance3D") as MeshInstance3D
	if _mesh != null and _mesh.get_surface_override_material(0) is StandardMaterial3D:
		_material = (_mesh.get_surface_override_material(0) as StandardMaterial3D).duplicate() as StandardMaterial3D
		_mesh.set_surface_override_material(0, _material)  # own copy: flashing one enemy must not flash all
	_player = get_tree().get_first_node_in_group("player") as PlayerController
	health_changed.emit(current_health, maximum_health)


func _physics_process(delta: float) -> void:
	if current_health <= 0.0:
		return

	_attack_cooldown = maxf(_attack_cooldown - delta, 0.0)
	if not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player") as PlayerController

	if is_instance_valid(_player):
		_process_player_interaction(delta)
	else:
		_stop_horizontal_motion(delta)

	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = 0.0

	move_and_slide()


func _process_player_interaction(delta: float) -> void:
	var offset := _player.global_position - global_position
	offset.y = 0.0
	var distance := offset.length()

	if distance <= detection_range and distance > attack_range:
		var direction := offset.normalized()
		velocity.x = direction.x * movement_speed
		velocity.z = direction.z * movement_speed
		look_at(Vector3(_player.global_position.x, global_position.y, _player.global_position.z))
	elif distance <= attack_range:
		_stop_horizontal_motion(delta, 2.0)
		if _attack_cooldown <= 0.0:
			_player.take_damage(maxf(attack_damage, 0.0))
			_attack_cooldown = maxf(attack_interval, 0.05)
	else:
		_stop_horizontal_motion(delta)


func _stop_horizontal_motion(delta: float, multiplier: float = 1.0) -> void:
	var deceleration := movement_speed * delta * multiplier
	velocity.x = move_toward(velocity.x, 0.0, deceleration)
	velocity.z = move_toward(velocity.z, 0.0, deceleration)


func take_damage(amount: float) -> void:
	if amount <= 0.0 or current_health <= 0.0:
		return

	current_health = maxf(current_health - amount, 0.0)
	health_changed.emit(current_health, maximum_health)
	damaged.emit(amount)
	_play_hit_flash()
	if current_health <= 0.0:
		_die()


func is_dead() -> bool:
	return _dead


func _play_hit_flash() -> void:
	if _material == null:
		return
	if _flash_tween != null and _flash_tween.is_valid():
		_flash_tween.kill()
	_material.emission_enabled = true
	_material.emission = Color(1.0, 0.9, 0.7)
	_material.emission_energy_multiplier = 2.2
	_flash_tween = create_tween()
	_flash_tween.tween_property(_material, "emission_energy_multiplier", 0.0, 0.14)


## Death: stops colliding at once (shots pass through), tips over and shrinks, then frees itself. No per-frame work.
func _die() -> void:
	if _dead:
		return
	_dead = true
	set_physics_process(false)
	var shape := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape != null:
		shape.set_deferred("disabled", true)
	remove_from_group("enemies")
	died.emit()
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(self, "rotation:x", deg_to_rad(-85.0), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_property(self, "scale", Vector3.ONE * 0.2, 0.35).set_delay(0.35)
	tween.chain().tween_callback(queue_free)
