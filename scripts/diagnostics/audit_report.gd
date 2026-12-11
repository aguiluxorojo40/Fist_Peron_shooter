class_name AuditReport
extends RefCounted
## Collects the results of a visual audit and serialises them (JSON, Markdown, CSV, ZIP). See ADR-0011.

const PASS := "PASS"
const WARN := "WARN"
const FAIL := "FAIL"
const INFO := "INFO"
const SKIP := "SKIP"
const INCOMPLETE := "INCOMPLETE"
## ERROR = the test itself broke (timeout, script error); CANCELLED = the user/orchestrator stopped it. Neither is a PASS.
const ERROR := "ERROR"
const CANCELLED := "CANCELLED"
const PROTOCOL_VERSION := "audit/2"
## What kind of evidence a test produces: the shipped game ("gameplay"), a reference scene built for the measurement
## ("synthetic") or a configuration/environment read ("configuration"). Never mixed up in the report.
const EVIDENCE_KIND := {"V00": "configuration", "V15": "configuration", "V16": "configuration", "V12": "gameplay", "V17": "gameplay", "V18": "gameplay", "V13": "audit_cost"}

const LAYERS: Array[String] = ["camera", "material", "renderer", "input", "physics", "feedback"]

## Which test answers which symptom the tester reported. Kept next to the report so every ZIP is self-explaining.
const SYMPTOM_MAP: Array[Array] = [
	["Paredes que se inclinan al mirar arriba/abajo", "V04, V05"],
	["Perspectiva tipo Doom / 'raycasteada'", "V04, V10, V12"],
	["El 'brazo' (arma) se ve raro", "V08"],
	["Disparo sin efecto ni proyectil ('magia')", "V09"],
	["El salto parece bajo", "V07"],
	["Movimiento poco natural", "V06, V07"],
]

var meta: Dictionary = {}
var results: Array[Dictionary] = []
var shots: Array[Dictionary] = []  # {name, bytes}


func add_result(id: String, title: String, suspect: String, verdict: String, measurements: Dictionary, notes: String = "") -> void:
	results.append({
		"id": id,
		"title": title,
		"suspect": suspect,
		"verdict": verdict,
		"measurements": measurements,
		"notes": notes,
		"protocol_version": PROTOCOL_VERSION,
		"evidence_kind": String(EVIDENCE_KIND.get(id, "synthetic")),
		"duration_ms": -1,
	})


func set_field(id: String, key: String, value: Variant) -> void:
	for r in results:
		if r["id"] == id:
			r[key] = value
			return


func remove_result(id: String) -> void:
	for i in results.size():
		if results[i]["id"] == id:
			results.remove_at(i)
			return


## `info` documents the capture: test, kind ("instrumental" = reference scene made for the measurement,
## "gameplay_scene" = the shipped game scene), width, height, fov_deg, camera, scene.
func add_shot(shot_name: String, img: Image, info: Dictionary = {}) -> void:
	if img == null or img.is_empty():
		return
	var entry := {"name": shot_name, "bytes": img.save_png_to_buffer(), "info": info.duplicate()}
	entry["info"]["width"] = img.get_width()
	entry["info"]["height"] = img.get_height()
	shots.append(entry)


## One row per screenshot, so no image has to be interpreted without knowing what it shows.
func shots_index_csv() -> String:
	var lines := PackedStringArray(["file,test,kind,width,height,fov_deg,camera,scene,verdict,device,date"])
	for shot in shots:
		var info: Dictionary = shot["info"]
		var test_id := String(info.get("test", String(shot["name"]).get_slice("_", 0)))
		var verdict := String(get_result(test_id).get("verdict", "-"))
		lines.append(",".join([
			_csv_value("%s.png" % shot["name"]), _csv_value(test_id), _csv_value(info.get("kind", "instrumental")),
			str(info.get("width", "")), str(info.get("height", "")), str(info.get("fov_deg", "")),
			_csv_value(info.get("camera", "")), _csv_value(info.get("scene", "")), _csv_value(verdict),
			_csv_value(meta.get("model", "")), _csv_value(meta.get("timestamp", "")),
		]))
	return "\n".join(lines) + "\n"


func get_result(id: String) -> Dictionary:
	for r in results:
		if r["id"] == id:
			return r
	return {}


func summary() -> Dictionary:
	var counts := {PASS: 0, WARN: 0, FAIL: 0, INFO: 0, SKIP: 0, ERROR: 0, CANCELLED: 0}
	var by_layer := {}
	for layer in LAYERS:
		by_layer[layer] = {"WARN": [], "FAIL": []}
	for r in results:
		var verdict: String = r["verdict"]
		counts[verdict] = int(counts.get(verdict, 0)) + 1
		var suspect: String = r["suspect"]
		if (verdict == WARN or verdict == FAIL) and by_layer.has(suspect):
			(by_layer[suspect][verdict] as Array).append(r["id"])
	var overall := PASS
	if counts[CANCELLED] > 0:
		overall = CANCELLED
	elif counts[ERROR] > 0:
		overall = ERROR
	elif counts[FAIL] > 0:
		overall = FAIL
	elif counts[WARN] > 0:
		overall = WARN
	elif counts[PASS] == 0:
		overall = INCOMPLETE  # nothing was actually verified (e.g. no real renderer): never report that as PASS
	var skipped: Array = []
	for r in results:
		if r["verdict"] == SKIP:
			skipped.append(r["id"])
	# "complete" = no test was skipped for lack of evidence: an overall PASS with complete=false is a partial PASS.
	return {"counts": counts, "by_layer": by_layer, "overall": overall, "tests": results.size(), "skipped": skipped, "complete": skipped.is_empty()}


func to_dictionary() -> Dictionary:
	return {"meta": meta, "summary": summary(), "results": results}


func to_json() -> String:
	return JSON.stringify(to_dictionary(), "\t")


func to_csv() -> String:
	var lines := PackedStringArray(["test_id,verdict,suspect,key,value"])
	for r in results:
		var m: Dictionary = r["measurements"]
		if m.is_empty():
			lines.append("%s,%s,%s,," % [r["id"], r["verdict"], r["suspect"]])
		for key in m:
			lines.append("%s,%s,%s,%s,%s" % [r["id"], r["verdict"], r["suspect"], key, _csv_value(m[key])])
	return "\n".join(lines) + "\n"


func to_markdown() -> String:
	var s := summary()
	var c: Dictionary = s["counts"]
	var out := PackedStringArray()
	out.append("# FULL VISUAL AUDIT")
	out.append("")
	out.append("Resultado global: **%s** (%d pruebas: %d PASS, %d WARN, %d FAIL, %d ERROR, %d CANCELLED, %d INFO, %d SKIP)" % [
		s["overall"], s["tests"], c[PASS], c[WARN], c[FAIL], c[ERROR], c[CANCELLED], c[INFO], c[SKIP]])
	out.append("")
	out.append("Render: **%s** | driver: %s | tamaño de captura: %s" % [
		meta.get("adapter", "?"), meta.get("rendering_driver", "?"), meta.get("capture_size", "?")])
	out.append("Real renderer capturado: **%s**. %s" % [meta.get("real_renderer", false), meta.get("honesty", "")])
	out.append("Build: **%s** | commit: `%s`" % [meta.get("version_name", meta.get("project_version", "unknown")), meta.get("commit_sha", "unknown")])
	out.append("")
	out.append("## Donde esta el problema (atribucion por capa)")
	out.append("")
	out.append("| Capa | FAIL | WARN |")
	out.append("|---|---|---|")
	var by_layer: Dictionary = s["by_layer"]
	for layer in LAYERS:
		out.append("| %s | %s | %s |" % [layer, _ids((by_layer[layer] as Dictionary)["FAIL"]), _ids((by_layer[layer] as Dictionary)["WARN"])])
	out.append("")
	out.append("## Sintoma -> prueba")
	out.append("")
	for pair in SYMPTOM_MAP:
		out.append("- %s -> %s" % [pair[0], pair[1]])
	out.append("")
	out.append("## Pruebas")
	for r in results:
		out.append("")
		out.append("### %s %s -- %s (sospechoso: %s)" % [r["id"], r["title"], r["verdict"], r["suspect"]])
		if String(r["notes"]) != "":
			out.append(String(r["notes"]))
		var m: Dictionary = r["measurements"]
		for key in m:
			out.append("- `%s`: %s" % [key, _csv_value(m[key])])
	return "\n".join(out) + "\n"


## One short block suitable for the clipboard (a tester can paste it from a phone).
func to_clipboard_summary() -> String:
	var s := summary()
	var lines := PackedStringArray(["FULL VISUAL AUDIT %s | %s | real_renderer=%s" % [s["overall"], meta.get("adapter", "?"), meta.get("real_renderer", false)]])
	for r in results:
		lines.append("%s %s %s [%s]" % [r["id"], r["verdict"], r["title"], r["suspect"]])
	return "\n".join(lines)


## Writes the ZIP transactionally (<path>.part, every packer result checked, then renamed): an interrupted or failed
## write never leaves a ZIP under its final name. `extra_files` maps in-zip names to text. Returns an Error code.
func write_zip(path: String, extra_files: Dictionary = {}) -> Error:
	var files := {
		"report.md": to_markdown(),
		"report.json": to_json(),
		"measurements.csv": to_csv(),
		"screenshots/index.csv": shots_index_csv(),
	}
	files.merge(extra_files, true)
	var bytes := {}
	for file_name in files:
		bytes[String(file_name)] = String(files[file_name]).to_utf8_buffer()
	for shot in shots:
		bytes["screenshots/%s.png" % shot["name"]] = shot["bytes"]
	return DiagnosticTools.write_zip_atomic(path, bytes) as Error


static func _ids(ids: Array) -> String:
	return "-" if ids.is_empty() else ", ".join(PackedStringArray(ids))


static func _csv_value(v: Variant) -> String:
	if v is float:
		return "%.4f" % v
	return str(v).replace(",", ";").replace("\n", " ")
