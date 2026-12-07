class_name MuzzleFlash
extends Node3D
## Short additive flash at the muzzle. Nodes are built once; `play()` only toggles visibility and a light's energy,
## so firing allocates nothing and never changes the shader set (no hitch on mobile GPUs). ADR-0012.

@export var duration := 0.06
@export var peak_light_energy := 1.8
@export var flash_size := 0.14

var _remaining := 0.0
var _quads: Node3D
var _light: OmniLight3D


func _ready() -> void:
	_quads = Node3D.new()
	_quads.name = "Quads"
	add_child(_quads)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.albedo_color = Color(1.0, 0.8, 0.4)
	material.albedo_texture = FxTextures.glow()
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.no_depth_test = true
	for angle in [0.0, 90.0]:
		var quad := MeshInstance3D.new()
		var mesh := QuadMesh.new()
		mesh.size = Vector2(flash_size, flash_size)
		quad.mesh = mesh
		quad.material_override = material
		quad.rotation_degrees = Vector3(0.0, angle, 0.0)
		quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_quads.add_child(quad)
	_light = OmniLight3D.new()
	_light.name = "Light"
	_light.omni_range = 1.5
	_light.light_color = Color(1.0, 0.7, 0.35)
	_light.light_energy = 0.0
	add_child(_light)
	_quads.visible = false
	set_process(false)


func play() -> void:
	_remaining = duration
	_quads.rotation.z = randf() * TAU
	_quads.scale = Vector3.ONE * randf_range(0.85, 1.2)
	_quads.visible = true
	_light.light_energy = peak_light_energy
	set_process(true)


func is_playing() -> bool:
	return _remaining > 0.0


func _process(delta: float) -> void:
	_remaining -= delta
	if _remaining <= 0.0:
		_remaining = 0.0
		_quads.visible = false
		_light.light_energy = 0.0
		set_process(false)
		return
	_light.light_energy = peak_light_energy * (_remaining / duration)
