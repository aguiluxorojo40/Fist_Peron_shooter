# ADR-0003: First playable FPS vertical slice

- **Status:** Accepted
- **Date:** 2026-12-06

## Scope

The first gameplay slice is a native Godot 4.7.2 first-person test arena. It validates the input-to-simulation-to-feedback loop before production art, networking, inventory, portal mechanics or content pipelines are introduced.

## Runtime boundaries

- `PlayerController` owns first-person input, camera orientation, movement parameters and player health.
- `StateMachine` owns locomotion transitions between `Idle`, `Moving` and `Airborne`.
- `HitscanWeapon` owns cadence, magazine/reserve ammunition and ray-query damage delivery.
- `TrainingDummy` owns its health, pursuit and close-range attack behavior.
- `HUD` observes player and weapon signals; it does not mutate gameplay state.
- `TestArena` composes reusable scenes and static collision geometry.

## Deliberate constraints

- The renderer remains Godot Compatibility for broad desktop/mobile support.
- The current input map is keyboard/mouse. Touch controls and controller remapping are a separate input-adapter task before Android gameplay is considered complete.
- Weapon damage is local single-player logic; multiplayer authority, anti-cheat and replication are explicitly out of scope.
- Primitive meshes are temporary blockout assets, not final art.
- Enemy pursuit is intentionally lightweight and does not yet include navigation meshes or squad behavior.
