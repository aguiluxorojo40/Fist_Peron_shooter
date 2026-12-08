# Measurement schema v1 — FROZEN (T6a)

Files: `session.schema.json`, `manifest.schema.json` (hash-pinned in `schema.sha256`), `schema_check.py` (reference rules),
`examples/` (valid) and `examples/invalid/` (each must be rejected).
**Freeze rule:** any change to a schema file requires a new `schema.version`, a new `$id`, an explicit owner approval and a
new `schema.sha256`. A certification refers to the schema version it was produced with (R43).

## ZIP layout (independent of the visual-audit ZIP, R20)

| File | Content |
|---|---|
| `session.json` | schema `session.schema.json` |
| `frames.i64le` | `frames.count` monotonic marks, signed 64-bit little-endian, microseconds, no header |
| `delta.f32le` | optional diagnostic series of `_process(delta)`, float32 little-endian (R31). Never combined with the marks |
| `manifest.json` | schema `manifest.schema.json`; lists every other file; never lists itself |

The ZIP is named `measurement_<session_id>.zip`. It must not contain files from the visual audit.

## Canonical JSON (R19) — the only form that is hashed or compared

UTF-8 bytes of: keys sorted bytewise, no whitespace (`separators=(',',':')`), `ensure_ascii`, integers only (**floats are forbidden**),
`NaN`/`Infinity` forbidden, no trailing newline. Every string in `session.json` matches `^[\x20-\x7e]{0,128}$`, so the Python
(`schema_check.canonical_json`) and the GDScript (`JSON.stringify(data, "", true)`) forms are identical. Rational values never appear in
hashed JSON; fractional quantities are stored as scaled integers (`*_mhz`, `*_permille`, `*_us`, `*_ns`).

## Measured values (R36)

Every device or display field is a wrapper: `{"status":"OK","value":<int|ascii>}` or `{"status":"NOT_MEASURED"|"UNAVAILABLE","reason":<ascii>}`.
An unavailable value is **never** a number (`0`, `-1`, ...). The five platform limitations (`gpu_time`, `presentation`, `surfaceflinger`,
`temperature`, `battery`) are always `NOT_MEASURED` inside the app (R18); external captures live in the campaign ledger, outside the ZIP.

| Field | Source (Godot 4.7.2) | Type / unit | Reliable on Android? | Unavailable value |
|---|---|---|---|---|
| `build.commit_sha` | `ProjectSettings` `application/config/build_commit` (stamped by CI) | 40 hex | only in CI builds | `"unknown"` |
| `build.version_name` | `application/config/version` | ascii | yes | `""` is not allowed: use `"unknown"` |
| `build.engine_version` | `Engine.get_version_info()` | ascii | yes | `"unknown"` |
| `device.model` | `OS.get_model_name()` | ascii | [F] to verify | `UNAVAILABLE` |
| `device.os_name`, `device.android_version` | `OS.get_name()`, `OS.get_version()` | ascii | name yes; version [F] | `UNAVAILABLE` |
| `device.gpu_adapter` | `RenderingServer.get_video_adapter_name()` | ascii | yes | `UNAVAILABLE` |
| `device.display_refresh_physical_mhz` | `DisplayServer.screen_get_refresh_rate()` x1000 (`-1.0` means failure) | int mHz | [F] | `UNAVAILABLE` |
| `device.vsync_mode` | `DisplayServer.window_get_vsync_mode()` | ascii | constant on Android GLES | `UNAVAILABLE` |
| `device.max_fps_configured` | `Engine.max_fps` (`0` = unlimited, a real value) | int | yes | `UNAVAILABLE` |
| `display.viewport_w/h` | `get_tree().root.size` | int px | yes | `UNAVAILABLE` |
| `display.scaling_3d_scale_permille` | `viewport.scaling_3d_scale` x1000 | int | yes | `UNAVAILABLE` |
| `display.shadow_atlas_size` | `viewport.positional_shadow_atlas_size` | int | yes | `UNAVAILABLE` |
| `display.quality_profile` | `GameSettings.quality` | enum | yes | n/a (required) |

Three different frequencies are kept apart: **physical** (`display_refresh_physical_mhz`), **configured** (`max_fps_configured`, `vsync_mode`)
and **obtained** (derived offline from `frames.i64le`; never stored as a measured field).

## Manifest rules (R38) — enforced by `manifest_rules` and `verify_listing`

Relative POSIX paths only (`^[A-Za-z0-9_][A-Za-z0-9_.-]*(/...)*$`, max 4 segments), no `..`, no leading `/`, no backslash; unique; sorted bytewise;
must include `session.json` and `frames.i64le`; must not list `manifest.json`. Each entry has exact `size` and lower-case `sha256`.
Archive check outcomes (any of these makes the session `INVALID`): `MISSING:<p>`, `ALTERED:<p>`, `SIZE_MISMATCH:<p>`, `UNEXPECTED:<p>`,
`UNREADABLE:<p>` (a file that cannot be read or hashed is an error, never skipped), `BAD_ARCHIVE_PATH:<p>`.
The SHA-256 of `manifest.json` is recorded in the campaign ledger (it cannot be inside the ZIP without a cycle).

## Evidence tiers inside `session.json`

`device_results` is `authority: PROVISIONAL_DEVICE`: it can never be a verdict. The offline validator recomputes everything from `frames.i64le`.
`informative` metrics carry `tier: "P"`. `role: OFFICIAL` requires `build.build_flags.pilot_tools == false` (validator rule, T7).
