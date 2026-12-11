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
    ("ab_tools_always_visible", "scripts/ui/diagnostics_panel.gd", "		if (id == \"ab_make\" or id == \"ab_release\") and not dev_mode:", "		if false:", "export"),
]


def run(suite):
    env = dict(os.environ, TEST_ONLY=suite)
    p = subprocess.run([os.environ.get("GODOT_BIN", "godot"), "--headless", "--path", ".", "res://tests/test_runner.tscn"],
                       capture_output=True, text=True, env=env, timeout=150)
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
