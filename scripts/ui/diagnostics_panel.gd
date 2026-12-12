class_name DiagnosticsPanel
extends CanvasLayer
## "Diagnóstico": one persistent panel with a fixed header (title + always-visible Back button), a fixed task bar,
## a scrollable body and a fixed message line. Four areas (visual audit, files and history, system status, advanced
## tools) reached from a home page. All navigation goes through the NavigationController: the panel never decides
## on its own where "back" goes. It owns no timers or threads: every task state comes from DiagnosticExportService.

signal audit_requested
signal full_diagnostic_requested
signal run_cancel_requested
signal closed

const BUTTON_HEIGHT := 64
const FONT_BODY := 20
const FONT_SMALL := 17
const Nav = preload("res://scripts/core/navigation_controller.gd")
const TouchList = preload("res://scripts/ui/touch_item_list.gd")

const DIAG_SCREENS := [Nav.Screen.DIAGNOSTICS_HOME, Nav.Screen.AUDIT, Nav.Screen.HISTORY, Nav.Screen.SYSTEM_STATUS, Nav.Screen.ADVANCED, Nav.Screen.FILE_DETAILS]
const TITLES := {
	Nav.Screen.DIAGNOSTICS_HOME: "Diagnóstico",
	Nav.Screen.AUDIT: "Auditoría visual",
	Nav.Screen.HISTORY: "Archivos e historial",
	Nav.Screen.SYSTEM_STATUS: "Estado del sistema",
	Nav.Screen.ADVANCED: "Herramientas avanzadas",
	Nav.Screen.FILE_DETAILS: "Detalles del archivo",
}
## Which actions live on which screen (also the source of the behaviour matrix in docs/stabilization).
const ACTIONS := {
	Nav.Screen.AUDIT: ["full_diag", "audit", "copy_report", "share_last"],
	Nav.Screen.HISTORY: ["export_all", "retry", "export_sel", "verify", "share_sel", "details", "location"],
	Nav.Screen.SYSTEM_STATUS: ["selftest", "verify"],
	Nav.Screen.ADVANCED: ["import_dir", "import_saf", "bundle", "log_snap", "ab_make", "ab_release"],
	Nav.Screen.FILE_DETAILS: ["export_sel", "share_sel", "copy_report"],
}
const LABELS := {
	"full_diag": "Diagnóstico completo (1 botón)", "audit": "Ejecutar auditoría visual completa", "copy_report": "Copiar informe", "share_last": "Compartir último exportado",
	"export_all": "Buscar y exportar pendientes", "retry": "Reintentar fallidos", "export_sel": "Exportar seleccionado",
	"verify": "Verificar archivos existentes", "share_sel": "Compartir seleccionado", "details": "Detalles", "location": "Abrir carpeta",
	"selftest": "Autoprueba de almacenamiento", "cancel": "Cancelar tarea", "import_dir": "Importar carpeta Download/FPS",
	"import_saf": "Importar archivos (selector)", "bundle": "Crear paquete de diagnóstico", "log_snap": "Exportar log actual",
	"ab_make": "Crear auditoría A→B (prueba interna)", "ab_release": "Liberar pausa A→B",
}
const STATE_TEXT := {
	"IDLE": "Sin tareas", "QUEUED": "En cola", "SCANNING": "Buscando archivos", "GENERATING": "Generando",
	"HASHING": "Calculando huella", "COPYING": "Copiando a Descargas", "VERIFYING": "Verificando", "INDEXING": "Actualizando índice",
	"COMPLETED": "Completada", "PARTIAL_SUCCESS": "Completada con problemas", "FAILED": "Falló", "CANCELLING": "Cancelando…", "CANCELLED": "Cancelada",
}

var service: DiagnosticExportService
## Navigation controller. Null = use the "Navigator" autoload, or a private one when none exists (isolated tests).
var navigator: Node
## Internal development tools (A→B). Off in release builds unless the marker file exists.
var dev_mode := false
var audit_running := false

var _own_nav := false
var _root: Control
var _margin: MarginContainer
var _title: Label
var _task_label: Label
var _progress: ProgressBar
var _result: Label
var _hint: Label
var _footer: HBoxContainer
var _pages := {}
var _page_text := {}
var _buttons := {}
var _list: ItemList
var _audit_text: Label
var _details_label: Label
var _refresh_queued := false
var _selected_sha := ""


static func is_dev_mode() -> bool:
	return OS.has_feature("internal_dev") or FileAccess.file_exists("user://internal_dev_mode")


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if service == null:
		service = DiagnosticExport
	if navigator == null:
		navigator = get_node_or_null("/root/Navigator")
	if navigator == null:
		navigator = Nav.new()
		_own_nav = true
		add_child(navigator)
		navigator.on_pause_changed(true)  # standalone: behave as if opened from the pause menu
	dev_mode = dev_mode or is_dev_mode()
	_build()
	navigator.screen_changed.connect(_on_screen_changed)
	service.changed.connect(_queue_refresh)
	service.task_updated.connect(_on_task_updated)
	service.job_finished.connect(_on_job_finished)
	_on_screen_changed(navigator.current, navigator.current)


func _exit_tree() -> void:
	if navigator != null and is_instance_valid(navigator):
		for s in DIAG_SCREENS:
			navigator.unregister(s)


# --- construction ------------------------------------------------------------------------------------------------

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP  # nothing below the panel can be touched while it is up
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.05, 0.96)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(dim)
	_margin = MarginContainer.new()
	_margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(_margin)
	_apply_safe_area()
	get_viewport().size_changed.connect(_apply_safe_area)
	var frame := VBoxContainer.new()
	frame.add_theme_constant_override("separation", 8)
	_margin.add_child(frame)
	# Fixed header: never inside a ScrollContainer.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	frame.add_child(header)
	var back := _make_button("back", "← Atrás", Vector2(170, BUTTON_HEIGHT))
	header.add_child(back)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 30)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.clip_text = true
	header.add_child(_title)
	# Fixed task bar.
	var bar := VBoxContainer.new()
	frame.add_child(bar)
	var task_row := HBoxContainer.new()
	task_row.add_theme_constant_override("separation", 10)
	bar.add_child(task_row)
	_task_label = Label.new()
	_task_label.add_theme_font_size_override("font_size", FONT_SMALL)
	_task_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_task_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	task_row.add_child(_task_label)
	task_row.add_child(_make_button("cancel", "Cancelar tarea", Vector2(190, BUTTON_HEIGHT)))
	_progress = ProgressBar.new()
	_progress.custom_minimum_size = Vector2(0, 14)
	_progress.show_percentage = false
	bar.add_child(_progress)
	# Body: one page per screen, only the active one visible.
	var body := Control.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.clip_contents = true
	frame.add_child(body)
	_build_home(body)
	_build_audit(body)
	_build_history(body)
	_build_status(body)
	_build_advanced(body)
	_build_details(body)
	# Fixed message + hint lines.
	_result = _label("", FONT_SMALL)
	frame.add_child(_result)
	_hint = _label("", FONT_SMALL)
	_hint.modulate = Color(1, 0.85, 0.5)
	frame.add_child(_hint)
	for s in _pages:
		navigator.register(s, _pages[s])


func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


func _make_button(id: String, text: String, min_size := Vector2(0, BUTTON_HEIGHT)) -> Button:
	var b := Button.new()
	b.text = text
	b.name = "Btn_" + id
	b.custom_minimum_size = min_size
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL if min_size.x == 0 else Control.SIZE_SHRINK_BEGIN
	b.add_theme_font_size_override("font_size", FONT_BODY)
	b.clip_text = false
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.pressed.connect(_on_button.bind(id))
	_buttons[id] = b
	return b


## A scrollable page whose content VBox is returned; the page root is registered with the navigator.
func _scroll_page(screen: int, parent: Control) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.set_anchors_preset(Control.PRESET_FULL_RECT)
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.visible = false
	parent.add_child(sc)
	var pad := MarginContainer.new()  # keeps content clear of the scroll bar
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_theme_constant_override("margin_right", 26)
	sc.add_child(pad)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 10)
	pad.add_child(box)
	_pages[screen] = sc
	return box


func _build_home(parent: Control) -> void:
	var box := _scroll_page(Nav.Screen.DIAGNOSTICS_HOME, parent)
	var intro := _label("Elige qué quieres hacer. Cada área explica lo que ocurre y dónde queda el resultado.", FONT_SMALL)
	box.add_child(intro)
	for card in [
		[Nav.Screen.AUDIT, "Auditoría visual", "Mide imagen, cámara y combate del juego y guarda un informe ZIP."],
		[Nav.Screen.HISTORY, "Archivos e historial", "Lista lo exportado a Descargas/FPS, reintenta, verifica y comparte."],
		[Nav.Screen.SYSTEM_STATUS, "Estado del sistema", "Almacenamiento, tarea en curso, errores del diario."],
		[Nav.Screen.ADVANCED, "Herramientas avanzadas", "Importar archivos recuperados, paquete de diagnóstico, log."],
	]:
		var b := _make_button("nav_%d" % int(card[0]), "%s\n%s" % [card[1], card[2]], Vector2(0, 92))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.disconnect(_on_button.bind("nav_%d" % int(card[0])))
		b.pressed.connect(func(): navigator.open(int(card[0])))
		box.add_child(b)
	_page_text[Nav.Screen.DIAGNOSTICS_HOME] = null


func _action_rows(box: VBoxContainer, ids: Array, per_row := 2) -> void:
	var row: HBoxContainer = null
	var n := 0
	for id in ids:
		if (id == "ab_make" or id == "ab_release") and not dev_mode:
			continue  # internal A→B tools do not exist in the player's UI
		if n % per_row == 0:
			row = HBoxContainer.new()
			row.add_theme_constant_override("separation", 10)
			box.add_child(row)
		row.add_child(_make_button(id, String(LABELS[id])))
		n += 1


func _build_audit(parent: Control) -> void:
	var box := _scroll_page(Nav.Screen.AUDIT, parent)
	box.add_child(_label("“Diagnóstico completo” encadena 9 pasos (entorno, almacenamiento, rendimiento, auditoría visual, mecánicas, errores, informe, exportación y resultado); un paso sin evidencia queda como OMITIDO, nunca como correcto. La auditoría visual recorre las pruebas de imagen, cámara, movimiento y combate. Tarda unos minutos y pausa el juego. El informe se guarda en el dispositivo y se exporta a Descargas/FPS/visual_audit.", FONT_SMALL))
	_audit_text = _label("", FONT_BODY)
	box.add_child(_audit_text)
	_action_rows(box, ACTIONS[Nav.Screen.AUDIT], 1)


func _build_history(parent: Control) -> void:
	var page := VBoxContainer.new()
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	page.visible = false
	page.add_theme_constant_override("separation", 8)
	parent.add_child(page)
	_pages[Nav.Screen.HISTORY] = page
	_list = TouchList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.add_theme_font_size_override("font_size", FONT_BODY)
	_list.select_mode = ItemList.SELECT_SINGLE
	_list.item_selected.connect(func(i: int):
		_selected_sha = String(_list.get_item_metadata(i))
		_update_actions())
	_list.item_activated.connect(func(i: int):
		_selected_sha = String(_list.get_item_metadata(i))
		_open_details())
	page.add_child(_list)
	_footer = HBoxContainer.new()
	_footer.add_theme_constant_override("separation", 8)
	page.add_child(_footer)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_child(vb)
	_action_rows(vb, ACTIONS[Nav.Screen.HISTORY], 3)


func _build_status(parent: Control) -> void:
	var box := _scroll_page(Nav.Screen.SYSTEM_STATUS, parent)
	var l := _label("", FONT_BODY)
	box.add_child(l)
	_page_text[Nav.Screen.SYSTEM_STATUS] = l
	_action_rows(box, ACTIONS[Nav.Screen.SYSTEM_STATUS], 2)


func _build_advanced(parent: Control) -> void:
	var box := _scroll_page(Nav.Screen.ADVANCED, parent)
	box.add_child(_label("Herramientas para recuperar y empaquetar diagnósticos. Nada se borra ni se renumera.", FONT_SMALL))
	_action_rows(box, ACTIONS[Nav.Screen.ADVANCED], 2)


func _build_details(parent: Control) -> void:
	var box := _scroll_page(Nav.Screen.FILE_DETAILS, parent)
	_details_label = _label("", FONT_SMALL)
	box.add_child(_details_label)
	_action_rows(box, ACTIONS[Nav.Screen.FILE_DETAILS], 1)


## Margins inside the display's safe area (notch, rounded corners, gesture bar), never less than 24/16.
func _apply_safe_area() -> void:
	if _margin == null or not is_inside_tree():
		return
	var visible_rect := get_viewport().get_visible_rect()
	var safe := SafeArea.get_rect(get_viewport())
	_margin.add_theme_constant_override("margin_left", int(maxf(24.0, safe.position.x - visible_rect.position.x + 8.0)))
	_margin.add_theme_constant_override("margin_top", int(maxf(16.0, safe.position.y - visible_rect.position.y + 8.0)))
	_margin.add_theme_constant_override("margin_right", int(maxf(24.0, visible_rect.end.x - safe.end.x + 8.0)))
	_margin.add_theme_constant_override("margin_bottom", int(maxf(16.0, visible_rect.end.y - safe.end.y + 8.0)))


# --- public helpers ------------------------------------------------------------------------------------------------

static func state_label(state: String) -> String:
	match state:
		ExportJournal.STATE_EXPORTED: return "exportada"
		ExportJournal.STATE_PENDING: return "pendiente"
		ExportJournal.STATE_FAILED: return "error de exportación"
	return state


func button(id: String) -> Button:
	return _buttons.get(id)


func page(screen: int) -> Control:
	return _pages.get(screen)


func result_text() -> String:
	return _result.text


func hint_text() -> String:
	return _hint.text


func selected_sha() -> String:
	return _selected_sha


func select_sha(sha: String) -> void:
	for i in _list.item_count:
		if String(_list.get_item_metadata(i)) == sha:
			_list.select(i)
			_selected_sha = sha
			_update_actions()
			return


func is_open() -> bool:
	return _root != null and _root.visible


## Opens the panel at its home page (from the pause menu).
func open_home() -> bool:
	return navigator.open(Nav.Screen.DIAGNOSTICS_HOME)


func set_audit_state(running: bool, text: String) -> void:
	audit_running = running
	if _audit_text != null:
		_audit_text.text = text
	_update_actions()


# --- behaviour matrix --------------------------------------------------------------------------------------------

## {enabled, reason} for one action given the CURRENT state. `reason` is always user-facing text when disabled; the
## panel shows it (hint line + tooltip) so no button is ever dead without explanation.
func action_state(id: String) -> Dictionary:
	var st := service.get_status()
	var busy: bool = st["busy"]
	var info: Dictionary = service.describe_entry(_selected_sha) if _selected_sha != "" else {}
	var wait_reason := "Hay una tarea en curso: espera a que termine o cancélala."
	match id:
		"full_diag", "audit":
			if audit_running:
				return {"enabled": false, "reason": "Ya hay una auditoría o diagnóstico en curso."}
			return {"enabled": true, "reason": ""}
		"copy_report":
			if _report_target().is_empty():
				return {"enabled": false, "reason": "Aún no hay ninguna auditoría que copiar."}
		"share_last":
			if int(st["exported"]) == 0:
				return {"enabled": false, "reason": "Todavía no hay archivos exportados y verificados."}
		"export_all":
			if busy:
				return {"enabled": false, "reason": wait_reason}
		"retry":
			if busy:
				return {"enabled": false, "reason": wait_reason}
			if int(st["failed"]) == 0:
				return {"enabled": false, "reason": "No hay exportaciones fallidas que reintentar."}
		"export_sel":
			if busy:
				return {"enabled": false, "reason": wait_reason}
			if info.is_empty():
				return {"enabled": false, "reason": "Selecciona un archivo de la lista."}
			if info["phase"] == DiagnosticExportService.PHASE_EXPORTED:
				return {"enabled": false, "reason": "Ya está exportado y verificado. Usa «Verificar archivos existentes» para comprobar que sigue en Descargas."}
		"verify":
			if busy:
				return {"enabled": false, "reason": wait_reason}
			if int(st["exported"]) == 0:
				return {"enabled": false, "reason": "No hay archivos exportados que verificar."}
		"share_sel":
			if info.is_empty():
				return {"enabled": false, "reason": "Selecciona un archivo de la lista."}
			if info["phase"] != DiagnosticExportService.PHASE_EXPORTED:
				return {"enabled": false, "reason": "Solo se puede compartir un archivo ya exportado y verificado."}
		"details":
			if info.is_empty():
				return {"enabled": false, "reason": "Selecciona un archivo de la lista."}
		"location":
			if not service.backend.is_available():
				return {"enabled": false, "reason": "El almacenamiento público no está disponible en esta plataforma."}
		"selftest":
			if busy:
				return {"enabled": false, "reason": wait_reason}
			if not service.backend.has_method("selftest"):
				return {"enabled": false, "reason": "Este almacenamiento (%s) no tiene autoprueba; solo existe en Android." % service.backend.backend_name()}
		"cancel":
			if not busy and not audit_running:
				return {"enabled": false, "reason": "No hay ninguna tarea que cancelar."}
		"import_dir", "import_saf", "bundle":
			if busy:
				return {"enabled": false, "reason": wait_reason}
		"log_snap":
			if busy:
				return {"enabled": false, "reason": wait_reason}
			if not FileAccess.file_exists("user://logs/runtime.log"):
				return {"enabled": false, "reason": "Todavía no existe ningún log que exportar."}
		"ab_make":
			if busy:
				return {"enabled": false, "reason": wait_reason}
		"ab_release":
			if not service.is_held():
				return {"enabled": false, "reason": "La pausa A→B no está activa."}
	return {"enabled": true, "reason": ""}


func _report_target() -> Dictionary:
	var best := {}
	for e in service.get_history():
		if bool(e.get("synthetic", false)):
			continue  # the synthetic A->B test files are never "the last audit"
		if String(e["kind"]) == "va" and (best.is_empty() or int(e["number"]) > int(best["number"])):
			best = e
	if not _selected_sha.is_empty() and navigator.current == Nav.Screen.FILE_DETAILS:
		return service.describe_entry(_selected_sha)
	return service.describe_entry(String(best["sha"])) if not best.is_empty() else {}


func _update_actions() -> void:
	var reasons: Array[String] = []
	var cur: int = navigator.current
	for id in _buttons:
		if id == "back" or String(id).begins_with("nav_"):
			continue
		var b: Button = _buttons[id]
		var s := action_state(id)
		b.disabled = not bool(s["enabled"])
		b.tooltip_text = String(s["reason"])
		if b.disabled and ACTIONS.get(cur, []).has(id):
			reasons.append("%s: %s" % [LABELS[id], s["reason"]])
	(_buttons["cancel"] as Button).visible = bool(service.get_status()["busy"]) or audit_running
	_hint.text = "" if reasons.is_empty() else "No disponible → " + "  ·  ".join(reasons.slice(0, 2))
	_hint.visible = _hint.text != ""


# --- refresh -----------------------------------------------------------------------------------------------------

func _on_screen_changed(prev: int, cur: int) -> void:
	var diag: bool = DIAG_SCREENS.has(cur)
	_root.visible = diag
	if diag:
		_title.text = String(TITLES[cur])
		_result.text = "" if prev != cur and not DIAG_SCREENS.has(prev) else _result.text
		_refresh_now()
	elif DIAG_SCREENS.has(prev):
		closed.emit()


func _queue_refresh() -> void:
	if _refresh_queued:
		return
	_refresh_queued = true
	_do_refresh.call_deferred()


func _do_refresh() -> void:
	_refresh_queued = false
	if is_inside_tree():
		_refresh_now()


func refresh() -> void:
	_refresh_now()


func _refresh_now() -> void:
	if _root == null:
		return
	_refresh_task_bar()
	var cur: int = navigator.current
	match cur:
		Nav.Screen.HISTORY: _refresh_history()
		Nav.Screen.SYSTEM_STATUS: _refresh_status()
		Nav.Screen.FILE_DETAILS: _refresh_details()
		Nav.Screen.AUDIT:
			if _audit_text.text == "":
				_audit_text.text = _last_audit_summary()
	_update_actions()


func _on_task_updated(_t: Dictionary) -> void:
	_queue_refresh()


func _refresh_task_bar() -> void:
	var t := service.task_snapshot()
	var st := String(t["state"])
	var text := ""
	if st == "IDLE":
		text = "Sin tarea en curso."
	else:
		var terminal := st in DiagnosticExportService.TERMINAL_STATES
		text = "%s%s: %s" % ["Última tarea · " if terminal else "", _op_text(String(t["op"])), String(STATE_TEXT.get(st, st))]
		if String(t["current"]) != "":
			text += " · " + String(t["current"])
		if int(t["total"]) >= 0:
			text += " · %d de %d" % [mini(int(t["done"]) + (1 if st in ["COPYING", "HASHING", "VERIFYING"] and int(t["done"]) < int(t["total"]) else 0), int(t["total"])), int(t["total"])]
		if String(t["error"]) != "":
			text += " · error: " + PauseOverlay.export_error_text(String(t["error"]))
		if String(t["recovery"]) != "":
			text += " · " + _recovery_text(String(t["recovery"]))
	_task_label.text = text
	var active := st in ["QUEUED", "SCANNING", "GENERATING", "HASHING", "COPYING", "VERIFYING", "INDEXING", "CANCELLING"]
	_progress.visible = active
	if active:
		if int(t["total"]) > 0:
			_progress.indeterminate = false
			_progress.max_value = float(t["total"])
			_progress.value = float(t["done"])
		else:
			_progress.indeterminate = true  # no known denominator: never an invented percentage


static func _op_text(op: String) -> String:
	match op:
		"export_all", "scan_auto": return "Exportación"
		"retry_failed": return "Reintento"
		"export_selected": return "Exportar seleccionado"
		"import", "import_dir": return "Importación"
		"verify_existing": return "Verificación"
		"selftest": return "Autoprueba"
		"generate_bundle": return "Paquete de diagnóstico"
		"generate_snapshot": return "Copia del log"
		"generate_ab_test": return "Auditoría A→B"
		"": return "Tarea"
	return op


static func _recovery_text(code: String) -> String:
	match code:
		"free_space_then_retry": return "Libera espacio y pulsa «Reintentar fallidos»."
		"retry": return "Puedes reintentar."
		"retry_later": return "Inténtalo de nuevo más tarde."
	return ""


func _refresh_history() -> void:
	var keep := _selected_sha
	_list.clear()
	var hist := service.get_history()
	if hist.is_empty():
		var i := _list.add_item("No hay diagnósticos todavía. Ejecuta una auditoría o importa archivos recuperados.")
		_list.set_item_disabled(i, true)
		_list.set_item_selectable(i, false)
		_selected_sha = ""
		return
	var found := false
	for e in hist:
		var info := service.describe_entry(String(e["sha"]))
		var tag := String(info["phase"])
		var shown: String = String({"exported": "exportada", "pending": "pendiente", "failed": "ERROR", "exporting": "exportando"}.get(tag, tag))
		var extra := ""
		if bool(info.get("synthetic", false)):
			extra = "  · PRUEBA A→B"
		elif String(info["kind"]) == "va" and bool(info.get("zip_valid", false)) and not bool(info.get("audit_complete", false)):
			extra = "  · ZIP incompleto"
		var idx := _list.add_item("%s  [%s]  %s%s%s" % [e["name"], shown, String(e["original_name"]), extra,
			"  ! " + PauseOverlay.export_error_text(String(e["error"])) if String(e["error"]) != "" else ""])
		_list.set_item_metadata(idx, e["sha"])
		if e["sha"] == keep:
			_list.select(idx)
			found = true
	if not found:
		_selected_sha = ""


func _refresh_status() -> void:
	var s := service.get_status()
	var lr: Dictionary = s["last_run"].get("summary", {})
	var lines: Array[String] = [
		"Almacenamiento: %s" % service.backend.backend_name(),
		"Destino público: %s" % service.backend.location_hint(),
		"Build: %s%s" % [s["build"], " · PAUSA A→B ACTIVA" if s["held"] else ""],
		"Archivos: %d en total · %d exportados · %d pendientes · %d fallidos · %d importados" % [s["total"], s["exported"], s["pending"], s["failed"], s["imported"]],
		"Última ejecución: recuperados %d, exportados %d, duplicados %d, fallidos %d" % [int(lr.get("recovered", 0)), int(lr.get("exported", 0)), int(lr.get("duplicates", 0)), int(lr.get("failed", 0))],
	]
	if int(s["journal_error"]) != OK:
		lines.append("⚠ El diario privado no se pudo guardar (%s). Los archivos publicados siguen siendo válidos, pero el progreso podría repetirse tras un reinicio." % error_string(int(s["journal_error"])))
	if bool(s["journal_corrupt"]):
		lines.append("⚠ Se detectó un diario dañado: se conservó una copia (.corrupt) y se recuperó lo posible.")
	if String(lr.get("index_error", "")) != "":
		lines.append("⚠ Los archivos se publicaron pero el índice público no se pudo actualizar (%s)." % PauseOverlay.export_error_text(String(lr["index_error"])))
	(_page_text[Nav.Screen.SYSTEM_STATUS] as Label).text = "\n".join(lines)


func _refresh_details() -> void:
	var i := service.describe_entry(_selected_sha) if _selected_sha != "" else {}
	if i.is_empty():
		_details_label.text = "No hay ningún archivo seleccionado."
		return
	var l: Array[String] = [
		"%s — %s" % [i["name"], state_label(String(i["phase"])) if String(i["phase"]) in ["exported", "pending", "failed"] else String(i["phase"])],
		"Ruta pública: %s" % (String(i["public_path"]) if String(i["phase"]) == "exported" else "(aún no confirmada)"),
		"Tamaño: %d bytes" % int(i["size"]),
		"SHA-256 (original): %s" % String(i["sha"]),
		"Tipo: %s%s" % [i["kind"], " · ARCHIVO SINTÉTICO DE PRUEBA A→B (no es una auditoría real)" if bool(i["synthetic"]) else ""],
	]
	if String(i["kind"]) == "va":
		l.append("ZIP válido: %s · auditoría completa: %s" % ["sí" if bool(i["zip_valid"]) else "no", "sí" if bool(i["audit_complete"]) else "no"])
	l.append("Build de origen: %s" % (String(i["origin_build"]) if String(i["origin_build"]) != "" else "desconocido"))
	l.append("Build exportador: %s · exportado: %s" % [String(i["exporter_build"]), String(i["exported_at"]) if String(i["exported_at"]) != "" else "—"])
	l.append("Dispositivo de origen: %s · gráficos: %s" % [String(i["origin_device"]) if String(i["origin_device"]) != "" else "desconocido", String(i["graphics"]) if String(i["graphics"]) != "" else "desconocido"])
	l.append("Resultado del informe: %s · sesión: %s" % [String(i["result"]) if String(i["result"]) != "" else "desconocido", String(i["session"]) if String(i["session"]) != "" else "desconocida"])
	if String(i["error"]) != "":
		l.append("Error: %s (intentos: %d)" % [PauseOverlay.export_error_text(String(i["error"])), int(i["attempts"])])
	l.append("— Detalles técnicos —")
	l.append("Ruta privada: %s" % String(i["private_path"]))
	_details_label.text = "\n".join(l)


func _last_audit_summary() -> String:
	var t := _report_target()
	if t.is_empty():
		return "Todavía no hay ninguna auditoría."
	return "Último informe: %s · %s · resultado %s · %s" % [t["name"], "completo" if bool(t["audit_complete"]) else "ZIP incompleto o no verificable", String(t["result"]) if String(t["result"]) != "" else "desconocido",
		"exportado" if t["phase"] == "exported" else "exportación pendiente"]


func _on_job_finished(summary: Dictionary) -> void:
	if summary.has("generated"):
		return  # the A->B message ("created, NOT exported") must stay visible
	if String(summary.get("error", "")) != "":
		_result.text = "Error: %s" % PauseOverlay.export_error_text(String(summary["error"]))
	elif String(summary.get("type", "")) == "verify":
		_result.text = "Verificación: %d correctos, %d borrados, %d modificados, %d no comprobables." % [int(summary.get("verified", 0)), int(summary.get("missing", 0)), int(summary.get("modified", 0)), int(summary.get("unverifiable", 0))]
	elif String(summary.get("type", "")) == "selftest":
		_result.text = "Autoprueba %s" % ("SUPERADA" if String(summary.get("verification", "")) == "ok" else "CON FALLOS: %s" % JSON.stringify(summary.get("selftest", {})).left(200))
	else:
		_result.text = "Tarea terminada: %d exportados, %d fallidos, %d duplicados." % [int(summary.get("exported", 0)), int(summary.get("failed", 0)), int(summary.get("duplicates", 0))]


# --- actions -----------------------------------------------------------------------------------------------------

## Every press ends in a visible message. A disabled action cannot be pressed from the UI; if code presses it anyway
## the reason is shown instead of doing nothing.
func _on_button(id: String) -> void:
	if id == "back":
		if not navigator.back():
			_result.text = "No hay una pantalla anterior."
		return
	var st := action_state(id)
	if not bool(st["enabled"]):
		_result.text = String(st["reason"])
		return
	match id:
		"full_diag":
			full_diagnostic_requested.emit()
			_result.text = "Diagnóstico completo solicitado."
		"audit":
			audit_requested.emit()
			_result.text = "Auditoría solicitada."
		"export_all": _report_enqueue(service.export_all(), "Buscando y exportando pendientes…")
		"retry": _report_enqueue(service.retry_failed(), "Reintentando exportaciones fallidas…")
		"export_sel": _report_enqueue(service.export_entry(_selected_sha), "Exportando el archivo seleccionado…")
		"verify": _report_enqueue(service.verify_existing(), "Verificando archivos publicados (solo lectura)…")
		"selftest": _report_enqueue(service.run_selftest(), "Autoprueba de almacenamiento en curso…")
		"cancel":
			service.cancel()
			run_cancel_requested.emit()  # also stops a running audit / full diagnostic (their next frame; partial results are kept)
			_result.text = "Cancelación solicitada: la tarea se detendrá en cuanto termine el paso actual."
		"share_sel": _show_share(service.share_entry(_selected_sha))
		"share_last": _show_share(service.share_last())
		"details": _open_details()
		"copy_report": _copy_report()
		"import_dir":
			_report_enqueue(service.import_directory(OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS).path_join(DiagnosticCatalog.PUBLIC_ROOT)),
				"Buscando archivos recuperados en Descargas/FPS… (si Android no permite listarlos, usa «Importar archivos (selector)»)")
		"import_saf": _import_saf()
		"location":
			var opened := service.open_location("FPS/visual_audit")
			if bool(opened.get("ok", false)):
				navigator.external_started()
				_result.text = "Solicitud enviada a Android para abrir la carpeta (no queda confirmado que se abra). Ruta: %s" % service.backend.location_hint()
			else:
				_result.text = "No se pudo abrir la carpeta (%s). Está en %s: Archivos → Descargas → FPS." % [PauseOverlay.export_error_text(String(opened.get("error", ""))), service.backend.location_hint()]
		"bundle": _report_enqueue(service.generate("bundle"), "Creando el paquete de diagnóstico y exportándolo…")
		"log_snap": _report_enqueue(service.generate("snapshot"), "Copiando el log actual y exportándolo…")
		"ab_make":
			service.set_hold(true)
			_report_enqueue(service.generate("ab_test"), "Auditoría de prueba A→B creada (privada, NO exportada). Pausa activa SOLO para este build: instala el build B encima sin desinstalar.")
		"ab_release":
			service.set_hold(false)
			_report_enqueue(service.request_scan(), "Pausa A→B liberada: se exportará el archivo de prueba.")
	_update_actions()


func _report_enqueue(r: Dictionary, started: String) -> void:
	if bool(r.get("accepted", false)):
		_result.text = started
		return
	match String(r.get("reason", "")):
		"duplicate_queued", "duplicate_running": _result.text = "Esa tarea ya está en curso o en cola: no se duplica."
		"closing": _result.text = "El servicio se está cerrando."
		_: _result.text = "No se pudo iniciar la tarea (%s)." % String(r.get("reason", "?"))


func _show_share(r: Dictionary) -> void:
	if bool(r.get("ok", false)):
		navigator.external_started()
		_result.text = "Solicitud enviada a Android: se abrirá el selector de apps. No queda confirmado que se complete el envío."
	else:
		_result.text = "No se pudo compartir: %s" % PauseOverlay.export_error_text(String(r.get("error", "?")))


func _open_details() -> void:
	if _selected_sha == "":
		_result.text = "Selecciona un archivo de la lista."
		return
	navigator.open(Nav.Screen.FILE_DETAILS, {"sha": _selected_sha})


func _copy_report() -> void:
	var t := _report_target()
	if t.is_empty():
		_result.text = "Aún no hay ninguna auditoría que copiar."
		return
	DisplayServer.clipboard_set(DiagnosticExportService.clipboard_report("Informe %s (resultado %s)" % [t["name"], t["result"] if String(t["result"]) != "" else "desconocido"], t))
	_result.text = "Informe copiado al portapapeles."


func _import_saf() -> void:
	if not OS.has_feature("android") and not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_result.text = "El selector de archivos nativo no está disponible en esta plataforma."
		return
	var err := DisplayServer.file_dialog_show("Archivos recuperados", "", "", false, DisplayServer.FILE_DIALOG_MODE_OPEN_FILES, PackedStringArray(["*.zip,*.txt,*.log,*.json"]), _on_saf_picked)
	if err == OK:
		navigator.external_started()
		_result.text = "Selecciona los ZIP/logs recuperados…"
	else:
		_result.text = "No se pudo abrir el selector (%s)" % error_string(err)


func _on_saf_picked(ok: bool, paths: PackedStringArray, _filter: int) -> void:
	if not ok or paths.is_empty():
		_result.text = "Importación cancelada: no se seleccionó ningún archivo."
		return
	_report_enqueue(service.import_paths(Array(paths)), "Importando %d archivo(s)…" % paths.size())


func _unhandled_input(event: InputEvent) -> void:
	# Only a standalone panel (no game navigator) handles Escape itself; in the game AppLifecycle routes it.
	if _own_nav and event.is_action_pressed("ui_cancel") and navigator.handle_back():
		get_viewport().set_input_as_handled()
