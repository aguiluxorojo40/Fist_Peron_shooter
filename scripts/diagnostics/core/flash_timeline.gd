extends RefCounted
## Judges a muzzle-flash capture SEQUENCE (one sample per drawn frame, original measurements kept) and separates
## real game findings from invalid/insufficient captures. Pure functions: no engine state, no retries, thresholds fixed.
##
## sample: {t_us: int (monotonic), draw_id: int, active: bool (effect state when the frame was drawn),
##          gain: float (ROI luma - baseline luma), diff: float (ROI changed fraction vs reference), wide_gain: float}
## ctx:    {fire_t_us, activated: bool (effect reported playing right after fire), effect_duration_us, baseline_noise,
##          roi_inside: bool, ref_draws: int (frames drawn before the shot)}
##
## Classes (the V09 flash verdict):
##   PASS                    an active-at-draw frame shows the luminance gain (same thresholds as always)
##   FAIL_NOT_ACTIVATED      the shot registered but the effect never started (effect absent)
##   FAIL_NOT_DRAWN          the effect started and ended without being active in ANY drawn frame (real: nobody sees it)
##   FAIL_NO_GAIN            the effect was active in a drawn frame yet the ROI did not brighten (effect invisible/too weak)
##   INVALID_*               the capture cannot decide (no draws, too few frames, window shorter than the effect,
##                           unstable baseline, ROI outside the image, ROI not where the flash is): never a game FAIL

const MIN_SAMPLES := 3
const GAIN_MIN := 0.01              # unchanged threshold
const DIFF_MARGIN := 0.002          # unchanged threshold
const MAX_BASELINE_NOISE := 0.01


static func evaluate(samples: Array, ctx: Dictionary) -> Dictionary:
	var out := {"class": "", "cause": "", "frame_rate_dependent": false, "samples": samples.size(), "active_samples": 0,
		"peak_gain": 0.0, "peak_gain_t_rel_us": -1, "median_interval_us": 0, "window_us": 0}
	var fire_t := int(ctx.get("fire_t_us", 0))
	var noise := float(ctx.get("baseline_noise", 0.0))
	var dur := int(ctx.get("effect_duration_us", 60000))
	# Frame cadence (original integer intervals between consecutive drawn samples).
	var gaps := PackedInt64Array()
	for i in range(1, samples.size()):
		gaps.append(int(samples[i]["t_us"]) - int(samples[i - 1]["t_us"]))
	if not gaps.is_empty():
		var sorted := gaps.duplicate()
		sorted.sort()
		out["median_interval_us"] = sorted[sorted.size() / 2]
		out["window_us"] = int(samples[samples.size() - 1]["t_us"]) - fire_t
	# Capture synchronisation: consecutive drawn frames must have consecutive render ids. A jump means a frame was drawn
	# that the instrument never saw: it could have been the one that showed the effect.
	var missed := 0
	for i in range(1, samples.size()):
		missed += maxi(int(samples[i]["draw_id"]) - int(samples[i - 1]["draw_id"]) - 1, 0)
	out["missed_draws"] = missed
	var active_n := 0
	var peak := -1.0
	var peak_diff := 0.0
	var wide_peak := 0.0
	var last_active_idx := -1
	for i in samples.size():
		var s: Dictionary = samples[i]
		if bool(s["active"]):
			active_n += 1
			last_active_idx = i
			if float(s["gain"]) > peak:
				peak = float(s["gain"])
				peak_diff = float(s["diff"])
				out["peak_gain_t_rel_us"] = int(s["t_us"]) - fire_t
			wide_peak = maxf(wide_peak, float(s["wide_gain"]))
	out["active_samples"] = active_n
	out["peak_gain"] = maxf(peak, 0.0)
	out["peak_diff"] = peak_diff
	out["frame_rate_dependent"] = int(out["median_interval_us"]) >= dur and int(out["median_interval_us"]) > 0
	# --- instrument validity first: none of these may be reported as a game failure ---
	if samples.is_empty() or int(ctx.get("ref_draws", 0)) < 1:
		return _r(out, "INVALID_NO_DRAW", "no se observo ningun frame dibujado (frame_post_draw)")
	if samples.size() < MIN_SAMPLES:
		return _r(out, "INVALID_TOO_FEW_SAMPLES", "%d muestras < %d" % [samples.size(), MIN_SAMPLES])
	if not bool(ctx.get("roi_inside", true)):
		return _r(out, "INVALID_ROI_OUTSIDE", "la region de medida cae fuera de la imagen")
	if noise > MAX_BASELINE_NOISE:
		return _r(out, "INVALID_BASELINE_UNSTABLE", "ruido base %.4f > %.4f" % [noise, MAX_BASELINE_NOISE])
	# The window must cover the effect: either it was seen ending (inactive after active/activation, with frames after),
	# or the observed span is at least the effect duration.
	var ended_seen := false
	for i in samples.size():
		if not bool(samples[i]["active"]) and i >= 1 and (bool(samples[i - 1]["active"]) or bool(ctx.get("activated", false))):
			ended_seen = true
			break
	if not ended_seen and int(out["window_us"]) < dur:
		return _r(out, "INVALID_WINDOW_TOO_SHORT", "la captura cubre %d us < duracion del efecto %d us" % [int(out["window_us"]), dur])
	# --- game findings ---
	if not bool(ctx.get("activated", false)):
		return _r(out, "FAIL_NOT_ACTIVATED", "el disparo se registro pero el efecto no se activo")
	if active_n == 0:
		return _fail(out, missed, "FAIL_NOT_DRAWN", "el efecto se activo y termino sin estar activo en ningun frame dibujado (intervalo mediano %d us, duracion %d us)" % [int(out["median_interval_us"]), dur])
	if peak >= GAIN_MIN and peak_diff > noise + DIFF_MARGIN:
		return _r(out, "PASS", "")
	if wide_peak >= GAIN_MIN:
		return _r(out, "INVALID_ROI_MISMATCH", "hay fogonazo en el frame pero no dentro de la region medida (%.4f ancho vs %.4f region): coordenadas del instrumento" % [wide_peak, peak])
	return _fail(out, missed, "FAIL_NO_GAIN", "efecto activo en %d frames dibujados pero sin aumento de luminosidad (maximo %.4f < %.2f)" % [active_n, peak, GAIN_MIN])


## A failure is only reported when no drawn frame was missed; otherwise the capture is incomplete (inconclusive).
static func _fail(out: Dictionary, missed: int, cls: String, cause: String) -> Dictionary:
	if missed > 0:
		return _r(out, "INVALID_CAPTURE_GAPS", "%d frames dibujados no fueron capturados: no se puede descartar que el efecto estuviera en uno de ellos (%s)" % [missed, cls])
	return _r(out, cls, cause)


static func _r(out: Dictionary, cls: String, cause: String) -> Dictionary:
	out["class"] = cls
	out["cause"] = cause
	return out


static func is_invalid(cls: String) -> bool:
	return cls.begins_with("INVALID")


static func is_fail(cls: String) -> bool:
	return cls.begins_with("FAIL")


## CSV with provenance header (`#` lines) and the original per-frame measurements.
static func to_csv(samples: Array, prov: Dictionary) -> String:
	var lines := PackedStringArray(["# fps-diagnostic flash timeline v1"])
	for k in prov:
		lines.append("# %s: %s" % [k, str(prov[k]).replace("\n", " ")])
	lines.append("sample,phase,t_us,t_rel_fire_us,engine_frame,render_frame,active_at_draw,light_energy,roi_luma,roi_gain,roi_diff,wide_gain,impact_diff,tracer_diff")
	for i in samples.size():
		var s: Dictionary = samples[i]
		lines.append("%d,%s,%d,%d,%d,%d,%d,%.4f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f" % [i, s.get("phase", "post"), s["t_us"], s.get("t_rel_us", 0), s.get("engine_frame", 0),
			s["draw_id"], 1 if s["active"] else 0, s.get("light", 0.0), s.get("luma", 0.0), s["gain"], s["diff"], s["wide_gain"], s.get("impact_diff", 0.0), s.get("tracer_diff", 0.0)])
	return "\n".join(lines) + "\n"


## V09 verdict of the flash alone. An invalid capture is INCONCLUSIVE (SKIP): never a game FAIL, never a PASS.
static func verdict_for(cls: String) -> String:
	if cls == "PASS":
		return "PASS"
	if is_invalid(cls):
		return "SKIP"
	return "FAIL"


## Pixel in the weapon's own SubViewport (ADR-0013) -> pixel of the host viewport that shows it.
static func to_host_px(px: Vector2, weapon_size: Vector2, host_size: Vector2) -> Vector2:
	if weapon_size.x <= 0.0 or weapon_size.y <= 0.0:
		return px
	return px * (host_size / weapon_size)


## V09 overall verdict from its findings. Real failures always win (an invalid flash capture cannot hide a failed shot, a
## missing impact or a dry-fire change); with no failure, an invalid capture is INCONCLUSIVE, never PASS.
static func combine_verdict(n_failures: int, n_invalid: int, n_warnings: int) -> String:
	if n_failures > 0:
		return "FAIL"
	if n_invalid > 0:
		return "SKIP"
	if n_warnings > 0:
		return "WARN"
	return "PASS"
