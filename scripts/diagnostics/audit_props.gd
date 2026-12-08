class_name AuditProps
extends RefCounted
## Reference geometry, diagnostic materials and lights for the visual audit (ADR-0011).
## Parents passed in are expected to sit at the origin with identity transform, so `position` equals world position.


static func unlit(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = color
	return m


## Plain Lambert-like material: no specular, fully rough, so measured shading depends only on albedo and light.
static func lit(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 1.0
	m.metallic_specular = 0.0
	return m


## Camera-facing unlit square: its on-screen centre is exactly the projection of its centre, which makes it a
## clean predicted-versus-measured probe.
static func marker(parent: Node3D, pos: Vector3, color: Color, size: float = 0.3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	mi.mesh = quad
	var mat := unlit(color)
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mi.material_override = mat
	parent.add_child(mi)
	mi.position = pos
	return mi


static func box(parent: Node3D, pos: Vector3, size: Vector3, material: Material, with_collision: bool = false) -> Node3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	if not with_collision:
		parent.add_child(mi)
		mi.position = pos
		return mi
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = size
	shape.shape = box_shape
	body.add_child(shape)
	body.add_child(mi)
	parent.add_child(body)
	body.position = pos
	return body


## Collidable slab whose top face is at y = 0.
static func floor_slab(parent: Node3D, extent: float, material: Material) -> Node3D:
	return box(parent, Vector3(0.0, -0.5, 0.0), Vector3(extent, 1.0, extent), material, true)


static func environment(background: Color, ambient: Color, ambient_energy: float) -> WorldEnvironment:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = background
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = ambient
	env.ambient_light_energy = ambient_energy
	var we := WorldEnvironment.new()
	we.environment = env
	return we


static func checker_texture(cells: int, pixels: int, a: Color, b: Color) -> ImageTexture:
	var img := Image.create(pixels, pixels, true, Image.FORMAT_RGBA8)
	var cell_px := maxi(pixels / maxi(cells, 1), 1)
	for y in pixels:
		for x in pixels:
			img.set_pixel(x, y, a if ((x / cell_px) + (y / cell_px)) % 2 == 0 else b)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
