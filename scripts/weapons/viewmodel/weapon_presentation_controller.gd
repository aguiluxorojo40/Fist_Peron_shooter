class_name WeaponPresentationController
extends CanvasLayer
## Owns the weapon camera rig (ADR-0013): a SubViewport with its own 3D world and transparent background, composed as
## a layer *under* the HUD and touch controls. The world camera is never touched, so the weapon has its own FOV, near
## plane, position and scale, cannot be clipped by world geometry and cannot clip the world.

const MAX_CONVERGENCE_ITERATIONS := 12
const CONVERGENCE_TOLERANCE_M := 1e-5   # barrel-axis miss at the convergence distance, in weapon-camera metres
const MIN_CONVERGENCE_MARGIN_M := 0.5     # the target must lie at least this far beyond the muzzle
const TRACER_START_DEPTH := 0.7           # preferred distance in front of the world camera where tracers begin
const TRACER_MIN_DEPTH := 0.06            # just beyond the world camera near plane (0.05)

@export var weapon_fov := 42.0
@export var weapon_near := 0.02
@export var weapon_far := 4.0
@export var rest_position := Vector3(0.13, -0.085, -0.52)
@export var model_scale := 0.7
## Distance (m, along the camera axis) at which the barrel axis crosses the crosshair. The rest orientation is derived
## from it. On screen the barrel line, the tracer line and the crosshair are then collinear for any hit distance
## (2D); in 3D the barrel only crosses the camera axis at this distance, which is physically expected convergence.
@export var convergence_distance := 25.0
@export var max_render_width := 1280         # cap the weapon render target on high-res phones
## 0..1. How strongly the barrel is kept pointing at the crosshair while the weapon recoils and bobs. Recoil and bob
## move/tilt the model after the rest orientation was solved; without this the visible barrel leaves the muzzle ->
## crosshair line (and the tracer) for most of a burst. 0 restores the raw recoil pitch.
@export_range(0.0, 1.0) var aim_lock := 1.0
@export var bob_amplitude := 0.006
@export var bob_frequency := 1.7
@export var weapon_feedback_path: NodePath

@onready var _viewport: SubViewport = $SubViewport
@onready var _texture_rect: TextureRect = $View
@onready var _camera: Camera3D = $SubViewport/WeaponCamera
@onready var _model: WeaponViewModel = $SubViewport/ViewModel

var _bob_phase := 0.0
var _player: PlayerController
var _model_rest := Transform3D.IDENTITY


func _ready() -> void:
	add_to_group("weapon_presentation")
	process_priority = 100  # after WeaponRecoil has moved the pivot this frame
	_viewport.transparent_bg = true
	_camera.fov = weapon_fov
	_camera.near = weapon_near
	_camera.far = weapon_far
	_model.position = rest_position
	var solved := solve_convergence(rest_position, _muzzle_in_model_space(), model_scale, convergence_distance)
	if not bool(solved["valid"]):
		push_warning("WeaponPresentationController: invalid convergence_distance %s; the barrel stays straight" % str(convergence_distance))
	_model.basis = solved["basis"]
	_model_rest = _model.transform
	_texture_rect.texture = _viewport.get_texture()
	get_viewport().size_changed.connect(_update_render_size)
	_update_render_size()
	_player = get_parent() as PlayerController
	var feedback := get_node_or_null(weapon_feedback_path) as WeaponFeedbackController
	if feedback != null:
		if not feedback.is_node_ready():
			await feedback.ready
		feedback.bind_presentation(_model.recoil_pivot, _model.muzzle, _model.muzzle_flash, _world_muzzle_point, _live_muzzle_point, _muzzle_aperture_width)


## Muzzle position in the viewmodel's own space (the muzzle hangs below the recoil pivot).
func _muzzle_in_model_space() -> Vector3:
	return _model.recoil_pivot.transform * _model.muzzle.position


## Orientation (with `model_scale_factor` applied) that points the muzzle's -Z axis at (0, 0, -distance) in weapon-camera
## space, i.e. at the camera axis where the hitscan ray lives. The muzzle offset depends on the rotation, so this is a
## fixed-point iteration. Returns {basis, valid, iterations, error}; `error` is the barrel axis' miss (m) at `distance`.
## Invalid input (non-finite or non-positive values, a target not beyond the muzzle) yields a straight, scaled basis.
static func solve_convergence(model_position: Vector3, muzzle_local: Vector3, model_scale_factor: float, distance: float) -> Dictionary:
	var straight := Basis.IDENTITY.scaled(Vector3.ONE * (model_scale_factor if is_finite(model_scale_factor) and model_scale_factor > 0.0 else 1.0))
	var result := {"basis": straight, "valid": false, "iterations": 0, "error": INF}
	if not (is_finite(distance) and is_finite(model_scale_factor) and model_scale_factor > 0.0 and model_position.is_finite() and muzzle_local.is_finite()):
		return result
	var target := Vector3(0.0, 0.0, -distance)
	var rotation := Basis.IDENTITY
	for i in MAX_CONVERGENCE_ITERATIONS:
		var tip := model_position + rotation * (muzzle_local * model_scale_factor)
		if distance < -tip.z + MIN_CONVERGENCE_MARGIN_M:
			return result  # the target is not clearly in front of the muzzle
		rotation = Basis.looking_at((target - tip).normalized(), Vector3.UP)
		var new_tip := model_position + rotation * (muzzle_local * model_scale_factor)
		var axis := -rotation.z
		var t := (target.z - new_tip.z) / axis.z
		var crossing := new_tip + axis * t
		var miss := Vector2(crossing.x, crossing.y).length()
		result["iterations"] = i + 1
		result["error"] = miss
		if miss < CONVERGENCE_TOLERANCE_M:
			break
	result["basis"] = rotation.scaled(Vector3.ONE * model_scale_factor)
	result["valid"] = float(result["error"]) < CONVERGENCE_TOLERANCE_M
	return result


## Shortest-arc rotation taking the barrel `axis` (unit, weapon-camera space) to the direction from `tip` to the point
## (0, 0, -distance) on the camera axis, blended by `strength` (0..1). Identity for invalid input or a target that is
## not in front of the tip.
static func aim_correction(tip: Vector3, axis: Vector3, distance: float, strength: float = 1.0) -> Quaternion:
	if not (tip.is_finite() and axis.is_finite() and is_finite(distance) and is_finite(strength)) or axis.length() < 1e-6:
		return Quaternion.IDENTITY
	var to_target := Vector3(0.0, 0.0, -distance) - tip
	if to_target.length() < 1e-6 or -to_target.z < MIN_CONVERGENCE_MARGIN_M:
		return Quaternion.IDENTITY
	var full := Quaternion(axis.normalized(), to_target.normalized())
	return Quaternion.IDENTITY.slerp(full, clampf(strength, 0.0, 1.0))


func set_max_render_width(width: int) -> void:
	max_render_width = maxi(width, 320)
	if is_inside_tree() and _viewport != null:
		_update_render_size()


func get_weapon_camera() -> Camera3D:
	return _camera


func get_view_model() -> WeaponViewModel:
	return _model


## Render target size: the physical size of the hosting viewport, capped on very wide screens.
func _update_render_size() -> void:
	var host := get_viewport()
	var physical := Vector2(host.size) if host is SubViewport else Vector2((host as Window).size)
	if physical.x < 16.0 or physical.y < 16.0:
		physical = Vector2(1280, 720)
	var factor := minf(1.0, float(max_render_width) / physical.x)
	_viewport.size = Vector2i(maxi(int(physical.x * factor), 16), maxi(int(physical.y * factor), 16))


## World-space point where a tracer should start so it visually leaves the weapon's muzzle: the muzzle's screen
## position (weapon camera) unprojected through the world camera.
func _world_muzzle_point(depth: float = TRACER_START_DEPTH) -> Vector3:
	var world_camera := get_viewport().get_camera_3d()
	if world_camera == null or _model.muzzle == null:
		return Vector3.ZERO
	_refresh_pose_for_shot()
	var screen := _camera.unproject_position(_model.muzzle.global_position)
	var scale := Vector2(get_viewport().get_visible_rect().size) / Vector2(_viewport.size)
	return world_camera.project_position(screen * scale, clampf(depth, TRACER_MIN_DEPTH, TRACER_START_DEPTH))


## Same point as `_world_muzzle_point`, read while a tracer lives. The pose was already updated this frame (this node
## runs before TracerSystem), so nothing is re-posed here.
func _live_muzzle_point(depth: float) -> Vector3:
	var world_camera := get_viewport().get_camera_3d()
	if world_camera == null or _model.muzzle == null:
		return Vector3.ZERO
	var screen := _camera.unproject_position(_model.muzzle.global_position) * _to_screen_scale()
	return world_camera.project_position(screen, clampf(depth, TRACER_MIN_DEPTH, TRACER_START_DEPTH))


func _to_screen_scale() -> Vector2:
	return Vector2(get_viewport().get_visible_rect().size) / Vector2(_viewport.size)


## Apparent width (metres, measured at `depth` in front of the world camera) of the barrel opening as it is drawn.
func _muzzle_aperture_width(depth: float) -> float:
	var world_camera := get_viewport().get_camera_3d()
	if world_camera == null or _model.muzzle == null:
		return INF
	var radius := _model.muzzle_aperture_radius * _model.global_basis.get_scale().x
	var center := _model.muzzle.global_position
	var side := _camera.global_basis.x * radius
	var scale := _to_screen_scale()
	var a := _camera.unproject_position(center - side) * scale
	var b := _camera.unproject_position(center + side) * scale
	var d := clampf(depth, TRACER_MIN_DEPTH, TRACER_START_DEPTH)
	return world_camera.project_position(a, d).distance_to(world_camera.project_position(b, d))


## A shot starts its tracer from the muzzle as the recoil has just displaced it, not from where it was last frame.
func _refresh_pose_for_shot() -> void:
	var feedback := get_node_or_null(weapon_feedback_path) as WeaponFeedbackController
	if feedback != null and feedback.recoil != null:
		feedback.recoil.apply_pose()
	_update_pose()


func _process(delta: float) -> void:
	if not is_instance_valid(_player):
		return
	var speed := Vector2(_player.velocity.x, _player.velocity.z).length()
	var grounded := _player.is_on_floor()
	var strength := clampf(speed / maxf(_player.walk_speed, 0.1), 0.0, 1.4) if grounded else 0.0
	_bob_phase += delta * bob_frequency * TAU * (0.4 + strength)
	_update_pose()


## Applies walk bob, jump sway and the aim lock for the current state (no time advance).
func _update_pose() -> void:
	if not is_instance_valid(_player):
		return
	var speed := Vector2(_player.velocity.x, _player.velocity.z).length()
	var grounded := _player.is_on_floor()
	var strength := clampf(speed / maxf(_player.walk_speed, 0.1), 0.0, 1.4) if grounded else 0.0
	var bob := Vector3(sin(_bob_phase) * bob_amplitude, absf(cos(_bob_phase)) * bob_amplitude * 0.8, 0.0) * strength
	var air := Vector3(0.0, -0.012 * clampf(_player.velocity.y / maxf(_player.jump_velocity, 0.1), -1.0, 1.0), 0.0)
	_model.transform = Transform3D(_model_rest.basis, _model_rest.origin + bob + air)  # basis keeps the scale
	_apply_aim_lock()


## Rotates the whole viewmodel about the muzzle tip so the barrel axis passes through the camera axis at the
## convergence distance, whatever recoil, bob or reload did to the pivot this frame.
func _apply_aim_lock() -> void:
	if aim_lock <= 0.0 or _model.muzzle == null:
		return
	var tip := _model.muzzle.global_position
	var correction := aim_correction(tip, -_model.muzzle.global_basis.z, convergence_distance, aim_lock)
	if correction == Quaternion.IDENTITY:
		return
	var rotation := Basis(correction)
	_model.transform = Transform3D(rotation * _model.transform.basis, tip + rotation * (_model.transform.origin - tip))
