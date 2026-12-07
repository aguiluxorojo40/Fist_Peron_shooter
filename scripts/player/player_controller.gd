class_name PlayerController
extends CharacterBody3D

signal health_changed(current: float, maximum: float)
## Emitted once, when health reaches zero. Weapons and UI react to it instead of polling.
signal died

const MOUSE_SENSITIVITY := 0.0018
const GRAVITY := 22.0

@export var walk_speed := 5.2
@export var sprint_speed := 8.0
@export var jump_velocity := 7.0
@export var acceleration := 24.0
@export var air_control := 0.35
@export var maximum_health := 100.0

@onready var head: Node3D = $Head

var current_health: float


func _ready() -> void:
	add_to_group("player")
	maximum_health = maxf(maximum_health, 1.0)
	current_health = maximum_health
	_publish_health()
	EventBus.hud_refresh_requested.connect(_publish_health)
	_apply_fov()
	GameSettings.changed.connect(_apply_fov)
	get_viewport().size_changed.connect(_apply_fov)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if current_health <= 0.0:
		return

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		apply_look_radians((event as InputEventMouseMotion).relative * GameSettings.mouse_sensitivity)
	elif event is InputEventMouseButton and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _apply_fov() -> void:
	var camera := head.get_node_or_null("Camera3D") as Camera3D
	if camera != null:
		var size := get_viewport().get_visible_rect().size
		camera.fov = FovMath.effective_vertical(GameSettings.vertical_fov, size.x / maxf(size.y, 1.0))


func _publish_health() -> void:
	health_changed.emit(current_health, maximum_health)
	EventBus.player_health_changed.emit(current_health, maximum_health)


func is_alive() -> bool:
	return current_health > 0.0


func apply_look(relative: Vector2) -> void:
	apply_look_radians(relative * MOUSE_SENSITIVITY)


## Rotation already converted to radians (touch look). Yaw on the body, pitch on the head, pitch clamped below.
func apply_look_radians(delta: Vector2) -> void:
	rotate_y(-delta.x)
	head.rotate_x(-delta.y)
	head.rotation.x = clampf(head.rotation.x, deg_to_rad(-88.0), deg_to_rad(88.0))


func get_movement_input() -> Vector2:
	return Input.get_vector("move_left", "move_right", "move_forward", "move_back")


## World-space direction for a movement input. Length is kept (<= 1) so analog input scales speed.
func get_move_direction(input_vector: Vector2) -> Vector3:
	return (global_transform.basis * Vector3(input_vector.x, 0.0, input_vector.y)).limit_length(1.0)


func has_movement_intent() -> bool:
	return get_movement_input().length_squared() > 0.01


func physics_step(delta: float) -> void:
	if current_health <= 0.0:
		return

	var input_vector := get_movement_input()
	var direction := get_move_direction(input_vector)
	var speed := sprint_speed if Input.is_action_pressed("sprint") else walk_speed
	var control := 1.0 if is_on_floor() else air_control

	velocity.x = move_toward(velocity.x, direction.x * speed, acceleration * control * delta)
	velocity.z = move_toward(velocity.z, direction.z * speed, acceleration * control * delta)

	if is_on_floor():
		velocity.y = jump_velocity if Input.is_action_just_pressed("jump") else 0.0
	else:
		velocity.y -= GRAVITY * delta

	move_and_slide()


## Physics for the Dead state: no input, but gravity and friction still apply.
func dead_step(delta: float) -> void:
	velocity.x = move_toward(velocity.x, 0.0, acceleration * delta)
	velocity.z = move_toward(velocity.z, 0.0, acceleration * delta)
	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= GRAVITY * delta
	move_and_slide()


func take_damage(amount: float) -> void:
	if amount <= 0.0 or current_health <= 0.0:
		return

	current_health = maxf(current_health - amount, 0.0)
	_publish_health()
	if is_in_group("player"):
		EventBus.player_damaged.emit(amount)

	if current_health <= 0.0:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		set_process_unhandled_input(false)
		var state_machine := get_node_or_null("StateMachine") as StateMachine
		if state_machine != null:
			state_machine.transition_to(&"Dead")
		died.emit()
