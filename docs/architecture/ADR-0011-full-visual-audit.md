# ADR-0011: FULL VISUAL AUDIT, a permanent two-level rendering diagnostic

- Status: Accepted
- Date: 2026-12-07
- Context phase: post P0/P1 integration, device feedback round 1

## Context

The first on-device test reported problems of *look and feel*: Doom-like perspective, tilting walls, an odd
"arm", no visible shot, a jump that seems low, unnatural movement. The unit tests (144 assertions) cannot see any
of this: they run headless with a dummy renderer, so they prove logic, never pixels.

The causes could sit in four different layers and the symptoms overlap:

| Layer | Examples |
|---|---|
| Camera | FOV, aspect handling, viewmodel sharing the world camera |
| Materials / lights | flat unlit-looking albedo, no textures, shadows off |
| Renderer / capture | colour pipeline, viewport scaling, GL driver quirks |
| Input / physics | look sensitivity, acceleration, jump numbers |
| Feedback | no muzzle flash, tracer or impact (logic fires, image does not change) |

A change made on a guess ("raise FOV", "add a tracer") is not verifiable. We need a measurement instrument first.

## Decision

Ship a **permanent diagnostic inside the APK**, started by a single **FULL VISUAL AUDIT** button in the pause
overlay, and runnable on desktop (software GL under Xvfb in CI) through a CLI scene. It has two explicitly separate levels:

1. **Motion level (internal interfaces).** The audit drives the camera and the player through public seams:
   `PlayerController.apply_look()`, `Input.action_press()` for walk/sprint/jump, `HitscanWeapon.fire()`,
   `Camera3D.fov`. This is a *simulation of movements*. It is deterministic and needs no touch hardware.
2. **Image level (real render).** Every measurement that makes a claim about appearance is taken from pixels read
   back from the real render target (`SubViewport.get_texture().get_image()` after `frame_post_draw`). The
   instrument never reports a "predicted" number as if it were observed: each test records both the *predicted*
   value (from `Camera3D.unproject_position` / analytic physics) and the *measured* value (from the image), and
   the error between them. This is a *simulation of movements, a measurement of images*; the two are never
   conflated.

### Attribution

Every test result carries a `suspect` layer (`camera`, `material`, `renderer`, `input`, `physics`, `feedback`) and a
verdict (`PASS`, `WARN`, `FAIL`, `INFO`, `SKIP`). The decisive pattern is predicted-versus-measured:

- predicted ≈ measured → the renderer is faithful; any ugliness is the *design* (camera FOV, content), not a bug;
- predicted ≠ measured → renderer / colour pipeline / viewport scaling;
- internal state changed but image did not (`ammo 24→23`, zero changed pixels) → missing feedback, not broken logic.

### Isolation

The audit renders inside its own `SubViewport` with `own_world_3d = true` (own physics space, no collision with the
running game). It uses the **real** `player.tscn` and `test_arena.tscn` so it measures the shipped camera, weapon
and materials, plus clean reference geometry (unlit billboard markers, grey ramps, lit/shadowed planes, checker
floors, vertical pillars) so a defect can be separated from the content. The sandbox player is removed from the
`player` group, the mouse mode is restored, and `hud_refresh_requested` is emitted at the end so the real HUD is
repainted with real values.

### Viewport size

The sandbox uses the aspect of the root viewport's *visible rect* (what the game really renders under
`stretch/mode=canvas_items` with the default `keep` aspect), capped at 1280 px wide.

### Output

A single ZIP in `user://visual_audit/`: `report.md` (human, Spanish), `report.json`, `measurements.csv`,
`device.json`, `log_tail.txt`, and `screenshots/*.png` (annotated where predicted/measured positions are drawn).
A best-effort copy to the system Downloads folder is attempted and its outcome recorded; a short text summary is
copied to the clipboard. **Retrieval from the phone is unverified** (scoped storage may block the Downloads copy);
the overlay shows the exact path and the clipboard summary is the fallback.

### Degradation

If no real renderer exists (`--headless`, dummy driver) a capture self-test fails and every image test is
recorded as `SKIP` with that reason. Motion-level numbers still run. Nothing is invented.

## Consequences

- (+) Each future build can ship a before/after measurement; `docs/handoff` reports can cite numbers.
- (+) Pure pixel maths (`ImageProbe`) and report assembly (`AuditReport`) are unit-tested headless with synthetic
  images and a real ZIP round-trip. The image tests themselves are exercised in CI by a software-GL job.
- (−) APK grows by a few KB of scripts and one scene. The audit is reachable only from the pause overlay.
- (−) Desktop software GL (Mesa llvmpipe) validates the *pipeline*, never Android. Only a run on a device counts for
  Android appearance, and only the device's ZIP is evidence of it.
- (−) GDScript pixel loops are slow on phones; searches are windowed around predicted positions and full-frame
  statistics sample with a stride.

## Alternatives rejected

- *Desktop-only screenshots*: would validate desktop GL, which is the thing we cannot trust for Android.
- *Judging by eye from user videos*: not repeatable, not attributable.
- *Capturing the main viewport during play*: cannot control content or isolate layers; sandbox viewport can.
