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
var _ends: PackedVector3Array = PackedVector3Array()  # impact point per tracer: fixed at the shot, never re-aimed
var _width_cap: PackedFloat32Array = PackedFloat32Array()
var _anchors: Array[Callable] = []  # () -> Vector3: where the muzzle is now; only the near end follows it
var _cursor := 0


func _ready() -> void:
	top_level = true
	process_priority = 200  # after the weapon presentation (100) has posed the muzzle for this frame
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
		_ends.append(Vector3.ZERO)
		_width_cap.append(INF)
		_anchors.append(Callable())
	set_process(false)


## Draws a tracer from `from` to `to` (world space). Returns false when disabled or degenerate.
## The ballistic path is fixed by `to` (the impact). Optionally `anchor` (() -> Vector3) returns the muzzle's current
## world point: during the tracer's life only its near end follows it, so the tracer keeps leaving the barrel while
## the recoil moves it. `max_width` caps the near-end thickness (the barrel opening's apparent width at the start).
func emit_tracer(from: Vector3, to: Vector3, anchor: Callable = Callable(), max_width: float = INF) -> bool:
	if not enabled or _pool.is_empty():
		return false
	var length := from.distance_to(to)
	if length < 0.05:
		return false
	var index := _cursor
	_life[index] = lifetime
	_ends[index] = to
	_anchors[index] = anchor
	_width_cap[index] = max_width
	_cursor = (_cursor + 1) % _pool.size()
	var tracer := _pool[index]
	_place(tracer, from, to, minf(thickness, max_width))
	tracer.visible = true
	set_process(true)
	return true


func _place(tracer: MeshInstance3D, from: Vector3, to: Vector3, width: float) -> void:
	var length := from.distance_to(to)
	var up := Vector3.UP if absf((to - from).normalized().y) < 0.99 else Vector3.RIGHT
	tracer.global_transform = Transform3D(Basis.looking_at(to - from, up), (from + to) * 0.5)
	tracer.scale = Vector3(width, width, length)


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
			_anchors[i] = Callable()
			continue
		var k := _life[i] / lifetime
		var width := minf(thickness, _width_cap[i]) * k
		if _anchors[i].is_valid():
			var from: Vector3 = _anchors[i].call()
			if from.distance_to(_ends[i]) >= 0.05:
				_place(tracer, from, _ends[i], width)
				any = true
				continue
		tracer.scale = Vector3(width, width, tracer.scale.z)
		any = true
	if not any:
		set_process(false)
