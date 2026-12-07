class_name WeaponFeedbackController
extends Node
## Presentation layer for a HitscanWeapon (ADR-0012). It listens to the weapon's `fired`, `dry_fired` and `reloaded`
## signals, so effects never depend on ammo changes and damage logic never depends on effects.
## Valid shot  -> muzzle flash, recoil, tracer, impact (when something was hit).
## Dry fire    -> no visual effect; `dry_fire_played` is emitted for audio (none exists yet).
## Reload      -> reload dip.

signal shot_presented(result: Dictionary)
signal dry_fire_played

@export var tracers_enabled := true
## Scene wiring (optional; `bind_presentation` can be called from code instead).
@export var pivot: Node3D
@export var muzzle: Node3D
@export var muzzle_flash: MuzzleFlash

var weapon: HitscanWeapon
var flash: MuzzleFlash
var recoil: WeaponRecoil
var tracers: TracerSystem
var impacts: ImpactEffect

var _muzzle: Node3D
var _muzzle_world_override: Callable  # () -> Vector3 ; tracer origin when the muzzle lives in another world


func _ready() -> void:
	tracers = TracerSystem.new()
	tracers.name = "Tracers"
	tracers.enabled = tracers_enabled
	add_child(tracers)
	impacts = ImpactEffect.new()
	impacts.name = "Impacts"
	add_child(impacts)
	recoil = WeaponRecoil.new()
	recoil.name = "Recoil"
	add_child(recoil)
	if weapon == null:
		attach(get_parent() as HitscanWeapon)
	if pivot != null and muzzle != null:
		bind_presentation(pivot, muzzle, muzzle_flash)


## Connects to a weapon. Safe to call once; a second call replaces the connection.
func attach(new_weapon: HitscanWeapon) -> void:
	if is_instance_valid(weapon):
		weapon.fired.disconnect(_on_fired)
		weapon.dry_fired.disconnect(_on_dry_fired)
		weapon.reloaded.disconnect(_on_reloaded)
	weapon = new_weapon
	if weapon == null:
		return
	weapon.fired.connect(_on_fired)
	weapon.dry_fired.connect(_on_dry_fired)
	weapon.reloaded.connect(_on_reloaded)


## `pivot` is the node that holds the visible weapon (recoil moves it); `muzzle_node` marks the barrel tip;
## `muzzle_flash` plays at the muzzle. `tracer_origin` returns the world position tracers start from.
func bind_presentation(pivot: Node3D, muzzle_node: Node3D, muzzle_flash: MuzzleFlash, tracer_origin: Callable = Callable()) -> void:
	recoil.bind(pivot)
	_muzzle = muzzle_node
	flash = muzzle_flash
	_muzzle_world_override = tracer_origin


func _on_fired(result: Dictionary) -> void:
	if is_instance_valid(flash):
		flash.play()
	recoil.kick()
	tracers.enabled = tracers_enabled
	var start := _tracer_start(result)
	tracers.emit_tracer(start, result["end"])
	if bool(result["hit"]):
		impacts.spawn_at(result["position"], result["normal"])
	shot_presented.emit(result)


func _on_dry_fired() -> void:
	dry_fire_played.emit()


func _on_reloaded(_loaded: int) -> void:
	recoil.play_reload()


func _tracer_start(result: Dictionary) -> Vector3:
	if _muzzle_world_override.is_valid():
		return _muzzle_world_override.call()
	if is_instance_valid(_muzzle):
		return _muzzle.global_position
	return result["origin"]
