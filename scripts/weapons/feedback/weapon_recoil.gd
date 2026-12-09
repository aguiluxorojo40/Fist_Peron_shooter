class_name WeaponRecoil
extends Node
## Spring-damper recoil and reload dip applied to a presentation pivot. It never touches the weapon's logic or
## collisions: it only offsets `target` (a Node3D that holds the visible weapon). ADR-0012.

@export var kick_back := 0.045      # metres towards the shooter
@export var kick_up_degrees := 3.0  # muzzle climb
@export var max_back := 0.09        # burst fire never pushes the weapon further than this
@export var max_up_degrees := 7.0
@export var stiffness := 220.0
@export var damping := 24.0
@export var reload_dip := 0.09      # metres down at the lowest point
@export var reload_roll_degrees := 12.0

var target: Node3D

var _rest_position := Vector3.ZERO
var _rest_basis := Basis.IDENTITY
var _offset := Vector3.ZERO
var _velocity := Vector3.ZERO
var _pitch := 0.0
var _pitch_velocity := 0.0
var _reload_time := 0.0
var _reload_duration := 0.0


func bind(pivot: Node3D) -> void:
	target = pivot
	_rest_position = pivot.position
	_rest_basis = pivot.basis
	set_process(true)


func kick() -> void:
	_offset.z = minf(_offset.z + kick_back, max_back)
	_pitch = minf(_pitch + deg_to_rad(kick_up_degrees), deg_to_rad(max_up_degrees))


func play_reload(duration: float = 0.7) -> void:
	_reload_duration = maxf(duration, 0.05)
	_reload_time = _reload_duration


## Displacement currently applied, for tests and tooling.
func get_offset() -> Vector3:
	return _offset


func get_pitch_degrees() -> float:
	return rad_to_deg(_pitch)


func is_reloading() -> bool:
	return _reload_time > 0.0


func _process(delta: float) -> void:
	if not is_instance_valid(target):
		return
	var dt := minf(delta, 1.0 / 30.0)
	_velocity += (-stiffness * _offset - damping * _velocity) * dt
	_offset += _velocity * dt
	_pitch_velocity += (-stiffness * _pitch - damping * _pitch_velocity) * dt
	_pitch += _pitch_velocity * dt
	if _reload_time > 0.0:
		_reload_time = maxf(_reload_time - dt, 0.0)
	apply_pose()


## Writes the current spring state to the pivot without advancing time, so a shot can read the muzzle where the
## recoil has just put it (the tracer must leave the barrel the player will see on the next frame).
func apply_pose() -> void:
	if not is_instance_valid(target):
		return
	var dip := Vector3.ZERO
	var roll := 0.0
	if _reload_time > 0.0:
		var phase := sin(PI * (1.0 - _reload_time / _reload_duration))
		dip = Vector3(0.0, -reload_dip * phase, 0.0)
		roll = deg_to_rad(reload_roll_degrees) * phase
	target.position = _rest_position + _offset + dip
	target.basis = _rest_basis * Basis.from_euler(Vector3(_pitch, 0.0, roll))
