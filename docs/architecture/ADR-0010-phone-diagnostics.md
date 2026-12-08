# ADR-0010: Diagnostics that can be retrieved from a phone

- **Status:** Proposed (integration phase; only what is needed to diagnose a physical-device test)
- **Date:** 2026-12-07

## Context

`LogService` persists the events the game *chooses* to log (`user://logs/runtime.log`, NDJSON, 1 MiB + one backup).
`ANDROID_DIAGNOSTICS.md` already admits that engine and script errors are not mirrored there, and Godot's own
`godot.log` is disabled on mobile by default. Retrieving the log needs `adb run-as`, which a tester with only the
phone cannot do. Without both, a crash or script error on the device leaves no trace we can read.

## Decisions

1. **Capture engine/script errors:** `EngineErrorLogger` (a `Logger`, registered with `OS.add_logger`) forwards every
   engine error, warning, script error and shader error to `LogService.record_engine_event()`, which appends a
   record with `"source": "engine"` (function, file, line, code, rationale, script backtrace). It writes to the file only:
   the engine already printed the message.
2. **No feedback loop:** `LogService` echoes its own records with `push_error/push_warning`. During that echo the
   current thread id is remembered and engine events from that thread are ignored, so a message is never recorded twice.
3. **Engine log on Android:** `debug/file_logging/enable_file_logging.android=true` keeps Godot's own `godot.log`
   (crashes of native code are still only visible in Logcat).
4. **Retrieval without adb:** `LogService.get_recent_lines(count)` returns the tail of the log (continuing into the
   backup when needed). The pause overlay gets a "COPY LOG" button that copies the last 200 lines to the clipboard and
   shows the session id and log path, so a tester can paste the log into a message.
5. No new dependencies, no network, no change to the log format (records only gain `"source"` for engine events).

## Consequences

- Script errors on the phone become visible in `runtime.log` and in the copied text.
- Engine events from other threads are written under the existing mutex; if one arrives while another thread echoes a
  `LogService` message it is still recorded (only same-thread events are suppressed).
- The log can grow faster in an error loop; the existing 1 MiB rotation bounds it. Rate limiting is a possible P2 item.
- Not validated on a device: Logcat/`run-as` behaviour and clipboard access must be tested on real hardware.
