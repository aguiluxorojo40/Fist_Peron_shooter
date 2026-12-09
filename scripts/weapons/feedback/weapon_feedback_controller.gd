class_name WeaponFeedbackController
extends Node
## Presentation layer for a HitscanWeapon (ADR-0012). It listens to the weapon's `fired`, `dry_fired` and `reloaded`
## signals, so effects never depend on ammo changes and damage logic never depends on effects.
## Valid shot  -> muzzle flash, recoil, tracer, impact (when something was hit).
## Dry fire    -> no visual effect; click sound and `dry_fire_played`.
## Audio       -> shot, hit tick, dry click and reload sounds from a pooled SfxPool.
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
var sfx: SfxPool

const SND_SHOT := preload("res://assets/audio/shot.wav")
const SND_DRY := preload("res://assets/audio/dry.wav")
const SND_RELOAD := preload("res://assets/audio/reload.wav")
const SND_HIT := preload("res://assets/audio/hit.wav")

## The tracer's near end is at most this fraction of the barrel opening's apparent width, so it leaves from inside it.
const NEAR_END_APERTURE_FRACTION := 0.5

var _muzzle: Node3D
var _muzzle_world_override: Callable  # (depth: float) -> Vector3 ; tracer origin when the muzzle lives in another world
var _muzzle_live_anchor: Callable  # (depth: float) -> Vector3 ; the same point, read each frame while the tracer lives
var _muzzle_aperture: Callable  # (depth: float) -> float ; apparent width of the barrel opening at that depth (m)


func _ready() -> void:
	tracers = TracerSystem.new()
	tracers.name = "Tracers"
	tracers.enabled = tracers_enabled
	add_child(tracers)
	impacts = ImpactEffect.new()
	impacts.name = "Impacts"
	add_child(impacts)
	sfx = SfxPool.new()
	sfx.name = "Sfx"
	add_child(sfx)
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
## `live_anchor` and `aperture_width` (both optional, same depth argument) keep the tracer's near end on the muzzle
## while it lives and no wider than the barrel opening.
func bind_presentation(pivot: Node3D, muzzle_node: Node3D, muzzle_flash: MuzzleFlash, tracer_origin: Callable = Callable(), live_anchor: Callable = Callable(), aperture_width: Callable = Callable()) -> void:
	recoil.bind(pivot)
	_muzzle = muzzle_node
	flash = muzzle_flash
	_muzzle_world_override = tracer_origin
	_muzzle_live_anchor = live_anchor
	_muzzle_aperture = aperture_width


func _on_fired(result: Dictionary) -> void:
	if is_instance_valid(flash):
		flash.play()
	recoil.kick()
	tracers.enabled = tracers_enabled
	var start := _tracer_start(result)
	var anchor := Callable()
	var width := INF
	if _muzzle_live_anchor.is_valid():
		var depth := tracer_start_depth((result["origin"] as Vector3).distance_to(result["end"] as Vector3))
		anchor = _muzzle_live_anchor.bind(depth)
		if _muzzle_aperture.is_valid():
			width = _muzzle_aperture.call(depth) * NEAR_END_APERTURE_FRACTION
	tracers.emit_tracer(start, result["end"], anchor, width)
	if bool(result["hit"]):
		impacts.spawn_at(result["position"], result["normal"])
	sfx.play(SND_SHOT, -4.0, randf_range(0.96, 1.04))
	if bool(result.get("damaged", false)):
		sfx.play(SND_HIT, -6.0, randf_range(0.95, 1.1))
	shot_presented.emit(result)


func _on_dry_fired() -> void:
	sfx.play(SND_DRY, -8.0)
	dry_fire_played.emit()


func _on_reloaded(_loaded: int) -> void:
	recoil.play_reload()
	sfx.play(SND_RELOAD, -6.0)


## Depth in front of the camera where a tracer may start: the preferred 0.7 m, but never at or beyond the hit, so a
## wall right at the barrel gets a short forward tracer instead of one that starts behind it. Any depth along the same
## screen ray keeps the tracer on the barrel's screen line.
static func tracer_start_depth(hit_distance: float, preferred: float = 0.7, minimum: float = 0.06) -> float:
	if not is_finite(hit_distance):
		return preferred
	return clampf(hit_distance * 0.5, minimum, preferred)


func _tracer_start(result: Dictionary) -> Vector3:
	if _muzzle_world_override.is_valid():
		var hit_distance := (result["origin"] as Vector3).distance_to(result["end"] as Vector3)
		return _muzzle_world_override.call(tracer_start_depth(hit_distance))
	if is_instance_valid(_muzzle):
		return _muzzle.global_position
	return result["origin"]
