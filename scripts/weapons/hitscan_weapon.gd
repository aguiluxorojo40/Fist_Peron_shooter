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

func _ready() -> void:
 magazine_ammo = magazine_capacity
 reserve_ammo = starting_reserve
 ammunition_changed.emit(magazine_ammo, reserve_ammo)

func _process(_delta: float) -> void:
 if Input.is_action_just_pressed("reload"):
  reload()
 if Input.is_action_pressed("fire"):
  fire()

func fire() -> void:
 if magazine_ammo <= 0:
  return
 var now := Time.get_ticks_usec()
 var interval := int(60_000_000.0 / maxf(rounds_per_minute, 1.0))
 if now < _next_fire_time_usec:
  return
 _next_fire_time_usec = now + interval
 magazine_ammo -= 1
 ammunition_changed.emit(magazine_ammo, reserve_ammo)
 var camera := get_parent() as Camera3D
 if camera == null:
  return
 var origin := camera.global_position
 var query := PhysicsRayQueryParameters3D.create(origin, origin - camera.global_basis.z * range)
 query.exclude = [camera.get_parent().get_rid()]
 var hit := camera.get_world_3d().direct_space_state.intersect_ray(query)
 if not hit.is_empty():
  var target: Object = hit.get("collider")
  if target != null and target.has_method("take_damage"):
   target.call("take_damage", damage)

func reload() -> void:
 if magazine_ammo >= magazine_capacity or reserve_ammo <= 0:
  return
 var loaded := mini(magazine_capacity - magazine_ammo, reserve_ammo)
 magazine_ammo += loaded
 reserve_ammo -= loaded
 ammunition_changed.emit(magazine_ammo, reserve_ammo)
