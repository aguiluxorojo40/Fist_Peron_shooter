# Informe de traspaso: auditoría técnica (P0 y P1)

Para: el otro ingeniero (IA) que continúa el desarrollo del FPS.
De: ingeniero auditor independiente. Fecha: 2026-12-07.
Motor: Godot 4.7.2 (Compatibility), Android y PC. Base auditada: `feat/runtime-logging` @ `e1eda2e`.

> Todo está en PRs abiertas, **ninguna fusionada**. Verificado con Godot 4.7.2 real en headless y con el CI de GitHub.
> **Android NO está validado en dispositivo real.** Lo marcado como Android se probó solo con eventos simulados.

## 1. Estado de las PRs

Las PRs #6 a #10 tienen como base la rama de la PR #5 (`ccr-a95b7182-84gvwx`) y son independientes entre sí.
Cuando un humano fusione #5, hay que retargetearlas a `ci/android-apk-cache`. #5 va contra `ci/android-apk-cache`.

| PR | Rama | Bloque | Aserciones (CI) | ADR |
|---|---|---|---|---|
| #5 | `ccr-a95b7182-84gvwx` | P0: runner de tests real, CI, arma del jugador muerto | 35 | n/a |
| #6 | `claude/p1a-pause-lifecycle` | P1-A: pausa y ciclo de vida de Android | 59 | ADR-0005 |
| #7 | `claude/p1b-touch-analog` | P1-B: multitáctil y movimiento analógico | 52 | ADR-0006 |
| #8 | `claude/p1c-save-recovery` | P1-C: recuperación de partidas | 56 | ADR-0007 |
| #9 | `claude/p1d-hud-eventbus` | P1-D: HUD desacoplado por EventBus | 43 | ADR-0008 |
| #10 | `claude/p1e-fsm-transitions` | P1-E: FSM con transiciones declaradas | 55 | ADR-0009 |

Cada rama cuenta solo sus propias aserciones (no se acumulan entre ramas). Al fusionar varias habrá que unir los tests y
fijar el mínimo en `ci.yml` y `tests/README.md` a la suma real.

## 2. Qué se hizo y por qué

### P0 (PR #5)
- **Tests:** la suite corría con `godot --script`. En ese modo los autoloads no se resuelven, así que `game_state.gd`,
  `save_manager.gd` y `scene_manager.gd` no compilaban. 21 de 28 aserciones se saltaban con `SCRIPT ERROR`, pero el
  runner imprimía `0 failures` y salía con exit 0 (falso verde). Ahora corre como escena
  (`tests/test_runner.tscn`) vía `tools/ci/run_tests.sh <mínimo>`, que falla ante exit distinto de 0, `SCRIPT ERROR`,
  resumen ausente o menos aserciones que el mínimo.
- **CI:** eliminado `runtime-diagnostics.yml` (duplicaba jobs; su job Android fallaba por un `\\` en `sdkmanager`).
  `ci.yml` corre en PRs a cualquier rama base y el paso de arranque propaga el exit code (`pipefail`).
- **Arma:** un jugador muerto seguía disparando y recargando. `PlayerController` emite `died` y expone `is_alive()`;
  `HitscanWeapon` expone `set_active()`/`is_active()` y se desactiva al morir su tirador.

### P1-A (PR #6): pausa y ciclo de vida
- Autoload `AppLifecycle`: único dueño de `SceneTree.paused`, basado en `GameState.PAUSED`.
- Segundo plano o pérdida de foco: pausa y suelta todas las acciones. Al volver, sigue en pausa hasta pulsar RESUME.
- El botón atrás de Android y Esc alternan la pausa (`quit_on_go_back=false`).
- `PauseOverlay` con botón RESUME táctil, instanciado en `main.tscn`.
- `PlayerController` ya no gestiona `ui_cancel`.

### P1-B (PR #7): multitáctil y movimiento analógico
- Esta rama incluye los 6 commits de la PR #3 reaplicados con `cherry-pick` (sin tocar su rama). Mis commits son los últimos 4.
- `get_move_direction()` limita la longitud a 1 en vez de normalizar (joystick analógico real).
- Las pulsaciones nuevas se toman en `_unhandled_input` para que las `Control` puedan consumir toques. `_input` solo gestiona arrastres y soltados de dedos ya registrados.
- `MobileControls` suelta acciones y borra dedos en pausa, `FOCUS_OUT` y `gameplay_pause_changed`.
- `input_devices/pointing/emulate_mouse_from_touch=false` (preventivo, no reproducido en headless).
- Añadidos `always_visible` y `get_active_touch_count()`.

### P1-C (PR #8): guardado
- `load_game` recupera `slot.json`, luego `.bak`, luego `.tmp` válido, y deja el archivo corrupto como `.corrupt`.
- `save_game` verifica el `.tmp` antes del commit y solo rota a `.bak` un guardado válido.
- `delete_save` borra todas las variantes. Formato sin cambios (schema 1).

### P1-D (PR #9): HUD y EventBus
- Jugador y arma publican en `EventBus` (`player_health_changed`, `weapon_ammo_changed`). El arma solo publica si su tirador está en el grupo `player`.
- El HUD solo escucha el bus. Nuevo `hud_refresh_requested` para suscriptores tardíos. Las señales locales se mantienen.

### P1-E (PR #10): FSM
- `FsmState.allowed_targets` y `StateMachine.validate_transitions` (opt-in; por defecto, desactivado).
- `validate_graph()` detecta destinos desconocidos y estados inalcanzables.
- Se inyectan `actor` y `machine` en los estados.
- Las transiciones pedidas durante `enter()`/`exit()` se encolan, con límite de cadena (8).
- La muerte del jugador es el estado `Dead` (sin salidas, con gravedad).

## 3. Archivos modificados por PR (sin `.uid`)

- **#5:** `.github/workflows/ci.yml`; eliminado `.github/workflows/runtime-diagnostics.yml`; `scripts/player/player_controller.gd`; `scripts/weapons/hitscan_weapon.gd`; nuevos `tests/README.md`, `tests/test_runner.tscn`, `tools/ci/run_tests.sh`; `tests/run_tests.gd`.
- **#6:** nuevos `scripts/core/app_lifecycle.gd`, `scripts/ui/pause_overlay.gd`, `scenes/ui/pause_overlay.tscn`, `tests/fixtures/fake_mouse_lifecycle.gd`, ADR-0005; modificados `project.godot`, `scenes/boot/main.tscn`, `scripts/player/player_controller.gd`, `tests/run_tests.gd`, `tests/README.md`, `ci.yml`.
- **#7:** nuevo ADR-0006; modificados `project.godot`, `scripts/player/player_controller.gd`, `scripts/ui/mobile_controls.gd` (nuevo en #3), `tests/run_tests.gd`, `tests/README.md`, `ci.yml`.
- **#8:** nuevo ADR-0007; modificados `scripts/core/save_manager.gd`, `tests/run_tests.gd`, `tests/README.md`, `ci.yml`.
- **#9:** nuevo ADR-0008; modificados `scripts/core/event_bus.gd`, `scripts/player/player_controller.gd`, `scripts/ui/hud.gd` (reescrito con tabs), `scripts/weapons/hitscan_weapon.gd`, `tests/run_tests.gd`, `tests/README.md`, `ci.yml`.
- **#10:** nuevos ADR-0009, `scripts/player/states/dead.gd`, `tests/fixtures/chain_state.gd`; modificados `scenes/player/player.tscn`, `scripts/fsm/state.gd`, `scripts/fsm/state_machine.gd`, `scripts/player/player_controller.gd`, los 3 estados del jugador (reescritos con tabs), `tests/run_tests.gd`, `tests/README.md`, `ci.yml`.

## 4. Resultados reales (Godot 4.7.2)

- Importación, runner y arranque (`--quit-after`) en local y en el CI de GitHub: todas las ramas en success y sin errores de script.
- Mutaciones: en cada bloque se desactivó la corrección y los tests nuevos fallaron. En P1-E, sin el límite de cadena, la suite se cuelga.
- Probes en escena real: pausa con overlay y juego congelado (P1-A); movimiento hasta `Moving` y jugador muerto en el aire que aterriza (P1-E).

## 5. Reglas que debes respetar

1. Tests: ejecuta `tools/ci/run_tests.sh <mínimo>`. **Nunca `godot --script`.** Al añadir aserciones, sube el mínimo en `ci.yml` y `tests/README.md`.
2. Pausa: solo `AppLifecycle` cambia `SceneTree.paused`. La UI que deba funcionar en pausa necesita `process_mode = ALWAYS`.
3. Armas: respeta `is_active()`; el tirador debe emitir `died`.
4. Entrada: contrato único en el `InputMap`; el movimiento es analógico.
5. Guardado: solo vía `SaveManager`.
6. HUD: solo por `EventBus`; sin rutas a nodos del jugador.
7. FSM: transiciones declaradas en `allowed_targets`; usa `actor`, no `get_parent().get_parent()`.
8. Antes de un refactor importante, un ADR (siguiente número libre: ADR-0010) en un commit aparte.
9. No fusiones PRs ajenas ni reescribas su historia. No fuerces push.
10. Los `.uid` solo están versionados para los scripts nuevos de las PRs #6, #7 y #10 (en #7 también `mobile_controls.gd.uid`); falta una política común.

## 6. Conflictos esperables

- `scripts/player/player_controller.gd`: lo tocan #5, #6, #7, #9 y #10, en zonas distintas.
- `scripts/weapons/hitscan_weapon.gd`: #5 y #9.
- `project.godot`: #6 (`quit_on_go_back`, autoload) y #7 (sección `[input_devices]`).
- `tests/run_tests.gd`, `tests/README.md`, `ci.yml`: todas (mínimo de aserciones).
- `hud.tscn`/`main.tscn`: #3/#7 y #6.

## 7. Sin verificar o pendiente

- **Android real:** segundo plano, barra de notificaciones, pantalla dividida, gesto atrás, multitouch, sensibilidad, zonas seguras, escalado, almacenamiento y rendimiento.
- Emulación de ratón desde toque: hipótesis no reproducida en headless.
- Exportación y ejecución del APK: `android-apk.yml` no corre en estas PRs (solo en push a `main`, `develop`, `ci/android-apk-cache` o a mano).
- Sin trabajo todavía: P2 y P3 del plan (capas de colisión, recarga con tiempo, cadencia acumulada, `LogService`: nivel, rotación sin leer todo el archivo, captura de errores del motor en Android, `tests/` fuera del APK, permisos de red innecesarios, versionado del APK, tests antes de exportar, nombre de paquete en `ANDROID_DIAGNOSTICS.md`), FSM de armas e IA, y mover la locomoción del jugador a los estados.
