class_name WeaponPresentationController
extends CanvasLayer
## Owns the weapon camera rig (ADR-0013): a SubViewport with its own 3D world and transparent background, composed as
## a layer *under* the HUD and touch controls. The world camera is never touched, so the weapon has its own FOV, near
## plane, position and scale, cannot be clipped by world geometry and cannot clip the world.

@export var weapon_fov := 42.0
@export var weapon_near := 0.02
@export var weapon_far := 4.0
@export var rest_position := Vector3(0.13, -0.085, -0.52)
@export var model_scale := 0.7
@export var rest_pitch_degrees := -3.0
@export var rest_yaw_degrees := 9.0          # barrel converges towards the crosshair
@export var max_render_width := 1280         # cap the weapon render target on high-res phones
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
	_viewport.transparent_bg = true
	_camera.fov = weapon_fov
	_camera.near = weapon_near
	_camera.far = weapon_far
	_model.position = rest_position
	_model.rotation_degrees = Vector3(rest_pitch_degrees, rest_yaw_degrees, 0.0)
	_model.scale = Vector3.ONE * model_scale
	_model_rest = _model.transform
	_texture_rect.texture = _viewport.get_texture()
	get_viewport().size_changed.connect(_update_render_size)
	_update_render_size()
	_player = get_parent() as PlayerController
	var feedback := get_node_or_null(weapon_feedback_path) as WeaponFeedbackController
	if feedback != null:
		if not feedback.is_node_ready():
			await feedback.ready
		feedback.bind_presentation(_model.recoil_pivot, _model.muzzle, _model.muzzle_flash, _world_muzzle_point)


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
func _world_muzzle_point() -> Vector3:
	var world_camera := get_viewport().get_camera_3d()
	if world_camera == null or _model.muzzle == null:
		return Vector3.ZERO
	var screen := _camera.unproject_position(_model.muzzle.global_position)
	var scale := Vector2(get_viewport().get_visible_rect().size) / Vector2(_viewport.size)
	return world_camera.project_position(screen * scale, 0.7)


func _process(delta: float) -> void:
	if not is_instance_valid(_player):
		return
	var speed := Vector2(_player.velocity.x, _player.velocity.z).length()
	var grounded := _player.is_on_floor()
	var strength := clampf(speed / maxf(_player.walk_speed, 0.1), 0.0, 1.4) if grounded else 0.0
	_bob_phase += delta * bob_frequency * TAU * (0.4 + strength)
	var bob := Vector3(sin(_bob_phase) * bob_amplitude, absf(cos(_bob_phase)) * bob_amplitude * 0.8, 0.0) * strength
	var air := Vector3(0.0, -0.012 * clampf(_player.velocity.y / maxf(_player.jump_velocity, 0.1), -1.0, 1.0), 0.0)
	_model.transform = Transform3D(_model_rest.basis, _model_rest.origin + bob + air)  # basis keeps the scale
