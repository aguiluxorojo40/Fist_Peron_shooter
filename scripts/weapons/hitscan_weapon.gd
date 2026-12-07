class_name HitscanWeapon
extends Node3D

signal ammunition_changed(magazine: int, reserve: int)

@export var damage := 34.0
@export var rounds_per_minute := 420.0
@export var magazine_capacity := 24
@export var starting_reserve := 120
@export var range := 100.0

var magazine_ammo: int
var reserve_ammo: int
var _next_fire_time_usec := 0
var _active := true
var _shooter: CollisionObject3D


func _ready() -> void:
	magazine_ammo = maxi(magazine_capacity, 0)
	reserve_ammo = maxi(starting_reserve, 0)
	_shooter = _find_shooter()
	if _shooter != null and _shooter.has_signal(&"died"):
		_shooter.connect(&"died", _on_shooter_died)
	EventBus.hud_refresh_requested.connect(_publish_ammo)
	_publish_ammo()


## A disabled weapon neither fires nor reloads (e.g. its owner is dead).
func set_active(active: bool) -> void:
	_active = active


func is_active() -> bool:
	return _active


func _process(_delta: float) -> void:
	if not _active:
		return
	if Input.is_action_just_pressed("reload"):
		reload()
	if Input.is_action_pressed("fire"):
		fire()


func fire() -> void:
	if not _active or magazine_ammo <= 0:
		return

	var camera := get_parent() as Camera3D
	if camera == null:
		push_warning("HitscanWeapon requires a Camera3D parent.")
		return

	var now := Time.get_ticks_usec()
	var interval := int(60_000_000.0 / maxf(rounds_per_minute, 1.0))
	if now < _next_fire_time_usec:
		return

	_next_fire_time_usec = now + interval
	magazine_ammo -= 1
	_publish_ammo()

	var query := PhysicsRayQueryParameters3D.create(
		camera.global_position,
		camera.global_position - camera.global_basis.z * maxf(range, 0.0)
	)
	if _shooter != null:
		query.exclude = [_shooter.get_rid()]

	var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return

	var target: Object = hit.get("collider")
	if target != null and target.has_method("take_damage"):
		target.call("take_damage", maxf(damage, 0.0))


func reload() -> void:
	if not _active or magazine_ammo >= magazine_capacity or reserve_ammo <= 0:
		return

	var loaded := mini(magazine_capacity - magazine_ammo, reserve_ammo)
	magazine_ammo += loaded
	reserve_ammo -= loaded
	_publish_ammo()


## Emits the local signal always, and the global one only for the local player's weapon.
func _publish_ammo() -> void:
	ammunition_changed.emit(magazine_ammo, reserve_ammo)
	if _shooter != null and _shooter.is_in_group("player"):
		EventBus.weapon_ammo_changed.emit(magazine_ammo, reserve_ammo)


func _find_shooter() -> CollisionObject3D:
	var node := get_parent()
	while node != null:
		if node is CollisionObject3D:
			return node as CollisionObject3D
		node = node.get_parent()
	return null


func _on_shooter_died() -> void:
	set_active(false)
