class_name PauseOverlay
extends CanvasLayer
## Full-screen pause panel. Works while the tree is paused and is large enough for touch.

const LOG_LINES_TO_COPY := 200
const QUALITY_BUTTON_MIN_SIZE := Vector2(96, 72)
const SELECTED_COLOR := Color(0.1, 0.55, 0.75)
const SELECTED_BORDER := Color(0.75, 0.95, 1.0)
## Keep the menu this far inside the display's safe area (notch, rounded corners, gesture bar), in viewport units.
const LAYOUT_MARGIN := 16.0
## Never shrink the menu below this factor: smaller text would stop being readable on a phone.
const MIN_FIT_SCALE := 0.55
const CARD_WIDTH := 560.0
const CARD_BUTTON_SIZE := Vector2(176, 64)
const COLOR_OK := Color(0.55, 0.95, 0.6)
const COLOR_BAD := Color(1.0, 0.55, 0.5)
const COLOR_BUSY := Color(1.0, 0.85, 0.4)
const COLOR_NEUTRAL := Color(0.9, 0.9, 0.9)

@onready var _resume_button: Button = $Center/Panel/Resume
@onready var _copy_button: Button = $Center/Panel/CopyLog
@onready var _log_info: Label = $Center/Panel/LogInfo
@onready var _audit_button: Button = $Center/Panel/FullAudit
@onready var _diag_button: Button = $Center/Panel/Diagnostics
@onready var _quality_selector: HBoxContainer = $Center/Panel/QualitySelector
@onready var _audit_preview: TextureRect = $Center/Panel/AuditPreview
@onready var _audit_status: Label = $Center/Panel/AuditStatus

## Diagnostic export service shown by the export card. Defaults to the DiagnosticExport autoload; tests inject theirs.
var export_service: DiagnosticExportService

## Navigation controller ("Navigator" autoload by default; tests inject theirs).
var navigator: Node
const Orchestrator = preload("res://scripts/diagnostics/core/diagnostic_orchestrator.gd")

var _audit_running := false
var _diagnostics: DiagnosticsPanel
var _center: Container
var _panel: Container
var _tracked_audit := ""
var _card: VBoxContainer
var _export_state: Label
var _export_path: Label
var _export_note: Label
var _open_button: Button
var _share_button: Button
var _retry_button: Button
var _details_button: Button
var _details: Label
var _layout_queued := false
var _note_is_retry := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_resume_button.pressed.connect(_on_resume_pressed)
	_copy_button.pressed.connect(copy_log_to_clipboard)
	_audit_button.pressed.connect(_on_audit_pressed)
	_diag_button.pressed.connect(open_diagnostics)
	_center = $Center
	_panel = $Center/Panel
	_populate_quality_selector()
	_sync_quality_selector()
	_build_export_card()
	_build_details()
	if export_service == null and has_node("/root/DiagnosticExport"):
		set_export_service(get_node("/root/DiagnosticExport") as DiagnosticExportService)
	elif export_service != null:
		set_export_service(export_service)
	if navigator == null:
		navigator = get_node_or_null("/root/Navigator")
	if navigator != null:
		navigator.screen_changed.connect(_on_screen_changed)
	EventBus.gameplay_pause_changed.connect(_on_pause_changed)
	_panel.minimum_size_changed.connect(_queue_layout)
	_panel.resized.connect(_queue_layout)
	get_viewport().size_changed.connect(_queue_layout)


## The previous menu is hidden while a diagnostics screen is active (one active screen at a time).
func _on_screen_changed(_previous: int, current: int) -> void:
	_center.visible = current == 1 or current == 0  # Screen.PAUSE / Screen.PLAYING
	if current == 1 and visible:
		_resume_button.grab_focus.call_deferred()


func _on_pause_changed(is_paused: bool) -> void:
	visible = is_paused
	if is_paused:
		# Paths of private files live in the technical details only (see _refresh_details).
		_log_info.text = "session %s" % LogService.get_session_id()
		_sync_quality_selector()
		refresh_export_card()
		_apply_layout()
		_resume_button.grab_focus()


func _on_resume_pressed() -> void:
	AppLifecycle.request_resume()


## Three always-visible toggle buttons instead of an OptionButton: its popup is a separate Window that ignores touch
## when emulate_mouse_from_touch is off (required so a touch does not fire the mouse-bound `fire` action), and an open
## popup also swallowed every other touch (Resume included).
func _populate_quality_selector() -> void:
	if _quality_selector == null:
		return
	for child in _quality_selector.get_children():
		_quality_selector.remove_child(child)
		child.queue_free()
	var group := ButtonGroup.new()
	for i in QualityProfile.ALL.size():
		var button := Button.new()
		button.name = str(QualityProfile.ALL[i]).to_upper()
		button.text = button.name
		button.toggle_mode = true
		button.button_group = group
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = QUALITY_BUTTON_MIN_SIZE
		button.add_theme_font_size_override("font_size", 24)
		var selected := _selected_style()
		button.add_theme_stylebox_override("pressed", selected)
		button.add_theme_stylebox_override("hover_pressed", selected)
		button.pressed.connect(_on_quality_selected.bind(i))
		_quality_selector.add_child(button)


func _selected_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = SELECTED_COLOR
	style.set_border_width_all(4)
	style.border_color = SELECTED_BORDER
	style.set_corner_radius_all(6)
	return style


func _sync_quality_selector() -> void:
	if _quality_selector == null or _quality_selector.get_child_count() == 0:
		return
	var index := QualityProfile.ALL.find(GameSettings.quality)
	(_quality_selector.get_child(maxi(index, 0)) as Button).set_pressed_no_signal(true)


## Programmatic/test entry point: the button's `pressed` signal runs the same path.
func get_quality_button(profile: StringName) -> Button:
	var index := QualityProfile.ALL.find(profile)
	if _quality_selector == null or index < 0 or index >= _quality_selector.get_child_count():
		return null
	return _quality_selector.get_child(index) as Button


func _on_quality_selected(index: int) -> void:
	if index < 0 or index >= QualityProfile.ALL.size():
		return
	var selected := QualityProfile.ALL[index]
	if selected == GameSettings.quality:
		return
	GameSettings.quality = selected
	var save_error := GameSettings.save_settings()
	PerfMonitor.reset_measurement("quality_profile_changed")
	LogService.info("quality.profile.changed", {
		"profile": str(selected),
		"settings_save_error": error_string(save_error),
		"measurement_reset": true,
	})
	_audit_status.text = "Perfil %s aplicado. Reanuda y mide 2 minutos; los primeros 5 s son calentamiento." % str(selected).to_upper()


## Copies the tail of runtime.log to the clipboard so a tester can paste it from a phone (ADR-0010).
func copy_log_to_clipboard() -> int:
	var lines := LogService.get_recent_lines(LOG_LINES_TO_COPY)
	DisplayServer.clipboard_set("\n".join(lines))
	_log_info.text = "Copiadas %d líneas del log" % lines.size()
	return lines.size()


## Opens the "Diagnósticos" panel (history, export, share, import). Returns it, or the already-open one.
func open_diagnostics() -> DiagnosticsPanel:
	if _diagnostics == null or not is_instance_valid(_diagnostics):
		# One persistent instance for the whole session: it is shown/hidden by the navigator, never duplicated.
		_diagnostics = preload("res://scenes/ui/diagnostics_panel.tscn").instantiate()
		if export_service != null:
			_diagnostics.service = export_service
		if navigator != null:
			_diagnostics.navigator = navigator
		_diagnostics.audit_requested.connect(func(): start_visual_audit())
		_diagnostics.full_diagnostic_requested.connect(func(): start_full_diagnostic())
		add_child(_diagnostics)
	_diagnostics.open_home()
	return _diagnostics


## One-button full diagnostic (9 steps). Real collaborators; the orchestrator never reports PASS without evidence.
func start_full_diagnostic() -> Dictionary:
	if _audit_running:
		return {}
	_audit_running = true
	_set_buttons_disabled(true)
	_push_audit_state(true, "Diagnóstico completo en curso…")
	var orch = Orchestrator.new()
	var holder := {"audit": null}
	orch.deps = {
		"env": func(): return Orchestrator.probe_environment(),
		"storage": func(): return await _full_diag_storage(),
		"perf": func(): return {"dts": PerfMonitor.raw_segment(), "events": []},
		"audit": func():
			var a := VisualAudit.new()
			holder["audit"] = a
			add_child(a)
			a.progress.connect(_on_audit_progress)
			var r: Dictionary = await a.run()
			a.queue_free()
			holder["audit"] = null
			_audit_preview.visible = false
			return r,
		"cancel_audit": func():
			if holder["audit"] != null and is_instance_valid(holder["audit"]):
				holder["audit"].cancel(),
		"engine": func(): return LogService.get_recent_lines(500, true),
		"export": func(path): return await _full_diag_export(path),
	}
	orch.step_changed.connect(func(i, id, st): _push_audit_state(true, "Diagnóstico %d/9 · %s · %s" % [i + 1, id, st]))
	var result: Dictionary = await orch.run_all()
	var lines := PackedStringArray()
	for r in result["results"]:
		lines.append("%s: %s%s" % [r["id"], r["verdict"], (" (%s)" % r["cause"]) if String(r["cause"]) != "" else ""])
	var text := "DIAGNÓSTICO COMPLETO: %s\n%s" % [result["overall"], "\n".join(lines)]
	_audit_status.text = text
	_push_audit_state(false, text)
	_set_buttons_disabled(false)
	_audit_running = false
	return result


func _full_diag_storage() -> Dictionary:
	if export_service == null:
		return {"ok": false, "details": "Servicio de exportación no disponible"}
	var t := export_service.run_selftest()
	if not bool(t.get("accepted", false)):
		return {"ok": false, "details": "Autoprueba rechazada: %s" % t.get("reason", "")}
	var s: Dictionary = await export_service.job_finished
	return {"ok": String(s.get("verification", "")) == "ok", "details": "autoprueba %s" % s.get("verification", "?")}


func _full_diag_export(path: String) -> Dictionary:
	if export_service == null:
		return {"ok": false, "state": "unavailable", "details": "Servicio no disponible"}
	export_service.notify_new_file(path)
	var s: Dictionary = await export_service.job_finished
	var origin := export_service.describe_origin(path)
	var phase := String(origin.get("phase", ""))
	var ok := phase == "exported" and int(s.get("failed", 0)) == 0
	return {"ok": ok, "state": phase, "details": "exportación %s" % phase}


func is_audit_running() -> bool:
	return _audit_running


func _on_audit_pressed() -> void:
	start_visual_audit()


## FULL VISUAL AUDIT (ADR-0011): drives the camera and player through internal interfaces, measures the real
## rendered image and writes a ZIP. Returns the audit result, or {} if one is already running.
func start_visual_audit() -> Dictionary:
	if _audit_running:
		return {}
	_audit_running = true
	_tracked_audit = ""
	refresh_export_card()
	_set_buttons_disabled(true)
	_audit_status.text = "Iniciando auditoría visual…"
	_audit_preview.visible = true
	_push_audit_state(true, "Auditoría en curso. Puedes volver atrás: seguirá ejecutándose.")
	var audit := VisualAudit.new()
	add_child(audit)
	audit.progress.connect(_on_audit_progress)
	var result: Dictionary = await audit.run()
	audit.queue_free()
	_audit_preview.visible = false  # only useful while the audit runs; hiding it keeps the menu inside the screen
	# The clipboard states the PUBLIC path only once the export is confirmed; until then it says the export is pending.
	# The private ZIP path never leaves the technical details.
	var origin := export_service.describe_origin(String(result.get("zip_path", ""))) if export_service != null else {"phase": "unavailable"}
	DisplayServer.clipboard_set(DiagnosticExportService.clipboard_report(String(result.get("clipboard", "")), origin))
	_audit_status.text = _describe_result(result)
	_push_audit_state(false, _audit_status.text)
	track_audit(String(result.get("zip_path", "")))
	_set_buttons_disabled(false)
	_audit_running = false
	return result


func _push_audit_state(running: bool, text: String) -> void:
	if _diagnostics != null and is_instance_valid(_diagnostics):
		_diagnostics.set_audit_state(running, text)


func _on_audit_progress(message: String, preview: Image) -> void:
	if message != "":
		_audit_status.text = message
		_push_audit_state(true, message)
	if preview != null:
		_audit_preview.texture = ImageTexture.create_from_image(preview)


func _set_buttons_disabled(disabled: bool) -> void:
	_resume_button.disabled = disabled
	_copy_button.disabled = disabled
	_audit_button.disabled = disabled
	_diag_button.disabled = disabled
	_details_button.disabled = disabled
	for button in _quality_selector.get_children():
		(button as BaseButton).disabled = disabled


func _describe_result(result: Dictionary) -> String:
	var summary: Dictionary = result.get("summary", {})
	var counts: Dictionary = summary.get("counts", {})
	var text := "AUDITORÍA %s: %d PASS, %d WARN, %d FAIL, %d SKIP" % [
		summary.get("overall", "?"), counts.get("PASS", 0), counts.get("WARN", 0), counts.get("FAIL", 0), counts.get("SKIP", 0)]
	if not bool(summary.get("complete", true)):
		text += "\nINCOMPLETA: sin evidencia en %s (no cuenta como PASS completo)" % ", ".join(PackedStringArray(summary.get("skipped", [])))
	if not bool(result.get("real_renderer", false)):
		text += "\n(sin renderer real: se omitieron las pruebas de imagen)"
	# Where the file ended up is the export card's job (public name and path); the private path is a technical detail.
	return text + "\nResumen copiado al portapapeles"


# --- export card: public name/path, phase, actions -----------------------------------------------------------------

## Pure: factor (<= 1) that makes `content` fit inside `available`, never below MIN_FIT_SCALE.
static func fit_scale(content: Vector2, available: Vector2) -> float:
	if content.x <= 0.0 or content.y <= 0.0 or available.x <= 0.0 or available.y <= 0.0:
		return 1.0
	return clampf(minf(available.x / content.x, available.y / content.y), MIN_FIT_SCALE, 1.0)


static func export_error_text(code: String) -> String:
	match code:
		"no_space": return "no hay espacio libre"
		"verify_failed": return "la copia publicada no coincide con el original (SHA-256)"
		"verify_mismatch": return "la verificación SHA-256 no está confirmada"
		"source_missing": return "el original privado ya no existe"
		"collision", "collision_limit": return "el nombre ya existe en Download/FPS"
		"io": return "no se pudo escribir en Descargas"
		"unavailable": return "el almacenamiento público no está disponible"
		"cancelled": return "cancelada"
		"interrupted": return "la escritura se interrumpió"
		"not_exported": return "primero debe estar exportada"
		"not_found": return "el archivo publicado no se encuentra"
		"": return "error desconocido"
	return code


## One-line state of an audit file. "EXPORTADA" appears only for phase "exported", which the service reports only
## after the published copy was read back and its SHA-256 matched.
static func export_headline(info: Dictionary) -> String:
	var name := String(info.get("name", ""))
	match String(info.get("phase", "")):
		DiagnosticExportService.PHASE_EXPORTED:
			return "EXPORTADA Y VERIFICADA (SHA-256): %s" % name
		DiagnosticExportService.PHASE_EXPORTING:
			return "EXPORTANDO %s…" % name
		DiagnosticExportService.PHASE_PENDING:
			return "EXPORTACIÓN PENDIENTE: se publicará como %s" % name
		DiagnosticExportService.PHASE_FAILED:
			return "ERROR DE EXPORTACIÓN: %s" % export_error_text(String(info.get("error", "")))
		DiagnosticExportService.PHASE_UNAVAILABLE:
			return "AUDITORÍA GENERADA: la exportación no está disponible en esta plataforma"
	return "AUDITORÍA GENERADA: falta exportarla"


static func export_public_line(info: Dictionary) -> String:
	if String(info.get("name", "")) != "":
		return String(info["public_path"])
	return "Se publicará en %s/" % String(info.get("public_dir", "Download/FPS/visual_audit"))


static func export_color(info: Dictionary) -> Color:
	match String(info.get("phase", "")):
		DiagnosticExportService.PHASE_EXPORTED: return COLOR_OK
		DiagnosticExportService.PHASE_FAILED: return COLOR_BAD
		DiagnosticExportService.PHASE_EXPORTING, DiagnosticExportService.PHASE_PENDING: return COLOR_BUSY
	return COLOR_NEUTRAL


func set_export_service(service: DiagnosticExportService) -> void:
	if export_service != null and is_instance_valid(export_service):
		if export_service.entry_updated.is_connected(_on_export_signal):
			export_service.entry_updated.disconnect(_on_export_signal)
		if export_service.changed.is_connected(_on_export_changed):
			export_service.changed.disconnect(_on_export_changed)
	export_service = service
	if export_service != null:
		export_service.entry_updated.connect(_on_export_signal)
		export_service.changed.connect(_on_export_changed)
	refresh_export_card()


func _on_export_signal(_sha: String, _info: Dictionary) -> void:
	refresh_export_card()


func _on_export_changed() -> void:
	refresh_export_card()


## Follows the export of one audit file (absolute or user:// path). The card redraws from the service's signals.
func track_audit(path: String) -> void:
	_tracked_audit = path
	refresh_export_card()


func _build_export_card() -> void:
	_card = VBoxContainer.new()
	_card.name = "ExportCard"
	_card.visible = false
	_card.custom_minimum_size = Vector2(CARD_WIDTH, 0)
	_card.add_theme_constant_override("separation", 6)
	_export_state = _card_label("ExportState", 20)
	_export_path = _card_label("ExportPath", 18)
	_export_note = _card_label("ExportNote", 16)
	_export_note.visible = false
	var actions := HFlowContainer.new()
	actions.name = "ExportActions"
	actions.add_theme_constant_override("h_separation", 8)
	actions.add_theme_constant_override("v_separation", 8)
	_open_button = _card_button(actions, "OpenLocation", "ABRIR UBICACIÓN", _on_open_location)
	_share_button = _card_button(actions, "Share", "COMPARTIR", _on_share)
	_retry_button = _card_button(actions, "Retry", "REINTENTAR", _on_retry)
	_card.add_child(_export_state)
	_card.add_child(_export_path)
	_card.add_child(actions)
	_card.add_child(_export_note)
	_audit_status.get_parent().add_child(_card)
	_audit_status.get_parent().move_child(_card, _audit_status.get_index() + 1)


## Labels wrap anywhere (AUTOWRAP_ARBITRARY) so a long path can never push the menu wider than the screen.
func _card_label(node_name: String, font_size: int) -> Label:
	var label := Label.new()
	label.name = node_name
	label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.custom_minimum_size = Vector2(CARD_WIDTH, 0)
	label.add_theme_font_size_override("font_size", font_size)
	return label


func _card_button(parent: Container, node_name: String, text: String, handler: Callable) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = text
	button.custom_minimum_size = CARD_BUTTON_SIZE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", 18)
	button.pressed.connect(handler)
	parent.add_child(button)
	return button


func refresh_export_card() -> void:
	if _card == null:
		return
	if _tracked_audit == "" or export_service == null:
		_card.visible = false
		_refresh_details()
		return
	var info := export_service.describe_origin(_tracked_audit)
	var phase := String(info.get("phase", ""))
	_card.visible = true
	_export_state.text = export_headline(info)
	_export_state.add_theme_color_override("font_color", export_color(info))
	_export_path.text = export_public_line(info)
	var exported := phase == DiagnosticExportService.PHASE_EXPORTED
	_open_button.disabled = not exported
	_share_button.disabled = not exported
	_retry_button.visible = phase == DiagnosticExportService.PHASE_FAILED or phase == DiagnosticExportService.PHASE_GENERATED
	_retry_button.text = "REINTENTAR" if phase == DiagnosticExportService.PHASE_FAILED else "EXPORTAR AHORA"
	if _note_is_retry and (exported or phase == DiagnosticExportService.PHASE_FAILED):
		_show_note("")  # the retry finished: the headline now says how it ended
	elif not (exported or phase == DiagnosticExportService.PHASE_FAILED or _note_is_retry):
		_show_note("")
	_refresh_details()


func _show_note(text: String, retry := false) -> void:
	_note_is_retry = retry and text != ""
	_export_note.text = text
	_export_note.visible = text != ""


func _on_open_location() -> void:
	var info := export_service.describe_origin(_tracked_audit)
	var dir := String(info.get("dir", "FPS/visual_audit"))
	var manual := "Si no se abre, usa Archivos → Descargas → %s" % dir.trim_prefix("FPS/").insert(0, "FPS → ")
	var result := export_service.open_location(dir)
	if bool(result.get("ok", false)):
		_show_note("Abriendo la carpeta… (solicitud enviada a Android). %s" % manual if bool(result.get("unverified", false)) else "Abriendo la carpeta…")
	else:
		_show_note("No se pudo abrir la ubicación (%s). %s" % [export_error_text(String(result.get("error", ""))), manual])


func _on_share() -> void:
	var info := export_service.describe_origin(_tracked_audit)
	var result := export_service.share_entry(String(info.get("sha", "")))
	if bool(result.get("ok", false)):
		_show_note("Compartiendo %s…" % String(info.get("name", "")))
	else:
		_show_note("No se pudo compartir (%s)" % export_error_text(String(result.get("error", ""))))


func _on_retry() -> void:
	var info := export_service.describe_origin(_tracked_audit)
	if String(info.get("sha", "")) != "":
		export_service.export_entry(String(info["sha"]))
	else:
		export_service.export_all()
	_show_note("Reintentando la exportación…", true)


# --- technical details (the only place that shows private paths) ---------------------------------------------------

func _build_details() -> void:
	_details_button = Button.new()
	_details_button.name = "DetailsToggle"
	_details_button.toggle_mode = true
	_details_button.custom_minimum_size = Vector2(320, 56)
	_details_button.add_theme_font_size_override("font_size", 18)
	_details_button.toggled.connect(_on_details_toggled)
	_details = _card_label("Details", 14)
	_details.visible = false
	_details.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_log_info.get_parent().add_child(_details_button)
	_log_info.get_parent().add_child(_details)
	_on_details_toggled(false)


func _on_details_toggled(open: bool) -> void:
	_details_button.text = "DETALLES TÉCNICOS ▲" if open else "DETALLES TÉCNICOS ▼"
	_details.visible = open
	_refresh_details()


func _refresh_details() -> void:
	if _details == null or not _details.visible:
		return
	var lines: Array[String] = ["sesión %s" % LogService.get_session_id(), "log privado: %s" % LogService.get_log_file_path()]
	if _tracked_audit != "" and export_service != null:
		var info := export_service.describe_origin(_tracked_audit)
		var private_path := String(info.get("private_path", ""))
		if private_path.begins_with("user://"):
			private_path = ProjectSettings.globalize_path(private_path)
		lines.append("fase: %s (%s)" % [info.get("phase", "?"), info.get("error", "")])
		lines.append("original privado: %s" % private_path)
		lines.append("nombre original: %s" % info.get("original_name", ""))
		lines.append("tamaño: %d B · intentos: %d" % [int(info.get("size", 0)), int(info.get("attempts", 0))])
		lines.append("SHA-256: %s" % info.get("sha", ""))
		lines.append("backend: %s · build %s" % [info.get("backend", ""), info.get("build", "")])
	_details.text = "\n".join(lines)


# --- layout: safe area + scale to fit ------------------------------------------------------------------------------

func _queue_layout() -> void:
	if _layout_queued or not is_inside_tree():
		return
	_layout_queued = true
	call_deferred("_apply_layout")


## Keeps the menu inside the display's safe area and shrinks it (uniformly, around its centre) when it would not fit,
## so no button ends up under the notch/gesture bar or off screen. The reachable area is not scrolled: it is scaled.
func _apply_layout() -> void:
	_layout_queued = false
	if _center == null or _panel == null or not is_inside_tree():
		return
	var visible_rect := get_viewport().get_visible_rect()
	var safe := SafeArea.get_rect(get_viewport())
	var area := Rect2(safe.position + Vector2(LAYOUT_MARGIN, LAYOUT_MARGIN), safe.size - Vector2(LAYOUT_MARGIN, LAYOUT_MARGIN) * 2.0)
	_center.offset_left = area.position.x - visible_rect.position.x
	_center.offset_top = area.position.y - visible_rect.position.y
	_center.offset_right = -(visible_rect.end.x - area.end.x)
	_center.offset_bottom = -(visible_rect.end.y - area.end.y)
	var factor := fit_scale(_panel.get_combined_minimum_size(), area.size)
	_panel.pivot_offset = _panel.size / 2.0
	_panel.scale = Vector2(factor, factor)


## The menu as it is drawn (scale included), in viewport coordinates.
func get_visual_rect() -> Rect2:
	return _panel.get_global_transform() * Rect2(Vector2.ZERO, _panel.size)
