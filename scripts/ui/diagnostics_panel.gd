class_name DiagnosticsPanel
extends CanvasLayer
## "Diagnósticos": run audits, see the export history, export/share/import without ADB, PC or root. The panel owns
## no timers: it redraws only when the service reports a change.

signal audit_requested
signal closed

const BUTTON_HEIGHT := 64

var service: DiagnosticExportService
var _status: Label
var _list: ItemList
var _result: Label
var _buttons := {}
var _selftest_thread: Thread
var _scroll: ScrollContainer


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if service == null:
		service = DiagnosticExport
	_build()
	service.changed.connect(refresh)
	service.job_finished.connect(_on_job_finished)
	refresh()


func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.85)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var scroll := ScrollContainer.new()
	_scroll = scroll
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_apply_safe_area()
	get_viewport().size_changed.connect(_apply_safe_area)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)
	var title := Label.new()
	title.text = "DIAGNÓSTICOS"
	title.add_theme_font_size_override("font_size", 32)
	box.add_child(title)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 18)
	box.add_child(_status)
	for row in [
		[["audit", "Ejecutar auditoría"], ["export_all", "Exportar todo / pendientes"], ["retry", "Reintentar fallidos"]],
		[["export_sel", "Exportar seleccionado"], ["share_sel", "Compartir seleccionado"], ["share_last", "Compartir último"]],
		[["import_dir", "Importar Download/FPS"], ["import_saf", "Importar archivos (SAF)"], ["location", "Ubicación"]],
		[["bundle", "Paquete de diagnóstico"], ["log_snap", "Exportar log actual"], ["cancel", "Cancelar"]],
		[["selftest", "Autoprueba Android"], ["ab_make", "Crear auditoría A→B"], ["ab_release", "Liberar pausa A→B"]],
	]:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 8)
		box.add_child(h)
		for spec in row:
			var b := Button.new()
			b.text = spec[1]
			b.custom_minimum_size = Vector2(0, BUTTON_HEIGHT)
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.add_theme_font_size_override("font_size", 18)
			b.pressed.connect(_on_button.bind(String(spec[0])))
			h.add_child(b)
			_buttons[spec[0]] = b
	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(0, 220)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.add_theme_font_size_override("font_size", 18)
	box.add_child(_list)
	_result = Label.new()
	_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_result.add_theme_font_size_override("font_size", 16)
	box.add_child(_result)
	var close := Button.new()
	close.text = "CERRAR"
	close.custom_minimum_size = Vector2(0, BUTTON_HEIGHT)
	close.pressed.connect(_on_button.bind("close"))
	box.add_child(close)
	_buttons["close"] = close


## Margins inside the display's safe area (notch, rounded corners, gesture bar), never less than the old fixed 24/16.
func _apply_safe_area() -> void:
	if _scroll == null or not is_inside_tree():
		return
	var visible_rect := get_viewport().get_visible_rect()
	var safe := SafeArea.get_rect(get_viewport())
	_scroll.offset_left = maxf(24.0, safe.position.x - visible_rect.position.x + 8.0)
	_scroll.offset_top = maxf(16.0, safe.position.y - visible_rect.position.y + 8.0)
	_scroll.offset_right = -maxf(24.0, visible_rect.end.x - safe.end.x + 8.0)
	_scroll.offset_bottom = -maxf(16.0, visible_rect.end.y - safe.end.y + 8.0)


static func state_label(state: String) -> String:
	match state:
		ExportJournal.STATE_EXPORTED: return "exportada"
		ExportJournal.STATE_PENDING: return "pendiente"
		ExportJournal.STATE_FAILED: return "error de exportación"
	return state


func button(id: String) -> Button:
	return _buttons.get(id)


func result_text() -> String:
	return _result.text


func selected_sha() -> String:
	var sel := _list.get_selected_items()
	return "" if sel.is_empty() else String(_list.get_item_metadata(sel[0]))


func refresh() -> void:
	var s := service.get_status()
	var lr: Dictionary = s["last_run"].get("summary", {})
	_status.text = "Backend: %s · build %s%s\nTotal %d · exportados %d · pendientes %d · fallidos %d · importados %d\nÚltima ejecución: recuperados %d, exportados %d, duplicados %d, fallidos %d%s\nDestino: %s" % [
		s["backend"], s["build"], " · PAUSA A→B ACTIVA" if s["held"] else "", s["total"], s["exported"], s["pending"], s["failed"], s["imported"],
		int(lr.get("recovered", 0)), int(lr.get("exported", 0)), int(lr.get("duplicates", 0)), int(lr.get("failed", 0)),
		" · trabajando…" if s["busy"] else "", service.backend.location_hint()]
	var keep := selected_sha()
	_list.clear()
	for e in service.get_history():
		var shown := String(e["state"])
		if shown == ExportJournal.STATE_EXPORTED and String(e.get("dest_sha", "")) != String(e["sha"]):
			shown = ExportJournal.STATE_FAILED  # published but not verified: never shown as a success
		var idx := _list.add_item("%s  [%s]  %s%s" % [e["name"], state_label(shown), String(e["original_name"]), "  ! " + PauseOverlay.export_error_text(String(e["error"])) if String(e["error"]) != "" else ""])
		_list.set_item_metadata(idx, e["sha"])
		if e["sha"] == keep:
			_list.select(idx)


func _on_job_finished(summary: Dictionary) -> void:
	if String(summary.get("error", "")) != "":
		_result.text = "Error: %s" % summary["error"]


func _on_button(id: String) -> void:
	match id:
		"audit": audit_requested.emit()
		"export_all": service.export_all()
		"retry": service.retry_failed()
		"export_sel":
			if selected_sha() != "":
				service.export_entry(selected_sha())
		"share_sel": _show_share(service.share_entry(selected_sha()))
		"share_last": _show_share(service.share_last())
		"import_dir":
			service.import_directory(OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS).path_join(DiagnosticCatalog.PUBLIC_ROOT))
			_result.text = "Buscando archivos recuperados en Download/FPS… (si Android no permite listarlos, usa «Importar archivos (SAF)»)"
		"import_saf": _import_saf()
		"location":
			var opened := service.open_location("FPS/visual_audit")
			_result.text = "Los archivos se publican en %s (visual_audit/VA001.zip, logs/, performance/, diagnostics/, crashes/, index.json).%s Si no se abre: Archivos → Descargas → FPS." % [
				service.backend.location_hint(), " Abriendo la carpeta…" if bool(opened.get("ok", false)) else " No se pudo abrir (%s)." % PauseOverlay.export_error_text(String(opened.get("error", "")))]
		"bundle":
			var out := "user://diagnostics/bundles/DIAG_%s.zip" % Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
			var err := DiagnosticTools.create_diag_bundle(out, DiagnosticExport.JOURNAL_PATH)
			_result.text = "Paquete creado" if err == OK else "No se pudo crear el paquete (%s)" % error_string(err)
			service.export_all()
		"log_snap":
			var p := DiagnosticTools.snapshot_log(DiagnosticExport.SNAPSHOT_DIR)
			_result.text = "Log copiado" if p != "" else "No hay log"
			service.export_all()
		"cancel": service.cancel()
		"selftest": _run_selftest()
		"ab_make":
			var p2 := DiagnosticTools.create_ab_test_audit(service.scan_dirs[0], service.build_id)
			service.set_hold(true)
			_result.text = "Auditoría de prueba creada (privada, NO exportada): %s\nPausa automática activa SOLO para este build. Instala el build B encima sin desinstalar." % p2.get_file()
		"ab_release":
			service.set_hold(false)
			service.request_scan()
		"close":
			closed.emit()
			queue_free()


func _show_share(r: Dictionary) -> void:
	_result.text = "Compartiendo…" if bool(r.get("ok", false)) else "No se pudo compartir: %s" % r.get("error", "?")


func _import_saf() -> void:
	if not OS.has_feature("android") and not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_result.text = "El selector de archivos nativo no está disponible en esta plataforma."
		return
	var err := DisplayServer.file_dialog_show("Archivos recuperados", "", "", false, DisplayServer.FILE_DIALOG_MODE_OPEN_FILES, PackedStringArray(["*.zip,*.txt,*.log,*.json"]), _on_saf_picked)
	_result.text = "Selecciona los ZIP/logs recuperados…" if err == OK else "No se pudo abrir el selector (%s)" % error_string(err)


func _on_saf_picked(ok: bool, paths: PackedStringArray, _filter: int) -> void:
	if not ok or paths.is_empty():
		_result.text = "Importación cancelada"
		return
	service.import_paths(Array(paths))
	_result.text = "Importando %d archivo(s)…" % paths.size()


func _run_selftest() -> void:
	if not service.backend.has_method("selftest"):
		_result.text = "El backend %s no tiene autoprueba" % service.backend.backend_name()
		return
	_result.text = "Autoprueba en curso…"
	_selftest_thread = Thread.new()
	_selftest_thread.start(func():
		var r: Dictionary = service.backend.selftest()
		call_deferred("_on_selftest_done", r))


func _on_selftest_done(r: Dictionary) -> void:
	if _selftest_thread != null:
		_selftest_thread.wait_to_finish()
		_selftest_thread = null
	var lines: Array[String] = []
	var all_ok := true
	for k in r:
		var step = r[k]
		var step_ok: bool = step is Dictionary and bool(step.get("ok", false))
		var detail: String = String(step.get("detail", "")) if step is Dictionary else "resultado inválido"
		all_ok = all_ok and step_ok
		lines.append("%s %s %s" % ["OK  " if step_ok else "FAIL", k, detail.left(120)])
	_result.text = "Autoprueba %s\n%s" % ["SUPERADA" if all_ok else "CON FALLOS", "\n".join(lines)]
	LogService.info("diagnostic_export.selftest", {"all_ok": all_ok, "results": r})
