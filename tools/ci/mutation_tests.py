#!/usr/bin/env python3
"""Mutation tests for the diagnostics stabilization: each mutation breaks one guarantee in the SOURCE, then the
relevant suite must report failures. A mutation that is NOT detected (suite still green) fails this script.
Usage: GODOT_BIN=... tools/ci/mutation_tests.py [name ...]"""
import os, subprocess, sys, shutil, re

MUTATIONS = [
    # name, file, old, new, suite
    ("no_back_button", "scripts/ui/diagnostics_panel.gd", "	header.add_child(back)\n", "	pass\n", "nav"),
    ("back_ignores_navigator", "scripts/core/app_lifecycle.gd", "	if navigator != null and navigator.handle_back():\n		return true\n", "", "nav"),
    ("submenu_back_skips_parent", "scripts/core/navigation_controller.gd", "Screen.HISTORY: Screen.DIAGNOSTICS_HOME,", "Screen.HISTORY: Screen.PAUSE,", "nav"),
    ("details_back_to_gameplay", "scripts/core/navigation_controller.gd", "Screen.FILE_DETAILS: Screen.HISTORY,", "Screen.FILE_DETAILS: Screen.PLAYING,", "nav"),
    ("stock_itemlist_no_touch", "scripts/ui/diagnostics_panel.gd", "	_list = TouchList.new()", "	_list = ItemList.new()", "nav"),
    ("previous_menu_stays_visible", "scripts/ui/pause_overlay.gd", "	_center.visible = current == 1 or current == 0", "	_center.visible = true", "nav"),
    ("duplicate_panels", "scripts/ui/pause_overlay.gd", "	if _diagnostics == null or not is_instance_valid(_diagnostics):", "	if true:", "nav"),
    ("two_screens_visible", "scripts/core/navigation_controller.gd", "node.visible = int(s) == current", "node.visible = true", "nav"),
    ("concurrent_jobs_allowed", "scripts/diagnostics/export/diagnostic_export_service.gd", '		if String(q["key"]) == key:', "		if false:", "stab"),
    ("running_duplicate_allowed", "scripts/diagnostics/export/diagnostic_export_service.gd", "	if _busy and _running_key == key:", "	if false:", "stab"),
    ("journal_error_ignored", "scripts/diagnostics/export/diagnostic_export_service.gd", "	journal_error = err\n", "	journal_error = OK\n", "stab"),
    ("index_error_ignored", "scripts/diagnostics/export/diagnostic_export_service.gd", '	if index_error != "":\n		summary["index_error"] = index_error\n	_finalize_run', "	_finalize_run", "stab"),
    ("verify_misses_deleted", "scripts/diagnostics/export/diagnostic_export_service.gd", '_demote(String(sha), "public_missing")', "pass", "stab"),
    ("verify_misses_modified", "scripts/diagnostics/export/diagnostic_export_service.gd", '_demote(String(sha), "public_modified")', "pass", "stab"),
    ("ambiguous_origin_guess", "scripts/diagnostics/export/diagnostic_export_service.gd", "		if ambiguous and not exact:", "		if false:", "stab"),
    ("origin_by_name_only", "scripts/diagnostics/export/diagnostic_export_service.gd", "			if same_path:\n", "			if false:\n", "stab"),
    ("clipboard_leaks_private_path", "scripts/diagnostics/export/diagnostic_export_service.gd", 'line = "Archivo: %s (SHA-256 verificado)" % String(info.get("public_path", ""))', 'line = "Archivo: %s" % String(info.get("private_path", ""))', "stab"),
    ("clipboard_pending_shows_path", "scripts/diagnostics/export/diagnostic_export_service.gd", 'line = "Exportación pendiente: aún no hay ruta pública confirmada."', 'line = "Archivo: " + String(info.get("public_path", ""))', "stab"),
    ("verifying_state_missing", "scripts/diagnostics/export/diagnostic_export_service.gd", '			_task_set({"state": T_VERIFYING, "verification": "ok" if got == sha else "mismatch"})\n', "", "stab"),
    ("cancel_state_missing", "scripts/diagnostics/export/diagnostic_export_service.gd", '		_task_set({"state": T_CANCELLING})', "		pass", "stab"),
    ("selftest_not_serialized", "scripts/diagnostics/export/diagnostic_export_service.gd", '	if String(job["type"]) == "selftest":\n		return _run_selftest_job(summary)', '	if String(job["type"]) == "selftest" and false:\n		return _run_selftest_job(summary)', "stab"),
    ("partial_zip_counts_as_complete", "scripts/diagnostics/export/diagnostic_tools.gd", '	out["audit_complete"] = has_all and not bool(out["synthetic"])', '	out["audit_complete"] = bool(out["zip_valid"])', "stab"),
    ("synthetic_not_flagged", "scripts/diagnostics/export/diagnostic_tools.gd", '				out["synthetic"] = true', '				out["synthetic"] = false', "stab"),
    ("corrupt_journal_not_flagged", "scripts/diagnostics/export/export_journal.gd", "		load_corrupt = true\n", "", "stab"),
    ("zip_write_unchecked", "scripts/diagnostics/export/diagnostic_tools.gd", "	err = DirAccess.rename_absolute(part, path)\n	if err != OK:\n		DirAccess.remove_absolute(part)  # never leave a half-published file behind\n	return err", "	err = DirAccess.rename_absolute(part, path)\n	if err != OK:\n		DirAccess.remove_absolute(part)\n	return OK", "stab"),
    ("disabled_without_reason", "scripts/ui/diagnostics_panel.gd", 'return {"enabled": false, "reason": "No hay exportaciones fallidas que reintentar."}', 'return {"enabled": false, "reason": ""}', "nav"),
    ("pass_without_evidence_allowed", "scripts/diagnostics/core/diagnostic_result.gd", '	if r["verdict"] == PASS and (r["evidence"] as Array).is_empty() and int(r["samples"]) <= 0:\n		r["verdict"] = SKIP', '	if false:\n		r["verdict"] = SKIP', "stab"),
    ("skip_counts_as_pass", "scripts/diagnostics/core/diagnostic_result.gd", '	if seen.has(SKIP) or not seen.has(PASS):', '	if not seen.has(PASS):', "stab"),
    ("short_perf_window_valid", "scripts/diagnostics/core/performance_profiler.gd", '	if total < min_duration_us:', '	if false:', "stab"),
    ("g5_severe_hitch_ignored", "scripts/diagnostics/core/performance_profiler.gd", '"verdict": "PASS" if over_severe == 0 else "FAIL"', '"verdict": "PASS"', "stab"),
    ("pause_event_ignored", "scripts/diagnostics/core/performance_profiler.gd", '		if INVALIDATING.has(String(e.get("name", "")))', '		if false and INVALIDATING.has(String(e.get("name", "")))', "stab"),
    ("orchestrator_allows_reentry", "scripts/diagnostics/core/diagnostic_orchestrator.gd", '	if running:\n		return {"accepted": false', '	if false:\n		return {"accepted": false', "stab"),
    ("orchestrator_ignores_cancel", "scripts/diagnostics/core/diagnostic_orchestrator.gd", '		if _cancel:\n			results.append', '		if false:\n			results.append', "stab"),
    ("mechanics_skip_is_pass", "scripts/diagnostics/core/gameplay_validator.gd", '			verdict = _worse(verdict, DResult.SKIP)\n			notes.append("%s ausente" % id)', '			notes.append("%s ausente" % id)', "stab"),
    ("engine_errors_ignored", "scripts/diagnostics/core/runtime_monitor.gd", '	if errors > 0:\n		verdict = DResult.FAIL', '	if false:\n		verdict = DResult.FAIL', "stab"),
    ("engine_no_data_is_pass", "scripts/diagnostics/core/runtime_monitor.gd", '	if before.is_empty() or after.is_empty():', '	if false:', "stab"),
    ("flash_threshold_lowered", "scripts/diagnostics/core/flash_timeline.gd", "const GAIN_MIN := 0.01", "const GAIN_MIN := 0.0", "flash"),
    ("flash_active_flag_ignored", "scripts/diagnostics/core/flash_timeline.gd", "		if bool(s[\"active\"]):\n			active_n += 1", "		if true:\n			active_n += 1", "flash"),
    ("flash_window_check_removed", "scripts/diagnostics/core/flash_timeline.gd", "if not ended_seen and int(out[\"window_us\"]) < dur:", "if false:", "flash"),
    ("flash_mismatch_check_removed", "scripts/diagnostics/core/flash_timeline.gd", "	if wide_peak >= GAIN_MIN:", "	if false:", "flash"),
    ("flash_invalid_maps_to_pass", "scripts/diagnostics/core/flash_timeline.gd", "	if is_invalid(cls):\n		return \"SKIP\"", "	if is_invalid(cls):\n		return \"PASS\"", "flash"),
    ("flash_not_activated_ignored", "scripts/diagnostics/core/flash_timeline.gd", "	if not bool(ctx.get(\"activated\", false)):\n		return _r(out, \"FAIL_NOT_ACTIVATED\"", "	if false:\n		return _r(out, \"FAIL_NOT_ACTIVATED\"", "flash"),
    ("flash_roi_scale_removed", "scripts/diagnostics/core/flash_timeline.gd", "	return px * (host_size / weapon_size)", "	return px", "flash"),
    ("flash_not_drawn_becomes_invalid", "scripts/diagnostics/core/flash_timeline.gd", "return _fail(out, missed, \"FAIL_NOT_DRAWN\"", "return _fail(out, missed, \"INVALID_NOT_DRAWN\"", "flash"),
    ("flash_baseline_check_removed", "scripts/diagnostics/core/flash_timeline.gd", "	if noise > MAX_BASELINE_NOISE:", "	if false:", "flash"),
    ("flash_roi_outside_check_removed", "scripts/diagnostics/core/flash_timeline.gd", "	if not bool(ctx.get(\"roi_inside\", true)):", "	if false:", "flash"),
    ("overlay_card_not_refreshed", "scripts/ui/pause_overlay.gd", "func _on_export_signal(_sha: String, _info: Dictionary) -> void:\n	refresh_export_card()\n\n\nfunc _on_export_changed() -> void:\n	refresh_export_card()", "func _on_export_signal(_sha: String, _info: Dictionary) -> void:\n	pass\n\n\nfunc _on_export_changed() -> void:\n	pass", "nav"),
    ("perfstats_float32_storage", "scripts/diagnostics/perf_stats.gd", "	_ring[_head] = us\n", "	_ring[_head] = int(PackedFloat32Array([us])[0])\n", "godot"),
    ("perfstats_sum_float32", "scripts/diagnostics/perf_stats.gd", "	_window_sum_us += us\n", "	_window_sum_us += int(PackedFloat32Array([us])[0])\n", "godot"),
    ("perfstats_percentile_rank_off", "scripts/diagnostics/perf_stats.gd", "	return _sorted[clampi(rank - 1, 0, _sorted.size() - 1)]", "	return _sorted[clampi(rank, 0, _sorted.size() - 1)]", "godot"),
    ("flash_invalid_hides_failures", "scripts/diagnostics/core/flash_timeline.gd", "	if n_failures > 0:\n		return \"FAIL\"\n	if n_invalid > 0:\n		return \"SKIP\"", "	if n_invalid > 0:\n		return \"SKIP\"\n	if n_failures > 0:\n		return \"FAIL\"", "flash"),
    ("flash_invalid_combines_to_pass", "scripts/diagnostics/core/flash_timeline.gd", "	if n_invalid > 0:\n		return \"SKIP\"\n	if n_warnings > 0:", "	if n_warnings > 0:", "flash"),
    ("flash_pass_ignores_thresholds", "scripts/diagnostics/core/flash_timeline.gd", "	if peak >= GAIN_MIN and peak_diff > noise + DIFF_MARGIN:", "	if peak >= GAIN_MIN:", "flash"),
    ("flash_samples_check_removed", "scripts/diagnostics/core/flash_timeline.gd", "	if samples.size() < MIN_SAMPLES:", "	if false:", "flash"),
    ("flash_gaps_ignored", "scripts/diagnostics/core/flash_timeline.gd", "	if missed > 0:\n		return _r(out, \"INVALID_CAPTURE_GAPS\"", "	if false:\n		return _r(out, \"INVALID_CAPTURE_GAPS\"", "flash"),
    ("flash_gap_count_wrong", "scripts/diagnostics/core/flash_timeline.gd", "- int(samples[i - 1][\"draw_id\"]) - 1, 0)", "- int(samples[i - 1][\"draw_id\"]), 0)", "flash"),
    ("ring_sum_not_adjusted_on_overwrite", "scripts/diagnostics/perf_stats.gd", "		_window_sum_us -= old\n", "", "godot"),
    ("ring_spikes_not_adjusted_on_overwrite", "scripts/diagnostics/perf_stats.gd", "		if old > _spike_us():\n			_spikes -= 1\n", "", "godot"),
    ("ring_head_not_wrapped", "scripts/diagnostics/perf_stats.gd", "	_head = (_head + 1) % capacity", "	_head = (_head + 1) % (capacity + 1)", "godot"),
    ("ring_segment_ignores_overwrite", "scripts/diagnostics/perf_stats.gd", "	return clampi(_segment_seq - (_seq - _count), 0, _count)", "	return clampi(_segment_seq, 0, _count)", "godot"),
    ("ring_capacity_change_loses_newest", "scripts/diagnostics/perf_stats.gd", "for i in range(maxi(keep.size() - v, 0), keep.size()):", "for i in range(0, mini(keep.size(), v)):", "godot"),
    ("csv_drops_last_interval", "scripts/diagnostics/core/report_renderer.gd", "	for i in dts.size():\n		cum +=", "	for i in maxi(dts.size() - 1, 0):\n		cum +=", "stab"),
    ("csv_without_provenance", "scripts/diagnostics/core/report_renderer.gd", "	for k in prov:\n		lines.append", "	for k in []:\n		lines.append", "stab"),
    ("html_not_escaped", "scripts/diagnostics/core/report_renderer.gd", '.replace("<", "&lt;")', "", "stab"),
    ("manifest_hash_not_compared", "scripts/diagnostics/core/report_renderer.gd", "elif sha256_bytes(z.read_file(path)) != want:", "elif false:", "stab"),
    ("manifest_unlisted_ignored", "scripts/diagnostics/core/report_renderer.gd", "if n != MANIFEST and not n.ends_with(\"/\") and not listed.has(n):", "if false:", "stab"),
    ("manifest_missing_file_ignored", "scripts/diagnostics/core/report_renderer.gd", '			out["bad"].append(path + " (missing)")', "			pass", "stab"),
    ("report_skips_manifest_check", "scripts/diagnostics/core/diagnostic_orchestrator.gd", "	if not bool(chk[\"ok\"]):", "	if false:", "stab"),
    ("perf_limitation_lost", "scripts/diagnostics/core/diagnostic_orchestrator.gd", '		lim.append("Muestras de juego continuo', '		pass\n		var _unused := ("Muestras de juego continuo', "stab"),
    ("perfstats_cache_not_invalidated", "scripts/diagnostics/perf_stats.gd", "	_sorted_valid = false\n	_total_frames += 1", "	_total_frames += 1", "godot"),
    ("log_reentry_not_guarded", "scripts/core/log_service.gd", "	if _append_thread_id == me:", "	if false:", "godot"),
    ("log_error_not_flushed", "scripts/core/log_service.gd", "		if level >= Level.WARNING:\n			_file.flush()", "		if false:\n			_file.flush()", "godot"),
    ("monitors_not_unregistered", "scripts/core/perf_monitor.gd", "		if Performance.has_custom_monitor(id):\n			Performance.remove_custom_monitor(id)", "		pass", "godot"),
    ("log_torn_line_not_sealed", "scripts/core/log_service.gd", "			if last != 10:", "			if false:", "godot"),
    ("log_reader_uses_parse_string", "scripts/core/log_service.gd", "			var json := JSON.new()  # JSON.parse_string would report an engine ERROR for every torn line\n			if json.parse(line) == OK and json.data is Dictionary and String((json.data as Dictionary).get(\"session_id\", \"\")) == _session_id:", "			var parsed: Variant = JSON.parse_string(line)\n			if parsed is Dictionary and String(parsed.get(\"session_id\", \"\")) == _session_id:", "godot"),
    ("perf_break_not_stashed", "scripts/core/perf_monitor.gd", "	if stats.segment_seconds() >= MIN_STASH_SECONDS:", "	if false:", "godot"),
    ("focus_loss_not_invalidating", "scripts/core/perf_monitor.gd", "			_invalidate(\"FOCUS_LOST\")", "			pass", "godot"),
]


def run(suite):
    env = dict(os.environ, TEST_ONLY=suite)
    p = subprocess.run([os.environ.get("GODOT_BIN", "godot"), "--headless", "--path", ".", "res://tests/test_runner.tscn"],
                       capture_output=True, text=True, env=env, timeout=400)
    out = p.stdout + p.stderr
    m = re.search(r"^Tests: (\d+) assertions, (\d+) failures", out, re.M)
    return out, (int(m.group(2)) if m else None)


def main():
    only = set(sys.argv[1:])
    survivors, broken = [], []
    for name, path, old, new, suite in MUTATIONS:
        if only and name not in only:
            continue
        src = open(path, encoding="utf-8").read()
        if src.count(old) != 1:
            print(f"[BROKEN] {name}: pattern found {src.count(old)} times in {path}")
            broken.append(name)
            continue
        shutil.copy(path, path + ".orig")
        try:
            open(path, "w", encoding="utf-8").write(src.replace(old, new))
            out, fails = run(suite)
        finally:
            shutil.move(path + ".orig", path)
        if re.search(r"Parse Error|Compile Error", out):
            print(f"[BROKEN] {name}: mutation does not compile (not a valid mutation)")
            broken.append(name)
        elif fails is None or fails > 0 or "SCRIPT ERROR" in out:
            print(f"[KILLED] {name} ({suite}: {fails} failing assertions{', script error' if 'SCRIPT ERROR' in out else ''})")
        else:
            print(f"[SURVIVED] {name} ({suite})")
            survivors.append(name)
    print(f"\nmutations: survivors={survivors} broken={broken}")
    return 1 if survivors or broken else 0


if __name__ == "__main__":
    sys.exit(main())
