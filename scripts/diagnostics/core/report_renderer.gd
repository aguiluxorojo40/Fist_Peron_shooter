class_name ReportRenderer
extends RefCounted
## Evidence artifacts of a full diagnostic: CSV of the original measurements (with provenance), offline HTML report and the
## SHA-256 manifest (`sha256sum -c` format) with its verifier. Pure functions over data; no engine state.

const MANIFEST := "SHA256SUMS"


static func sha256_bytes(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish().hex_encode()


## Intervals exactly as measured (integer µs). `#` lines carry the provenance; the data rows are `sample,interval_us,cumulative_us`.
static func intervals_csv(dts: PackedInt64Array, prov: Dictionary) -> String:
	var lines := PackedStringArray()
	lines.append("# fps-diagnostic perf intervals v1")
	for k in prov:
		lines.append("# %s: %s" % [k, str(prov[k]).replace("\n", " ").replace("\r", " ")])
	lines.append("# samples: %d" % dts.size())
	lines.append("sample,interval_us,cumulative_us")
	var cum := 0
	for i in dts.size():
		cum += int(dts[i])
		lines.append("%d,%d,%d" % [i, dts[i], cum])
	return "\n".join(lines) + "\n"


## Parses intervals_csv back: {intervals: PackedInt64Array, prov: Dictionary, ok: bool}.
static func parse_intervals_csv(text: String) -> Dictionary:
	var out := PackedInt64Array()
	var prov := {}
	var header := false
	var ok := true
	for line in text.split("\n"):
		if line == "":
			continue
		if line.begins_with("# "):
			var kv := line.substr(2).split(": ", true, 1)
			if kv.size() == 2:
				prov[kv[0]] = kv[1]
			continue
		if not header:
			header = line == "sample,interval_us,cumulative_us"
			ok = ok and header
			continue
		var c := line.split(",")
		if c.size() != 3 or int(c[0]) != out.size():
			ok = false
			continue
		out.append(int(c[1]))
	return {"intervals": out, "prov": prov, "ok": ok and header}


static func _csv_field(s: String) -> String:
	if s.contains(",") or s.contains("\"") or s.contains("\n"):
		return "\"%s\"" % s.replace("\"", "\"\"").replace("\n", " ")
	return s


static func steps_csv(steps: Array) -> String:
	var lines := PackedStringArray(["step,verdict,samples,duration_ms,measured,threshold,cause"])
	for r in steps:
		lines.append(",".join([_csv_field(str(r["id"])), _csv_field(str(r["verdict"])), str(int(r["samples"])), str(int(r["duration_ms"])),
			_csv_field(str(r["measured"])), _csv_field(str(r["threshold"])), _csv_field(str(r["cause"]))]))
	return "\n".join(lines) + "\n"


static func esc(s: Variant) -> String:
	return str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;").replace("'", "&#39;")


## One self-contained HTML file (inline CSS, no scripts, no external resources). `hashes`: {path: sha256} of the other evidence.
static func html_report(overall: String, steps: Array, meta: Dictionary, perf: Dictionary, hashes: Dictionary) -> String:
	var h := PackedStringArray()
	h.append("<!doctype html><html lang=\"es\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">")
	h.append("<title>Diagnóstico completo</title><style>body{font:16px/1.4 system-ui,sans-serif;margin:12px;max-width:60em;color:#111;background:#fff}")
	h.append("table{border-collapse:collapse;width:100%;margin:8px 0}th,td{border:1px solid #999;padding:4px 6px;text-align:left;vertical-align:top;word-break:break-word}")
	h.append(".v{font-weight:700}.PASS{background:#c8f0c8}.WARN{background:#fbe9a0}.FAIL,.ERROR{background:#f5b5b5}.SKIP,.CANCELLED,.INCONCLUSIVE{background:#ddd}")
	h.append("code{font-size:12px}</style></head><body>")
	h.append("<h1>Diagnóstico completo</h1><p class=\"v %s\">Veredicto: %s</p>" % [esc(overall), esc(overall)])
	h.append("<p>Compilación: %s · Dispositivo: %s · Motor: %s</p>" % [esc(meta.get("build", "?")), esc(meta.get("device", "?")), esc(meta.get("engine", "?"))])
	h.append("<h2>Pasos</h2><table><tr><th>Paso</th><th>Veredicto</th><th>Medido</th><th>Umbral</th><th>Causa</th></tr>")
	for r in steps:
		h.append("<tr><td>%s</td><td class=\"v %s\">%s</td><td>%s</td><td>%s</td><td>%s</td></tr>" % [esc(r["id"]), esc(r["verdict"]), esc(r["verdict"]),
			esc(r["measured"]), esc(r["threshold"]), esc(r["cause"])])
	h.append("</table>")
	var gates: Variant = perf.get("gates", null)
	if gates is Dictionary:
		h.append("<h2>Rendimiento: puertas G1–G8</h2><table><tr><th>Puerta</th><th>Datos</th></tr>")
		for g in gates:
			h.append("<tr><td>%s</td><td><code>%s</code></td></tr>" % [esc(g), esc(JSON.stringify(gates[g]))])
		h.append("</table>")
	h.append("<h2>Procedencia de las mediciones</h2><table>")
	for k in perf.get("prov", {}):
		h.append("<tr><th>%s</th><td>%s</td></tr>" % [esc(k), esc(perf["prov"][k])])
	h.append("</table>")
	var limits := {}
	for r in steps:
		for l in r["limitations"]:
			limits[str(l)] = true
	if not limits.is_empty():
		h.append("<h2>Limitaciones</h2><ul>")
		for l in limits:
			h.append("<li>%s</li>" % esc(l))
		h.append("</ul>")
	h.append("<h2>Integridad (SHA-256)</h2><p>Comprueba con <code>sha256sum -c %s</code>. El manifiesto cubre también este archivo.</p><table>" % MANIFEST)
	for p in hashes:
		h.append("<tr><td>%s</td><td><code>%s</code></td></tr>" % [esc(p), esc(hashes[p])])
	h.append("</table></body></html>")
	return "\n".join(h) + "\n"


## `sha256sum -c` compatible text for every file except the manifest itself (sorted, binary-safe, UTF-8 paths).
static func manifest_text(files: Dictionary) -> String:
	var names := Array(files.keys())
	names.sort()
	var lines := PackedStringArray()
	for n in names:
		if n == MANIFEST:
			continue
		lines.append("%s  %s" % [sha256_bytes(files[n]), n])
	return "\n".join(lines) + "\n"


## Re-opens a ZIP and checks every manifest line, and that no file is missing from the manifest.
## Returns {ok, checked, bad: Array[String], unlisted: Array[String], error}.
static func verify_manifest(zip_path: String) -> Dictionary:
	var bad: Array = []
	var unlisted: Array = []
	var out := {"ok": false, "checked": 0, "bad": bad, "unlisted": unlisted, "error": ""}
	var z := ZIPReader.new()
	var e := z.open(zip_path)
	if e != OK:
		out["error"] = "open:%s" % error_string(e)
		return out
	var names := Array(z.get_files())
	if not names.has(MANIFEST):
		z.close()
		out["error"] = "manifest_missing"
		return out
	var listed := {}
	for line in z.read_file(MANIFEST).get_string_from_utf8().split("\n"):
		if line == "":
			continue
		var sep := line.find("  ")
		if sep != 64:
			out["bad"].append("malformed:" + line.substr(0, 80))
			continue
		var want := line.substr(0, 64)
		var path := line.substr(66)
		listed[path] = true
		if not names.has(path):
			out["bad"].append(path + " (missing)")
		elif sha256_bytes(z.read_file(path)) != want:
			out["bad"].append(path)
		out["checked"] += 1
	for n in names:
		if n != MANIFEST and not n.ends_with("/") and not listed.has(n):
			out["unlisted"].append(n)
	z.close()
	out["ok"] = out["bad"].is_empty() and out["unlisted"].is_empty() and int(out["checked"]) > 0
	return out
