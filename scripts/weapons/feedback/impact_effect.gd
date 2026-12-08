class_name ImpactEffect
extends Node3D
## Pooled impact flashes placed on the surface that was hit. Billboards (no orientation maths, no decal shader, so
## it is safe for gl_compatibility on mobile). Fixed pool; the oldest is recycled. ADR-0012.

@export var pool_size := 8
@export var lifetime := 0.22
@export var size := 0.2
@export var surface_offset := 0.03

var _pool: Array[MeshInstance3D] = []
var _life: PackedFloat32Array = PackedFloat32Array()
var _cursor := 0


func _ready() -> void:
	top_level = true
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.albedo_color = Color(1.0, 0.65, 0.3)
	material.albedo_texture = FxTextures.glow()
	var mesh := QuadMesh.new()
	mesh.size = Vector2(1.0, 1.0)
	for i in maxi(pool_size, 1):
		var flash := MeshInstance3D.new()
		flash.mesh = mesh
		flash.material_override = material
		flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flash.visible = false
		add_child(flash)
		_pool.append(flash)
		_life.append(0.0)
	set_process(false)


func spawn_at(position: Vector3, normal: Vector3) -> void:
	if _pool.is_empty():
		return
	var flash := _pool[_cursor]
	_life[_cursor] = lifetime
	_cursor = (_cursor + 1) % _pool.size()
	flash.global_position = position + normal.normalized() * surface_offset if normal != Vector3.ZERO else position
	flash.scale = Vector3.ONE * size
	flash.visible = true
	set_process(true)


func active_count() -> int:
	var n := 0
	for flash in _pool:
		if flash.visible:
			n += 1
	return n


func _process(delta: float) -> void:
	var any := false
	for i in _pool.size():
		if _life[i] <= 0.0:
			continue
		_life[i] -= delta
		var flash := _pool[i]
		if _life[i] <= 0.0:
			flash.visible = false
		else:
			var k := _life[i] / lifetime
			flash.scale = Vector3.ONE * size * (0.4 + 0.6 * k)
			any = true
	if not any:
		set_process(false)
