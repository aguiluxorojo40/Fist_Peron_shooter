# ADR-0008: Decouple HUD, player and weapon through EventBus

- **Status:** Proposed (P1-D of the technical audit)
- **Date:** 2026-12-07

## Context

`HUD` located the player through the `player` group and the weapon through the hard-coded path
`Head/Camera3D/PulseRifle`, then connected to their signals. Moving the weapon, adding a second weapon or
swapping the player scene would silently break the HUD (it only guarded with `is_instance_valid`).
Meanwhile `EventBus` declared `player_health_changed` and `weapon_ammo_changed`, which nothing used, so two
mechanisms coexisted (ADR-0002 reserves the bus for cross-system notifications such as this).

## Decisions

1. **Publishers push to `EventBus`:** `PlayerController` emits `player_health_changed`; `HitscanWeapon` emits
   `weapon_ammo_changed`. Their local signals (`health_changed`, `ammunition_changed`) stay, so existing and
   parallel code keeps working.
2. **Only the local player's weapon is published.** A weapon publishes to the bus only when its shooter is in
   the `player` group, so enemy weapons cannot corrupt the HUD.
3. **The HUD only subscribes to the bus.** It holds no reference to the player or weapon and uses no node paths.
4. **Late-joining subscribers:** new signal `EventBus.hud_refresh_requested`. Publishers re-emit their current values
   when they receive it; the HUD emits it once in `_ready`. Scene/ready order therefore no longer matters.
5. Text formatting moves to static functions (`HUD.format_health`, `HUD.format_ammo`) so it is testable.

## Consequences

- The HUD scene no longer depends on the player's node layout; the weapon can move or be swapped.
- One local player is assumed (no per-player payload). Split-screen/multiplayer would require adding a source id to the signals.
- The bus carries values, not state: the source of truth stays in the player and weapon.
- Behaviour on screen is unchanged. Not validated on device (UI only; no Android-specific code touched).
