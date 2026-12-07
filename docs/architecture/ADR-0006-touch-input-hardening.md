# ADR-0006: Touch input hardening and analog movement

- **Status:** Proposed (P1-B of the technical audit). Builds on ADR-0004; this branch re-applies the PR #3 commits as its base.
- **Date:** 2026-12-06

## Context

ADR-0004 maps touch to the shared `InputMap` contract. The audit found, by static analysis only (no device):

1. `PlayerController` normalized the movement direction, so a light joystick push walked at full speed.
2. `MobileControls` consumed **every** touch in `_input`, so any future Control (menu, pause button) could never receive touches.
3. Its finger bookkeeping (`_touches`, joystick finger) was cleared only in `_exit_tree`. If the app was backgrounded or paused with fingers down, actions stayed pressed and stale fingers remained tracked.
4. `emulate_mouse_from_touch` (default true) can duplicate touches as mouse events: double camera look through `InputEventMouseMotion` and `fire` (bound to left click) from any touch. Not reproduced headless; needs device confirmation.
5. The player node was cached once and never refreshed.

## Decisions

1. **Analog movement:** `PlayerController.get_move_direction(input)` returns the world direction with `limit_length(1.0)` instead of `normalized()`. Digital input is unchanged (length 1); partial joystick deflection scales speed.
2. **Cooperative touch handling:** new presses are taken in `_unhandled_input` (only touches no Control consumed); drags and releases of fingers the overlay already tracks stay in `_input`. Events are marked handled only when consumed.
3. **Input reset:** `MobileControls` releases every action and clears all finger state on `NOTIFICATION_APPLICATION_PAUSED`, `APPLICATION_FOCUS_OUT`, `WM_WINDOW_FOCUS_OUT` and `EventBus.gameplay_pause_changed(true)`. It does not depend on `AppLifecycle` (P1-A); both resets are idempotent.
4. **`input_devices/pointing/emulate_mouse_from_touch=false`.** The game never relies on emulated mouse from touch; desktop mouse is unaffected.
5. **Testability / debugging:** `MobileControls.always_visible` forces the overlay on desktop (also useful to try the layout with a mouse-less setup); `get_active_touch_count()` exposes bookkeeping. The player reference is re-resolved lazily.

## Consequences

- Touch sensitivity, safe areas, layout ergonomics and real multitouch remain **unvalidated without a physical device**.
- Disabling mouse emulation means desktop touchscreens use the touch overlay rather than emulated clicks.
- Behavioural change for keyboard users: none expected (get_vector already returns length <= 1).
