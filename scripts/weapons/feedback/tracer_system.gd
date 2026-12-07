class_name TracerSystem
extends Node3D
## Pooled tracers. `top_level` so they live in world space whatever the parent does. Fixed pool, no per-shot
## allocation; the oldest tracer is recycled when all are busy. Optional (`enabled`). ADR-0012.

@export var enabled := true
@export var pool_size := 8
@export var lifetime := 0.07
@export var thickness := 0.012
@export var color := Color(1.0, 0.85, 0.5)

var _pool: Array[MeshInstance3D] = []
var _life: PackedFloat32Array = PackedFloat32Array()
var _cursor := 0


func _ready() -> void:
	top_level = true
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.albedo_color = color
	var mesh := BoxMesh.new()
	mesh.size = Vector3(1.0, 1.0, 1.0)
	for i in maxi(pool_size, 1):
		var tracer := MeshInstance3D.new()
		tracer.mesh = mesh
		tracer.material_override = material
		tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		tracer.visible = false
		add_child(tracer)
		_pool.append(tracer)
		_life.append(0.0)
	set_process(false)


## Draws a tracer from `from` to `to` (world space). Returns false when disabled or degenerate.
func emit_tracer(from: Vector3, to: Vector3) -> bool:
	if not enabled or _pool.is_empty():
		return false
	var length := from.distance_to(to)
	if length < 0.05:
		return false
	var tracer := _pool[_cursor]
	_life[_cursor] = lifetime
	_cursor = (_cursor + 1) % _pool.size()
	var up := Vector3.UP if absf((to - from).normalized().y) < 0.99 else Vector3.RIGHT
	tracer.global_transform = Transform3D(Basis.looking_at(to - from, up), (from + to) * 0.5)
	tracer.scale = Vector3(thickness, thickness, length)
	tracer.visible = true
	set_process(true)
	return true


func active_count() -> int:
	var n := 0
	for tracer in _pool:
		if tracer.visible:
			n += 1
	return n


func _process(delta: float) -> void:
	var any := false
	for i in _pool.size():
		if _life[i] <= 0.0:
			continue
		_life[i] -= delta
		var tracer := _pool[i]
		if _life[i] <= 0.0:
			tracer.visible = false
		else:
			var k := _life[i] / lifetime
			tracer.scale = Vector3(thickness * k, thickness * k, tracer.scale.z)
			any = true
	if not any:
		set_process(false)
