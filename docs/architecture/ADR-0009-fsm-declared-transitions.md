# ADR-0009: FSM with declared transitions, validation and a Dead state

- **Status:** Proposed (P1-E of the technical audit)
- **Date:** 2026-12-07

## Context

`StateMachine` was a name -> node table: any state could jump to any other, a transition requested while another was
in progress (e.g. from `enter()`) was silently dropped, states located their actor with `get_parent().get_parent()`,
unreachable or misspelled targets were invisible, and the player's death was handled outside the FSM by disabling
processing (a player killed in mid-air stopped falling and froze). README/ADR-0002 promise FSMs for player, weapon and AI.

## Decisions

1. **Transitions are declared as data on the states:** `FsmState.allowed_targets` (exported, so scenes carry the graph).
2. **Validation is opt-in per machine** (`StateMachine.validate_transitions`, default false) so machines built by
   parallel work keep their current behaviour. The player machine turns it on. A rejected transition is logged
   (`LogService.warning`) and reported through `transition_rejected(from, to, reason)`; it never changes state.
3. **Graph checks:** `validate_graph()` returns problems (missing initial state, unknown targets, states unreachable from the
   initial state). Machines with validation enabled run it in `_ready` and log errors.
4. **Explicit actor injection:** `StateMachine.actor` (defaults to its parent) is assigned to every state as `state.actor`,
   together with `state.machine`. States no longer walk the tree. (`machine` is typed `Node` to avoid a circular
   class dependency between `FsmState` and `StateMachine`.)
5. **Reentrancy is deterministic:** a transition requested during `enter()`/`exit()` is queued and processed in order after
   the current one finishes, instead of being dropped. A chain is capped (`MAX_CHAINED_TRANSITIONS = 8`); exceeding
   it logs an error, discards the queue and reports `transition_rejected`.
6. **Player death is a state:** new `Dead` state (reachable from every other player state, no exits). `take_damage`
   requests it instead of disabling nodes; `Dead` keeps applying gravity and friction without input.

## Consequences

- Locomotion logic still lives in `PlayerController.physics_step` and states delegate to it; moving it into the states is
  a possible later step and is not needed for validation. Weapons and AI do not use the FSM yet.
- Queued transitions return `true` from `transition_to` meaning "accepted for later"; validation happens when dequeued.
- Wildcard/"any state" transitions are intentionally not supported yet; list targets explicitly.
- No device-specific behaviour; Android not affected.
