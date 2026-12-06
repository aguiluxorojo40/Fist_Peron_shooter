# ADR-0002: Runtime foundations and system boundaries

- **Status:** Accepted
- **Date:** 2026-12-06
- **Decision owners:** Project maintainers

## Context

The initial Godot migration established a reproducible project shell and CI pipeline, but it did not yet define runtime ownership, scene transitions, global events, save format, or reusable gameplay state behavior. Adding player and weapon code before these boundaries exist would couple gameplay systems to the boot scene and make later testing expensive.

## Decisions

1. **Explicit runtime phases.** `GameState` owns the high-level BOOT, MENU, LOADING, PLAYING and PAUSED phases. Illegal transitions are rejected rather than silently accepted.
2. **Narrow global event surface.** `EventBus` is reserved for cross-system notifications. Local component communication should use direct references or native Godot signals.
3. **Single scene-transition boundary.** `SceneManager` validates packed scenes, prevents overlapping transitions and publishes lifecycle notifications.
4. **Versioned persistence.** `SaveManager` stores a schema-versioned JSON document under `user://`, writes through a temporary file and preserves the previous save for rollback if replacement fails.
5. **Composable FSM.** `FsmState` defines lifecycle and update hooks; `StateMachine` owns transitions and delegates frame, physics and input callbacks. Player, weapons and AI will own separate state-machine instances.
6. **No speculative framework dependencies.** These foundations use Godot APIs only. Third-party addons will be introduced only when a concrete requirement and maintenance cost justify them.

## Consequences

- Runtime systems can be tested independently from rendered scenes.
- Global state is deliberately limited; individual actors retain their own health, movement, weapon and AI state.
- Save migrations must increment the schema version and include explicit migration code before incompatible formats are introduced.
- Gameplay modules must not bypass `SceneManager` for runtime scene changes.
- Headless CI executes deterministic tests in addition to import and startup validation.
