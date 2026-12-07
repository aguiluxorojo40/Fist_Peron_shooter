# Informe de integración P0 + P1

Rama: `integration/p0-p1-stabilization` (PR #11 hacia `ci/android-apk-cache`, **sin fusionar**).
Fecha: 2026-12-07. Motor: Godot 4.7.2 (Compatibility). Ejecutado con Godot 4.7.2 real y GitHub Actions real.

## Resumen ejecutivo

- Las PRs #5 a #10 estaban abiertas y sin fusionar, con los mismos SHA que en el informe de auditoría. Se integraron las seis en una rama nueva mediante `git merge --no-ff`, sin reescribir historia ni forzar pushes. Las ramas originales y las PRs siguen intactas.
- Hubo 4 conflictos de contenido reales, todos resueltos revisando el código (ver sección 5). No se perdió ninguna función: cada aserción de cada rama sigue ejecutándose (los totales suman exactamente, sección 8).
- Suite integrada: **144 aserciones, 0 fallos**, 0 errores de script, arranque headless limpio. Pruebas de mutación sobre los puntos críticos de cada subsistema.
- GitHub Actions: `Godot CI` (PR #11) en success y `Android APK` en success. Se generó un **APK debug real** de 28,3 MB como artefacto.
- **Android sigue sin validarse en dispositivo físico.** El APK está verificado como paquete, no como juego funcionando en un teléfono.
- Además de integrar, hubo cuatro cambios fuera de las PRs originales, justificados en la sección 6: runner con timeout, test de integración, endurecimiento del pipeline Android y diagnóstico desde el móvil (ADR-0010).

## 1. Estado inicial del repositorio (verificado en GitHub)

| PR | Rama | SHA | Base | Estado |
|---|---|---|---|---|
| #5 | `ccr-a95b7182-84gvwx` | `58e8671` | `ci/android-apk-cache` | abierta |
| #6 | `claude/p1a-pause-lifecycle` | `121dcee` | #5 | abierta |
| #7 | `claude/p1b-touch-analog` | `5b3b7f0` | #5 | abierta |
| #8 | `claude/p1c-save-recovery` | `da73c55` | #5 | abierta |
| #9 | `claude/p1d-hud-eventbus` | `b4808be` | #5 | abierta |
| #10 | `claude/p1e-fsm-transitions` | `f022379` | #5 | abierta |
| #4, #3, #2, #1 | `runtime-logging`, `feat/android-touch-controls`, `ci/android-apk-cache` (`b27b81e`), `develop` | sin cambios | | abiertas |

- `main` (`a699d81`) sigue con el README web antiguo; `develop` (`7301d53`) sigue siendo el esqueleto Node. Ninguna de las dos contiene el juego.
- No hubo cambios de otros desarrolladores desde el informe de auditoría.
- `ci/android-apk-cache` (`b27b81e`): su último `Android APK` terminó en success y existe un artefacto (28,3 MB). `Godot CI` en success.
- Todas las PRs P0/P1 tenían `Godot CI` en success antes de integrar.

## 2. Corrección de un error de mi informe anterior

`INFORME-AUDITORIA-2026-12-07.md` (regla 10) decía que los `.uid` solo estaban versionados para los scripts nuevos. Es inexacto: el commit `b89253c` (P0) incluyó por error los 17 `.uid` existentes. La política efectiva y vigente es **versionar todos los `.uid`** (recomendación de Godot 4.4+). Se comprobó que cada `.gd` de la rama integrada tiene su `.uid` versionado.

## 3. Ramas y commits utilizados

Base: `origin/ccr-a95b7182-84gvwx` (`58e8671`, ya incluye el informe de auditoría). Merges, en este orden:

1. `merge: integrate p1a-pause-lifecycle` (sin conflictos).
2. `merge: integrate p1c-save-recovery`.
3. `Merge ... p1d-hud-eventbus` (`f5169de`).
4. `Merge ... p1e-fsm-transitions` (`7c849d1`).
5. `Merge ... p1b-touch-analog` (`b004ab8`).

37 commits sobre #5, incluidos los de las ramas integradas. La rama P1-B va última porque incluye los 6 commits de la PR #3 reaplicados (`cherry-pick`) y es la que más toca `player_controller.gd`.

## 4. Estrategia de integración

- Rama nueva `integration/p0-p1-stabilization`; ni `main`, `develop` ni `ci/android-apk-cache` se tocaron.
- `merge --no-ff` por rama (trazable y reversible: volver a `58e8671` deshace todo). Sin `rebase`, sin force push.
- Tras cada merge se importó el proyecto y se ejecutó la suite completa antes de seguir.
- Orden por dependencias: A (infraestructura de pausa), C (guardado, aislado), D (EventBus/HUD), E (FSM), B (táctil, toca el jugador y arrastra los commits de #3).
- Al fusionarse la PR #3 en el futuro, sus 6 commits aparecerán duplicados con otros hashes y el mismo contenido; no debería haber conflicto de contenido, pero no está probado.

## 5. Conflictos y resoluciones

| Archivo | Causa | Resolución |
|---|---|---|
| `tests/run_tests.gd` (4 merges) | Cada rama añadió funciones de test en el mismo punto | Se conservaron ambos lados; se comprobó que la lista de `_run()` contiene todas las pruebas, una vez |
| `tests/README.md`, `.github/workflows/ci.yml` (4 merges) | Cada rama fijó su propio mínimo de aserciones | Se tomó un valor provisional y al final se sustituyó por `tools/ci/min_assertions.txt` |
| `scripts/player/player_controller.gd` (merge de P1-B) | `_unhandled_input`: P1-B delega en `apply_look()` y mantiene `ui_cancel`; P1-A eliminó `ui_cancel` | Se conserva `apply_look()` (cámara compartida ratón/táctil) y se elimina la rama `ui_cancel`: `AppLifecycle` es el único dueño de Esc |

Comprobado a mano tras fusionar: `died`/`is_alive()`, `get_move_direction()`, `dead_step()`, `_publish_health()`, `apply_look()` y la transición a `Dead` coexisten sin duplicar responsabilidades. `project.godot` fusionó solo (`quit_on_go_back`, `AppLifecycle`, `[input_devices]`). `player.tscn`, `main.tscn` y `hud.tscn` fusionaron sin conflictos.

## 6. Cambios propios de esta fase (fuera de las PRs originales)

1. **Runner con timeout** (`004c720`): un error de parseo dejaba la escena sin cargar y el proceso colgado hasta el timeout del job (lo vi al ejecutar la suite integrada con la caché de clases sin actualizar). `run_tests.sh` falla ahora en 180 s por defecto (`TEST_TIMEOUT`) e imprime los errores. Probado con un script roto a propósito.
2. **Test de integración** (`dd30bf7`, +11 aserciones): sobre `main.tscn` real, con HUD, overlay, FSM y arma a la vez (arranque, pausa por segundo plano, RESUME, muerte, HUD a cero).
3. **Mínimo único** (`9c20f09`): `tools/ci/min_assertions.txt`; ya no se duplica el número en `ci.yml`, `android-apk.yml` y el README.
4. **Pipeline Android** (`1a2bf1d`, `5453e04`): ver sección 9.
5. **Diagnóstico desde el móvil** (ADR-0010, `53e42e9`, `6c8b5e0`, +8 aserciones): `EngineErrorLogger` registra errores y avisos del motor/script en `runtime.log` (`"source":"engine"`), sin duplicar los mensajes propios de `LogService`; `godot.log` activado en Android; el overlay de pausa muestra el id de sesión y la ruta y tiene un botón COPY LOG que copia las últimas 200 líneas al portapapeles. Se hizo porque la fase pedía poder diagnosticar errores desde el teléfono. Es la única pieza nueva con aspecto de funcionalidad.

## 7. Archivos modificados respecto a la base (#5), sin `.uid`

- **Workflows y build:** `.github/workflows/android-apk.yml`, `.github/workflows/ci.yml`, `export_presets.cfg`, `project.godot`, `tools/ci/run_tests.sh`, `tools/ci/min_assertions.txt` (nuevo).
- **Escenas:** `scenes/boot/main.tscn`, `scenes/player/player.tscn`, `scenes/ui/hud.tscn`, nuevas `scenes/ui/mobile_controls.tscn` y `scenes/ui/pause_overlay.tscn`.
- **Núcleo:** nuevos `scripts/core/app_lifecycle.gd` y `scripts/core/engine_error_logger.gd`; `event_bus.gd`, `log_service.gd`, `save_manager.gd`.
- **FSM y jugador:** `scripts/fsm/state.gd`, `scripts/fsm/state_machine.gd`, `scripts/player/player_controller.gd`, los 3 estados del jugador, nuevo `scripts/player/states/dead.gd`.
- **UI y arma:** `scripts/ui/hud.gd`, nuevos `mobile_controls.gd` y `pause_overlay.gd`; `scripts/weapons/hitscan_weapon.gd`.
- **Tests:** `tests/run_tests.gd`, `tests/README.md`, nuevos `tests/fixtures/chain_state.gd` y `tests/fixtures/fake_mouse_lifecycle.gd`.
- **Docs:** ADR-0004 a ADR-0010, `README.md` (de #3), `ANDROID_DIAGNOSTICS.md` (nombre de paquete corregido y retirada de logs sin adb), este informe.

## 8. Arquitectura final

- **Servicios (autoloads):** `LogService` (con captura de errores del motor), `EventBus`, `GameState`, `SceneManager`, `SaveManager`, `AppLifecycle`.
- **Pausa:** `AppLifecycle` es el único que cambia `SceneTree.paused`, guiado por `GameState.PAUSED`. Segundo plano o pérdida de foco: pausa y suelta todas las acciones de entrada. Volver no reanuda. Esc y botón atrás alternan la pausa. El overlay trabaja en `PROCESS_MODE_ALWAYS`.
- **Entrada:** `InputMap` común. `MobileControls` toma pulsaciones nuevas en `_unhandled_input` y los arrastres de sus dedos en `_input`. Se reinicia en pausa y segundo plano. `emulate_mouse_from_touch=false`. El movimiento conserva la magnitud analógica.
- **Jugador:** `PlayerController` emite `died` y publica salud en el `EventBus`. Su FSM valida transiciones (`Idle`, `Moving`, `Airborne`, `Dead`).
- **Arma:** `HitscanWeapon` se desactiva al morir su tirador y publica munición en el bus solo si el tirador es del grupo `player`.
- **HUD:** solo escucha el `EventBus`; pide un refresco con `hud_refresh_requested`.
- **Guardado:** lectura `slot.json` → `.bak` → `.tmp` válido; escritura verificada; ningún guardado corrupto sobrescribe una copia buena.

## 9. Pipeline Android

Verificado con una ejecución real en GitHub Actions (run `47722184610`, commit `6c8b5e0`, rama de integración):

- Godot 4.7.2 y sus plantillas con caché, Java 17, SDK `android-35`, caché de `.godot/`.
- **Nuevo:** la exportación solo ocurre si la suite pasa (144 aserciones).
- **Nuevo:** `version/code` = número de ejecución (5 en esa ejecución), `version/name` = `0.1.0+<sha corto>`; solo en el workspace de CI, el archivo del repositorio no cambia.
- **Nuevo:** paso "Verify APK contents" con `aapt2`: paquete `com.aguiluxorojo.fistperon`, `versionCode` correcto, `arm64-v8a`, sin permiso INTERNET. Resultado real: `package: name='com.aguiluxorojo.fistperon' versionCode='5' versionName='0.1.0+6c8b5e0'`, `native-code: 'arm64-v8a'`, `targetSdkVersion '36'`, sin `uses-permission`.
- `exclude_filter="tests/*, docs/*"`: comprobado en local con `--export-pack`, las referencias a `res://tests/` pasaron de 9 a 0 y los scripts del juego siguen dentro.
- Permisos `internet` y `access_network_state` desactivados (el juego no usa red).
- Se dispara con push a `integration/**`, `main`, `develop`, `ci/android-apk-cache` y a mano; no depende de que ninguna PR se haya fusionado.
- Firma: APK **debug** con la clave debug generada por el entorno de CI. No hay APK release ni secretos en el repositorio.

**APK generado (existe de verdad):**

- Ejecución: https://github.com/aguiluxorojo40/Fist_Peron_shooter/actions/runs/47722184610
- Artefacto: `fist-peron-android-47722184610-6c8b5e005dee8ea25d00e78b240cc7cf89d6297a` (id `16018311370`, 28.329.362 bytes, caduca a los 14 días). Se descarga desde la página de la ejecución con una cuenta con acceso al repositorio.
- SHA-256 del APK: `0a628be6a1a2986ea0d9fd303c3986c80b030e44d7b6c50434fc770aed924498`.
- No se instaló ni ejecutó en ningún dispositivo.

## 10. Tests

| Rama | Aserciones propias | Acumulado en integración |
|---|---|---|
| P0 (#5) | 35 | 35 |
| P1-A | +24 | 59 (merge) |
| P1-C | +21 | 80 |
| P1-D | +8 | 88 |
| P1-E | +20 | 108 |
| P1-B | +17 | 125 |
| Integración | +11 | 136 |
| Diagnóstico | +8 | **144** |

El conteo sale de sumar las aportaciones de cada rama sobre P0 y coincidió con la ejecución real tras cada merge (80, 88, 108, 125, 136, 144). Mínimo oficial: `tools/ci/min_assertions.txt` = 144.

## 11. Validaciones ejecutadas (resultado real)

- Importación headless completa: OK. `tools/ci/run_tests.sh` con `Tests: 144 assertions, 0 failures`: OK. Arranque `--quit-after 5`: 0 errores de script. Sin referencias rotas a nodos.
- En la salida de la suite aparecen líneas `ERROR:`/`WARNING:` esperadas: son tests que provocan a propósito errores de guardado, de grafo FSM y de límite de cadena. El runner solo falla ante `SCRIPT ERROR`/parseo.
- Pruebas de mutación hechas en esta fase: sin transición a `Dead` (3 fallos), HUD sin escuchar el bus (3), `AppLifecycle` sin pausar (3), sin guarda de eco del logger (1), sin logger registrado (3), runner con script roto (falla por timeout). En las ramas originales ya se habían hecho las suyas.
- GitHub Actions: `Godot CI` (PR #11, `6c8b5e0`) success con 144 aserciones; `Android APK` success. Las seis PRs originales tenían success.

## 12. Revisión final de calidad

- Referencia frágil restante: `HitscanWeapon.fire()` usa `get_parent() as Camera3D`.
- Señal sin uso: `EventBus.interaction_prompt_changed`.
- `GRAVITY` duplicada en `player_controller.gd` y `training_dummy.gd`.
- `HitscanWeapon.range` sombrea la función `range()` de GDScript.
- No hay dependencias circulares de clases (`FsmState.machine` se tipa como `Node`), ni archivos sin referenciar, ni sangrados mixtos.
- El README describe el flujo de ramas con `develop`; `main` y `develop` aún no contienen el juego.

## 13. Problemas pendientes y limitaciones

- **Sin validar en dispositivo físico** (sección 14).
- `LogService` sigue leyendo el archivo completo en cada escritura para rotar, y solo guarda un backup; con la captura de errores del motor un bucle de errores llena el log rápido (acotado por la rotación de 1 MiB).
- El overlay de pausa y COPY LOG usan el portapapeles: no probado en un Android real.
- Los errores nativos (fuera de GDScript) solo aparecen en Logcat.
- Las PRs #6 a #10 siguen abiertas y duplican contenido con #11: decidir si se cierran o se retargetean cuando se acepte la integración (no lo he hecho).
- Duplicados esperables al fusionar #3 (sección 4).
- APK sin firma release ni versionado semántico real.

## 14. Checklist de validación en dispositivo físico (nada marcado: no se ha hecho)

Instalar el APK del artefacto; no hay pruebas en dispositivo hechas.

- [ ] Instalación limpia y primer arranque.
- [ ] Movimiento con el joystick, incluida la velocidad con empuje parcial.
- [ ] Cámara (sensibilidad con el dedo, sin doble giro).
- [ ] Disparo, recarga, salto y sprint.
- [ ] Multitáctil: mover, mirar y disparar a la vez.
- [ ] Pausa y reanudación; botón atrás y gesto atrás.
- [ ] Pérdida de foco, barra de notificaciones, pantalla dividida y bloqueo de pantalla; regreso desde segundo plano sin acciones atascadas.
- [ ] Guardado y recuperación de una partida (requiere ejercitar `SaveManager`; hoy el juego no lo llama).
- [ ] HUD correcto (salud y munición).
- [ ] Muerte del jugador y estado `Dead`: no dispara, cae y aterriza.
- [ ] COPY LOG: pausar, pulsar y pegar; comprobar el contenido.
- [ ] Rendimiento y estabilidad (FPS, calor, memoria) en una sesión de varios minutos.
- [ ] Zonas seguras, resoluciones y orientación.

## 15. Recomendaciones para P2

- `LogService`: nivel mínimo, rotación sin leer el archivo, varios backups, límite de frecuencia de eventos del motor.
- Capas de colisión, recarga con tiempo, cadencia acumulada, y pasar la lógica de locomoción a los estados; FSM de armas e IA.
- Eliminar `get_parent() as Camera3D` del arma y unificar `GRAVITY` (ajuste del proyecto).
- Definir el flujo de ramas real (`develop`/`main` aún sin el juego), firma release y versionado semántico.
- Zonas seguras y escalado de los controles táctiles, medidos en dispositivo.
- Decidir qué hacer con las PRs #6 a #10 y #3/#4 una vez aceptada la integración.
