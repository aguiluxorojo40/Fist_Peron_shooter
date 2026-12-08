# T2 - temporal core and capture (implemented)

Scope: injectable clock, frame/event buffers, WARMUP/COLD/STEADY regimes, event registry/ordering, invalid-interval
detection, temporal capture core, port of the corrected decisive logic, conformance with golden/2.
Not in scope (later tasks): the capturer Node and process priority (T8), delta diagnostic series (T3/T8), controller and modes (T3/T4),
metadata (T5), export (T6), validator (T7), campaign (T9-T11), C7.

## Architecture (`scripts/measurement/`, no Node, no autoload, no `project.godot` change)
| Layer | File | Responsibility |
|---|---|---|
| time source | `core/clock.gd` | the only reader of `Time.get_ticks_usec()`; tests inject `tests/measurement/fixtures/fake_clock.gd` |
| sample capture | `core/frame_capture_core.gd` | `on_frame()` = one clock read + regime observe + one buffer write; live counters of non-positive and >= 5 s intervals; per-regime summary |
| buffers | `core/mark_buffer.gd`, `core/event_log.gd` | preallocated, fixed capacity, overflow counted (never grown, never silent) |
| events | `core/event_log.gd` | arrival-order storage, stable time-ordered view, coherence codes (unmatched PAUSE/RESUME, FOCUS_*) |
| regimes | `core/regime.gd` | exact boundaries, S0/E integers, change tracking, stall-skipping handled |
| decisive evaluation | `stats/decision.gd`, `stats/gates.gd`, `stats/windows.gd`, `stats/session_eval.gd`, `stats/s1_soak.gd` | pure static functions: G1-G6 decisive, G7a/b/c + G8 + S1 informative, policy A, validity |
Dependency direction: `frame_capture_core` -> core/* and `stats/session_eval`; `stats/*` depend only on each other (no Node, no Engine, no capture classes). No cycles.

Decisions in code worth reviewing:
- Exact arithmetic without Fractions: `F(t)` is kept as `[i, r, d]`; every window comparison is an integer comparison. Candidate minima always have one exact side, so
  no product exceeds 2^62 when every interval is <= 2^31 us. `session_eval.gd` rejects larger intervals with `INVALID_INTERVAL_TOO_LARGE` (GDScript-only guard, not in golden).
- `verdict_decisive` follows `decision.py`: informative gates are reported and never combined; REVIEW validity never reads as PASS (V4 accepted by the owner).
- The legacy `gates.verdict()` of golden/1 and the IN/CLIP policies are not ported.
- G7 is computed exactly (spec says float64): the exact value is a stricter implementation of the same provisional [P] criterion.

## Test classes (all run by the normal suite: `tools/ci/run_tests.sh`)
| Class | File | What it proves | Needs Android? |
|---|---|---|---|
| UNIT | `tests/measurement/test_capture_core.gd` | clock injection and host monotonicity, buffers, events, regimes and exclusion of WARMUP/COLD, boundary cases, invalid intervals, event effects, G1-G6 through the capture chain | no |
| CONFORMANCE | `tests/measurement/test_golden2_conformance.gd` | 70/70 golden/2 cases field by field (gates, metrics, boundary, codes, verdict), D1 vectors, soak vectors, informative-only failures (E7b, E8b, E8c, E9b, E10b) at L1 and L2 | no |
| UNIT + STATIC | `tests/measurement/test_steady_path.gd` | 40 000 STEADY frames create no object and move no static memory; frame-path functions contain no allocating construct; host cost per call | behaviour: no; **cost and allocator behaviour on the device: yes** |
| INTEGRITY | `tests/measurement/measurement_suite.gd` | hash pins, schema/example checks, traceability matrix (T1/T6a/Q7, unchanged in nature) | no |
| NOT COVERED (physical [F]) | - | Android clock monotonicity/resolution, `on_frame` cost on Adreno 610 / the phone CPU, capturer ordering and `process_priority` (T8), real `delta` vs clock relation, whether GDScript on ARM allocates differently | **yes** |

## STEADY critical-path analysis
`on_frame()` per call: 1 native call (`Time.get_ticks_usec`), `Regime.observe` (up to 4 integer comparisons, a rare branch on change),
3 packed-array element updates and 3 comparisons for the per-regime summary, `MarkBuffer.push` (1 comparison + 1 write). All state lives in typed members; no Array, Dictionary,
String, Callable or object is created. Verified on the host: OBJECT_COUNT, node and resource counts unchanged and `OS.get_static_memory_usage()` delta 0 bytes over 40 000 frames;
static guard over `on_frame`, `record_event`, `push`, `record`, `observe`, `classify`, `now_us`. Host cost measured at about 0.8 us per call with the system clock
(editor build, x86_64, headless). **No Android number exists**; it must be measured (A-COST) before any claim. Copy-on-write caveat: never keep a reference to the
buffer's backing array while capturing (only `snapshot()` copies, and only after the capture).
Memory budget for a 600 s capture at 144 Hz: `MarkBuffer.capacity_for` = 86 464 marks = 691 KB (int64).
