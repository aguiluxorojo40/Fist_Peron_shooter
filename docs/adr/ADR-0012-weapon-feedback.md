# ADR-0012: Weapon feedback, presentation separated from damage logic

- Status: Accepted (Phase A)
- Date: 2026-12-07

## Contexto
The first on-device test and the FULL VISUAL AUDIT (V09) showed that firing decremented ammo (24 -> 23) while **0.0000 %** of
the pixels changed: no flash, recoil, tracer or impact. `HitscanWeapon.fire()` did logic only and returned silently on
an empty magazine.

## Problema
Add visible feedback without coupling it to damage, ammo or the HUD, without per-shot allocations (Adreno 610 hitches), and
so that invalid shots (empty magazine, inactive/dead weapon) produce no visual effect.

## Opciones consideradas
1. Spawn effect scenes from `fire()` -> couples logic and presentation, allocates per shot, untestable in isolation.
2. React to `ammunition_changed` -> the brief forbids depending on ammo; reloads and dry fires would be indistinguishable.
3. **Events from the weapon + a presentation controller with pools** (chosen).

## Decisión
`HitscanWeapon` emits `fired(result)`, `dry_fired` and `reloaded(n)`; it keeps all damage logic. `WeaponFeedbackController`
(child of the weapon) listens and drives: `MuzzleFlash` (visibility + light energy toggle, built once), `WeaponRecoil`
(spring-damper on a pivot, capped), `TracerSystem` and `ImpactEffect` (fixed pools of 8, `top_level`, recycled oldest-first).
Tracers are optional (`tracers_enabled`). A dry fire emits `dry_fire_played` (audio hook) but shows nothing. There is no audio
infrastructure in the project, so `WeaponAudioFeedback` is **not implemented**; the hook is the integration point.

## Justificación
Events keep dependencies one-way (presentation -> weapon). Pools avoid allocation and shader-set changes at fire time. The
flash light is always in the tree with energy 0 so toggling it never changes the light count. Effects use an additive
alpha-transparent unlit material with a 64x64 procedural radial glow: no imported asset, safe in `gl_compatibility`.

## Consecuencias
- Defect found and fixed while testing: unbounded recoil accumulation in a burst (1.8 m after 40 shots) -> `max_back`, `max_up_degrees`.
- Defect found by looking at the screenshot, not the metric: additive blend ignores alpha unless `transparency` is enabled (hard squares).
- `HitscanWeapon.fire()` result dictionary becomes a small public contract.

## Compatibilidad
Android and desktop; no new dependency; existing tests unchanged. Pivot/muzzle/flash are wired by exported node references so
Phase B can re-bind them to the viewmodel without touching the controller.

## Pruebas necesarias
Unit (headless): valid shot, damage reported, hit/miss/wall, pooling (no node growth in 40 shots), tracers off, dry fire (event,
no effect, no ammo change, rate limited), reload motion, inactive weapon, damage works with the feedback node removed.
Audit V09 (real pixels): flash region luma gain, impact region and tracer region change, dry fire leaves the image unchanged.
