extends Node
## Calibration of the V09 flash INSTRUMENT: positive and negative cases, frame rates 15/20/30/60/120, repeatability,
## invalid captures vs real game findings, coordinate mapping. The effect model is the REAL MuzzleFlash node driven with
## each frame's delta; the instrument is FlashTimeline. No threshold is relaxed anywhere.

const Flash = preload("res://scripts/diagnostics/core/flash_timeline.gd")
const FPS_LIST := [15, 20, 30, 60, 120]
const DUR_US := 60000
const FLASH_GAIN := 0.04

var assertions := 0
var failures := 0


func _expect(cond: bool, what: String) -> void:
	assertions += 1
	if not cond:
		failures += 1
		push_error("FAILED: %s" % what)


func run() -> void:
	_t_models_per_fps()
	_t_negative_cases()
	_t_invalid_captures()
	_t_repeatability()
	_t_verdict_mapping()
	_t_coordinates()
	_t_csv()
	_t_capture_gaps()
	_t_invalid_never_pass()


## Drives the real effect: `fire_phase_before_process` = the shot happens before that frame's _process (input/physics
## order in the game) or after it (the audit coroutine). Returns samples as the instrument records them: effect state AT DRAW.
func _simulate(fps: int, frames: int, fire_before_process: bool, gain_when_active: float, activate := true) -> Array:
	var flash := MuzzleFlash.new()
	add_child(flash)  # _ready builds the quads and the light
	var dt_us := int(round(1e6 / float(fps)))
	var samples: Array = []
	var t_fire := 1000000
	var t := t_fire
	if fire_before_process and activate:
		flash.play()
	for i in frames:
		t += dt_us
		if flash.is_processing():
			flash._process(float(dt_us) / 1e6)
		if i == 0 and not fire_before_process and activate:
			flash.play()
		var active := flash.is_playing()
		samples.append({"t_us": t, "draw_id": 100 + i, "active": active, "gain": gain_when_active if active else 0.0,
			"diff": 0.2 if active and gain_when_active > 0.0 else 0.0, "wide_gain": gain_when_active if active else 0.0})
	flash.queue_free()
	return samples


func _ctx(activated := true) -> Dictionary:
	return {"fire_t_us": 1000000, "activated": activated, "effect_duration_us": DUR_US, "baseline_noise": 0.0, "roi_inside": true, "ref_draws": 3}


func _t_models_per_fps() -> void:
	for fps in FPS_LIST:
		var dt_us := int(round(1e6 / float(fps)))
		for before in [true, false]:
			var frames := maxi(6, int(ceil(300000.0 / dt_us)))
			var s := _simulate(fps, frames, before, FLASH_GAIN)
			var r := Flash.evaluate(s, _ctx())
			# Independent expectation from the effect's own rule (remaining -= delta; hidden when <= 0):
			# fired before the frame's process the flash survives that frame only if dt < duration; fired after it, the
			# flash is drawn in the fire frame itself (always at least one drawn frame).
			var visible_expected := (dt_us < DUR_US) if before else true
			_expect((r["class"] == "PASS") == visible_expected, "%d FPS, shot %s the frame update: class %s, drawn-active expected %s" % [fps, "before" if before else "after", r["class"], visible_expected])
			if not visible_expected:
				_expect(r["class"] == "FAIL_NOT_DRAWN" and bool(r["frame_rate_dependent"]), "%d FPS: an effect never drawn is a real, frame-rate-dependent finding (not an invalid capture)" % fps)
			else:
				_expect(int(r["active_samples"]) >= 1 and float(r["peak_gain"]) >= Flash.GAIN_MIN, "%d FPS: positive case sees the gain in a drawn active frame" % fps)


func _t_negative_cases() -> void:
	_expect(Flash.GAIN_MIN == 0.01 and Flash.DIFF_MARGIN == 0.002 and Flash.MAX_BASELINE_NOISE == 0.01 and Flash.MIN_SAMPLES == 3, "calibration thresholds are the specified ones (never lowered to obtain a result)")
	for fps in FPS_LIST:
		var frames := maxi(6, int(ceil(300000.0 / (1e6 / float(fps)))))
		# Effect absent (never activated): real failure.
		var absent := _simulate(fps, frames, false, FLASH_GAIN, false)
		_expect(Flash.evaluate(absent, _ctx(false))["class"] == "FAIL_NOT_ACTIVATED", "%d FPS: absent effect is FAIL_NOT_ACTIVATED" % fps)
		# Effect active but invisible (zero luminance gain): real failure.
		var dark := _simulate(fps, frames, false, 0.0)
		_expect(Flash.evaluate(dark, _ctx())["class"] == "FAIL_NO_GAIN", "%d FPS: active but invisible effect is FAIL_NO_GAIN" % fps)
		# Weak effect just below the unchanged threshold.
		var weak := _simulate(fps, frames, false, Flash.GAIN_MIN - 0.001)
		_expect(Flash.evaluate(weak, _ctx())["class"] == "FAIL_NO_GAIN", "%d FPS: gain below the threshold fails (threshold not lowered)" % fps)
		# Exactly at the threshold passes.
		var edge := _simulate(fps, frames, false, Flash.GAIN_MIN)
		_expect(Flash.evaluate(edge, _ctx())["class"] == "PASS", "%d FPS: gain at the threshold passes" % fps)


func _t_invalid_captures() -> void:
	var good := _simulate(60, 20, false, FLASH_GAIN)
	var ok := Flash.evaluate(good, _ctx())
	_expect(ok["class"] == "PASS", "control: the good capture passes")
	var r := Flash.evaluate([], _ctx())
	_expect(r["class"] == "INVALID_NO_DRAW", "no drawn frame -> invalid capture")
	var c := _ctx()
	c["ref_draws"] = 0
	_expect(Flash.evaluate(good, c)["class"] == "INVALID_NO_DRAW", "no reference frame -> invalid capture")
	_expect(Flash.evaluate(good.slice(0, 2), _ctx())["class"] == "INVALID_TOO_FEW_SAMPLES", "two frames are not a sequence -> invalid")
	c = _ctx()
	c["roi_inside"] = false
	_expect(Flash.evaluate(good, c)["class"] == "INVALID_ROI_OUTSIDE", "ROI outside the image -> invalid")
	c = _ctx()
	c["baseline_noise"] = 0.05
	_expect(Flash.evaluate(good, c)["class"] == "INVALID_BASELINE_UNSTABLE", "unstable baseline -> invalid")
	# Window shorter than the effect and the end never observed: cannot decide.
	var short := [{"t_us": 1010000, "draw_id": 1, "active": false, "gain": 0.0, "diff": 0.0, "wide_gain": 0.0},
		{"t_us": 1020000, "draw_id": 2, "active": false, "gain": 0.0, "diff": 0.0, "wide_gain": 0.0},
		{"t_us": 1030000, "draw_id": 3, "active": false, "gain": 0.0, "diff": 0.0, "wide_gain": 0.0}]
	c = _ctx(false)
	_expect(Flash.evaluate(short, c)["class"] == "INVALID_WINDOW_TOO_SHORT", "30 ms of capture cannot judge a 60 ms effect -> invalid (not a FAIL)")
	# Flash visible in the frame but outside the measured region: the INSTRUMENT is wrong, not the game.
	var mismatch := _simulate(60, 20, false, 0.0)
	for s in mismatch:
		if s["active"]:
			s["wide_gain"] = FLASH_GAIN
	_expect(Flash.evaluate(mismatch, _ctx())["class"] == "INVALID_ROI_MISMATCH", "flash seen only outside the ROI -> instrument fault (coordinates), not a game FAIL")
	for cls in ["INVALID_NO_DRAW", "INVALID_ROI_MISMATCH", "INVALID_WINDOW_TOO_SHORT"]:
		_expect(Flash.verdict_for(cls) == "SKIP", "%s maps to an inconclusive verdict" % cls)


func _t_repeatability() -> void:
	for fps in FPS_LIST:
		var frames := maxi(6, int(ceil(300000.0 / (1e6 / float(fps)))))
		var first := Flash.evaluate(_simulate(fps, frames, true, FLASH_GAIN), _ctx())
		var same := true
		for i in 25:
			var again := Flash.evaluate(_simulate(fps, frames, true, FLASH_GAIN), _ctx())
			same = same and again["class"] == first["class"] and again["active_samples"] == first["active_samples"] and again["peak_gain"] == first["peak_gain"]
		_expect(same, "%d FPS: 25 repetitions give the identical class/measurements (%s)" % [fps, first["class"]])
	# A FAIL is never turned into PASS by more frames of the same (absent) effect: extending the capture does not change it.
	var s := _simulate(30, 12, false, 0.0)
	var long := _simulate(30, 90, false, 0.0)
	_expect(Flash.evaluate(s, _ctx())["class"] == "FAIL_NO_GAIN" and Flash.evaluate(long, _ctx())["class"] == "FAIL_NO_GAIN", "a longer capture of an invisible effect stays FAIL")


func _t_verdict_mapping() -> void:
	_expect(Flash.verdict_for("PASS") == "PASS", "PASS -> PASS")
	for cls in ["FAIL_NOT_ACTIVATED", "FAIL_NOT_DRAWN", "FAIL_NO_GAIN"]:
		_expect(Flash.verdict_for(cls) == "FAIL", "%s -> FAIL" % cls)
	for cls in ["INVALID_NO_DRAW", "INVALID_TOO_FEW_SAMPLES", "INVALID_ROI_OUTSIDE", "INVALID_BASELINE_UNSTABLE", "INVALID_WINDOW_TOO_SHORT", "INVALID_ROI_MISMATCH"]:
		_expect(Flash.verdict_for(cls) == "SKIP", "%s -> SKIP (never PASS, never FAIL)" % cls)
	_expect(Flash.verdict_for("") == "FAIL" and Flash.verdict_for("anything_else") == "FAIL", "an unknown class is never a PASS")


## The weapon renders in its own SubViewport; the muzzle must be mapped into the host viewport's pixels.
func _t_coordinates() -> void:
	_expect(Flash.to_host_px(Vector2(320, 180), Vector2(640, 360), Vector2(1280, 720)) == Vector2(640, 360), "weapon px scale up to the host")
	_expect(Flash.to_host_px(Vector2(100, 50), Vector2(1280, 720), Vector2(1280, 720)) == Vector2(100, 50), "same size: identity")
	_expect(Flash.to_host_px(Vector2(100, 50), Vector2.ZERO, Vector2(1280, 720)) == Vector2(100, 50), "degenerate size: no division by zero")
	# Same 3D point through viewports of different size: mapped pixels agree (aspect preserved).
	var world := Node3D.new()
	add_child(world)
	var results: Array[Vector2] = []
	for sz in [Vector2i(1280, 720), Vector2i(640, 360), Vector2i(960, 540)]:
		var vp := SubViewport.new()
		vp.size = sz
		add_child(vp)
		var cam := Camera3D.new()
		cam.fov = 42.0
		vp.add_child(cam)
		cam.global_position = Vector3.ZERO
		results.append(Flash.to_host_px(cam.unproject_position(Vector3(0.13, -0.085, -0.52)), Vector2(sz), Vector2(1280, 720)))
		vp.queue_free()
	_expect(results[0].distance_to(results[1]) < 0.01 and results[0].distance_to(results[2]) < 0.01, "muzzle maps to the same host pixel for any weapon viewport size (%s)" % str(results))
	_expect(results[0].x > 640.0 and results[0].y > 360.0, "a muzzle right/below the axis lands right/below the screen centre")
	world.queue_free()


func _t_csv() -> void:
	var s := _simulate(30, 8, false, FLASH_GAIN)
	for i in s.size():
		s[i]["phase"] = "post"
		s[i]["t_rel_us"] = int(s[i]["t_us"]) - 1000000
	var csv := Flash.to_csv(s, {"fps_cap": 30, "muzzle_px": "(1, 2)"})
	var rows := 0
	var header := false
	for line in csv.split("\n"):
		if line.begins_with("sample,phase,t_us"):
			header = true
		elif header and line != "":
			rows += 1
	_expect(header and rows == s.size() and csv.contains("# fps_cap: 30"), "timeline CSV keeps provenance and one row per original sample (%d)" % rows)
	_expect(csv.contains("%d,post,%d,%d," % [0, s[0]["t_us"], s[0]["t_rel_us"]]), "timeline CSV keeps the original integer microsecond timestamps")


## Property test over thousands of random captures: an invalid capture is never a PASS, and a PASS always satisfies every
## validity precondition AND the unchanged luminance thresholds. Also: real failures outrank an invalid capture, and V09
## has no retry (a second wet shot would let a FAIL be turned into a PASS).
func _t_invalid_never_pass() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20260612
	var bad_invalid_pass := 0
	var bad_pass := 0
	var counts := {}
	for n in 4000:
		var cnt := rng.randi_range(0, 14)
		var t := 1000000 + rng.randi_range(0, 20000)
		var samples: Array = []
		for i in cnt:
			t += rng.randi_range(4000, 120000)
			var active := rng.randf() < 0.3
			var gain := rng.randf_range(-0.01, 0.08) if active or rng.randf() < 0.2 else rng.randf_range(-0.003, 0.003)
			samples.append({"t_us": t, "draw_id": i, "active": active, "gain": gain, "diff": rng.randf_range(0.0, 0.4), "wide_gain": rng.randf_range(-0.01, 0.06)})
		var ctx := {"fire_t_us": 1000000, "activated": rng.randf() < 0.85, "effect_duration_us": 60000, "baseline_noise": rng.randf_range(0.0, 0.02),
			"roi_inside": rng.randf() < 0.9, "ref_draws": rng.randi_range(0, 3)}
		var r := Flash.evaluate(samples, ctx)
		var cls := String(r["class"])
		counts[cls] = int(counts.get(cls, 0)) + 1
		if Flash.is_invalid(cls) and Flash.verdict_for(cls) == "PASS":
			bad_invalid_pass += 1
		if cls == "PASS":
			var ok: bool = samples.size() >= Flash.MIN_SAMPLES and bool(ctx["roi_inside"]) and float(ctx["baseline_noise"]) <= Flash.MAX_BASELINE_NOISE \
				and int(ctx["ref_draws"]) >= 1 and bool(ctx["activated"])
			var seen := false
			for s in samples:
				if bool(s["active"]) and float(s["gain"]) >= Flash.GAIN_MIN and float(s["diff"]) > float(ctx["baseline_noise"]) + Flash.DIFF_MARGIN:
					seen = true
			if not (ok and seen):
				bad_pass += 1
	_expect(bad_invalid_pass == 0, "4000 random captures: an INVALID class never maps to PASS")
	_expect(bad_pass == 0, "4000 random captures: every PASS meets all validity preconditions and the unchanged thresholds (%s)" % str(counts))
	_expect(int(counts.get("PASS", 0)) > 50 and int(counts.get("FAIL_NO_GAIN", 0)) >= 5 and int(counts.get("FAIL_NOT_DRAWN", 0)) > 20 and counts.keys().any(func(k): return String(k).begins_with("INVALID")), "the random corpus exercises passes, real failures and invalid captures")
	_expect(Flash.combine_verdict(1, 1, 0) == "FAIL" and Flash.combine_verdict(2, 0, 3) == "FAIL", "a real failure outranks an invalid flash capture")
	_expect(Flash.combine_verdict(0, 1, 0) == "SKIP" and Flash.combine_verdict(0, 1, 2) == "SKIP", "an invalid capture without failures is inconclusive, never PASS or WARN")
	_expect(Flash.combine_verdict(0, 0, 1) == "WARN" and Flash.combine_verdict(0, 0, 0) == "PASS", "only a fully valid, clean capture passes")
	# No retries: the instrument fires exactly one wet shot and one dry shot in V09, and never loops back to re-fire.
	var src := FileAccess.get_file_as_string("res://scripts/diagnostics/visual_audit.gd")
	var a := src.find("func _v09_shot_feedback()")
	var b := src.find("func _find_flash(")
	var body := src.substr(a, b - a)
	_expect(body.count("weapon.fire()") == 2 and body.count("while ") == 1, "V09 fires one wet and one dry shot and has a single bounded capture loop (no retry)")


## Synchronisation of the capture: a skipped render frame makes a would-be FAIL inconclusive, never a FAIL; a PASS is
## positive evidence and stays valid.
func _t_capture_gaps() -> void:
	for fps in [15, 30, 120]:
		var frames := maxi(6, int(ceil(300000.0 / (1e6 / float(fps)))))
		var clean := _simulate(fps, frames, false, 0.0)
		_expect(int(Flash.evaluate(clean, _ctx())["missed_draws"]) == 0 and Flash.evaluate(clean, _ctx())["class"] == "FAIL_NO_GAIN", "%d FPS: gapless capture of an invisible effect is a real FAIL_NO_GAIN" % fps)
		var gapped := clean.duplicate(true)
		for i in range(2, gapped.size()):
			gapped[i]["draw_id"] = int(gapped[i]["draw_id"]) + 1  # one render frame was never captured
		var r := Flash.evaluate(gapped, _ctx())
		_expect(r["class"] == "INVALID_CAPTURE_GAPS" and int(r["missed_draws"]) == 1 and Flash.verdict_for(r["class"]) == "SKIP", "%d FPS: a skipped render frame turns the FAIL into an inconclusive capture" % fps)
		var good := _simulate(fps, frames, false, FLASH_GAIN)
		for i in range(2, good.size()):
			good[i]["draw_id"] = int(good[i]["draw_id"]) + 3
		_expect(Flash.evaluate(good, _ctx())["class"] == "PASS", "%d FPS: a PASS observed in a captured frame stays a PASS despite later gaps" % fps)
	var not_drawn := _simulate(15, 6, true, FLASH_GAIN)
	_expect(Flash.evaluate(not_drawn, _ctx())["class"] == "FAIL_NOT_DRAWN", "control: gapless 15 FPS effect never drawn")
	for i in range(1, not_drawn.size()):
		not_drawn[i]["draw_id"] = int(not_drawn[i]["draw_id"]) + 2
	_expect(Flash.evaluate(not_drawn, _ctx())["class"] == "INVALID_CAPTURE_GAPS", "the same capture with missed frames cannot assert the effect was never drawn")
