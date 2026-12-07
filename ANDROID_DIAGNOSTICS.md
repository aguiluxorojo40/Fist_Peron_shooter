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