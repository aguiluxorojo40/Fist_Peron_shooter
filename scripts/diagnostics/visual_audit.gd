class_name VisualAudit
extends Node
## FULL VISUAL AUDIT (ADR-0011).
##
## Two explicit levels. Camera, look, movement and firing are driven through internal interfaces (simulated
## motion); every statement about appearance is measured on pixels read back from the real render target. Each
## test records the predicted value (projection maths / analytic physics) next to the measured one, so a defect
## can be attributed to camera, material, renderer, input, physics or missing feedback.

signal progress(message: String, preview: Image)

const BASE_DIR := "user://visual_audit"
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const MAIN_SCENE := "res://scenes/boot/main.tscn"
const MAX_WIDTH := 1280
const SEQ_MAX_FRAMES := 90        # hard bound of the post-shot capture sequence
const SEQ_DETAIL_FRAMES := 8      # frames after the shot that also measure impact / tracer / whole frame
const SEQ_CALM_FRAMES := 3        # inactive frames required after the effect before stopping
const MARKER_TOL := 0.2
const REF_FOV := 75.0

var report := AuditReport.new()
var zip_path := ""

var _viewport: SubViewport
## When not empty, only these test ids run (instrument calibration / repeatability runs). Empty = the full audit.
var only_ids := PackedStringArray()
## Extra files for the report ZIP (original measurement series), keyed by ZIP path.
var _extra_files := {}
var _set: Node3D
var _size := Vector2i(1280, 720)
var _real_renderer := false
var _saved_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_VISIBLE
## Real intervals between consecutive _process calls, integer microseconds (monotonic clock), not the smoothed delta.
var _frame_us := PackedInt64Array()
var _last_tick_us := 0
var _running := false
var _steps: Array[Dictionary] = []
var _current_title := ""
const Flash = preload("res://scripts/diagnostics/core/flash_timeline.gd")
const Profiler = preload("res://scripts/diagnostics/core/performance_profiler.gd")
var _pre_audit_perf := {}
## Cancellation and per-step budget. A cancelled/timed-out step makes `_grab` return null and `_physics_frames` return at
## once (steps already treat "no image" as SKIP), and its result is replaced by CANCELLED/ERROR: never by a PASS.
var step_timeout_ms := 120000
var _cancel_requested := false
var _step_deadline_ms := 0
var _step_timed_out := false


func _process(delta: float) -> void:
	if _running:
		var now := Time.get_ticks_usec()
		if _last_tick_us > 0:
			_frame_us.append(now - _last_tick_us)
		_last_tick_us = now
	else:
		_last_tick_us = 0


## Stops the audit at the next frame; remaining tests are reported CANCELLED and the ZIP is still written (partial).
func cancel() -> void:
	_cancel_requested = true


func _aborting() -> bool:
	if _cancel_requested:
		return true
	if _step_deadline_ms > 0 and Time.get_ticks_msec() > _step_deadline_ms:
		_step_timed_out = true
		return true
	return false


## State a correct audit must leave untouched (it runs in its own SubViewport and never owns the game).
func _world_snapshot() -> Dictionary:
	var snap := {"paused": get_tree().paused, "time_scale": Engine.time_scale, "physics_ticks": Engine.physics_ticks_per_second,
		"mouse_mode": int(Input.mouse_mode), "root_children": get_tree().root.get_child_count()}
	if get_tree().root.has_node("GameState"):
		snap["phase"] = int(get_tree().root.get_node("GameState").current_phase)
	var players: Array = []
	for n in get_tree().get_nodes_in_group("player"):
		var h = n.get("health") if n.get("health") != null else (n.get("current_health") if n.get("current_health") != null else null)
		players.append([str(n.get_path()), h])
	snap["players"] = players
	return snap


static func world_diff(before: Dictionary, after: Dictionary) -> Array:
	var diffs: Array = []
	for k in before:
		if k == "root_children":
			continue  # the audit node itself and its viewport come and go; checked separately by the leak test
		if before[k] != after.get(k):
			diffs.append("%s: %s -> %s" % [k, before[k], after.get(k)])
	return diffs


## Runs every test and writes the ZIP. Returns {zip_path, summary, clipboard, export_queued, real_renderer}.
func run(out_dir: String = BASE_DIR) -> Dictionary:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_running = true
	var world_before := _world_snapshot()
	_pre_audit_perf = _snapshot_gameplay_perf()  # taken first: afterwards the audit's own load pollutes the numbers
	_saved_mouse_mode = Input.mouse_mode
	_build_viewport()
	_collect_meta()
	_steps = [
		_step("V00", "Entorno y dispositivo", false, _v00_environment),
		_step("V01", "Autoprueba de captura y proyeccion de camara de referencia", true, _v01_projection),
		_step("V02", "Rampa de color y tonemap", true, _v02_color_ramp),
		_step("V03", "Respuesta de material a la luz (Lambert)", true, _v03_lambert),
		_step("V03S", "Sombras", true, _v11_shadows),
		_step("V04", "FOV real de la camara del jugador", true, _v04_fov),
		_step("V05", "Convergencia de verticales (paredes que se inclinan)", true, _v05_convergence),
		_step("V06", "Cadena de mirada: entrada -> camara -> imagen", true, _v06_look_chain),
		_step("V07", "Locomocion y salto (fisica + imagen)", true, _v07_locomotion),
		_step("V08", "Viewmodel (arma) y deformacion de perspectiva", true, _v08_viewmodel),
		_step("V09", "Feedback visual del disparo", true, _v09_shot_feedback),
		_step("V10", "Filtrado de texturas y aliasing", true, _v10_texture_filtering),
		_step("V12", "Escena real del juego (materiales y aspecto)", true, _v12_game_scene),
		_step("V14", "Comparacion de FOV (60/65/75) en 16:9 y 20:9", true, _v13_fov_compare),
		_step("V15", "Viewport, aspecto y zona segura", false, _v15_viewport),
		_step("V16", "Sensibilidad tactil de la mirada", false, _v16_touch_look),
		_step("V17", "Rendimiento de juego previo a la auditoria (sin instrumentacion)", false, _v17_gameplay_perf),
		_step("V18", "Combate real: disparo, dano, reaccion y muerte", true, _v18_combat),
	]
	for i in _steps.size():
		var st := _steps[i]
		if not only_ids.is_empty() and not only_ids.has(String(st["id"])) and st["id"] != "V01":  # V01 proves the renderer is real
			continue
		progress.emit("%d/%d  %s" % [i + 1, _steps.size(), st["title"]], null)
		if _cancel_requested:
			report.add_result(st["id"], st["title"], "renderer", AuditReport.CANCELLED, {}, "Auditoría cancelada antes de esta prueba: sin evidencia.")
			continue
		if bool(st["needs_image"]) and not _real_renderer and st["id"] != "V01":
			report.add_result(st["id"], st["title"], "renderer", AuditReport.SKIP, {},
				"Sin renderer real (headless/dummy): no se puede medir imagen. No se inventa ningun valor.")
			continue
		_release_inputs()  # a step must never inherit a key another step left pressed
		await _clear_set()
		_current_title = st["title"]
		var fn: Callable = st["call"]
		_step_timed_out = false
		_step_deadline_ms = Time.get_ticks_msec() + step_timeout_ms
		var t0 := Time.get_ticks_msec()
		await fn.call()
		var took := Time.get_ticks_msec() - t0
		_step_deadline_ms = 0
		if _step_timed_out or _cancel_requested:
			report.remove_result(st["id"])
			if _cancel_requested:
				report.add_result(st["id"], st["title"], "renderer", AuditReport.CANCELLED, {}, "Cancelada durante la prueba: los datos parciales se descartan.")
			else:
				report.add_result(st["id"], st["title"], "renderer", AuditReport.ERROR, {"budget_ms": step_timeout_ms, "took_ms": took}, "La prueba superó su límite de %d ms y se abortó: no hay veredicto." % step_timeout_ms)
		report.set_field(st["id"], "duration_ms", took)
		if report.get_result(st["id"]).is_empty():
			report.add_result(st["id"], st["title"], "renderer", AuditReport.FAIL, {},
				"La prueba termino sin producir resultado (error de script: ver log_tail.txt).")
	await _clear_set()
	_add_frame_timing()
	_release_inputs()
	Input.mouse_mode = _saved_mouse_mode  # restore BEFORE comparing: V19 checks the state the player is handed back
	var world_after := _world_snapshot()
	var drift := world_diff(world_before, world_after)
	report.add_result("V19", "Aislamiento: la auditoría no modifica la partida", "input", AuditReport.PASS if drift.is_empty() else AuditReport.FAIL,
		{"before": world_before, "after": world_after, "differences": drift}, "Compara pausa, fase, escala de tiempo, ratón y vida del jugador antes y después." if drift.is_empty() else "La auditoría dejó el juego distinto: " + "; ".join(PackedStringArray(drift)))
	var out := await _finish(out_dir)
	_running = false
	_cancel_requested = false  # ready for a next run; a cancel() requested before run() was honoured above
	return out


func _step(id: String, title: String, needs_image: bool, fn: Callable) -> Dictionary:
	return {"id": id, "title": title, "needs_image": needs_image, "call": fn}


# --------------------------------------------------------------------------------------------------
# Infrastructure
# --------------------------------------------------------------------------------------------------

func _build_viewport() -> void:
	var visible_rect := get_tree().root.get_visible_rect().size
	if visible_rect.x < 16.0 or visible_rect.y < 16.0:
		visible_rect = Vector2(1280, 720)
	var w := mini(int(visible_rect.x), MAX_WIDTH)
	var h := int(round(float(w) * visible_rect.y / visible_rect.x))
	_size = Vector2i(maxi(w & ~1, 64), maxi(h & ~1, 64))
	_viewport = SubViewport.new()
	_viewport.size = _size
	_viewport.own_world_3d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.gui_disable_input = true
	add_child(_viewport)


func _new_set(background: Color = Color.BLACK, ambient: Color = Color.BLACK, ambient_energy: float = 0.0) -> Node3D:
	_set = Node3D.new()
	_viewport.add_child(_set)
	_set.add_child(AuditProps.environment(background, ambient, ambient_energy))
	return _set


func _clear_set() -> void:
	if _set != null:
		_set.queue_free()
		_set = null
	for i in 2:
		await get_tree().process_frame


## Waits for the scene to settle, then reads the rendered frame back. This is the only source of image data.
func _grab(settle_frames: int = 3) -> Image:
	if _aborting():
		return null
	for i in settle_frames:
		await get_tree().process_frame
	await _after_draw()
	var tex := _viewport.get_texture()
	var img: Image = tex.get_image() if tex != null else null
	if img == null or img.is_empty():
		return null
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	return img


## Waits for the next completed draw. Bounded: a headless/dummy renderer never emits frame_post_draw, and an
## instrument that can hang is worse than none (the capture then yields no image and the tests become SKIP).
func _after_draw() -> void:
	var state := {"drawn": false}
	var on_draw := func() -> void: state["drawn"] = true
	RenderingServer.frame_post_draw.connect(on_draw, CONNECT_ONE_SHOT)
	var waited := 0
	while not bool(state["drawn"]) and waited < 6:
		await get_tree().process_frame
		waited += 1
	if RenderingServer.frame_post_draw.is_connected(on_draw):
		RenderingServer.frame_post_draw.disconnect(on_draw)


func _keep(shot_name: String, img: Image) -> void:
	if img == null:
		return
	var camera := _viewport.get_camera_3d() if _viewport != null else null
	var test_id := shot_name.get_slice("_", 0)
	report.add_shot(shot_name, img, {
		"test": test_id,
		"kind": "gameplay_scene" if test_id == "V12" else "instrumental",
		"fov_deg": camera.fov if camera != null else "",
		"camera": String(camera.get_path()).get_file() if camera != null else "composite",
		"scene": String(_current_title),
	})
	var preview := img.duplicate() as Image
	preview.resize(320, int(320.0 * float(preview.get_height()) / float(preview.get_width())), Image.INTERPOLATE_BILINEAR)
	progress.emit("", preview)


func _physics_frames(count: int) -> void:
	for i in count:
		if _aborting():
			return
		await get_tree().physics_frame


func _ref_camera(fov: float = REF_FOV, pos: Vector3 = Vector3.ZERO) -> Camera3D:
	var cam := Camera3D.new()
	cam.fov = fov
	cam.near = 0.05
	_set.add_child(cam)
	cam.position = pos
	cam.current = true
	return cam


func _spawn_player() -> PlayerController:
	AuditProps.floor_slab(_set, 80.0, AuditProps.lit(Color(0.35, 0.35, 0.35)))
	var p := (load(PLAYER_SCENE) as PackedScene).instantiate() as PlayerController
	_set.add_child(p)
	p.remove_from_group("player")  # sandbox player must not drive the real HUD or enemies
	return p


func _player_camera(p: PlayerController) -> Camera3D:
	return p.get_node("Head/Camera3D") as Camera3D


func _set_pitch(p: PlayerController, degrees: float) -> void:
	p.head.rotation.x = 0.0
	p.apply_look(Vector2(0.0, -deg_to_rad(degrees) / PlayerController.MOUSE_SENSITIVITY))


## Focal length in pixels along the vertical axis, derived from the camera settings (not from the image).
func _focal_from_camera(cam: Camera3D) -> float:
	if cam.keep_aspect == Camera3D.KEEP_HEIGHT:
		return (float(_size.y) * 0.5) / tan(deg_to_rad(cam.fov) * 0.5)
	return (float(_size.x) * 0.5) / tan(deg_to_rad(cam.fov) * 0.5)


## Predicted (Camera3D.unproject_position) versus measured (image centroid) position of an unlit marker.
func _measure_marker(img: Image, cam: Camera3D, world: Vector3, color: Color, radius: int = 40) -> Dictionary:
	if cam.is_position_behind(world):
		return {"ok": false, "reason": "behind"}
	var pred := cam.unproject_position(world)
	if pred.x < 0.0 or pred.y < 0.0 or pred.x >= _size.x or pred.y >= _size.y:
		return {"ok": false, "reason": "offscreen", "pred": pred}
	var region := Rect2i(int(pred.x) - radius, int(pred.y) - radius, radius * 2, radius * 2)
	var found := ImageProbe.find_color(img, color, MARKER_TOL, region)
	if not bool(found["found"]):
		return {"ok": false, "reason": "not_found", "pred": pred}
	var meas := Vector2(found["x"], found["y"])
	return {"ok": true, "pred": pred, "meas": meas, "err": pred.distance_to(meas)}


func _is_software_renderer() -> bool:
	var adapter := String(report.meta.get("adapter", "")).to_lower()
	return adapter.contains("llvmpipe") or adapter.contains("swiftshader") or adapter.contains("software") or adapter.contains("softpipe")


# --------------------------------------------------------------------------------------------------
# V00: environment
# --------------------------------------------------------------------------------------------------

func _collect_meta() -> void:
	var rs := RenderingServer
	var vr := get_tree().root.get_visible_rect().size
	report.meta = {
		"timestamp": Time.get_datetime_string_from_system(false),
		"timestamp_local": Time.get_datetime_string_from_system(false),
		"timestamp_utc": Time.get_datetime_string_from_system(true),
		"timezone": Time.get_time_zone_from_system(),
		"engine": Engine.get_version_info().get("string", "?"),
		"os": OS.get_name(),
		"model": OS.get_model_name(),
		"adapter": rs.get_video_adapter_name(),
		"vendor": rs.get_video_adapter_vendor(),
		"api_version": rs.get_video_adapter_api_version(),
		"rendering_driver": rs.get_current_rendering_driver_name(),
		"rendering_method": rs.get_current_rendering_method(),
		"display_driver": DisplayServer.get_name(),
		"screen_size": str(DisplayServer.screen_get_size()),
		"screen_dpi": DisplayServer.screen_get_dpi(),
		"window_size": str(DisplayServer.window_get_size()),
		"root_visible_rect": str(vr),
		"capture_size": "%dx%d" % [_size.x, _size.y],
		"project_version": str(ProjectSettings.get_setting("application/config/version", "unknown")),
		"version_name": str(ProjectSettings.get_setting("application/config/version", "unknown")),
		"commit_sha": str(ProjectSettings.get_setting("application/config/build_commit", "unknown")),
		"msaa_3d": ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d", 0),
		"scaling_3d_mode": ProjectSettings.get_setting("rendering/scaling_3d/mode", 0),
		"quality_profile": str(GameSettings.quality),
		"scaling_3d_scale": get_tree().root.scaling_3d_scale,
		"stretch_mode": ProjectSettings.get_setting("display/window/stretch/mode", ""),
		"stretch_aspect": ProjectSettings.get_setting("display/window/stretch/aspect", "keep"),
		"anisotropic_level": ProjectSettings.get_setting("rendering/textures/default_filters/anisotropic_filtering_level", 2),
		"physics_ticks": Engine.physics_ticks_per_second,
		"real_renderer": false,
		"honesty": "Los numeros describen el renderer indicado en 'adapter'. Solo valen como Android si ese adaptador es el del telefono.",
	}


func _v00_environment() -> void:
	var m := report.meta.duplicate()
	m.erase("honesty")
	m.erase("real_renderer")
	report.add_result("V00", "Entorno y dispositivo", "none", AuditReport.INFO, m,
		"Informacion del dispositivo y del renderer. Sin veredicto.")


# --------------------------------------------------------------------------------------------------
# V01: capture self-test + reference projection
# --------------------------------------------------------------------------------------------------

func _v01_projection() -> void:
	_new_set()
	var cam := _ref_camera()
	var palette: Array[Color] = [
		Color(1, 1, 0), Color(1, 0, 1), Color(0, 1, 1), Color(1, 0.5, 0), Color(0, 1, 0),
		Color(1, 0, 0), Color(0.4, 0.4, 1), Color(1, 0.4, 0.7), Color(0.6, 1, 0.2),
	]
	var markers: Array[Dictionary] = []
	var i := 0
	for yaw in [-35.0, 0.0, 35.0]:
		for pitch in [-20.0, 0.0, 20.0]:
			var basis := Basis.from_euler(Vector3(deg_to_rad(pitch), deg_to_rad(yaw), 0.0))
			var world: Vector3 = basis * Vector3(0, 0, -8)
			AuditProps.marker(_set, world, palette[i])
			markers.append({"world": world, "color": palette[i]})
			i += 1
	var img := await _grab()

	# Capture self-test: a real renderer must show the central marker where the maths says.
	if img == null:
		report.meta["real_renderer"] = false
		report.add_result("V01", "Autoprueba de captura y proyeccion de camara de referencia", "renderer", AuditReport.SKIP, {},
			"get_image() no devolvio datos: no hay renderer real. Se omiten las pruebas de imagen.")
		return
	var center := _measure_marker(img, cam, markers[4]["world"], markers[4]["color"])
	_real_renderer = bool(center["ok"]) and float(center["err"]) < 6.0
	report.meta["real_renderer"] = _real_renderer
	if not _real_renderer:
		report.add_result("V01", "Autoprueba de captura y proyeccion de camara de referencia", "renderer", AuditReport.SKIP, {},
			"La captura no contiene el marcador central: renderer dummy o sin salida. Pruebas de imagen omitidas.")
		return

	var annotated := img.duplicate() as Image
	var errors: Array[float] = []
	var found := 0
	for mk in markers:
		var r := _measure_marker(img, cam, mk["world"], mk["color"])
		if bool(r["ok"]):
			found += 1
			errors.append(float(r["err"]))
			ImageProbe.draw_cross(annotated, r["pred"], Color(0, 1, 0), 10)
			ImageProbe.draw_cross(annotated, r["meas"], Color(1, 0, 0), 5)
	_keep("V01_reference_markers", img)
	_keep("V01_annotated_green_pred_red_meas", annotated)
	var max_err := 0.0
	var sum := 0.0
	for e in errors:
		max_err = maxf(max_err, e)
		sum += e
	var mean_err := sum / maxf(float(errors.size()), 1.0)
	var tol := maxf(2.0, float(_size.x) * 0.002)
	var verdict := AuditReport.PASS
	if found < markers.size() or max_err > tol * 3.0:
		verdict = AuditReport.FAIL
	elif max_err > tol:
		verdict = AuditReport.WARN
	report.add_result("V01", "Autoprueba de captura y proyeccion de camara de referencia", "renderer", verdict, {
		"markers_found": found, "markers_total": markers.size(),
		"max_error_px": max_err, "mean_error_px": mean_err, "tolerance_px": tol,
		"capture_size": "%dx%d" % [_size.x, _size.y],
	}, "Marcadores unlit sobre camara de referencia (FOV 75). Si predicho == medido, el renderer es fiel y cualquier defecto es de contenido/diseno.")


# --------------------------------------------------------------------------------------------------
# V02: colour ramp
# --------------------------------------------------------------------------------------------------

func _v02_color_ramp() -> void:
	_new_set()
	var cam := _ref_camera()
	var levels: Array[Color] = [
		Color(0, 0, 0), Color(0.25, 0.25, 0.25), Color(0.5, 0.5, 0.5), Color(0.75, 0.75, 0.75), Color(1, 1, 1),
		Color(1, 0, 0), Color(0, 1, 0), Color(0, 0, 1),
	]
	var positions: Array[Vector3] = []
	for i in levels.size():
		var pos := Vector3((float(i) - 3.5) * 0.45, 0.0, -2.0)
		AuditProps.box(_set, pos, Vector3(0.4, 0.4, 0.02), AuditProps.unlit(levels[i]))
		positions.append(pos)
	var img := await _grab()
	_keep("V02_color_ramp", img)
	var max_err := 0.0
	var measured: Array[float] = []
	var details := {}
	for i in levels.size():
		var p := cam.unproject_position(positions[i])
		var c := ImageProbe.mean_color(img, Rect2i(int(p.x) - 8, int(p.y) - 8, 16, 16))
		var e := ImageProbe.color_distance(c, levels[i])
		max_err = maxf(max_err, e)
		details["patch_%d_expected" % i] = "%.3f,%.3f,%.3f" % [levels[i].r, levels[i].g, levels[i].b]
		details["patch_%d_measured" % i] = "%.3f,%.3f,%.3f" % [c.r, c.g, c.b]
		if i < 5:
			measured.append(c.r)
	var monotonic := true
	for i in range(1, measured.size()):
		if measured[i] <= measured[i - 1]:
			monotonic = false
	var verdict := AuditReport.PASS
	if not monotonic or max_err > 0.06:
		verdict = AuditReport.FAIL
	elif max_err > 0.02:
		verdict = AuditReport.WARN
	details["max_channel_error"] = max_err
	details["gray_ramp_monotonic"] = monotonic
	report.add_result("V02", "Rampa de color y tonemap", "renderer", verdict, details,
		"Parches unlit de valor conocido. Una desviacion indica tonemap/espacio de color distinto del esperado.")


# --------------------------------------------------------------------------------------------------
# V03: Lambert response and shadows
# --------------------------------------------------------------------------------------------------

func _v03_lambert() -> void:
	_new_set()
	var cam := _ref_camera()
	AuditProps.box(_set, Vector3(0, 0, -3), Vector3(3, 3, 0.02), AuditProps.lit(Color(0.5, 0.5, 0.5)))
	var light := DirectionalLight3D.new()
	light.light_energy = 1.0
	_set.add_child(light)
	var center := cam.unproject_position(Vector3(0, 0, -3))
	var region := Rect2i(int(center.x) - 20, int(center.y) - 20, 40, 40)
	var angles: Array[float] = [0.0, 30.0, 60.0, 80.0]
	var lumas: Array[float] = []
	var details := {}
	for a in angles:
		var to_light := Vector3(sin(deg_to_rad(a)), 0.0, cos(deg_to_rad(a)))
		light.basis = Basis.looking_at(-to_light, Vector3.UP)
		var img := await _grab()
		var c := ImageProbe.mean_color(img, region, 2)
		var l := ImageProbe.luma(c)
		lumas.append(l)
		details["luma_at_%d_deg" % int(a)] = l
		if a == 0.0 or a == 60.0:
			_keep("V03_lambert_%ddeg" % int(a), img)
	var monotonic := lumas[0] > lumas[1] and lumas[1] > lumas[2] and lumas[2] > lumas[3]
	var lin0 := ImageProbe.srgb_to_linear(lumas[0])
	var worst := 0.0
	for i in angles.size():
		var ratio := ImageProbe.srgb_to_linear(lumas[i]) / maxf(lin0, 0.0001)
		var expected := cos(deg_to_rad(angles[i]))
		details["linear_ratio_%d_deg" % int(angles[i])] = ratio
		details["cosine_%d_deg" % int(angles[i])] = expected
		worst = maxf(worst, absf(ratio - expected))
	details["worst_ratio_vs_cosine"] = worst
	details["monotonic"] = monotonic
	var verdict := AuditReport.PASS if monotonic and lumas[0] > lumas[3] + 0.1 else AuditReport.FAIL
	var note := "La luminancia debe caer al inclinar la luz. La comparacion con cos(theta) es informativa: depende del espacio de color del renderer."
	report.add_result("V03", "Respuesta de material a la luz (Lambert)", "material", verdict, details, note)


func _v11_shadows() -> void:
	_new_set(Color.BLACK, Color(0.2, 0.2, 0.2), 0.3)
	var cam := _ref_camera(REF_FOV, Vector3(0, 7, 7))
	cam.look_at(Vector3(0, 0, 0), Vector3.UP)
	AuditProps.box(_set, Vector3(0, -0.05, 0), Vector3(20, 0.1, 20), AuditProps.lit(Color(0.6, 0.6, 0.6)))
	var caster := AuditProps.box(_set, Vector3(0, 1.4, 0), Vector3(0.9, 0.9, 0.9), AuditProps.lit(Color(0.8, 0.2, 0.2))) as Node3D
	var light := DirectionalLight3D.new()
	light.light_energy = 1.2
	light.basis = Basis.from_euler(Vector3(deg_to_rad(-55.0), deg_to_rad(-90.0), 0.0))
	_set.add_child(light)
	var travel := -light.global_transform.basis.z
	var shadow_world := caster.global_position + travel * (caster.global_position.y / -travel.y)
	var lit_world := Vector3(-4, 0, 2)
	var details := {}
	var luma_shadow := {}
	for enabled in [true, false]:
		light.shadow_enabled = enabled
		var img := await _grab()
		var ps := cam.unproject_position(shadow_world)
		var pl := cam.unproject_position(lit_world)
		var s := ImageProbe.luma(ImageProbe.mean_color(img, Rect2i(int(ps.x) - 5, int(ps.y) - 5, 10, 10)))
		var l := ImageProbe.luma(ImageProbe.mean_color(img, Rect2i(int(pl.x) - 5, int(pl.y) - 5, 10, 10)))
		luma_shadow[enabled] = [s, l]
		details["shadows_%s_luma_in_predicted_shadow" % ("on" if enabled else "off")] = s
		details["shadows_%s_luma_in_lit_floor" % ("on" if enabled else "off")] = l
		_keep("V03S_shadows_%s" % ("on" if enabled else "off"), img)
	var on_ratio: float = float(luma_shadow[true][0]) / maxf(float(luma_shadow[true][1]), 0.0001)
	var off_ratio: float = float(luma_shadow[false][0]) / maxf(float(luma_shadow[false][1]), 0.0001)
	details["shadow_over_lit_ratio_on"] = on_ratio
	details["shadow_over_lit_ratio_off_control"] = off_ratio
	var verdict := AuditReport.PASS if on_ratio < 0.8 and off_ratio > 0.9 else AuditReport.FAIL
	report.add_result("V03S", "Sombras", "renderer", verdict, details,
		"Con sombras activas la zona predicha debe ser mas oscura que el suelo iluminado; con sombras apagadas (control) no.")


# --------------------------------------------------------------------------------------------------
# V04: real player camera FOV
# --------------------------------------------------------------------------------------------------

func _v04_fov() -> void:
	_new_set()
	var p := _spawn_player()
	_hide_weapon(p)
	await _physics_frames(8)
	var cam := _player_camera(p)
	var depth := 6.0
	var color := Color(1, 1, 0)
	var h_ok: Array[float] = []
	var v_ok: Array[float] = []
	var angle_list: Array[float] = [-70, -60, -50, -40, -30, -20, -10, 10, 20, 30, 40, 50, 60, 70]
	var placed: Array[Dictionary] = []
	for a in angle_list:
		var t := tan(deg_to_rad(a))
		placed.append({"axis": "h", "angle": a, "world": cam.global_transform * Vector3(depth * t, 0, -depth)})
		if absf(a) <= 45.0:
			placed.append({"axis": "v", "angle": a, "world": cam.global_transform * Vector3(0, depth * t, -depth)})
	for pl in placed:
		AuditProps.marker(_set, pl["world"], color)
	var img := await _grab()
	_keep("V04_player_camera_fov_markers", img)
	var cx := float(_size.x) * 0.5
	var cy := float(_size.y) * 0.5
	for pl in placed:
		var r := _measure_marker(img, cam, pl["world"], color, 22)
		if not bool(r["ok"]):
			continue
		var meas: Vector2 = r["meas"]
		var ang := deg_to_rad(float(pl["angle"]))
		if pl["axis"] == "h":
			h_ok.append(ImageProbe.implied_focal(meas.x - cx, ang))
		else:
			v_ok.append(ImageProbe.implied_focal(cy - meas.y, ang))
	# Peripheral stretch: identical true spheres at the same distance from the eye, at growing off-axis angles.
	var stretch := {}
	for child in _set.get_children():
		if child is MeshInstance3D:
			child.queue_free()
	await get_tree().process_frame
	var sphere_angles: Array[float] = [0.0, 15.0, 30.0, 40.0, 48.0]
	var sphere_color := Color(0, 1, 0)
	var sphere := MeshInstance3D.new()
	var sphere_mesh := SphereMesh.new()
	sphere_mesh.radius = 0.35
	sphere_mesh.height = 0.7
	sphere.mesh = sphere_mesh
	sphere.material_override = AuditProps.unlit(sphere_color)
	_set.add_child(sphere)
	for a in sphere_angles:
		var dir := cam.global_transform.basis * Vector3(sin(deg_to_rad(a)), 0.0, -cos(deg_to_rad(a)))
		sphere.position = cam.global_position + dir * 6.0
		var sphere_img := await _grab()
		var at := cam.unproject_position(sphere.position)
		var f := ImageProbe.find_color(sphere_img, sphere_color, 0.3, Rect2i(int(at.x) - 120, int(at.y) - 120, 240, 240))
		if bool(f["found"]):
			var bb: Rect2i = f["bbox"]
			stretch["sphere_%d_deg_bbox_w_over_h" % int(a)] = float(bb.size.x) / float(bb.size.y)
			stretch["sphere_%d_deg_bbox_px" % int(a)] = "%dx%d" % [bb.size.x, bb.size.y]
		if a == 40.0:
			_keep("V04_sphere_at_40deg", sphere_img)
	var fx := _mean(h_ok)
	var fy := _mean(v_ok)
	var f_expected := _focal_from_camera(cam)
	var vfov_exp := cam.fov if cam.keep_aspect == Camera3D.KEEP_HEIGHT else rad_to_deg(2.0 * atan(tan(deg_to_rad(cam.fov) * 0.5) * float(_size.y) / float(_size.x)))
	var hfov_exp := rad_to_deg(2.0 * atan(tan(deg_to_rad(vfov_exp) * 0.5) * float(_size.x) / float(_size.y)))
	var hfov_meas := rad_to_deg(2.0 * atan(cx / fx)) if fx > 0.0 else 0.0
	var vfov_meas := rad_to_deg(2.0 * atan(cy / fy)) if fy > 0.0 else 0.0
	var aspects := {}
	for entry in [["16_9", 16.0 / 9.0], ["19_5_9", 19.5 / 9.0], ["20_9", 20.0 / 9.0], ["21_9", 21.0 / 9.0]]:
		aspects["hfov_deg_at_%s_with_this_vfov" % entry[0]] = rad_to_deg(2.0 * atan(tan(deg_to_rad(vfov_exp) * 0.5) * float(entry[1])))
	var details := {
		"camera_fov_setting_deg": cam.fov,
		"keep_aspect": "KEEP_HEIGHT" if cam.keep_aspect == Camera3D.KEEP_HEIGHT else "KEEP_WIDTH",
		"markers_used_h": h_ok.size(), "markers_used_v": v_ok.size(),
		"focal_spread_h_px": _spread(h_ok), "focal_spread_v_px": _spread(v_ok),
		"vfov_deg_expected": vfov_exp, "vfov_deg_measured": vfov_meas,
		"hfov_deg_expected": hfov_exp, "hfov_deg_measured": hfov_meas,
		"samples_h": h_ok.size(), "samples_v": v_ok.size(),
	}
	details.merge(aspects)
	details.merge(stretch)
	var fidelity_ok := h_ok.size() >= 6 and v_ok.size() >= 3 \
		and absf(fx - f_expected) / f_expected < 0.01 and absf(fy - f_expected) / f_expected < 0.01
	var verdict := AuditReport.PASS
	var suspect := "camera"
	var note := "El FOV vertical es el de la camara; el horizontal sale del aspecto."
	if not fidelity_ok:
		verdict = AuditReport.FAIL
		suspect = "renderer"
		note = "El FOV medido en imagen NO coincide con el configurado: el renderer o el viewport escalan distinto."
	elif hfov_meas > FovMath.MAX_HORIZONTAL + 1.0:
		verdict = AuditReport.WARN
		note = "FOV horizontal medido %.0f grados: muy abierto. Es lo que da el aspecto 'Doom'/gran angular y exagera la inclinacion de las paredes. El renderer es fiel: es una decision de camara." % hfov_meas
	report.add_result("V04", "FOV real de la camara del jugador", suspect, verdict, details, note)


# --------------------------------------------------------------------------------------------------
# V05: vertical convergence
# --------------------------------------------------------------------------------------------------

func _v05_convergence() -> void:
	_new_set(Color(0.02, 0.02, 0.02))
	var p := _spawn_player()
	_hide_weapon(p)  # the viewmodel is measured in V08; here it would occlude the pillars
	await _physics_frames(8)
	var cam := _player_camera(p)
	var colors := {"L": Color(0, 1, 1), "R": Color(1, 1, 0)}
	var xs := {"L": -1.5, "R": 1.5}
	for key in colors:
		AuditProps.box(_set, Vector3(float(xs[key]), 6.5, -4.0), Vector3(0.12, 13.0, 0.12), AuditProps.unlit(colors[key]))
	var details := {}
	var worst_x_err := 0.0
	var worst_tilt_err := 0.0
	var level_tilt := 0.0
	var collinear_worst := 0.0
	var missing := 0
	var measured_lines := 0
	for pitch in [0.0, 45.0, -45.0]:
		_set_pitch(p, pitch)
		var img := await _grab()
		var annotated := img.duplicate() as Image
		var tilts := {}
		for key in colors:
			var pred_pts := _pillar_screen_points(cam, float(xs[key]), -4.0)
			var span := _visible_row_span(pred_pts)
			if span.y - span.x < 60.0:
				details["pitch_%+d_pillar_%s_visible_span_px" % [int(pitch), key]] = span.y - span.x
				continue  # predicted not (sufficiently) visible: nothing to compare, not a defect
			var rows: Array[int] = [int(span.x + 0.2 * (span.y - span.x)), int(span.x + 0.5 * (span.y - span.x)), int(span.x + 0.8 * (span.y - span.x))]
			var meas_pts: Array[Vector2] = []
			var pred_x: Array[float] = []
			for row in rows:
				var f := ImageProbe.find_color(img, colors[key], 0.25, Rect2i(0, row - 3, _size.x, 7))
				var px := _interp_x_at_row(pred_pts, float(row))
				if bool(f["found"]) and not is_nan(px):
					meas_pts.append(Vector2(f["x"], f["y"]))
					pred_x.append(px)
					ImageProbe.draw_cross(annotated, Vector2(px, row), Color(0, 1, 0), 9)
					ImageProbe.draw_cross(annotated, Vector2(f["x"], f["y"]), Color(1, 0, 0), 4)
					worst_x_err = maxf(worst_x_err, absf(float(f["x"]) - px))
			if meas_pts.size() < 3:
				missing += 1
				continue
			measured_lines += 1
			var t_meas := ImageProbe.angle_from_vertical_deg(meas_pts[0], meas_pts[2])
			var t_pred := ImageProbe.angle_from_vertical_deg(Vector2(pred_x[0], meas_pts[0].y), Vector2(pred_x[2], meas_pts[2].y))
			tilts[key] = t_meas
			worst_tilt_err = maxf(worst_tilt_err, absf(t_meas - t_pred))
			var mid_expected := lerpf(meas_pts[0].x, meas_pts[2].x, (meas_pts[1].y - meas_pts[0].y) / (meas_pts[2].y - meas_pts[0].y))
			collinear_worst = maxf(collinear_worst, absf(meas_pts[1].x - mid_expected))
			details["pitch_%+d_pillar_%s_tilt_measured_deg" % [int(pitch), key]] = t_meas
			details["pitch_%+d_pillar_%s_tilt_predicted_deg" % [int(pitch), key]] = t_pred
			if pitch == 0.0:
				level_tilt = maxf(level_tilt, absf(t_meas))
		_keep("V05_pitch_%+d_green_pred_red_meas" % int(pitch), annotated)
		if tilts.has("L") and tilts.has("R"):
			details["pitch_%+d_convergence_between_pillars_deg" % int(pitch)] = absf(float(tilts["L"]) - float(tilts["R"]))
	# Peripheral tilt (predicted only, no image): angle of the vertical line at the screen's left edge when looking
	# up 45 degrees, for the current and for narrower FOVs. This is the part of "tilting walls" that FOV controls.
	_set_pitch(p, 45.0)
	var original_fov := cam.fov
	var edge_current := 0.0
	for what_if in [original_fov, 60.0, 50.0]:
		cam.fov = what_if
		var edge := _left_edge_tilt(cam)
		details["PREDICTED_ONLY_left_edge_tilt_deg_pitch_+45_vfov_%d" % int(what_if)] = edge["tilt"]
		details["PREDICTED_ONLY_hfov_deg_vfov_%d" % int(what_if)] = rad_to_deg(2.0 * atan(tan(deg_to_rad(what_if) * 0.5) * float(_size.x) / float(_size.y)))
		if what_if == original_fov:
			edge_current = absf(float(edge["tilt"]))
	cam.fov = original_fov
	details["lines_measured"] = measured_lines
	details["worst_position_error_px"] = worst_x_err
	details["worst_tilt_error_deg"] = worst_tilt_err
	details["level_camera_vertical_tilt_deg"] = level_tilt
	details["collinearity_residual_px"] = collinear_worst
	details["pillars_missing_though_predicted_visible"] = missing
	var verdict := AuditReport.PASS
	var suspect := "camera"
	var note := "Pilares verticales unlit. Con la camara nivelada siguen verticales; al inclinarla convergen por perspectiva, y lo medido en imagen coincide con lo predicho: el renderer es fiel. Inclinacion en el borde de pantalla mirando 45 grados arriba: %.0f grados con el FOV actual (ver PREDICTED_ONLY con FOV menor)." % edge_current
	if measured_lines < 3 or missing > 0 or worst_x_err > 2.5 or worst_tilt_err > 1.5 or level_tilt > 1.0 or collinear_worst > 1.5:
		verdict = AuditReport.FAIL
		suspect = "renderer"
		note = "Lo medido no coincide con la proyeccion predicha (o las verticales no lo son con la camara nivelada): defecto del renderer/viewport, no de diseno."
	report.add_result("V05", "Convergencia de verticales (paredes que se inclinan)", suspect, verdict, details, note)


## Screen positions (continuous) of points along a vertical pillar at (x, *, z), ordered by increasing height.
func _pillar_screen_points(cam: Camera3D, x: float, z: float) -> Array[Vector2]:
	var pts: Array[Vector2] = []
	var h := 0.0
	while h <= 13.0:
		var w := Vector3(x, h, z)
		if not cam.is_position_behind(w):
			pts.append(cam.unproject_position(w))
		h += 0.02
	return pts


func _interp_x_at_row(points: Array[Vector2], row: float) -> float:
	for i in range(points.size() - 1):
		var a := points[i]
		var b := points[i + 1]
		if (a.y - row) * (b.y - row) <= 0.0 and absf(b.y - a.y) > 1e-6:
			return lerpf(a.x, b.x, (row - a.y) / (b.y - a.y))
	return NAN


## Min/max screen row (inset from the image border) over the on-screen part of a projected line.
func _visible_row_span(points: Array[Vector2]) -> Vector2:
	var lo := 1.0e9
	var hi := -1.0e9
	for pt in points:
		if pt.y >= 8.0 and pt.y <= float(_size.y) - 8.0 and pt.x >= 0.0 and pt.x < float(_size.x):
			lo = minf(lo, pt.y)
			hi = maxf(hi, pt.y)
	return Vector2(lo, hi) if hi > lo else Vector2.ZERO


## World-vertical line (at depth 4) whose image crosses the screen's centre row nearest the left edge: its tilt.
func _left_edge_tilt(cam: Camera3D) -> Dictionary:
	var cy := float(_size.y) * 0.5
	var best_px := 1.0e9
	var best_tilt := 0.0
	var x := -14.0
	while x <= 0.0:
		var h := 0.0
		var prev_h := 0.0
		var prev: Vector2 = Vector2.ZERO
		var have_prev := false
		while h <= 13.0:
			var w := Vector3(x, h, -4.0)
			if not cam.is_position_behind(w):
				var pt := cam.unproject_position(w)
				if have_prev and (prev.y - cy) * (pt.y - cy) <= 0.0 and absf(pt.y - prev.y) > 1e-6:
					var at := lerpf(prev.x, pt.x, (cy - prev.y) / (pt.y - prev.y))
					var hh := lerpf(prev_h, h, (cy - prev.y) / (pt.y - prev.y))
					if at >= 0.0 and at < best_px:
						var up := cam.unproject_position(Vector3(x, hh + 0.3, -4.0))
						var low := cam.unproject_position(Vector3(x, maxf(hh - 0.3, 0.0), -4.0))
						best_px = at
						best_tilt = ImageProbe.angle_from_vertical_deg(up, low)
				prev = pt
				prev_h = h
				have_prev = true
			else:
				have_prev = false
			h += 0.02
		x += 0.05
	return {"tilt": best_tilt, "px": best_px}


func _hide_weapon(p: PlayerController) -> void:
	(p.get_node("ViewModelRig") as CanvasLayer).visible = false


# --------------------------------------------------------------------------------------------------
# V06: input -> camera -> image
# --------------------------------------------------------------------------------------------------

func _v06_look_chain() -> void:
	_new_set()
	var p := _spawn_player()
	_hide_weapon(p)
	await _physics_frames(8)
	var cam := _player_camera(p)
	var color := Color(1, 0, 1)
	var target := p.head.global_position + Vector3(0, 0, -10)
	AuditProps.marker(_set, target, color, 0.5)
	var f := _focal_from_camera(cam)
	var cx := float(_size.x) * 0.5
	var cy := float(_size.y) * 0.5
	var sens := PlayerController.MOUSE_SENSITIVITY
	var swipe_px := 100.0
	var expected_deg := rad_to_deg(swipe_px * sens)
	var details := {"sensitivity_rad_per_px": sens, "expected_turn_deg_per_100px": expected_deg,
		"full_width_swipe_turn_deg_at_1280px": rad_to_deg(1280.0 * sens)}
	# yaw
	var before := await _grab()
	var yaw0 := p.rotation.y
	p.apply_look(Vector2(swipe_px, 0))
	var after := await _grab()
	var internal_yaw := rad_to_deg(absf(p.rotation.y - yaw0))
	var f0 := ImageProbe.find_color(before, color, MARKER_TOL, Rect2i(), 2)
	var f1 := ImageProbe.find_color(after, color, MARKER_TOL, Rect2i(), 2)
	var image_yaw := 0.0
	if bool(f0["found"]) and bool(f1["found"]):
		image_yaw = rad_to_deg(atan((cx - float(f1["x"])) / f) - atan((cx - float(f0["x"])) / f))
	_keep("V06_yaw_after_swipe", after)
	# pitch
	p.rotation.y = 0.0
	p.head.rotation.x = 0.0
	var pitch_before := await _grab()
	p.apply_look(Vector2(0, swipe_px))
	var pitch_after := await _grab()
	var internal_pitch := rad_to_deg(absf(p.head.rotation.x))
	var g0 := ImageProbe.find_color(pitch_before, color, MARKER_TOL, Rect2i(), 2)
	var g1 := ImageProbe.find_color(pitch_after, color, MARKER_TOL, Rect2i(), 2)
	var image_pitch := 0.0
	if bool(g0["found"]) and bool(g1["found"]):
		image_pitch = rad_to_deg(atan((cy - float(g1["y"])) / f) - atan((cy - float(g0["y"])) / f))
	# clamp
	p.apply_look(Vector2(0, 1000.0))  # 103 degrees down in one event: must clamp to -88
	var clamp_down := rad_to_deg(p.head.rotation.x)
	p.apply_look(Vector2(0, -2000.0))  # 206 degrees up in one event: must clamp to +88
	var clamp_up := rad_to_deg(p.head.rotation.x)
	details["internal_yaw_deg"] = internal_yaw
	details["image_yaw_deg"] = image_yaw
	details["internal_pitch_deg"] = internal_pitch
	details["image_pitch_deg"] = image_pitch
	details["pitch_clamp_down_deg"] = clamp_down
	details["pitch_clamp_up_deg"] = clamp_up
	var verdict := AuditReport.PASS
	var suspect := "input"
	var note := "100 px de arrastre deben girar %.2f grados. Se compara el estado interno con el giro medido en imagen." % expected_deg
	if absf(internal_yaw - expected_deg) > 0.05 or absf(internal_pitch - expected_deg) > 0.05 \
			or absf(clamp_down + 88.0) > 0.05 or absf(clamp_up - 88.0) > 0.05:
		verdict = AuditReport.FAIL
		note = "El estado interno de la mirada no coincide con la sensibilidad declarada."
	elif absf(image_yaw - expected_deg) > 0.4 or absf(image_pitch - expected_deg) > 0.4:
		verdict = AuditReport.FAIL
		suspect = "camera"
		note = "El estado interno es correcto pero la imagen gira distinto: la camara/renderer no sigue al cuerpo."
	report.add_result("V06", "Cadena de mirada: entrada -> camara -> imagen", suspect, verdict, details, note)


# --------------------------------------------------------------------------------------------------
# V07: locomotion + jump
# --------------------------------------------------------------------------------------------------

func _v07_locomotion() -> void:
	_new_set(Color(0.05, 0.06, 0.09), Color(0.7, 0.7, 0.7), 0.8)  # readable floor/horizon in the screenshots
	var p := _spawn_player()
	_hide_weapon(p)
	var cam := _player_camera(p)
	AuditProps.marker(_set, Vector3(0, 0.15, -6), Color(1, 0, 1), 0.3)
	await _physics_frames(10)
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	if not p.is_on_floor():
		await _physics_frames(30)
	if not p.is_on_floor():
		report.add_result("V07", "Locomocion y salto (fisica + imagen)", "physics", AuditReport.FAIL, {"on_floor": false},
			"El jugador del sandbox no llego a apoyarse en el suelo: el espacio de fisica del audit no corre.")
		return
	var details := {"physics_dt_s": dt, "walk_speed_setting": p.walk_speed, "sprint_speed_setting": p.sprint_speed,
		"acceleration_setting": p.acceleration, "jump_velocity_setting": p.jump_velocity, "gravity": PlayerController.GRAVITY,
		"standing_eye_height_m": cam.global_position.y - p.global_position.y}
	# walk
	var speeds: Array[float] = []
	Input.action_press("move_forward")
	for i in int(1.5 / dt):
		await get_tree().physics_frame
		speeds.append(Vector2(p.velocity.x, p.velocity.z).length())
	var steady_walk := speeds[speeds.size() - 1]
	var t90 := -1.0
	for i in speeds.size():
		if speeds[i] >= 0.9 * p.walk_speed:
			t90 = float(i + 1) * dt
			break
	Input.action_release("move_forward")
	var stop_t := -1.0
	for i in int(2.0 / dt):
		await get_tree().physics_frame
		if Vector2(p.velocity.x, p.velocity.z).length() < 0.05:
			stop_t = float(i + 1) * dt
			break
	# sprint
	Input.action_press("move_forward")
	Input.action_press("sprint")
	var sprint_last := 0.0
	for i in int(1.5 / dt):
		await get_tree().physics_frame
		sprint_last = Vector2(p.velocity.x, p.velocity.z).length()
	Input.action_release("sprint")
	Input.action_release("move_forward")
	for i in int(2.0 / dt):
		await get_tree().physics_frame
	p.global_position = Vector3(0, 0, 0)
	p.velocity = Vector3.ZERO
	await _physics_frames(10)
	details["walk_steady_speed_ms"] = steady_walk
	details["walk_time_to_90pct_s"] = t90
	details["walk_stop_time_s"] = stop_t
	details["sprint_steady_speed_ms"] = sprint_last
	# jump
	var marker_world := Vector3(0, 0.15, -6)
	var ground_img := await _grab()
	var ground := _measure_marker(ground_img, cam, marker_world, Color(1, 0, 1), 30)
	var start_y := p.global_position.y
	var peak_y := start_y
	var air_frames := 0
	var frozen_img: Image = null
	var apex := {"ok": false}
	Input.action_press("jump")
	await get_tree().physics_frame
	Input.action_release("jump")
	for i in int(2.0 / dt):
		await get_tree().physics_frame
		air_frames += 1
		peak_y = maxf(peak_y, p.global_position.y)
		if frozen_img == null and p.velocity.y <= 0.0 and not p.is_on_floor():
			p.process_mode = Node.PROCESS_MODE_DISABLED  # freeze at the apex to photograph it
			frozen_img = await _grab()
			apex = _measure_marker(frozen_img, cam, marker_world, Color(1, 0, 1), 220)  # predicted at capture time
			p.process_mode = Node.PROCESS_MODE_INHERIT
		if p.is_on_floor() and i > 3:
			break
	var v := p.jump_velocity
	var g := PlayerController.GRAVITY
	details["jump_peak_height_m_measured"] = peak_y - start_y
	details["jump_peak_height_m_analytic"] = v * v / (2.0 * g)
	details["jump_airtime_s_measured"] = float(air_frames) * dt
	details["jump_airtime_s_analytic"] = 2.0 * v / g
	if frozen_img != null:
		_keep("V07_jump_apex", frozen_img)
		if bool(ground["ok"]) and bool(apex["ok"]):
			details["marker_y_px_on_ground"] = (ground["meas"] as Vector2).y
			details["marker_y_px_at_apex"] = (apex["meas"] as Vector2).y
			details["visual_rise_px_at_apex"] = (apex["meas"] as Vector2).y - (ground["meas"] as Vector2).y
			details["apex_projection_error_px"] = apex["err"]
			details["visual_rise_percent_of_screen_height"] = 100.0 * ((apex["meas"] as Vector2).y - (ground["meas"] as Vector2).y) / float(_size.y)
	_keep("V07_ground", ground_img)
	for action in ["move_forward", "sprint", "jump"]:
		Input.action_release(action)
	var verdict := AuditReport.PASS
	var suspect := "physics"
	var note := "Numeros de locomocion medidos sobre el jugador real; el salto se fotografia en el apice y se compara el desplazamiento visual."
	if absf(steady_walk - p.walk_speed) > 0.05 * p.walk_speed or absf(float(details["jump_peak_height_m_measured"]) - float(details["jump_peak_height_m_analytic"])) > 0.08:
		verdict = AuditReport.FAIL
		note = "La velocidad o la altura de salto medidas no coinciden con los parametros declarados."
	report.add_result("V07", "Locomocion y salto (fisica + imagen)", suspect, verdict, details, note)


# --------------------------------------------------------------------------------------------------
# V08: viewmodel
# --------------------------------------------------------------------------------------------------

func _v08_viewmodel() -> void:
	_new_set(Color(0.05, 0.05, 0.08))
	var p := _spawn_player()
	await _physics_frames(6)
	var rig := p.get_node("ViewModelRig") as WeaponPresentationController
	var model := rig.get_view_model()
	var wcam := rig.get_weapon_camera()
	var magenta := Color(1, 0, 1)
	model.set_debug_material(AuditProps.unlit(magenta))
	var depth := model.get_depth_range(wcam)
	var details := {
		"weapon_camera_fov_deg": wcam.fov, "weapon_camera_near_m": wcam.near,
		"weapon_nearest_point_depth_m": depth.x, "weapon_farthest_point_depth_m": depth.y,
		"near_plane_clearance_m": depth.x - wcam.near,
		"weapon_clipped_by_near_plane": depth.x < wcam.near * 1.5,
		"world_camera_fov_deg": _player_camera(p).fov,
	}
	var failures := PackedStringArray()
	var warnings := PackedStringArray()
	if depth.x < wcam.near * 1.5:
		failures.append("el arma toca el plano near (%.3f m, near %.3f m)" % [depth.x, wcam.near])
	var sizes: Array[Vector2i] = [Vector2i(_size.x, _size.y), Vector2i(int(round(float(_size.y) * 16.0 / 9.0)) & ~1, _size.y), Vector2i(int(round(float(_size.y) * 20.0 / 9.0)) & ~1, _size.y)]
	var names: Array[String] = ["native", "16_9", "20_9"]
	var original := Vector2i(_size)
	for i in sizes.size():
		if i > 0 and sizes[i] == sizes[0]:
			continue
		_viewport.size = sizes[i]
		_size = sizes[i]
		await get_tree().process_frame
		var img := await _grab(4)
		var f := ImageProbe.find_color(img, magenta, 0.25, Rect2i(), 2)
		var key := "aspect_%s" % names[i]
		var screen_area := float(_size.x * _size.y)
		if not bool(f["found"]):
			failures.append("%s: el arma no aparece en la imagen compuesta" % key)
			continue
		var bb: Rect2i = f["bbox"]
		var pct := 100.0 * float(f["count"]) / screen_area
		var predicted := model.get_screen_bounds(wcam)
		var to_composite := Vector2(_size) / Vector2(wcam.get_viewport().size)  # the weapon target may be smaller than the screen
		predicted = Rect2(predicted.position * to_composite, predicted.size * to_composite)
		details["%s_size" % key] = "%dx%d" % [_size.x, _size.y]
		details["%s_weapon_area_percent" % key] = pct
		details["%s_weapon_bbox" % key] = str(bb)
		details["%s_weapon_center_x_fraction" % key] = (float(bb.position.x) + float(bb.size.x) * 0.5) / float(_size.x)
		details["%s_predicted_vs_measured_bbox_error_px" % key] = maxf(absf(predicted.intersection(Rect2(Vector2.ZERO, Vector2(_size))).position.x - float(bb.position.x)), absf(predicted.intersection(Rect2(Vector2.ZERO, Vector2(_size))).end.y - float(bb.end.y)))
		details["%s_touches_screen_edge" % key] = bb.position.x <= 1 or bb.position.y <= 1 or bb.end.x >= _size.x - 1 or bb.end.y >= _size.y - 1
		if pct < 1.0 or pct > 9.0:
			warnings.append("%s: el arma ocupa %.1f%% de la pantalla (esperado 1-9 %%)" % [key, pct])
		# overlap with the touch controls: magenta pixels inside any control circle
		var overlapped := PackedStringArray()
		for circle in MobileControls.get_control_circles(Vector2(_size)):
			var c: Vector2 = circle["center"]
			var r: float = circle["radius"]
			var hit := ImageProbe.find_color(img, magenta, 0.25, Rect2i(int(c.x - r), int(c.y - r), int(r * 2.0), int(r * 2.0)), 2)
			if int(hit["count"]) > 40:
				overlapped.append(String(circle["name"]))
		details["%s_overlapped_controls" % key] = ", ".join(overlapped) if not overlapped.is_empty() else "none"
		if not overlapped.is_empty():
			warnings.append("%s: el arma queda bajo los controles %s" % [key, ", ".join(overlapped)])
		if names[i] == "20_9" or (i == 0 and sizes.size() == 1):
			_keep("V08_weapon_composed_%s" % names[i], img)
		elif names[i] == "16_9":
			_keep("V08_weapon_composed_16_9", img)
	_viewport.size = original
	_size = original
	await get_tree().process_frame
	model.clear_debug_material()
	var normal := await _grab(4)
	_keep("V08_weapon_real_materials", normal)
	var verdict := AuditReport.PASS
	var note := "Camara de arma independiente (FOV %.0f, near %.3f): el arma queda a %.2f m del ojo como minimo, sin tocar el plano near, completa en pantalla y sin solapar los controles." % [wcam.fov, wcam.near, depth.x]
	if not failures.is_empty():
		verdict = AuditReport.FAIL
		note = "Fallos: %s." % "; ".join(failures)
	elif not warnings.is_empty():
		verdict = AuditReport.WARN
		note = "Avisos: %s." % "; ".join(warnings)
	report.add_result("V08", "Viewmodel (arma) y deformacion de perspectiva", "camera", verdict, details, note)


# --------------------------------------------------------------------------------------------------
# V09: shot feedback
# --------------------------------------------------------------------------------------------------

func _v09_shot_feedback() -> void:
	_new_set(Color(0.05, 0.06, 0.09), Color(0.48, 0.54, 0.68), 0.35)
	var light := DirectionalLight3D.new()
	light.basis = Basis.from_euler(Vector3(deg_to_rad(-55.0), deg_to_rad(-25.0), 0.0))
	light.light_energy = 1.2
	_set.add_child(light)
	var p := _spawn_player()
	AuditProps.box(_set, Vector3(0, 2, -6), Vector3(8, 4, 0.5), AuditProps.lit(Color(0.4, 0.45, 0.55)), true)
	await _physics_frames(8)
	var cam := _player_camera(p)
	var weapon := p.get_node("Head/Camera3D/PulseRifle") as HitscanWeapon
	var flash := _find_flash(p)
	var dry_events: Array[int] = [0]
	weapon.dry_fired.connect(func() -> void: dry_events[0] += 1)
	# --- reference frames (no shot): baseline luminance and noise of the measurement regions ---
	var muzzle_px := _muzzle_screen_position(p, cam)
	var impact_px := Vector2(float(_size.x) * 0.5, float(_size.y) * 0.5)  # crosshair: the ray hits the wall here
	var flash_rect := Rect2i(int(muzzle_px.x) - 70, int(muzzle_px.y) - 70, 140, 140)
	var wide_rect := Rect2i(int(muzzle_px.x) - 210, int(muzzle_px.y) - 210, 420, 420)
	var impact_rect := Rect2i(int(impact_px.x) - 45, int(impact_px.y) - 45, 90, 90)
	var tracer_rect := Rect2i(int(minf(muzzle_px.x, impact_px.x)), int(minf(muzzle_px.y, impact_px.y)), int(absf(impact_px.x - muzzle_px.x)) + 1, int(absf(impact_px.y - muzzle_px.y)) + 1)
	var refs: Array[Image] = []
	for i in 3:
		var r := await _grab(1 if i > 0 else 3)
		if r != null:
			refs.append(r)
	var ctx := {"fire_t_us": 0, "activated": false, "effect_duration_us": int(round((flash.duration if flash != null else 0.06) * 1e6)),
		"baseline_noise": 0.0, "roi_inside": Rect2i(Vector2i.ZERO, _size).has_point(Vector2i(muzzle_px)), "ref_draws": refs.size()}
	var a1: Image = refs[0] if not refs.is_empty() else null
	var base_luma := 0.0
	var base_wide := 0.0
	var baseline := 0.0
	if a1 != null:
		for r in refs:
			base_luma += ImageProbe.luma(ImageProbe.mean_color(r, flash_rect, 2)) / refs.size()
			var wc := wide_rect.intersection(Rect2i(Vector2i.ZERO, _size))
			base_wide += ImageProbe.luma(ImageProbe.mean_color(r.get_region(wc), Rect2i(Vector2i.ZERO, wc.size), 2)) / refs.size()
		for i in range(1, refs.size()):
			baseline = maxf(baseline, ImageProbe.diff_fraction(refs[0], refs[i], 0.02, 2))
		ctx["baseline_noise"] = baseline
	var ammo_before := weapon.magazine_ammo
	var t_fire := Time.get_ticks_usec()
	ctx["fire_t_us"] = t_fire
	weapon.fire()
	var t_after_fire := Time.get_ticks_usec()
	ctx["activated"] = flash != null and flash.is_playing()
	var ammo_after := weapon.magazine_ammo
	# --- sequence: one sample per DRAWN frame, covering the effect and what follows it (no retries, no resampling) ---
	# Capture is kept cheap (timestamps + state + a crop): the pixel analysis runs AFTER the sequence, so the instrument
	# does not slow the very frames it observes.
	var bounds := Rect2i(Vector2i.ZERO, _size)
	var wide_c := wide_rect.intersection(bounds)
	var captured: Array = []
	var calm := 0
	while captured.size() < SEQ_MAX_FRAMES and a1 != null and not _aborting():
		var cap := await _capture_frame(flash)
		if not bool(cap["drawn"]) or cap["img"] == null:
			break
		var img: Image = cap["img"]
		cap["wide"] = img.get_region(wide_c) if wide_c.size.x > 0 and wide_c.size.y > 0 else null
		cap["full"] = img if captured.size() < SEQ_DETAIL_FRAMES or bool(cap["active"]) else null  # full frames only where needed
		cap["img"] = null
		captured.append(cap)
		calm = 0 if bool(cap["active"]) else calm + 1
		if calm >= SEQ_CALM_FRAMES and int(cap["t_us"]) - t_fire >= int(ctx["effect_duration_us"]) * 2:
			break
	# --- analysis (no timing pressure from here on) ---
	var samples: Array = []
	var best_img: Image = null
	var first_img: Image = null
	var best_gain := -1.0
	var impact_diff := 0.0
	var tracer_diff := 0.0
	var whole := 0.0
	var ref_wide: Image = a1.get_region(wide_c) if a1 != null and wide_c.size.x > 0 and wide_c.size.y > 0 else null
	var flash_local := Rect2i(flash_rect.position - wide_c.position, flash_rect.size)
	for i in captured.size():
		var cap: Dictionary = captured[i]
		var crop: Image = cap["wide"]
		if crop == null or ref_wide == null:
			continue
		var gain := ImageProbe.luma(ImageProbe.mean_color(crop, flash_local, 2)) - base_luma
		var m := {"phase": "post", "t_us": int(cap["t_us"]), "t_rel_us": int(cap["t_us"]) - t_fire, "engine_frame": int(cap["engine_frame"]), "draw_id": int(cap["draw_id"]),
			"active": bool(cap["active"]), "light": float(cap["light"]), "luma": base_luma + gain, "gain": gain,
			"diff": ImageProbe.diff_fraction_in(ref_wide, crop, flash_local, 0.05),
			"wide_gain": ImageProbe.luma(ImageProbe.mean_color(crop, Rect2i(Vector2i.ZERO, crop.get_size()), 2)) - base_wide,
			"impact_diff": 0.0, "tracer_diff": 0.0}
		var full: Image = cap["full"]
		if i < SEQ_DETAIL_FRAMES and full != null:  # the large regions are measured only where impact/tracer can live (cost bound)
			m["impact_diff"] = ImageProbe.diff_fraction_in(a1, full, impact_rect, 0.05)
			m["tracer_diff"] = ImageProbe.diff_fraction_in(a1, full, tracer_rect, 0.05)
			impact_diff = maxf(impact_diff, float(m["impact_diff"]))
			tracer_diff = maxf(tracer_diff, float(m["tracer_diff"]))
			whole = maxf(whole, ImageProbe.diff_fraction(a1, full, 0.02, 4))
		samples.append(m)
		if first_img == null and full != null:
			first_img = full
		if gain > best_gain and full != null:
			best_gain = gain
			best_img = full
	var judged: Dictionary = Flash.evaluate(samples, ctx)
	var prov := {"fps_cap": Engine.max_fps, "viewport_px": str(_size), "weapon_viewport_px": str(_weapon_viewport_size(p)), "muzzle_px": str(muzzle_px),
		"flash_roi": str(flash_rect), "wide_roi": str(wide_rect), "impact_roi": str(impact_rect), "tracer_roi": str(tracer_rect),
		"effect_duration_us": ctx["effect_duration_us"], "fire_to_return_us": t_after_fire - t_fire, "activated_after_fire": ctx["activated"],
		"baseline_luma": "%.5f" % base_luma, "baseline_noise": "%.5f" % baseline, "thresholds": "gain>=%.3f diff>noise+%.3f" % [Flash.GAIN_MIN, Flash.DIFF_MARGIN],
		"renderer": RenderingServer.get_current_rendering_driver_name(), "flash_node": String(flash.get_path()) if flash != null else "NONE"}
	_extra_files["V09_timeline.csv"] = Flash.to_csv(samples, prov)
	_keep("V09_before_shot", a1)
	_keep("V09_first_frame_after_shot", first_img)
	_keep("V09_peak_flash_frame", best_img)
	# dry fire: the image must not change, the dry event must fire
	var settled := await _grab(20)
	weapon.magazine_ammo = 0
	weapon._next_dry_time_usec = 0
	weapon.fire()
	var dry := await _grab(0)
	var dry_diff := ImageProbe.diff_fraction(settled, dry, 0.02, 2) if settled != null and dry != null else 0.0
	var details := {
		"ammo_before": ammo_before, "ammo_after": ammo_after, "shot_registered_by_logic": ammo_after < ammo_before,
		"baseline_noise_changed_pixel_fraction": baseline,
		"muzzle_screen_px": str(muzzle_px), "weapon_viewport_px": str(_weapon_viewport_size(p)),
		"flash_class": judged["class"], "flash_cause": judged["cause"], "flash_frame_rate_dependent": judged["frame_rate_dependent"],
		"flash_samples": judged["samples"], "flash_missed_draws": judged.get("missed_draws", 0), "flash_active_samples": judged["active_samples"], "flash_peak_gain": judged["peak_gain"],
		"flash_peak_gain_t_rel_us": judged["peak_gain_t_rel_us"], "frame_interval_median_us": judged["median_interval_us"], "capture_window_us": judged["window_us"],
		"flash_region_luma_gain": judged["peak_gain"], "flash_region_changed_fraction": judged.get("peak_diff", 0.0),
		"impact_region_changed_fraction": impact_diff, "tracer_region_changed_fraction": tracer_diff,
		"whole_frame_changed_fraction": whole,
		"dry_fire_event_received": dry_events[0] == 1, "dry_fire_changed_fraction": dry_diff,
	}
	var failures := PackedStringArray()
	var warnings := PackedStringArray()
	var invalid := PackedStringArray()
	if ammo_after >= ammo_before:
		failures.append("el disparo no se registro")
	var cls := String(judged["class"])
	var flash_verdict := Flash.verdict_for(cls)
	if flash_verdict == "SKIP":
		invalid.append("captura del fogonazo no valida (%s: %s)" % [cls, judged["cause"]])
	elif flash_verdict == "FAIL":
		failures.append("fogonazo: %s%s" % [judged["cause"], " [dependiente de la frecuencia de frames]" if bool(judged["frame_rate_dependent"]) else ""])
	if samples.size() >= Flash.MIN_SAMPLES and impact_diff <= baseline + 0.002:
		failures.append("impacto no visible en la superficie")
	if samples.size() >= Flash.MIN_SAMPLES and tracer_diff <= baseline + 0.002:
		warnings.append("tracer no detectado")
	if dry_events[0] != 1:
		failures.append("disparo seco sin evento")
	if dry_diff > baseline + 0.0005:
		failures.append("el disparo seco cambia la imagen")
	var verdict := Flash.combine_verdict(failures.size(), invalid.size(), warnings.size())
	var suspect := "feedback"
	var note := "Se dispara por la interfaz interna y se capturan TODOS los frames dibujados desde el disparo (marcas de tiempo monotonicas, estado del efecto al dibujar); el fogonazo se juzga sobre la secuencia, sin reintentos. Disparo seco: la imagen no debe cambiar."
	match verdict:
		"FAIL":
			note = "Fallos: %s. Municion %d -> %d, %d frames dibujados analizados (ruido base %.4f%%).%s" % [", ".join(failures), ammo_before, ammo_after, samples.size(), baseline * 100.0,
				" Ademas, captura del fogonazo no concluyente: %s." % "; ".join(invalid) if not invalid.is_empty() else ""]
		"SKIP":
			suspect = "instrument"
			note = "INCONCLUSA: %s. No es un fallo del juego ni un PASS; no se reintenta." % "; ".join(invalid)
		"WARN":
			note = "Avisos: %s." % ", ".join(warnings)
	report.add_result("V09", "Feedback visual del disparo", suspect, verdict, details, note)


func _find_flash(root: Node) -> MuzzleFlash:
	if root is MuzzleFlash:
		return root as MuzzleFlash
	for child in root.get_children():
		var f := _find_flash(child)
		if f != null:
			return f
	return null


## Size of the viewport that renders the weapon (its own SubViewport, ADR-0013); the muzzle is projected in ITS pixels.
func _weapon_viewport_size(p: PlayerController) -> Vector2:
	var weapon_cam := p.find_child("WeaponCamera", true, false) as Camera3D
	return Vector2(weapon_cam.get_viewport().size) if weapon_cam != null and weapon_cam.get_viewport() != null else Vector2(_size)


## One drawn frame: the effect state is read INSIDE frame_post_draw (what was actually rendered), with a monotonic
## timestamp and the render/engine frame counters; then the image is read back. {drawn: false} if no draw arrives.
func _capture_frame(flash: MuzzleFlash) -> Dictionary:
	var st := {"drawn": false, "active": false, "light": 0.0, "t_us": 0, "draw_id": 0, "engine_frame": 0, "img": null}
	var on_draw := func() -> void:
		st["drawn"] = true
		st["t_us"] = Time.get_ticks_usec()
		st["draw_id"] = Engine.get_frames_drawn()
		st["engine_frame"] = Engine.get_process_frames()
		if flash != null and is_instance_valid(flash):
			st["active"] = flash.is_playing()
			var l := flash.get_node_or_null("Light") as OmniLight3D
			st["light"] = l.light_energy if l != null else 0.0
	RenderingServer.frame_post_draw.connect(on_draw, CONNECT_ONE_SHOT)
	var waited := 0
	while not bool(st["drawn"]) and waited < 8:
		await get_tree().process_frame
		waited += 1
	if RenderingServer.frame_post_draw.is_connected(on_draw):
		RenderingServer.frame_post_draw.disconnect(on_draw)
	if bool(st["drawn"]):
		var tex := _viewport.get_texture()
		var img: Image = tex.get_image() if tex != null else null
		if img != null and not img.is_empty():
			if img.get_format() != Image.FORMAT_RGBA8:
				img.convert(Image.FORMAT_RGBA8)
			st["img"] = img
	return st


## Screen position of the muzzle in the sandbox viewport. The muzzle node lives under the weapon or its viewmodel.
func _muzzle_screen_position(p: PlayerController, cam: Camera3D) -> Vector2:
	var muzzle := p.find_child("Muzzle", true, false) as Node3D
	if muzzle == null:
		return Vector2(float(_size.x) * 0.7, float(_size.y) * 0.8)
	var view_cam := muzzle.get_viewport().get_camera_3d()
	var weapon_cam := p.find_child("WeaponCamera", true, false) as Camera3D
	if weapon_cam != null:
		return Flash.to_host_px(weapon_cam.unproject_position(muzzle.global_position), Vector2(weapon_cam.get_viewport().size), Vector2(_size))
	return (view_cam if view_cam != null else cam).unproject_position(muzzle.global_position)


# --------------------------------------------------------------------------------------------------
# V10: texture filtering
# --------------------------------------------------------------------------------------------------

func _v10_texture_filtering() -> void:
	_new_set(Color(0.1, 0.1, 0.12))
	var cam := _ref_camera(REF_FOV, Vector3(0, 1.58, 0))
	cam.rotation_degrees.x = -10.0
	var tex := AuditProps.checker_texture(8, 256, Color(0.15, 0.15, 0.15), Color(0.85, 0.85, 0.85))
	var plane := MeshInstance3D.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(200, 200)
	plane.mesh = mesh
	var mat := AuditProps.unlit(Color.WHITE)
	mat.albedo_texture = tex
	mat.uv1_scale = Vector3(100, 100, 1)
	plane.material_override = mat
	_set.add_child(plane)
	var horizon := cam.unproject_position(Vector3(0, 0, -90)).y
	var far_rect := Rect2i(0, int(horizon) + 2, _size.x, maxi(int(_size.y * 0.06), 8))
	var near_rect := Rect2i(0, int(_size.y * 0.88), _size.x, int(_size.y * 0.1))
	var modes := {
		"nearest": BaseMaterial3D.TEXTURE_FILTER_NEAREST,
		"linear_mipmaps": BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS,
		"anisotropic": BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC,
	}
	var far_std := {}
	var details := {"horizon_row_px": horizon}
	for mode_name in modes:
		mat.texture_filter = modes[mode_name]
		var img := await _grab()
		far_std[mode_name] = ImageProbe.stddev_luma(img, far_rect, 1)
		details["far_band_luma_stddev_%s" % mode_name] = far_std[mode_name]
		details["near_band_luma_stddev_%s" % mode_name] = ImageProbe.stddev_luma(img, near_rect, 1)
		_keep("V10_checker_%s" % mode_name, img)
	var improved := float(far_std["linear_mipmaps"]) < float(far_std["nearest"]) * 0.8
	details["mipmaps_reduce_far_aliasing"] = improved
	details["project_anisotropic_level"] = report.meta.get("anisotropic_level", "?")
	details["project_msaa_3d"] = report.meta.get("msaa_3d", "?")
	var verdict := AuditReport.PASS if improved else AuditReport.WARN
	var note := "Suelo ajedrezado en fuga: con mipmaps el fondo debe quedar mas estable que con 'nearest'. Mide si el renderer filtra texturas (el juego actual no usa ninguna)."
	report.add_result("V10", "Filtrado de texturas y aliasing", "renderer", verdict, details, note)


# --------------------------------------------------------------------------------------------------
# V12: the scene as shipped
# --------------------------------------------------------------------------------------------------

func _v12_game_scene() -> void:
	_new_set()
	# Instantiate main.tscn WITHOUT adding it to the tree: scripts' _ready never runs, but the resources and
	# nodes (environment, light, arena) are exactly the shipped ones.
	var main_inst := (load(MAIN_SCENE) as PackedScene).instantiate()
	var we := main_inst.get_node("WorldEnvironment") as WorldEnvironment
	var light := main_inst.get_node("DirectionalLight3D") as DirectionalLight3D
	var arena := main_inst.get_node("TestArena")
	main_inst.remove_child(we)
	main_inst.remove_child(light)
	main_inst.remove_child(arena)
	main_inst.free()
	var neutral := _set.get_child(0)
	_set.remove_child(neutral)  # the shipped environment replaces the neutral one
	neutral.free()
	_set.add_child(we)
	_set.add_child(light)
	_set.add_child(arena)
	var p := arena.get_node("Player") as PlayerController
	p.remove_from_group("player")
	await _physics_frames(10)
	var mesh_count := 0
	var textured := 0
	var unshaded := 0
	var materials := {}
	for node in arena.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		mesh_count += 1
		var mat: Material = mi.get_active_material(0)
		if mat is BaseMaterial3D:
			var bm := mat as BaseMaterial3D
			materials[bm.get_instance_id()] = true
			if bm.albedo_texture != null:
				textured += 1
			if bm.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
				unshaded += 1
	var details := {"meshes": mesh_count, "distinct_materials": materials.size(), "textured_meshes": textured,
		"unshaded_meshes": unshaded, "camera_fov_deg": _player_camera(p).fov}
	var views: Array[Dictionary] = [
		{"name": "forward", "yaw": 0.0, "pitch": 0.0},
		{"name": "right_90", "yaw": 90.0, "pitch": 0.0},
		{"name": "back_180", "yaw": 90.0, "pitch": 0.0},
		{"name": "left_270", "yaw": 90.0, "pitch": 0.0},
		{"name": "down_60", "yaw": 0.0, "pitch": -60.0},
		{"name": "up_40", "yaw": 0.0, "pitch": 40.0},
	]
	var colors_sum := 0
	var luma_sum := 0.0
	for view in views:
		if float(view["yaw"]) != 0.0:
			p.apply_look(Vector2(-deg_to_rad(float(view["yaw"])) / PlayerController.MOUSE_SENSITIVITY, 0.0))
		_set_pitch(p, float(view["pitch"]))
		var img := await _grab()
		var mean := ImageProbe.mean_color(img, Rect2i(), 4)
		var colors := ImageProbe.distinct_colors(img, 4, 4)
		colors_sum += colors
		luma_sum += ImageProbe.luma(mean)
		details["view_%s_mean_luma" % view["name"]] = ImageProbe.luma(mean)
		details["view_%s_stddev_luma" % view["name"]] = ImageProbe.stddev_luma(img, Rect2i(), 4)
		details["view_%s_distinct_colors_4bit" % view["name"]] = colors
		_keep("V12_game_%s" % view["name"], img)
	details["average_distinct_colors_4bit"] = float(colors_sum) / views.size()
	details["average_luma"] = luma_sum / views.size()
	var verdict := AuditReport.INFO
	var note := "La escena tal como se distribuye, renderizada de verdad. Informativo."
	if textured == 0:
		verdict = AuditReport.WARN
		note = "Ninguna malla del nivel usa textura: todo es color plano (%d materiales para %d mallas). Con FOV abierto y sin detalle, el aspecto 'plano/Doom' es de contenido, no del renderer." % [materials.size(), mesh_count]
	report.add_result("V12", "Escena real del juego (materiales y aspecto)", "material", verdict, details, note)


# --------------------------------------------------------------------------------------------------
# Frame timing, output
# --------------------------------------------------------------------------------------------------

func _add_frame_timing() -> void:
	var raw := PackedInt64Array()
	for i in range(5, _frame_us.size()):  # the first frames include scene start-up
		raw.append(_frame_us[i])
	if raw.is_empty():
		report.add_result("V13", "Tiempo de frame durante la auditoria", "renderer", AuditReport.SKIP, {}, "Sin muestras.")
		return
	var sorted := raw.duplicate()
	sorted.sort()
	var sum := 0
	for v in raw:
		sum += v
	var avg_us := sum / raw.size()
	var p95_us := Profiler.percentile_us(sorted, 95)  # nearest-rank, same function as PerformanceProfiler / V17
	var verdict := AuditReport.INFO
	var note := "Mide el coste de la propia auditoria (3D + capturas), con intervalos enteros en microsegundos del reloj monotonico. Informativo."
	if _is_software_renderer():
		note += " Render por software: no es representativo de ningun telefono."
	elif avg_us > 33000:
		verdict = AuditReport.WARN
		note += " Media por encima de 33 ms: el dispositivo rinde por debajo de 30 FPS."
	var csv := PackedStringArray(["# V13 frame intervals during the audit (monotonic clock, integer microseconds, first 5 frames dropped)", "sample,interval_us"])
	for i in raw.size():
		csv.append("%d,%d" % [i, raw[i]])
	_extra_files["V13_intervals_us.csv"] = "\n".join(csv) + "\n"
	report.add_result("V13", "Tiempo de frame durante la auditoria", "renderer", verdict, {
		"frames_sampled": raw.size(), "avg_us": avg_us, "p95_us": p95_us, "max_us": sorted[sorted.size() - 1],
		"avg_ms": float(avg_us) / 1000.0, "p95_ms": float(p95_us) / 1000.0, "max_ms": float(sorted[sorted.size() - 1]) / 1000.0,
		"avg_fps": 1e6 / maxf(float(avg_us), 1.0),
	}, note)


func _merged_extras(base: Dictionary) -> Dictionary:
	var d := base.duplicate()
	d.merge(_extra_files, true)
	return d


func _release_inputs() -> void:
	for action in ["move_forward", "move_back", "move_backward", "move_left", "move_right", "sprint", "jump", "fire", "reload"]:
		if InputMap.has_action(action):
			Input.action_release(action)


func _finish(out_dir: String) -> Dictionary:
	_release_inputs()
	Input.mouse_mode = _saved_mouse_mode
	if _viewport != null:
		_viewport.queue_free()
		_viewport = null
	await get_tree().process_frame
	await get_tree().process_frame
	if get_tree().root.has_node("EventBus"):
		EventBus.hud_refresh_requested.emit()  # sandbox nodes announced values; repaint the real HUD
	var abs_dir := ProjectSettings.globalize_path(out_dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	zip_path = DiagnosticTools.unique_path(out_dir, "visual_audit", "zip")  # ms stamp + counter: two audits never collide
	var log_tail := "\n".join(LogService.get_recent_lines(300, true)) if get_tree().root.has_node("LogService") else "(LogService no disponible)"
	var err := report.write_zip(zip_path, _merged_extras({"device.json": JSON.stringify(report.meta, "\t"), "log_tail.txt": log_tail}))
	if err != OK:
		DirAccess.remove_absolute(zip_path)  # a half-written ZIP must never be picked up by the exporter
		zip_path = ""
	# Publishing to Download/FPS/ is the DiagnosticExport service's job (background, verified, numbered).
	var export_queued := false
	if err == OK and get_tree().root.has_node("DiagnosticExport"):
		DiagnosticExport.notify_new_file(zip_path)
		export_queued = OS.has_feature("android")
	var summary := report.summary()
	if get_tree().root.has_node("LogService"):
		LogService.info("visual_audit.finished", {"zip": zip_path, "write_error": error_string(err), "overall": summary["overall"],
			"real_renderer": _real_renderer, "counts": summary["counts"]})
	return {
		"zip_path": zip_path, "write_error": err, "summary": summary, "clipboard": report.to_clipboard_summary(),
		"export_queued": export_queued, "real_renderer": _real_renderer, "results": report.results,
	}


# --------------------------------------------------------------------------------------------------
# Small maths helpers
# --------------------------------------------------------------------------------------------------

static func _mean(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var s := 0.0
	for v in values:
		s += v
	return s / values.size()


static func _spread(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var lo := values[0]
	var hi := values[0]
	for v in values:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	return hi - lo


## Same scene at several vertical FOVs and aspects. Measures, from the image, how much a world-size-constant object
## is stretched at the screen periphery relative to the centre, and reports the horizontal FOV (analytic).
func _v13_fov_compare() -> void:
	_new_set()
	var p := _spawn_player()
	_hide_weapon(p)
	await _physics_frames(4)
	var cam := _player_camera(p)
	AuditProps.floor_slab(_set, 80.0, AuditProps.unlit(Color(0.25, 0.25, 0.25)))
	var depth := 6.0
	var yellow := Color(1, 1, 0)
	var fovs: Array[float] = [60.0, 65.0, 75.0]
	var aspects := {"16_9": 16.0 / 9.0, "20_9": 20.0 / 9.0}
	var details := {}
	var original := Vector2i(_size)
	var original_fov := cam.fov
	var worst_stretch := 0.0
	var stretch_default := 0.0
	for key in aspects:
		var w := int(round(float(original.y) * float(aspects[key]))) & ~1
		_viewport.size = Vector2i(w, original.y)
		_size = Vector2i(w, original.y)
		for fov in fovs:
			cam.fov = fov
			for c in _set.get_children():
				if c is MeshInstance3D and c.name.begins_with("FovMarker"):
					c.queue_free()
			await get_tree().process_frame
			var angles: Array[float] = [0.0, 30.0]
			for a in angles:
				var world: Vector3 = cam.global_transform * Vector3(depth * sin(deg_to_rad(a)), 0.0, -depth * cos(deg_to_rad(a)))
				var m := AuditProps.marker(_set, world, yellow, 0.6)
				m.name = "FovMarker%d" % int(a)
			var img := await _grab(3)
			var widths := {}
			for a in angles:
				var world: Vector3 = cam.global_transform * Vector3(depth * sin(deg_to_rad(a)), 0.0, -depth * cos(deg_to_rad(a)))
				if cam.is_position_behind(world):
					continue
				var pred := cam.unproject_position(world)
				if pred.x < 8.0 or pred.x > float(_size.x) - 8.0:
					details["fov%d_%s_marker_%d_offscreen" % [int(fov), key, int(a)]] = true
					continue
				var f := ImageProbe.find_color(img, yellow, 0.25, Rect2i(int(pred.x) - 120, int(pred.y) - 120, 240, 240), 1)
				if bool(f["found"]):
					widths[a] = float((f["bbox"] as Rect2i).size.x)
			var tag := "fov%d_%s" % [int(fov), key]
			details[tag + "_hfov_deg"] = FovMath.horizontal_from_vertical(fov, float(aspects[key]))
			if widths.has(0.0) and widths.has(30.0) and float(widths[0.0]) > 0.0:
				var stretch := float(widths[30.0]) / float(widths[0.0])
				details[tag + "_marker_width_30deg_vs_center"] = stretch
				worst_stretch = maxf(worst_stretch, stretch)
				if int(fov) == int(FovMath.DEFAULT_VERTICAL) and key == "20_9":
					stretch_default = stretch
			if int(fov) == 60 or int(fov) == 75:
				_keep("V14_%s" % tag, img)
	_viewport.size = original
	_size = original
	cam.fov = original_fov
	await get_tree().process_frame
	details["default_vertical_fov"] = FovMath.DEFAULT_VERTICAL
	details["worst_marker_stretch_30deg"] = worst_stretch
	var verdict := AuditReport.INFO
	var note := "Comparacion medida en imagen. FOV vertical por defecto %d (hFOV %.0f a 16:9, %.0f a 20:9). Estiramiento de un objeto a 30 grados fuera de eje respecto al centro: peor caso x%.2f." % [int(FovMath.DEFAULT_VERTICAL), FovMath.horizontal_from_vertical(FovMath.DEFAULT_VERTICAL, 16.0 / 9.0), FovMath.horizontal_from_vertical(FovMath.DEFAULT_VERTICAL, 20.0 / 9.0), worst_stretch]
	if FovMath.horizontal_from_vertical(GameSettings.vertical_fov, 20.0 / 9.0) > 105.0:
		verdict = AuditReport.WARN
		note += " El FOV horizontal a 20:9 supera 105 grados."
	elif details.size() > 3:
		verdict = AuditReport.PASS
	report.add_result("V14", "Comparacion de FOV (60/65/75) en 16:9 y 20:9", "camera", verdict, details, note)


## Window versus game viewport: black bars (aspect=keep) show up as a visible-rect aspect that differs from the window's.
## Also checks that every touch control fits inside the display safe area for several aspects.
func _v15_viewport() -> void:
	var root := get_tree().root
	var window_px := Vector2(root.size)
	var visible := root.get_visible_rect()
	var window_aspect := window_px.x / maxf(window_px.y, 1.0)
	var visible_aspect := visible.size.x / maxf(visible.size.y, 1.0)
	var safe := SafeArea.get_rect(root)
	var details := {
		"window_px": "%dx%d" % [root.size.x, root.size.y],
		"window_aspect": window_aspect,
		"game_visible_rect": str(visible),
		"game_visible_aspect": visible_aspect,
		"content_scale_mode": root.content_scale_mode,
		"content_scale_aspect": root.content_scale_aspect,
		"project_stretch_aspect": str(ProjectSettings.get_setting("display/window/stretch/aspect", "keep")),
		"safe_area_rect": str(safe),
		"safe_area_fraction": (safe.size.x * safe.size.y) / maxf(visible.size.x * visible.size.y, 1.0),
	}
	var bar_fraction := 0.0
	if absf(window_aspect - visible_aspect) > 0.02:
		bar_fraction = 1.0 - minf(window_aspect, visible_aspect) / maxf(window_aspect, visible_aspect)
	details["black_bar_fraction_estimate"] = bar_fraction
	var outside := PackedStringArray()
	for aspect_name in ["16_9", "19_5_9", "20_9", "21_9", "4_3"]:
		var aspect := {"16_9": 16.0 / 9.0, "19_5_9": 19.5 / 9.0, "20_9": 20.0 / 9.0, "21_9": 21.0 / 9.0, "4_3": 4.0 / 3.0}[aspect_name] as float
		var size := Vector2(720.0 * aspect, 720.0)
		for circle in MobileControls.get_control_circles(size):
			var c: Vector2 = circle["center"]
			var r: float = circle["radius"]
			if c.x - r < 0.0 or c.y - r < 0.0 or c.x + r > size.x or c.y + r > size.y:
				outside.append("%s:%s" % [aspect_name, circle["name"]])
	details["controls_outside_screen"] = ", ".join(outside) if not outside.is_empty() else "none"
	var verdict := AuditReport.PASS
	var note := "La ventana (%.2f) y el viewport del juego (%.2f) tienen el mismo aspecto: no hay barras negras." % [window_aspect, visible_aspect]
	if bar_fraction > 0.0:
		verdict = AuditReport.WARN
		note = "Ventana %.2f vs juego %.2f: barras negras de ~%.0f%% del ancho/alto. Con stretch/aspect=keep el juego no ocupa la pantalla; usar expand." % [window_aspect, visible_aspect, bar_fraction * 100.0]
	if not outside.is_empty():
		verdict = AuditReport.WARN
		note += " Controles fuera de pantalla: %s." % ", ".join(outside)
	report.add_result("V15", "Viewport, aspecto y zona segura", "camera", verdict, details, note)


## Touch look through the real conversion: how far a full-width and a full-height swipe turn the camera.
func _v16_touch_look() -> void:
	var details := {
		"touch_degrees_per_screen_height_x": GameSettings.touch_degrees_x,
		"touch_degrees_per_screen_height_y": GameSettings.touch_degrees_y,
		"touch_smoothing": GameSettings.touch_smoothing,
		"mouse_radians_per_pixel": GameSettings.mouse_sensitivity,
	}
	var worst := 0.0
	for entry in [["16_9", 16.0 / 9.0], ["20_9", 20.0 / 9.0]]:
		var h := 720.0
		var w := h * float(entry[1])
		var full_width := rad_to_deg(TouchLook.to_radians(Vector2(w, 0.0), h, GameSettings.touch_degrees_x, GameSettings.touch_degrees_y).x)
		var full_height := rad_to_deg(TouchLook.to_radians(Vector2(0.0, h), h, GameSettings.touch_degrees_x, GameSettings.touch_degrees_y).y)
		details["full_width_swipe_deg_%s" % entry[0]] = full_width
		details["full_height_swipe_deg_%s" % entry[0]] = full_height
		worst = maxf(worst, full_width)
	var verdict := AuditReport.PASS
	var note := "Un barrido de ancho completo gira como maximo %.0f grados (antes ~132 a 16:9 y dependiente de la resolucion). Sensibilidad en grados por altura de pantalla: independiente de resolucion y aspecto, X/Y separados, sin aceleracion, suavizado desactivado. Es una conversion medida sobre el codigo real; la sensacion en el telefono la decide el usuario." % worst
	if worst > 180.0:
		verdict = AuditReport.WARN
		note += " Mas de 180 grados: probablemente demasiado."
	report.add_result("V16", "Sensibilidad tactil de la mirada", "input", verdict, details, note)


## Gameplay performance seen by PerfMonitor BEFORE the audit started (no captures, no sandbox). Empty if the game
## was not played (CLI runs, or the audit was started right after boot).
## Pre-audit gameplay series (taken first: afterwards the audit's own load pollutes the numbers). The acceptance
## criteria are NOT duplicated here: PerformanceProfiler (spec G1-G8) is the single implementation, shared with the
## full-diagnostic PERF step.
func _snapshot_gameplay_perf() -> Dictionary:
	if not get_tree().root.has_node("PerfMonitor"):
		return {}
	return get_tree().root.get_node("PerfMonitor").call("best_segment")


func _v17_gameplay_perf() -> void:
	var title := "Rendimiento de juego previo a la auditoria (sin instrumentacion)"
	var seg: Dictionary = _pre_audit_perf
	var ev: Dictionary = Profiler.evaluate(seg.get("dts", PackedInt64Array()), [])
	var info: Dictionary = seg.get("info", {})
	if ev["validity"] != "VALID":
		report.add_result("V17", title, "renderer", AuditReport.SKIP, {
			"gameplay_frames_seen": int(ev["n"]), "gameplay_duration_sec": float(ev["T_us"]) / 1e6, "required_duration_sec": 115.0,
			"validity": ev["validity"], "last_interruption": info.get("last_break", ""),
		}, "Muestra insuficiente (%s): se requieren al menos 115 s de juego continuo. No se emite PASS con sesiones cortas." % ev["validity"])
		return
	var g: Dictionary = ev["gates"]
	# Same mapping as the orchestrator's PERF step: PASS / REVIEW -> WARN / anything else -> FAIL (a failed gate is never softened).
	var verdict := AuditReport.PASS if ev["verdict_decisive"] == "PASS" else (AuditReport.WARN if ev["verdict_decisive"] == "REVIEW" else AuditReport.FAIL)
	var dts: PackedInt64Array = seg.get("dts", PackedInt64Array())
	var csv := PackedStringArray(["# V17 gameplay frame intervals (monotonic clock, integer microseconds)", "# source: %s" % seg.get("source", ""), "sample,interval_us"])
	for i in dts.size():
		csv.append("%d,%d" % [i, dts[i]])
	_extra_files["V17_intervals_us.csv"] = "\n".join(csv) + "\n"
	var details := {"gates": g, "quality_profile": str(GameSettings.quality), "source": seg.get("source", ""), "certification": ev["certification"], "spec": ev["spec"]}
	var note := "Juego medido %.1f s en %d frames: P95 %.2f ms, P99 %.2f ms, racha lenta maxima %d. Veredicto %s (%s). Perfil %s." % [
		float(ev["T_us"]) / 1e6, int(ev["n"]), float(g["G2"]["p95_us"]) / 1000.0, float(g["G3"]["p99_us"]) / 1000.0, int(g["G6"]["longest_streak"]),
		ev["verdict_decisive"], ev["certification"], str(GameSettings.quality)]
	report.add_result("V17", title, "renderer", verdict, details, note)


## Real chain on real scenes: input action -> HitscanWeapon -> raycast -> TrainingDummy.take_damage -> flash ->
## death -> removed from the image. Everything measured from state AND pixels.
func _v18_combat() -> void:
	_new_set(Color(0.05, 0.06, 0.09), Color(0.48, 0.54, 0.68), 0.35)
	var sun := DirectionalLight3D.new()
	sun.basis = Basis.from_euler(Vector3(deg_to_rad(-55.0), deg_to_rad(-25.0), 0.0))
	sun.light_energy = 1.2
	_set.add_child(sun)
	var p := _spawn_player()
	p.set_physics_process(false)  # the shooter stands still; only the weapon and the enemy are under test
	var dummy := (load("res://scenes/enemies/training_dummy.tscn") as PackedScene).instantiate() as TrainingDummy
	dummy.maximum_health = 68.0
	dummy.position = Vector3(0.0, 0.0, -5.0)  # set before it enters the tree
	_set.add_child(dummy)
	var origin := p.global_position
	dummy.set_physics_process(false)
	AuditProps.box(_set, Vector3(origin.x, 2.0, origin.z - 10.0), Vector3(8, 4, 0.5), AuditProps.lit(Color(0.4, 0.45, 0.55)), true)
	await _physics_frames(8)
	var cam := _player_camera(p)
	var weapon := p.get_node("Head/Camera3D/PulseRifle") as HitscanWeapon
	var feedback := weapon.get_node("Feedback") as WeaponFeedbackController
	var details := {}
	var before := await _grab(3)
	var at := cam.unproject_position(dummy.global_position + Vector3(0, 0.95, 0))
	var region := Rect2i(int(at.x) - 90, int(at.y) - 160, 180, 320)
	details["enemy_pixels_before"] = _count_reddish(before, region)
	_keep("V18_before_shot", before)
	var plays_before := feedback.sfx.plays
	var health_before := dummy.current_health
	weapon.fire()
	details["health_before"] = health_before
	details["health_after_first_shot"] = dummy.current_health
	details["damage_dealt"] = health_before - dummy.current_health
	details["sounds_played_first_shot"] = feedback.sfx.plays - plays_before
	var flashed := await _grab(1)
	details["flash_region_changed_fraction"] = ImageProbe.diff_fraction_in(before, flashed, region, 0.08)
	_keep("V18_enemy_hit_flash", flashed)
	await get_tree().create_timer(0.25).timeout
	weapon._next_fire_time_usec = 0
	weapon.fire()
	details["enemy_dead_after_second_shot"] = dummy.is_dead()
	details["health_after_second_shot"] = dummy.current_health
	await get_tree().create_timer(1.0).timeout
	var after := await _grab(3)
	details["enemy_pixels_after_death"] = _count_reddish(after, region)
	details["enemy_node_freed"] = not is_instance_valid(dummy)
	_keep("V18_enemy_after_death", after)
	var failures := PackedStringArray()
	if float(details["damage_dealt"]) != weapon.damage:
		failures.append("el dano aplicado (%.0f) no es el del arma (%.0f)" % [float(details["damage_dealt"]), weapon.damage])
	if int(details["enemy_pixels_before"]) < 200:
		failures.append("el enemigo no se ve en la imagen antes del disparo")
	if float(details["flash_region_changed_fraction"]) < 0.02:
		failures.append("el enemigo no reacciona visualmente al impacto")
	if not bool(details["enemy_dead_after_second_shot"]):
		failures.append("el enemigo no muere tras dano letal")
	if int(details["enemy_pixels_after_death"]) > int(details["enemy_pixels_before"]) * 0.1:
		failures.append("el enemigo sigue visible tras morir")
	if int(details["sounds_played_first_shot"]) < 2:
		failures.append("el disparo con impacto no reprodujo disparo + impacto")
	var verdict := AuditReport.PASS if failures.is_empty() else AuditReport.FAIL
	var note := "Cadena real arma -> raycast -> dano -> reaccion visual -> muerte -> desaparicion verificada con estado e imagen." if failures.is_empty() else "Fallos: " + "; ".join(failures)
	report.add_result("V18", "Combate real: disparo, dano, reaccion y muerte", "feedback", verdict, details, note)


## Pixels clearly red (the enemy's colour) inside a region; scene background and walls are blue/grey.
func _count_reddish(img: Image, region: Rect2i) -> int:
	var r := region.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var n := 0
	for y in range(r.position.y, r.end.y, 2):
		for x in range(r.position.x, r.end.x, 2):
			var c := img.get_pixel(x, y)
			if c.r > c.g + 0.2 and c.r > c.b + 0.2:
				n += 1
	return n
