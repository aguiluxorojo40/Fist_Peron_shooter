# Android runtime diagnostics

Persistent application logs are written to `user://logs/runtime.log` in newline-delimited JSON. The log rotates at 1 MiB and retains `runtime.log.1`.

## Capture Logcat

Windows PowerShell:

```powershell
$package = "com.aguiluxorojo.fistperon"
$pid = (adb shell pidof -s $package).Trim()
if (-not $pid) { throw "Open the app and reproduce the issue first." }
adb logcat --pid=$pid -v threadtime | Out-File -Encoding utf8 .\fist-peron-logcat.txt
```

Linux/macOS:

```sh
PACKAGE="com.aguiluxorojo.fistperon"
APP_PID="$(adb shell pidof -s "$PACKAGE" | tr -d '\r')"
test -n "$APP_PID" || { echo "Open the app first"; exit 1; }
adb logcat --pid="$APP_PID" -v threadtime > fist-peron-logcat.txt
```

For a debuggable APK, locate the persistent file with:

```sh
adb shell run-as com.aguiluxorojo.fistperon find files -name 'runtime.log*' -print
```

Use the exact path returned by `find` to copy it, for example:

```sh
adb exec-out run-as com.aguiluxorojo.fistperon cat files/logs/runtime.log > runtime.log
```

The persistent file contains events emitted through `LogService` and automatic startup, scene, phase, and lifecycle records. Godot engine errors and native Android stack traces must still be captured from Logcat; they are not guaranteed to be mirrored into the application log.
## Retrieving the log without adb (ADR-0010)

- Engine and script errors/warnings are now also written to `runtime.log` with `"source": "engine"` (function, file, line, code, backtrace).
- On Android Godot's own `godot.log` is enabled (`debug/file_logging/enable_file_logging.android`).
- Pause the game (Android back button) and tap **COPY LOG**: the last 200 lines go to the clipboard and the overlay shows the session id and log path. Paste them into a message.
- Native crashes (outside GDScript) are still only visible in Logcat.

## FULL VISUAL AUDIT (ADR-0011)

A permanent, two-level rendering diagnostic. Pause the game (Android back button) and tap **FULL VISUAL AUDIT**.

- It drives the camera and player through internal interfaces (look, walk, sprint, jump, fire) and **measures the real
  rendered image** (reads pixels back from the render target). Every test stores the predicted value next to the
  measured one and blames a layer: `camera`, `material`, `renderer`, `input`, `physics` or `feedback`.
- It takes ~15 s on a desktop and shows progress and a thumbnail of the last capture. The Resume/Copy buttons are
  disabled while it runs.
- Output: `visual_audit_<timestamp>.zip` in `user://visual_audit/` containing `report.md`, `report.json`,
  `measurements.csv`, `device.json`, `log_tail.txt` and `screenshots/*.png`.
- A short text summary is copied to the clipboard and a best-effort copy of the ZIP to the Downloads folder is attempted.
  **Both retrieval paths are unverified on a phone** (scoped storage may refuse the Downloads copy). The overlay prints the
  exact path and the result of the Downloads copy. With adb on a debuggable build:

  ```sh
  adb exec-out run-as com.aguiluxorojo.fistperon sh -c 'ls files/visual_audit/; cat files/visual_audit/*.zip' > visual_audit.zip
  ```

  (use the exact path shown on screen; `ls` first and `cat` the one file you want).
- Without a real renderer (`--headless`) every image test is `SKIP` and the overall result is `INCOMPLETE`; nothing is invented.

Desktop / CI (software OpenGL under Xvfb, **not Android**):

```sh
GODOT_BIN=godot tools/ci/run_visual_audit.sh ./visual-audit-out
```

## Adding a test to the audit

1. Add `_vNN_name()` to `scripts/diagnostics/visual_audit.gd` and register it in the `_steps` list in `run()`.
2. Build a clean scene with `_new_set()` / `AuditProps`, take pictures with `await _grab()`, and measure with `ImageProbe`.
3. Always call `report.add_result(id, title, suspect, verdict, measurements, notes)` with **predicted and measured** values.
4. Update the expected result count in `tests/run_tests.gd` (`_test_visual_audit_pipeline`) and `tools/ci/min_assertions.txt`.
