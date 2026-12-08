# ADR-0005: Pause, resume and Android application lifecycle

- **Status:** Proposed (P1-A of the technical audit)
- **Date:** 2026-12-06
- **Decision owners:** Project maintainers

## Context

`GameState` already defines `PLAYING <-> PAUSED`, but nothing ever entered `PAUSED`. `LogService` only *logged*
`NOTIFICATION_APPLICATION_PAUSED/RESUMED`. Consequences on a phone: sending the app to the background left gameplay
running and input actions pressed (Android does not deliver the matching touch-up), so the player resumed with fire or
movement stuck; the Android back button quit the game (`quit_on_go_back` defaults to true); and there was no way to
pause at all. `EventBus.gameplay_pause_changed` was declared but unused.

## Decisions

1. **One owner: a new `AppLifecycle` autoload** (`process_mode = ALWAYS`). It is the only code that changes
   `SceneTree.paused`. `GameState` stays a pure phase validator and `LogService` stays a logger.
2. **`GameState.PAUSED` is the single source of truth.** `AppLifecycle` reacts to `phase_changed`: entering `PAUSED`
   sets `get_tree().paused`, shows the mouse and releases every input action; leaving it undoes that and restores the
   previous mouse mode. Only `PLAYING -> PAUSED` and `PAUSED -> PLAYING` are used, i.e. existing legal transitions;
   no transition table changes.
3. **Gameplay pauses through Godot's native mechanism.** Player, weapon, enemies and the FSM keep the default
   `PROCESS_MODE_INHERIT`/pausable mode, so they stop processing and receive no input while paused. No gameplay script
   gets pause checks.
4. **Platform triggers:** `NOTIFICATION_APPLICATION_PAUSED` and `NOTIFICATION_APPLICATION_FOCUS_OUT` pause;
   `NOTIFICATION_WM_GO_BACK_REQUEST` (Android back) and `ui_cancel` (Esc) toggle pause. `application/config/quit_on_go_back`
   is set to `false`. On `APPLICATION_RESUMED` the game **stays paused** until the player confirms, and inputs are
   released again.
5. **Input release is generic.** All `InputMap` actions are released and buffered events flushed, so it does not depend
   on any particular touch overlay. The overlay's own internal finger bookkeeping is out of scope here (P1-B).
6. **Minimal `PauseOverlay` scene** (large "RESUME" button, `PROCESS_MODE_ALWAYS`) driven by
   `EventBus.gameplay_pause_changed`, instanced from `main.tscn`. Without it a touch-only device could not leave the pause state.
7. **Testability:** `AppLifecycle.game_state` is injectable so tests use an isolated `GameState` instead of the autoload.
8. `PlayerController` no longer handles `ui_cancel` itself (it released the mouse without pausing); pause owns Esc.

## Consequences

- The back button no longer exits the game; a quit action belongs to a future menu.
- `HUD`, `MobileControls` (PR #3) and any future UI that must work while paused have to set `process_mode = ALWAYS`;
  conversely, a full-screen touch layer that is pausable cannot swallow touches meant for the overlay.
- Pausing on `FOCUS_OUT` also applies to desktop alt-tab; `AppLifecycle.pause_on_focus_loss` can disable it.
- Not validated here: real Android behaviour (background/foreground, notification shade, multi-window, back gesture).
  Headless tests simulate the notifications only. Requires a physical-device test pass.
