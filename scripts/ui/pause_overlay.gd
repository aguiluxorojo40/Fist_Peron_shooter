class_name PauseOverlay
extends CanvasLayer
## Full-screen pause panel. Works while the tree is paused and is large enough for touch.

const LOG_LINES_TO_COPY := 200

@onready var _resume_button: Button = $Center/Panel/Resume
@onready var _copy_button: Button = $Center/Panel/CopyLog
@onready var _log_info: Label = $Center/Panel/LogInfo
@onready var _audit_button: Button = $Center/Panel/FullAudit
@onready var _quality_selector: OptionButton = $Center/Panel/QualitySelector
@onready var _audit_preview: TextureRect = $Center/Panel/AuditPreview
@onready var _audit_status: Label = $Center/Panel/AuditStatus

var _audit_running := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_resume_button.pressed.connect(_on_resume_pressed)
	_copy_button.pressed.connect(copy_log_to_clipboard)
	_audit_button.pressed.connect(_on_audit_pressed)
	_populate_quality_selector()
	_quality_selector.item_selected.connect(_on_quality_selected)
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


func _populate_quality_selector() -> void:
	if _quality_selector == null:
		return
	_quality_selector.clear()
	for profile in QualityProfile.ALL:
		_quality_selector.add_item(str(profile).to_upper())


func _sync_quality_selector() -> void:
	if _quality_selector == null:
		return
	var index := QualityProfile.ALL.find(GameSettings.quality)
	_quality_selector.select(maxi(index, 0))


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
	_quality_selector.disabled = disabled


func _describe_result(result: Dictionary) -> String:
	var summary: Dictionary = result.get("summary", {})
	var counts: Dictionary = summary.get("counts", {})
	var text := "AUDIT %s: %d PASS, %d WARN, %d FAIL, %d SKIP" % [
		summary.get("overall", "?"), counts.get("PASS", 0), counts.get("WARN", 0), counts.get("FAIL", 0), counts.get("SKIP", 0)]
	if not bool(result.get("real_renderer", false)):
		text += "\n(no real renderer: image tests skipped)"
	text += "\nZIP: %s" % result.get("zip_path", "?")
	var download: Dictionary = result.get("download_copy", {})
	if bool(download.get("attempted", false)):
		text += "\nDownloads copy: %s" % ("OK" if bool(download.get("ok", false)) else "FAILED (%s)" % download.get("error", "?"))
	return text + "\nSummary copied to clipboard"
