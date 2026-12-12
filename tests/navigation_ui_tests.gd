extends Node
## Integration tests of the diagnostics navigation through REAL input events (touch taps and key events pushed to the
## root viewport), real layout geometry at several window sizes, the global AppLifecycle/Navigator autoloads and the
## real PauseOverlay + DiagnosticsPanel scenes. Nothing here calls `pressed.emit()` to navigate.

const SyntheticAudit = preload("res://tests/fixtures/synthetic_audit.gd")
const Nav = preload("res://scripts/core/navigation_controller.gd")
const ROOT := "user://ci_nav"

class SlowBackend extends FilesystemExportBackend:
	var delay_ms := 0

	func write_file(dir: String, name: String, source_path: String, mime: String, expected_sha: String, cancel: Callable) -> Dictionary:
		if delay_ms > 0:
			OS.delay_msec(delay_ms)
		return super.write_file(dir, name, source_path, mime, expected_sha, cancel)

class FailingBackend extends FilesystemExportBackend:
	func write_file(_dir: String, _name: String, _source_path: String, _mime: String, _expected_sha: String, _cancel: Callable) -> Dictionary:
		return {"ok": false, "error": "disk_full"}


var assertions := 0
var failures := 0
var _n := 0


func _expect(cond: bool, what: String) -> void:
	assertions += 1
	if not cond:
		failures += 1
		push_error("FAILED: %s" % what)


func _frames(n := 3) -> void:
	for _i in n:
		await get_tree().process_frame


func _wipe(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_wipe(dir.path_join(d))
		DirAccess.remove_absolute(dir.path_join(d))


func _case() -> Dictionary:
	_n += 1
	var base := ProjectSettings.globalize_path(ROOT).path_join("c%d" % _n)
	_wipe(base)
	DirAccess.make_dir_recursive_absolute(base.path_join("private/visual_audit"))
	DirAccess.make_dir_recursive_absolute(base.path_join("public"))
	return {"base": base, "va": base.path_join("private/visual_audit"), "public": base.path_join("public"), "journal": base.path_join("state/journal.json")}


func _svc(c: Dictionary, backend: FilesystemExportBackend = null) -> DiagnosticExportService:
	var s := DiagnosticExportService.new()
	add_child(s)
	s.scan_dirs = [String(c["va"])]
	s.setup(backend if backend != null else FilesystemExportBackend.new(String(c["public"])), String(c["journal"]), "nav-test")
	return s


func _va(c: Dictionary, stamp: String, content: String) -> String:
	var p := String(c["va"]).path_join("visual_audit_%s.zip" % stamp)
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string(content)
	f.close()
	return p


# --- real input -------------------------------------------------------------------------------------------------

func _inject(event: InputEvent) -> void:
	get_tree().root.push_input(event, true)
	await get_tree().process_frame


func _touch(index: int, pressed: bool, pos: Vector2) -> InputEventScreenTouch:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.pressed = pressed
	e.position = pos
	return e


func _tap(pos: Vector2) -> void:
	await _inject(_touch(1, true, pos))
	await _inject(_touch(1, false, pos))


func _tap_control(c: Control) -> void:
	await _tap(c.get_global_rect().get_center())


func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	await _inject(e)
	var u := InputEventKey.new()
	u.keycode = code
	u.physical_keycode = code
	u.pressed = false
	await _inject(u)


# --- harness ----------------------------------------------------------------------------------------------------

func _to_playing() -> void:
	get_tree().paused = false
	if GameState.current_phase == GameState.Phase.PAUSED:
		GameState.transition_to(GameState.Phase.PLAYING)
	if GameState.current_phase == GameState.Phase.BOOT:
		GameState.transition_to(GameState.Phase.LOADING)
	if GameState.current_phase == GameState.Phase.MENU:
		GameState.transition_to(GameState.Phase.LOADING)
	if GameState.current_phase == GameState.Phase.LOADING:
		GameState.transition_to(GameState.Phase.PLAYING)


func _overlay(svc: DiagnosticExportService) -> PauseOverlay:
	_to_playing()
	await _frames(2)
	var o: PauseOverlay = preload("res://scenes/ui/pause_overlay.tscn").instantiate()
	o.export_service = svc
	get_tree().root.add_child(o)
	await _frames(2)
	return o


func _teardown(o: PauseOverlay) -> void:
	_to_playing()
	await _frames(2)
	o.queue_free()
	await _frames(2)


func _set_window(size: Vector2i) -> void:
	get_window().size = size
	await _frames(3)


func _pause_and_open_diag(o: PauseOverlay) -> DiagnosticsPanel:
	AppLifecycle.request_pause()
	await _frames(2)
	var btn := o.get_node("Center/Panel/Diagnostics") as Button
	await _tap_control(btn)
	await _frames(2)
	return o._diagnostics


func run() -> void:
	await _t_flow_and_back()
	await _t_escape_and_android_back()
	await _t_geometry_all_screens()
	await _t_history_sizes()
	await _t_rapid_presses()
	await _t_close_during_task()
	await _t_export_card_follows_states()
	await _t_lifecycle()
	await _t_action_reasons()
	await _t_navigator_rules()
	await _t_last_report_ignores_synthetic()
	_wipe(ProjectSettings.globalize_path(ROOT))


func _t_flow_and_back() -> void:
	var c := _case()
	_va(c, "2026-12-09_01-00-00", "flow audit")
	var svc := _svc(c)
	svc.run_job({"type": "scan", "auto": true})
	var o := await _overlay(svc)
	_expect(Navigator.current == Nav.Screen.PLAYING and not Navigator.input_blocked(), "gameplay: no screen open, combat input allowed")
	AppLifecycle.request_pause()
	await _frames(2)
	_expect(Navigator.current == Nav.Screen.PAUSE and Navigator.input_blocked(), "pausing opens PAUSE and blocks combat input")
	var panel := await _pause_and_open_diag_from_paused(o)
	_expect(panel != null and Navigator.current == Nav.Screen.DIAGNOSTICS_HOME, "tapping Diagnostics opens the home page")
	_expect(not (o.get_node("Center") as Control).visible, "the pause menu is hidden while diagnostics is active")
	_expect(panel.get_parent() == o and o.find_children("*", "DiagnosticsPanel", false, false).size() == 1, "exactly one panel instance")
	# Four areas from home, each by tapping its card; Back by tapping the Back button.
	var cards := {Nav.Screen.AUDIT: "nav_%d" % Nav.Screen.AUDIT, Nav.Screen.HISTORY: "nav_%d" % Nav.Screen.HISTORY,
		Nav.Screen.SYSTEM_STATUS: "nav_%d" % Nav.Screen.SYSTEM_STATUS, Nav.Screen.ADVANCED: "nav_%d" % Nav.Screen.ADVANCED}
	for screen in cards:
		await _tap_control(panel.button(cards[screen]))
		_expect(Navigator.current == screen, "tapping the card opens %s" % Nav.screen_name(screen))
		_expect(_only_page_visible(panel, screen), "only the %s page is visible" % Nav.screen_name(screen))
		_expect(panel.button("back").is_visible_in_tree(), "Back is visible on %s" % Nav.screen_name(screen))
		await _tap_control(panel.button("back"))
		_expect(Navigator.current == Nav.Screen.DIAGNOSTICS_HOME, "Back from %s returns to home, not to gameplay" % Nav.screen_name(screen))
		_expect(get_tree().paused and GameState.current_phase == GameState.Phase.PAUSED, "the game stays paused inside diagnostics")
	# Details screen: history -> select -> details -> back -> back.
	await _tap_control(panel.button("nav_%d" % Nav.Screen.HISTORY))
	var list: ItemList = panel._list
	_expect(list.item_count == 1, "history lists the audit")
	var item_rect := list.get_item_rect(0)
	await _tap(list.get_global_rect().position + item_rect.get_center())
	_expect(panel.selected_sha() != "", "tapping a row selects it")
	await _tap_control(panel.button("details"))
	_expect(Navigator.current == Nav.Screen.FILE_DETAILS and panel._details_label.text.contains("Ruta privada"), "details opens and shows the technical section")
	_expect(not panel._details_label.text.split("— Detalles técnicos —")[0].contains("user://"), "the private path appears only under the technical details")
	await _tap_control(panel.button("back"))
	_expect(Navigator.current == Nav.Screen.HISTORY, "Back from details returns to history")
	await _tap_control(panel.button("back"))
	await _tap_control(panel.button("back"))
	_expect(Navigator.current == Nav.Screen.PAUSE and (o.get_node("Center") as Control).visible and not panel.is_open(), "Back from home returns to the pause menu, which is visible again")
	_expect(get_tree().paused, "still paused after leaving diagnostics")
	# A second visit reuses the same panel (never a duplicate).
	for i in 4:
		await _tap_control(o.get_node("Center/Panel/Diagnostics") as Button)
		await _tap_control(panel.button("back"))
	_expect(o.find_children("*", "DiagnosticsPanel", false, false).size() == 1, "five open/close cycles leave exactly one panel")
	await _teardown(o)
	svc.queue_free()


func _pause_and_open_diag_from_paused(o: PauseOverlay) -> DiagnosticsPanel:
	await _tap_control(o.get_node("Center/Panel/Diagnostics") as Button)
	await _frames(2)
	return o._diagnostics


func _only_page_visible(panel: DiagnosticsPanel, screen: int) -> bool:
	for s in [Nav.Screen.DIAGNOSTICS_HOME, Nav.Screen.AUDIT, Nav.Screen.HISTORY, Nav.Screen.SYSTEM_STATUS, Nav.Screen.ADVANCED, Nav.Screen.FILE_DETAILS]:
		if panel.page(s).visible != (s == screen):
			return false
	return true


func _t_escape_and_android_back() -> void:
	var c := _case()
	_va(c, "2026-12-09_01-00-00", "esc audit")
	var svc := _svc(c)
	svc.run_job({"type": "scan", "auto": true})
	var o := await _overlay(svc)
	AppLifecycle.request_pause()
	await _frames(2)
	var panel := await _pause_and_open_diag_from_paused(o)
	await _tap_control(panel.button("nav_%d" % Nav.Screen.HISTORY))
	# Escape from a submenu goes to its parent and never toggles gameplay.
	await _key(KEY_ESCAPE)
	_expect(Navigator.current == Nav.Screen.DIAGNOSTICS_HOME and GameState.current_phase == GameState.Phase.PAUSED, "Escape on history -> home, game still paused")
	AppLifecycle.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	await _frames(2)
	_expect(Navigator.current == Nav.Screen.PAUSE and GameState.current_phase == GameState.Phase.PAUSED, "Android Back on home -> pause menu, game still paused")
	_expect(not panel.is_open() and (o.get_node("Center") as Control).visible, "the pause menu is the only visible menu")
	await _key(KEY_ESCAPE)
	await _frames(2)
	_expect(Navigator.current == Nav.Screen.PLAYING and GameState.current_phase == GameState.Phase.PLAYING and not get_tree().paused, "Escape on the pause menu resumes the game")
	await _key(KEY_ESCAPE)
	await _frames(2)
	_expect(Navigator.current == Nav.Screen.PAUSE and get_tree().paused, "Escape during gameplay pauses")
	# Deep stack: pause -> home -> history -> details, then back out with the key all the way.
	panel = await _pause_and_open_diag_from_paused(o)
	await _tap_control(panel.button("nav_%d" % Nav.Screen.HISTORY))
	var list: ItemList = panel._list
	await _tap(list.get_global_rect().position + list.get_item_rect(0).get_center())
	await _tap_control(panel.button("details"))
	var seen: Array = []
	for i in 3:
		await _key(KEY_ESCAPE)
		seen.append(Navigator.current)
	_expect(seen == [Nav.Screen.HISTORY, Nav.Screen.DIAGNOSTICS_HOME, Nav.Screen.PAUSE], "three Backs unwind details -> history -> home -> pause (%s)" % [seen])
	await _teardown(o)
	svc.queue_free()


func _t_geometry_all_screens() -> void:
	var c := _case()
	for i in 3:
		_va(c, "2026-12-09_0%d-00-00" % (i + 1), "geo %d" % i)
	var svc := _svc(c)
	svc.run_job({"type": "scan", "auto": true})
	var o := await _overlay(svc)
	var saved := get_window().size
	for size in [Vector2i(480, 270), Vector2i(1280, 720), Vector2i(1600, 720), Vector2i(2400, 1080), Vector2i(1024, 768)]:
		await _set_window(size)
		AppLifecycle.request_pause()
		await _frames(2)
		var panel := await _pause_and_open_diag_from_paused(o)
		var vr := get_tree().root.get_visible_rect()
		var tag := "%dx%d" % [size.x, size.y]
		for screen in [Nav.Screen.DIAGNOSTICS_HOME, Nav.Screen.AUDIT, Nav.Screen.HISTORY, Nav.Screen.SYSTEM_STATUS, Nav.Screen.ADVANCED, Nav.Screen.FILE_DETAILS]:
			var name := Nav.screen_name(screen)
			if screen == Nav.Screen.FILE_DETAILS:
				Navigator.open(Nav.Screen.HISTORY) if Navigator.current == Nav.Screen.DIAGNOSTICS_HOME else null
				panel.select_sha(String(svc.get_history()[0]["sha"]))
				Navigator.open(Nav.Screen.FILE_DETAILS, {"sha": panel.selected_sha()})
			elif screen != Nav.Screen.DIAGNOSTICS_HOME:
				if Navigator.current != Nav.Screen.DIAGNOSTICS_HOME:
					Navigator.back()
				Navigator.open(screen)
			await _frames(2)
			var back := panel.button("back")
			_expect(back.is_visible_in_tree() and vr.encloses(back.get_global_rect()), "%s %s: Back is on screen" % [tag, name])
			_expect(back.get_global_rect().size.y >= 56.0, "%s %s: Back is touch-sized (%s)" % [tag, name, back.get_global_rect().size])
			_expect(not _inside_scroll(back), "%s %s: Back is outside every ScrollContainer" % [tag, name])
			var body := panel.page(screen)
			_expect(body.get_global_rect().size.y >= 120.0, "%s %s: the body keeps room to work (%d px)" % [tag, name, int(body.get_global_rect().size.y)])
			for b in _buttons_in(body):
				if not b.is_visible_in_tree():
					continue
				var sc := _scroll_of(b)
				if sc != null:
					sc.ensure_control_visible(b)
					await get_tree().process_frame
				var r: Rect2 = b.get_global_rect()
				_expect(r.position.x >= vr.position.x - 0.5 and r.end.x <= vr.end.x + 0.5, "%s %s: '%s' fits horizontally" % [tag, name, b.text.get_slice("\n", 0)])
				_expect(r.size.y >= 56.0, "%s %s: '%s' is touch-sized" % [tag, name, b.text.get_slice("\n", 0)])
				if sc != null:
					var sr := sc.get_global_rect()
					_expect(r.position.y >= sr.position.y - 1.0 and r.end.y <= sr.end.y + 1.0, "%s %s: '%s' can be scrolled into view" % [tag, name, b.text.get_slice("\n", 0)])
				else:
					_expect(r.position.y >= vr.position.y and r.end.y <= vr.end.y + 0.5, "%s %s: '%s' is inside the screen" % [tag, name, b.text.get_slice("\n", 0)])
			if body is ScrollContainer:
				_expect((body as ScrollContainer).get_child(0).get_combined_minimum_size().x <= body.size.x + 1.0, "%s %s: no horizontal overflow" % [tag, name])
		# Real tap on Back unwinds from wherever we are.
		var guard := 0
		while Navigator.current != Nav.Screen.PAUSE and guard < 6:
			await _tap_control(panel.button("back"))
			guard += 1
		_expect(Navigator.current == Nav.Screen.PAUSE, "%s: Back taps unwind to the pause menu" % tag)
		_to_playing()
		await _frames(2)
	await _set_window(saved)
	await _teardown(o)
	svc.queue_free()


func _inside_scroll(n: Node) -> bool:
	var p := n.get_parent()
	while p != null:
		if p is ScrollContainer:
			return true
		p = p.get_parent()
	return false


func _scroll_of(n: Node) -> ScrollContainer:
	var p := n.get_parent()
	while p != null:
		if p is ScrollContainer:
			return p
		p = p.get_parent()
	return null


func _buttons_in(n: Node) -> Array:
	var out: Array = []
	if n is Button:
		out.append(n)
	for ch in n.get_children():
		out.append_array(_buttons_in(ch))
	return out


func _t_history_sizes() -> void:
	# Empty history.
	var c := _case()
	var svc := _svc(c)
	var o := await _overlay(svc)
	var panel := await _pause_and_open_diag_from_paused_full(o)
	await _tap_control(panel.button("nav_%d" % Nav.Screen.HISTORY))
	_expect(panel._list.item_count == 1 and not panel._list.is_selected(0), "empty history shows one non-selectable explanatory row")
	_expect(panel.button("details").disabled and panel.button("export_sel").disabled and panel.button("share_sel").disabled, "empty history: selection actions are disabled")
	_expect(panel.hint_text().contains("Selecciona") or panel.hint_text().contains("No disponible"), "empty history: the screen says why (%s)" % panel.hint_text())
	await _tap_control(panel.button("details"))  # a tap on a disabled button must not navigate
	_expect(Navigator.current == Nav.Screen.HISTORY, "a disabled button does not navigate")
	await _teardown(o)
	svc.queue_free()
	# 1000 entries.
	var c2 := _case()
	var svc2 := _svc(c2)
	for i in 1000:
		var sha := "%064x" % (i + 1)
		svc2.journal.entries()[sha] = {"kind": "va", "original_name": "visual_audit_2026-01-01_00-00-%02d.zip" % (i % 60), "origin": "user://x/%d.zip" % i, "timestamp": i,
			"source": "private", "state": "exported" if i % 3 else "failed", "attempts": 1, "error": "" if i % 3 else "io", "size": 10, "build": "t", "adopted": false,
			"number": i + 1, "name": "VA%03d.zip" % (i + 1), "dest_sha": sha if i % 3 else ""}
	svc2.journal.data["counters"]["va"] = 1000
	var o2 := await _overlay(svc2)
	var p2 := await _pause_and_open_diag_from_paused_full(o2)
	var t0 := Time.get_ticks_msec()
	await _tap_control(p2.button("nav_%d" % Nav.Screen.HISTORY))
	var took := Time.get_ticks_msec() - t0
	_expect(p2._list.item_count == 1000, "1000 entries are all listed")
	_expect(took < 4000, "opening a 1000-entry history is fast enough (%d ms incl. 2 frames)" % took)
	_expect(p2.button("back").is_visible_in_tree() and get_tree().root.get_visible_rect().encloses(p2.button("back").get_global_rect()), "Back still on screen with 1000 entries")
	p2._list.select(500)
	p2._list.item_selected.emit(500)
	_expect(p2.selected_sha() != "" and not p2.button("details").disabled, "selection works deep in a long list")
	await _tap_control(p2.button("back"))
	_expect(Navigator.current == Nav.Screen.DIAGNOSTICS_HOME, "Back works with a long history")
	await _teardown(o2)
	svc2.queue_free()


func _pause_and_open_diag_from_paused_full(o: PauseOverlay) -> DiagnosticsPanel:
	AppLifecycle.request_pause()
	await _frames(2)
	return await _pause_and_open_diag_from_paused(o)


func _t_rapid_presses() -> void:
	var c := _case()
	for i in 3:
		_va(c, "2026-12-09_0%d-00-00" % (i + 1), "rapid %d" % i)
	var be := SlowBackend.new(String(c["public"]))
	be.delay_ms = 120
	var svc := _svc(c, be)
	var o := await _overlay(svc)
	var panel := await _pause_and_open_diag_from_paused_full(o)
	await _tap_control(panel.button("nav_%d" % Nav.Screen.HISTORY))
	var tasks_seen := {}
	svc.task_updated.connect(func(t: Dictionary): tasks_seen[int(t["id"])] = true)
	for i in 8:
		await _tap_control(panel.button("export_all"))  # real taps, one frame apart
	_expect(svc._queue.size() <= 1, "eight rapid taps leave at most one queued job")
	await svc.wait_idle()
	await _frames(3)
	_expect(tasks_seen.size() == 1, "eight rapid taps created exactly one task (%d)" % tasks_seen.size())
	_expect(svc.get_status()["exported"] == 3 and DirAccess.get_files_at(String(c["public"]).path_join("FPS/visual_audit")).size() == 3, "three audits exported once each, no duplicates")
	_expect(panel.result_text() != "", "the user always gets a message")
	# Rapid Back taps never skip past the pause menu or resume the game.
	await _tap_control(panel.button("back"))
	for i in 6:
		await _tap_control(panel.button("back"))
	_expect(Navigator.current == Nav.Screen.PAUSE and get_tree().paused, "repeated Back taps stop at the pause menu")
	await _teardown(o)
	svc.queue_free()


## The pause-menu export card must track the REAL export: every state the service goes through reaches the screen, in
## order, ends on "exportada y verificada", and shows the failure (not a stale success) when the backend fails.
func _t_export_card_follows_states() -> void:
	var c := _case()
	var path := _va(c, "2026-12-09_05-00-00", "card audit")
	var be := SlowBackend.new(String(c["public"]))
	be.delay_ms = 150
	var svc := _svc(c, be)
	var o := await _overlay(svc)
	var state := o.get_node("Center/Panel/ExportCard/ExportState") as Label
	o.track_audit(path)
	_expect(state.text.begins_with("AUDITORÍA GENERADA") or state.text.begins_with("EXPORTACIÓN PENDIENTE"), "before the job the card says the file is not exported yet (%s)" % state.text)
	var seen: Array[String] = [state.text]
	svc.request_scan()
	var guard := 0
	while svc.is_busy() and guard < 200:
		await _frames(1)
		if seen[seen.size() - 1] != state.text:
			seen.append(state.text)
		guard += 1
	await _frames(3)
	if seen[seen.size() - 1] != state.text:
		seen.append(state.text)
	_expect(state.text.begins_with("EXPORTADA Y VERIFICADA"), "the card ends on 'exported and verified' (%s)" % state.text)
	_expect(seen.size() >= 2 and not seen[0].begins_with("EXPORTADA"), "the card changed while the export ran (%d distinct states: %s)" % [seen.size(), str(seen)])
	_expect(state.get_theme_color("font_color") == PauseOverlay.COLOR_OK, "the card turns to the OK colour on success")
	# Failure path: a backend that refuses to write must surface an error, never leave a stale success/pending text.
	var c2 := _case()
	var path2 := _va(c2, "2026-12-09_06-00-00", "card audit failing")
	var bad := FailingBackend.new(String(c2["public"]))
	var svc2 := _svc(c2, bad)
	o.set_export_service(svc2)
	o.track_audit(path2)
	svc2.request_scan()
	await svc2.wait_idle()
	await _frames(3)
	_expect(state.text.begins_with("ERROR DE EXPORTACIÓN") and state.get_theme_color("font_color") == PauseOverlay.COLOR_BAD, "a failed export shows the error and the error colour (%s)" % state.text)
	await _teardown(o)
	svc.queue_free()
	svc2.queue_free()


func _t_close_during_task() -> void:
	var c := _case()
	for i in 4:
		_va(c, "2026-12-09_0%d-00-00" % (i + 1), "close %d" % i)
	var be := SlowBackend.new(String(c["public"]))
	be.delay_ms = 150
	var svc := _svc(c, be)
	var o := await _overlay(svc)
	var panel := await _pause_and_open_diag_from_paused_full(o)
	await _tap_control(panel.button("nav_%d" % Nav.Screen.HISTORY))
	await _tap_control(panel.button("export_all"))
	_expect(svc.is_busy(), "the export is running")
	await _tap_control(panel.button("back"))
	await _tap_control(panel.button("back"))
	_to_playing()
	await _frames(3)
	_expect(Navigator.current == Nav.Screen.PLAYING, "left diagnostics and resumed while the task runs")
	await svc.wait_idle()
	await _frames(3)
	_expect(svc.get_status()["exported"] == 4 and svc.task_snapshot()["state"] == "COMPLETED", "the task completed although its screen was closed")
	# Re-open: the task bar shows the real final state.
	panel = await _pause_and_open_diag_from_paused_full(o)
	_expect(panel._task_label.text.contains("Completada"), "reopened panel shows the finished task (%s)" % panel._task_label.text)
	await _teardown(o)
	# Freeing the overlay (and its panel) while a task runs must not crash or leave dangling callbacks.
	var c2 := _case()
	for i in 3:
		_va(c2, "2026-12-09_0%d-00-00" % (i + 1), "free %d" % i)
	var be2 := SlowBackend.new(String(c2["public"]))
	be2.delay_ms = 120
	var svc2 := _svc(c2, be2)
	var o2 := await _overlay(svc2)
	var p2 := await _pause_and_open_diag_from_paused_full(o2)
	svc2.export_all()
	await _frames(2)
	_to_playing()
	await _frames(2)
	o2.queue_free()
	await _frames(4)
	await svc2.wait_idle()
	await _frames(3)
	_expect(svc2.get_status()["exported"] == 3 and Navigator.current == Nav.Screen.PLAYING, "freeing the UI mid-task leaves the service and navigator consistent")
	_expect(not is_instance_valid(p2), "the panel was freed with its overlay")
	svc.queue_free()
	svc2.queue_free()


func _t_lifecycle() -> void:
	var c := _case()
	_va(c, "2026-12-09_01-00-00", "life")
	var svc := _svc(c)
	svc.run_job({"type": "scan", "auto": true})
	var o := await _overlay(svc)
	var panel := await _pause_and_open_diag_from_paused_full(o)
	await _tap_control(panel.button("nav_%d" % Nav.Screen.HISTORY))
	var list: ItemList = panel._list
	await _tap(list.get_global_rect().position + list.get_item_rect(0).get_center())
	# Minimise / lose focus / external app: screen, selection and pause survive; no input stays stuck.
	Input.action_press("fire")
	Navigator.external_started()
	AppLifecycle.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await _frames(2)
	_expect(not Input.is_action_pressed("fire"), "backgrounding releases stuck combat input")
	AppLifecycle.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	AppLifecycle.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	AppLifecycle.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await _frames(3)
	_expect(Navigator.current == Nav.Screen.HISTORY and get_tree().paused and panel.selected_sha() != "", "after minimise/resume the same screen, selection and pause are intact")
	_expect(panel.button("back").is_visible_in_tree(), "Back still available after resuming")
	await _tap_control(panel.button("back"))
	_expect(Navigator.current == Nav.Screen.DIAGNOSTICS_HOME, "navigation works after the app comes back")
	await _teardown(o)
	svc.queue_free()


func _t_action_reasons() -> void:
	var c := _case()
	_va(c, "2026-12-09_01-00-00", "reasons")
	var svc := _svc(c)
	var o := await _overlay(svc)
	var panel := await _pause_and_open_diag_from_paused_full(o)
	var states := {}
	for phase in ["fresh", "after_export"]:
		if phase == "after_export":
			svc.run_job({"type": "scan", "auto": true})
			panel.refresh()
		for id in DiagnosticsPanel.LABELS:
			var b := panel.button(id)
			if b == null:
				continue
			var st := panel.action_state(id)
			_expect(bool(st["enabled"]) or String(st["reason"]) != "", "[%s] action '%s' is enabled or explains why not" % [phase, id])
			states["%s/%s" % [phase, id]] = st["enabled"]
	_expect(states["fresh/retry"] == false and states["after_export/verify"] == true and states["fresh/verify"] == false, "retry needs failures; verify needs exported files")
	_expect(states["after_export/share_last"] == true and states["fresh/share_last"] == false, "share last needs an exported file")
	# A press on a disabled action shows the reason instead of doing nothing.
	panel._on_button("retry")
	_expect(panel.result_text().contains("No hay exportaciones fallidas"), "pressing a disabled action explains why (%s)" % panel.result_text())
	await _teardown(o)
	svc.queue_free()


func _t_navigator_rules() -> void:
	var nav: Node = Nav.new()
	add_child(nav)
	var rejected: Array = []
	nav.transition_rejected.connect(func(a, b, r): rejected.append([a, b, r]))
	_expect(not nav.open(Nav.Screen.HISTORY) and rejected.size() == 1, "cannot jump from gameplay to history")
	nav.on_pause_changed(true)
	_expect(not nav.open(Nav.Screen.FILE_DETAILS) and rejected.size() == 2, "cannot open details from the pause menu")
	_expect(nav.open(Nav.Screen.DIAGNOSTICS_HOME) and nav.open(Nav.Screen.ADVANCED), "legal descent works")
	_expect(not nav.open(Nav.Screen.AUDIT), "siblings are not directly reachable (must go through home)")
	# Random walk with a recorded seed: the stack is always a path of parents and exactly one screen is visible.
	var rng := RandomNumberGenerator.new()
	rng.seed = 20260101
	print("navigation: random walk seed=%d" % rng.seed)
	var nodes := {}
	for s in Nav.Screen.values():
		var n := Control.new()
		add_child(n)
		nodes[s] = n
		nav.register(s, n)
	for step in 300:
		var op := rng.randi_range(0, 3)
		match op:
			0: nav.open(rng.randi_range(0, 7))
			1: nav.back()
			2: nav.on_pause_changed(rng.randf() < 0.5)
			3: nav.handle_back()
		var visible_count := 0
		for s in nodes:
			if (nodes[s] as Control).visible:
				visible_count += 1
				_expect(int(s) == nav.current, "step %d: the visible screen is the current one" % step)
		_expect(visible_count == 1, "step %d: exactly one screen visible (%d)" % [step, visible_count])
		var chain: int = nav.current
		var hops := 0
		while chain != Nav.Screen.PLAYING and hops < 10:
			chain = int(Nav.PARENT[chain])
			hops += 1
		_expect(chain == Nav.Screen.PLAYING and hops <= 4, "step %d: the current screen is at most 4 parents from gameplay" % step)
		_expect(nav.input_blocked() == (nav.current != Nav.Screen.PLAYING), "step %d: input blocking mirrors the screen" % step)
	for n in nodes.values():
		n.queue_free()
	nav.queue_free()


func _t_last_report_ignores_synthetic() -> void:
	var c := _case()
	var real := _va(c, "2026-12-09_01-00-00", "real")
	var svc := _svc(c)
	svc.run_job({"type": "scan", "auto": true})
	SyntheticAudit.make(String(c["va"]), "x")
	svc.run_job({"type": "scan", "auto": true})
	var o := await _overlay(svc)
	var panel := await _pause_and_open_diag_from_paused_full(o)
	var t: Dictionary = panel._report_target()
	_expect(not t.is_empty() and not bool(t["synthetic"]) and t["sha"] == DiagnosticCatalog.sha256_file(real), "the 'last audit' is never the synthetic A->B file")
	await _teardown(o)
	svc.queue_free()
