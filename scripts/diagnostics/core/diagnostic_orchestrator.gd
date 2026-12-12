class_name DiagnosticOrchestrator
extends RefCounted
## One-button full diagnostic: nine ordered steps, each a DiagnosticResult. Every collaborator is injected through
## `deps` (Callables) so each step can run alone and the whole flow is testable without a renderer or a device.
##   env()      -> Dictionary {ok: bool, details: String}
##   storage()  -> Dictionary {ok: bool, details: String}                       (may be a coroutine)
##   perf()     -> Dictionary {dts: PackedInt64Array, events: Array}
##   audit()    -> Dictionary as VisualAudit.run() {summary, results, zip_path}  (may be a coroutine)
##   engine()   -> Dictionary {errors, warnings, recent}  (LogService.error_summary, cumulative; diffed per run)
##   export(path) -> Dictionary {ok: bool, state: String, details: String}      (may be a coroutine)
## Overall verdict is PASS only if no step is SKIP/WARN/FAIL/ERROR/CANCELLED: absence of evidence is INCONCLUSIVE.

const DResult = preload("res://scripts/diagnostics/core/diagnostic_result.gd")
const Profiler = preload("res://scripts/diagnostics/core/performance_profiler.gd")
const Mech = preload("res://scripts/diagnostics/core/gameplay_validator.gd")
const Monitor = preload("res://scripts/diagnostics/core/runtime_monitor.gd")
const Renderer = preload("res://scripts/diagnostics/core/report_renderer.gd")

signal step_changed(index: int, id: String, state: String)

const STEPS := ["ENV", "STORAGE", "PERF", "VISUAL", "MECH", "ENGINE", "REPORT", "EXPORT", "PRESENT"]

var deps: Dictionary = {}
var out_dir := "user://diagnostics/bundles"
var running := false
var results: Array = []
var last_run: Dictionary = {}
var _cancel := false
var _engine_before := {}
## Original perf measurement of this run (kept for the CSV/HTML evidence): {dts, prov, gates}.
var _perf_evidence := {}


## Real collaborators (used by the in-game button and the CLI runner): one wiring, two entry points.
## `host` must be inside the tree (the audit renders in its own viewport). `on_progress(message, preview)` is optional.
static func real_deps(host: Node, service: Object, on_progress := Callable()) -> Dictionary:
	var audit_script: GDScript = load("res://scripts/diagnostics/visual_audit.gd")
	var current := {"audit": null}
	var root: Node = host.get_tree().root
	var deps := {
		"env": func(): return probe_environment(),
		"storage": func(): return await _storage_selftest(service),
		"perf": func(): return root.get_node("PerfMonitor").best_segment(),
		"audit": func():
			var a: Node = audit_script.new()
			current["audit"] = a
			host.add_child(a)
			if on_progress.is_valid():
				a.progress.connect(on_progress)
			var res: Dictionary = await a.run()
			a.queue_free()
			current["audit"] = null
			return res,
		"cancel_audit": func():
			if current["audit"] != null and is_instance_valid(current["audit"]):
				current["audit"].cancel(),
		"engine": func(): return root.get_node("LogService").error_summary(),
		"export": func(path): return await _export_and_verify(service, path),
		"journal_path": service.journal.path if service != null else "user://diagnostics/journal.json",
	}
	return deps


## Storage self-test through the real service (serialized with every other job); PASS only if the backend verified a write/read round trip.
static func _storage_selftest(service: Object) -> Dictionary:
	if service == null:
		return {"ok": false, "details": "Servicio de exportación no disponible"}
	if not service.backend.has_method("selftest"):
		return {"skip": true, "details": "El almacenamiento (%s) no tiene autoprueba (solo Android); el paso EXPORT verifica la publicación real" % service.backend.backend_name()}
	var t: Dictionary = service.run_selftest()
	if not bool(t.get("accepted", false)) and not String(t.get("reason", "")).begins_with("duplicate"):
		return {"ok": false, "details": "Autoprueba rechazada: %s" % t.get("reason", "")}
	await service.wait_idle()
	var snap: Dictionary = service.task_snapshot()
	var ok: bool = snap.get("op", "") == "selftest" and snap.get("state", "") == "COMPLETED" and String(snap.get("summary", {}).get("verification", "")) == "ok"
	return {"ok": ok, "details": "autoprueba %s" % String(snap.get("summary", {}).get("verification", snap.get("state", "?")))}


## Publishes the report through the real service and reads it back from the public location (hash verified by the service).
static func _export_and_verify(service: Object, path: String) -> Dictionary:
	if service == null:
		return {"ok": false, "state": "unavailable", "details": "Servicio no disponible"}
	service.notify_new_file(path)
	await service.wait_idle()
	var origin: Dictionary = service.describe_origin(path)
	var phase := String(origin.get("phase", ""))
	return {"ok": phase == "exported", "state": phase, "details": "exportación %s" % phase}


## Default environment probe: user:// must be writable and readable back.
static func probe_environment() -> Dictionary:
	var path := "user://.diag_probe"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "details": "user:// no escribible (%s)" % error_string(FileAccess.get_open_error())}
	f.store_string("probe")
	f.close()
	var ok := FileAccess.get_file_as_string(path) == "probe"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return {"ok": ok, "details": "user:// ok · %s · %s" % [OS.get_name(), RenderingServer.get_current_rendering_driver_name()]}


func cancel() -> void:
	_cancel = true
	if deps.has("cancel_audit"):
		(deps["cancel_audit"] as Callable).call()


## Runs one step in isolation (module reuse). Returns its result.
func run_step(id: String) -> Dictionary:
	return await _exec(id)


## Full diagnostic. A second call while running is rejected (no duplicate run). Always returns a summary.
func run_all() -> Dictionary:
	if running:
		return {"accepted": false, "reason": "already_running"}
	running = true
	_cancel = false
	results = []
	last_run = {}
	_perf_evidence = {}
	var base: Variant = await _call("engine")
	_engine_before = base if base is Dictionary else {}
	var started := Time.get_ticks_msec()
	var audit_results: Array = []
	for i in STEPS.size():
		var id: String = STEPS[i]
		if _cancel:
			results.append(DResult.make(id, id, DResult.CANCELLED, {"cause": "cancelled_before_start"}))
			step_changed.emit(i, id, DResult.CANCELLED)
			continue
		step_changed.emit(i, id, "RUNNING")
		var r: Dictionary = await _exec(id, audit_results)
		if _cancel and r["verdict"] != DResult.CANCELLED and id in ["VISUAL", "PERF", "STORAGE"]:
			r["verdict"] = DResult.CANCELLED
		results.append(r)
		step_changed.emit(i, id, String(r["verdict"]))
	var overall := DResult.overall(results)
	last_run = {"accepted": true, "overall": overall, "results": results.duplicate(true), "duration_ms": Time.get_ticks_msec() - started,
		"zip_path": String(last_run.get("zip_path_tmp", "")), "export_state": String(last_run.get("export_state_tmp", ""))}
	running = false
	return last_run


func _call(key: String, args := []) -> Variant:
	if not deps.has(key):
		return null
	return await (deps[key] as Callable).callv(args)


func _exec(id: String, audit_results := []) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var r: Dictionary
	match id:
		"ENV":
			var e: Variant = await _call("env")
			r = _from_ok(id, "Entorno", e, "Entorno no disponible")
		"STORAGE":
			var s: Variant = await _call("storage")
			r = _from_ok(id, "Autoprueba de almacenamiento", s, "Servicio de exportación no disponible")
		"PERF":
			r = _perf()
		"VISUAL":
			var a: Variant = await _call("audit")
			if a == null or not (a is Dictionary):
				r = DResult.make(id, "Auditoría visual", DResult.SKIP, {"cause": "audit_unavailable"})
			else:
				audit_results.assign(a.get("results", []))
				last_run["audit_zip"] = String(a.get("zip_path", ""))
				r = _visual(a)
		"MECH":
			r = Mech.from_audit(audit_results) if not audit_results.is_empty() else DResult.make(id, "Mecánicas", DResult.SKIP, {"cause": "no_audit_results"})
		"ENGINE":
			var after: Variant = await _call("engine")
			r = Monitor.evaluate(_engine_before, after if after is Dictionary else {})
		"REPORT":
			r = _report()
		"EXPORT":
			var path := String(last_run.get("zip_path_tmp", ""))
			if path == "":
				r = DResult.make(id, "Exportación verificada", DResult.SKIP, {"cause": "no_report_to_export"})
			else:
				var x: Variant = await _call("export", [path])
				if x == null:
					r = DResult.make(id, "Exportación verificada", DResult.SKIP, {"cause": "export_unavailable"})
				else:
					last_run["export_state_tmp"] = String(x.get("state", ""))
					r = DResult.make(id, "Exportación verificada", DResult.PASS if bool(x.get("ok", false)) else DResult.FAIL,
						{"evidence": [String(x.get("details", ""))] if bool(x.get("ok", false)) else [], "samples": 1, "measured": String(x.get("state", "")),
						"expected": "exported+verified", "cause": "" if bool(x.get("ok", false)) else String(x.get("details", "export_failed"))})
		"PRESENT":
			r = DResult.make(id, "Resultado", DResult.PASS, {"samples": 1, "evidence": ["presentado"]})
		_:
			r = DResult.make(id, id, DResult.ERROR, {"cause": "unknown_step"})
	r["duration_ms"] = Time.get_ticks_msec() - t0
	r["id"] = id
	return r


func _from_ok(id: String, title: String, v: Variant, missing: String) -> Dictionary:
	if v == null or not (v is Dictionary):
		return DResult.make(id, title, DResult.SKIP, {"cause": missing})
	if bool(v.get("skip", false)):
		return DResult.make(id, title, DResult.SKIP, {"cause": String(v.get("details", ""))})
	var ok := bool(v.get("ok", false))
	return DResult.make(id, title, DResult.PASS if ok else DResult.FAIL, {"samples": 1, "evidence": [String(v.get("details", "ok"))] if ok else [],
		"measured": String(v.get("details", "")), "cause": "" if ok else String(v.get("details", "failed"))})


func _perf() -> Dictionary:
	if not deps.has("perf"):
		return DResult.make("PERF", "Rendimiento controlado", DResult.SKIP, {"cause": "perf_source_unavailable"})
	var src: Dictionary = (deps["perf"] as Callable).call()
	var ev: Dictionary = Profiler.evaluate(src.get("dts", PackedInt64Array()), src.get("events", []))
	var sinfo: Dictionary = src.get("info", {})
	_perf_evidence = {"dts": src.get("dts", PackedInt64Array()), "gates": ev.get("gates", {}), "prov": {
		"run_utc": Time.get_datetime_string_from_system(true), "build": ProjectSettings.get_setting("application/config/version", ""),
		"device": OS.get_model_name(), "os": OS.get_name(), "engine": Engine.get_version_info()["string"],
		"renderer": RenderingServer.get_current_rendering_driver_name(), "quality_profile": str(src.get("quality", "")),
		"source": String(src.get("source", "")), "validity": String(ev["validity"]), "spec": String(ev.get("spec", "")),
		"last_interruption": str(sinfo.get("last_break", "")), "last_interruption_age_s": "%.1f" % float(sinfo.get("last_break_age_s", -1.0)),
		"stashed_age_s": "%.1f" % float(sinfo.get("stashed_age_s", -1.0))}}
	var lim: Array = Array(Profiler.LIMITATIONS).duplicate()
	if String(src.get("source", "")) == "before_interruption":
		lim.append("Muestras de juego continuo anteriores a la interrupción (%d s de antigüedad), no de esta ejecución." % int(src.get("info", {}).get("stashed_age_s", 0)))
	if ev["validity"] != "VALID":
		var cause := String(ev["validity"])
		if cause == "INVALID_DURATION" and ev.has("needed_us"):
			cause += ": faltan %d s de juego continuo" % int(ceil(float(ev["needed_us"]) / 1e6))
		var info: Dictionary = src.get("info", {})
		if info.has("last_break"):
			cause += " · última interrupción: %s" % info["last_break"]
			if float(info.get("last_break_age_s", -1.0)) >= 0.0:
				cause += " hace %d s" % int(info["last_break_age_s"])
		return DResult.make("PERF", "Rendimiento controlado", DResult.SKIP, {"cause": cause, "samples": int(ev["n"]), "limitations": lim, "config": {"min_s": 115, "window": info}})
	var v := String(ev["verdict_decisive"])
	var verdict := DResult.PASS if v == "PASS" else (DResult.WARN if v == "REVIEW" else DResult.FAIL)
	var g: Dictionary = ev["gates"]
	return DResult.make("PERF", "Rendimiento controlado", verdict, {"samples": int(ev["n"]), "duration_ms": int(ev["T_us"] / 1000),
		"measured": "P95=%dus P99=%dus racha=%d" % [g["G2"]["p95_us"], g["G3"]["p99_us"], g["G6"]["longest_streak"]],
		"threshold": "P95<=34330 P99<=41700", "expected": "G1-G6 PASS", "evidence": ["gates:" + JSON.stringify(g)],
		"cause": "" if verdict == DResult.PASS else "gate " + v, "limitations": lim, "config": {"certification": ev["certification"]}})


func _visual(a: Dictionary) -> Dictionary:
	var sm: Dictionary = a.get("summary", {})
	var ov := String(sm.get("overall", "INCOMPLETE"))
	var verdict := DResult.SKIP
	match ov:
		"PASS":
			verdict = DResult.PASS if bool(sm.get("complete", false)) else DResult.WARN
		"WARN":
			verdict = DResult.WARN
		"FAIL":
			verdict = DResult.FAIL
		"ERROR":
			verdict = DResult.ERROR
		"CANCELLED":
			verdict = DResult.CANCELLED
	var skipped: Array = sm.get("skipped", [])
	return DResult.make("VISUAL", "Auditoría visual", verdict, {"samples": int(sm.get("tests", 0)), "measured": "%s (%d pruebas)" % [ov, int(sm.get("tests", 0))],
		"expected": "PASS completo", "evidence": [String(a.get("zip_path", ""))] if String(a.get("zip_path", "")) != "" else [],
		"cause": "" if verdict == DResult.PASS else ("omitidas: %s" % ", ".join(skipped) if not skipped.is_empty() else ov),
		"limitations": ["Renderizado software en escritorio no representa un móvil."] if not bool(a.get("real_renderer", true)) else []})


## Human-readable summary of a run (the first file anyone opens; also the on-screen text).
static func render_markdown(overall: String, steps: Array, meta: Dictionary) -> String:
	var lines := PackedStringArray(["# Diagnóstico completo", "", "**Veredicto: %s**" % overall, ""])
	lines.append("Compilación: %s · Dispositivo: %s · Motor: %s" % [meta.get("build", "?"), meta.get("device", "?"), meta.get("engine", "?")])
	lines.append("")
	lines.append("| Paso | Veredicto | Medido | Causa |")
	lines.append("|---|---|---|---|")
	for r in steps:
		lines.append("| %s | %s | %s | %s |" % [r["id"], r["verdict"], String(r["measured"]).replace("|", "/"), String(r["cause"]).replace("|", "/")])
	lines.append("")
	lines.append("Los pasos REPORT, EXPORT y PRESENT se ejecutan después de generar este archivo y se muestran en la aplicación.")
	lines.append("")
	lines.append("Reglas: PASS exige evidencia; un paso sin evidencia es SKIP y deja el veredicto global en INCONCLUSIVE.")
	var limits := {}
	for r in steps:
		for l in r["limitations"]:
			limits[l] = true
	if not limits.is_empty():
		lines.append("")
		lines.append("## Limitaciones")
		for l in limits:
			lines.append("- " + String(l))
	return "\n".join(lines) + "\n"


## Self-contained report ZIP, written atomically: summary (REPORT.md), machine-readable steps, the full audit ZIP (if any),
## and the standard diagnostic bundle (logs, settings, saves, journal, device). It is classified as kind DIAG and exported
## to Download/FPS/diagnostics/ by the export step.
func _report() -> Dictionary:
	var out := DiagnosticTools.unique_path(out_dir, "DIAG_full", "zip")
	var mk := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	var overall := DResult.overall(results)
	var meta := {"build": ProjectSettings.get_setting("application/config/version", ""), "device": OS.get_model_name(), "engine": Engine.get_version_info()["string"]}
	var bundle: Dictionary = DiagnosticTools.collect_bundle_files(String(deps.get("journal_path", "user://diagnostics/journal.json")))
	var files: Dictionary = (bundle["files"] as Dictionary).duplicate()
	files["REPORT.md"] = render_markdown(overall, results, meta).to_utf8_buffer()
	files["steps.json"] = JSON.stringify({"protocol": DResult.PROTOCOL, "overall": overall, "meta": meta, "steps": results}, "\t").to_utf8_buffer()
	files["steps.csv"] = Renderer.steps_csv(results).to_utf8_buffer()
	if not _perf_evidence.is_empty():
		files["perf_intervals.csv"] = Renderer.intervals_csv(_perf_evidence["dts"], _perf_evidence["prov"]).to_utf8_buffer()
	var audit_zip := String(last_run.get("audit_zip", ""))
	if audit_zip != "" and FileAccess.file_exists(audit_zip) and FileAccess.get_size(audit_zip) <= DiagnosticTools.MAX_BUNDLE_FILE_BYTES:
		files["audit/" + audit_zip.get_file()] = FileAccess.get_file_as_bytes(audit_zip)
	var hashes := {}
	for n in files:
		hashes[n] = Renderer.sha256_bytes(files[n])
	files["REPORT.html"] = Renderer.html_report(overall, results, meta, _perf_evidence, hashes).to_utf8_buffer()
	files[Renderer.MANIFEST] = Renderer.manifest_text(files).to_utf8_buffer()
	var err: int = mk if mk != OK and mk != ERR_ALREADY_EXISTS else DiagnosticTools.write_zip_atomic(out, files)
	if err != OK:
		return DResult.make("REPORT", "Generación del informe", DResult.ERROR, {"cause": "zip_write_failed:%s" % error_string(err)})
	last_run["zip_path_tmp"] = out
	if deps.has("after_zip_write"):
		(deps["after_zip_write"] as Callable).call(out)  # seam: lets a test corrupt the file to prove the self-check bites
	var chk: Dictionary = Renderer.verify_manifest(out)
	if not bool(chk["ok"]):
		return DResult.make("REPORT", "Generación del informe", DResult.ERROR, {"cause": "manifest_verification_failed: %s" % JSON.stringify(chk), "evidence": [out.get_file()]})
	return DResult.make("REPORT", "Generación del informe", DResult.PASS, {"samples": files.size(), "measured": "%d archivos, %d hashes SHA-256 verificados tras escribir" % [files.size(), chk["checked"]],
		"evidence": [out.get_file(), Renderer.MANIFEST]})
