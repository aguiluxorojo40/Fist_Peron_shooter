class_name DiagnosticOrchestrator
extends RefCounted
## One-button full diagnostic: nine ordered steps, each a DiagnosticResult. Every collaborator is injected through
## `deps` (Callables) so each step can run alone and the whole flow is testable without a renderer or a device.
##   env()      -> Dictionary {ok: bool, details: String}
##   storage()  -> Dictionary {ok: bool, details: String}                       (may be a coroutine)
##   perf()     -> Dictionary {dts: PackedInt64Array, events: Array}
##   audit()    -> Dictionary as VisualAudit.run() {summary, results, zip_path}  (may be a coroutine)
##   engine()   -> PackedStringArray of log lines
##   export(path) -> Dictionary {ok: bool, state: String, details: String}      (may be a coroutine)
## Overall verdict is PASS only if no step is SKIP/WARN/FAIL/ERROR/CANCELLED: absence of evidence is INCONCLUSIVE.

const DResult = preload("res://scripts/diagnostics/core/diagnostic_result.gd")
const Profiler = preload("res://scripts/diagnostics/core/performance_profiler.gd")
const Mech = preload("res://scripts/diagnostics/core/gameplay_validator.gd")
const Monitor = preload("res://scripts/diagnostics/core/runtime_monitor.gd")

signal step_changed(index: int, id: String, state: String)

const STEPS := ["ENV", "STORAGE", "PERF", "VISUAL", "MECH", "ENGINE", "REPORT", "EXPORT", "PRESENT"]

var deps: Dictionary = {}
var out_dir := "user://diagnostics/bundles"
var running := false
var results: Array = []
var last_run: Dictionary = {}
var _cancel := false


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
			var lines: Variant = await _call("engine")
			r = DResult.make(id, "Errores del motor", DResult.SKIP, {"cause": "log_unavailable"}) if lines == null else Monitor.scan(lines)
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
	var ok := bool(v.get("ok", false))
	return DResult.make(id, title, DResult.PASS if ok else DResult.FAIL, {"samples": 1, "evidence": [String(v.get("details", "ok"))] if ok else [],
		"measured": String(v.get("details", "")), "cause": "" if ok else String(v.get("details", "failed"))})


func _perf() -> Dictionary:
	if not deps.has("perf"):
		return DResult.make("PERF", "Rendimiento controlado", DResult.SKIP, {"cause": "perf_source_unavailable"})
	var src: Dictionary = (deps["perf"] as Callable).call()
	var ev: Dictionary = Profiler.evaluate(src.get("dts", PackedInt64Array()), src.get("events", []))
	var lim: Array = Array(Profiler.LIMITATIONS)
	if ev["validity"] != "VALID":
		var cause := String(ev["validity"])
		if cause == "INVALID_DURATION" and ev.has("needed_us"):
			cause += ": faltan %d s de juego continuo" % int(ceil(float(ev["needed_us"]) / 1e6))
		return DResult.make("PERF", "Rendimiento controlado", DResult.SKIP, {"cause": cause, "samples": int(ev["n"]), "limitations": lim, "config": {"min_s": 115}})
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


## Consolidated report ZIP, written atomically. Contains the results so far (the export step receives its path).
func _report() -> Dictionary:
	var stamp := DiagnosticTools.unique_path(out_dir, "DIAG_full", "zip")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	var body := {"protocol": DResult.PROTOCOL, "steps": results, "overall": DResult.overall(results), "build": ProjectSettings.get_setting("application/config/version", "")}
	var files := {"full_diagnostic.json": JSON.stringify(body, "\t").to_utf8_buffer(),
		"README.txt": ("Diagnóstico completo. Veredicto: %s\n" % body["overall"]).to_utf8_buffer()}
	var audit_zip := String(last_run.get("audit_zip", ""))
	var err: int = DiagnosticTools.write_zip_atomic(stamp, files)
	if err != OK:
		return DResult.make("REPORT", "Generación del informe", DResult.ERROR, {"cause": "zip_write_failed:%s" % error_string(err)})
	last_run["zip_path_tmp"] = stamp
	return DResult.make("REPORT", "Generación del informe", DResult.PASS, {"samples": 1, "evidence": [stamp.get_file() + (" + " + audit_zip.get_file() if audit_zip != "" else "")]})
