class_name PauseOverlay
extends CanvasLayer
## Full-screen pause panel. Works while the tree is paused and is large enough for touch.

const LOG_LINES_TO_COPY := 200
const QUALITY_BUTTON_MIN_SIZE := Vector2(96, 72)
const SELECTED_COLOR := Color(0.1, 0.55, 0.75)
const SELECTED_BORDER := Color(0.75, 0.95, 1.0)

@onready var _resume_button: Button = $Center/Panel/Resume
@onready var _copy_button: Button = $Center/Panel/CopyLog
@onready var _log_info: Label = $Center/Panel/LogInfo
@onready var _audit_button: Button = $Center/Panel/FullAudit
@onready var _diag_button: Button = $Center/Panel/Diagnostics
@onready var _quality_selector: HBoxContainer = $Center/Panel/QualitySelector
@onready var _audit_preview: TextureRect = $Center/Panel/AuditPreview
@onready var _audit_status: Label = $Center/Panel/AuditStatus

var _audit_running := false
var _diagnostics: DiagnosticsPanel


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_resume_button.pressed.connect(_on_resume_pressed)
	_copy_button.pressed.connect(copy_log_to_clipboard)
	_audit_button.pressed.connect(_on_audit_pressed)
	_diag_button.pressed.connect(open_diagnostics)
	_populate_quality_selector()
	_sync_quality_selector()
	EventBus.gameplay_pause_changed.connect(_on_pause_changed)


func _on_pause_changed(is_paused: bool) -> void:
	visible = is_paused
	if is_paused:
		_log_info.text = "session %s\n%s" % [LogService.get_session_id(), LogService.get_log_file_path()]
	if is_paused:
		_sync_quality_selector()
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
	_log_info.text = "Copied %d log lines" % lines.size()
	return lines.size()


## Opens the "Diagnósticos" panel (history, export, share, import). Returns it, or the already-open one.
func open_diagnostics() -> DiagnosticsPanel:
	if _diagnostics != null and is_instance_valid(_diagnostics):
		return _diagnostics
	_diagnostics = preload("res://scenes/ui/diagnostics_panel.tscn").instantiate()
	_diagnostics.audit_requested.connect(func(): start_visual_audit())
	add_child(_diagnostics)
	return _diagnostics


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
	_set_buttons_disabled(true)
	_audit_status.text = "Starting visual audit..."
	_audit_preview.visible = true
	var audit := VisualAudit.new()
	add_child(audit)
	audit.progress.connect(_on_audit_progress)
	var result: Dictionary = await audit.run()
	audit.queue_free()
	DisplayServer.clipboard_set("%s\nZIP: %s" % [result.get("clipboard", ""), result.get("zip_path", "")])
	_audit_status.text = _describe_result(result)
	_set_buttons_disabled(false)
	_audit_running = false
	return result


func _on_audit_progress(message: String, preview: Image) -> void:
	if message != "":
		_audit_status.text = message
	if preview != null:
		_audit_preview.texture = ImageTexture.create_from_image(preview)


func _set_buttons_disabled(disabled: bool) -> void:
	_resume_button.disabled = disabled
	_copy_button.disabled = disabled
	_audit_button.disabled = disabled
	_diag_button.disabled = disabled
	for button in _quality_selector.get_children():
		(button as BaseButton).disabled = disabled


func _describe_result(result: Dictionary) -> String:
	var summary: Dictionary = result.get("summary", {})
	var counts: Dictionary = summary.get("counts", {})
	var text := "AUDIT %s: %d PASS, %d WARN, %d FAIL, %d SKIP" % [
		summary.get("overall", "?"), counts.get("PASS", 0), counts.get("WARN", 0), counts.get("FAIL", 0), counts.get("SKIP", 0)]
	if not bool(result.get("real_renderer", false)):
		text += "\n(no real renderer: image tests skipped)"
	text += "\nZIP: %s" % result.get("zip_path", "?")
	if bool(result.get("export_queued", false)):
		text += "\nExport a Download/FPS/ en cola (ver DIAGNÓSTICOS)"
	return text + "\nSummary copied to clipboard"
