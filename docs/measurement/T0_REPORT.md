# Informe T0 — inspección de solo lectura y reconciliación de requisitos

Fecha: 2026-12-08. Alcance: lectura. No se ha creado ninguna rama, commit ni fichero en el repositorio; no se ha ejecutado ningún workflow; no se ha tocado ninguna PR ni APK.
La inspección se hizo sobre un **clon desechable fuera del repo** (`/tmp/claude-0/s/187280894404/scratchpad/t0_clone`) y sobre consultas de lectura a GitHub.

## 1. Estado remoto y SHA de origen (condición Q5)

| Comprobación | Resultado |
|---|---|
| HEAD remoto de `claude/fps-visual-fixes` (`git ls-remote`) | **`b66760db99adc088d6622f9934d9302fb9355c1a`** |
| Cabeza de la PR #12 (API de GitHub) | `b66760db99adc088d6622f9934d9302fb9355c1a`, abierta, no fusionada, base `integration/p0-p1-stabilization` |
| ¿Es el estado auditado? | **Sí.** Coincide exacto con el SHA de las auditorías anteriores |
| Clon local de trabajo | Sigue en `df3d65f`, ancestro de `b66760d` a 7 commits. No se ha tocado; la rama nueva se creará desde el SHA remoto, no desde el local |
| Línea base ejecutable (clon desechable, Godot 4.7.2, `tools/ci/run_tests.sh`) | **314 aserciones, 0 fallos** (suelo de CI: 307) |
| Binario Godot en el contenedor | Disponible: `scratchpad/godot/Godot_v4.7.2-stable_linux.x86_64`, versión `4.7.2.stable.official.ed1daf0bf` |

### Hallazgo que afecta al nombre de la rama de trabajo

La rama `ccr-a95b7182-84gvwx` **ya existe en el remoto** y es la cabeza de la **PR #5** (abierta, base `ci/android-apk-cache`, "fix(audit): P0 - real test runner…"), en `58e8671`. Está 61 commits por detrás de `b66760d` y es su ancestro.
Empujar a esa rama modificaría la PR #5, y no lo has autorizado. **No puede usarse como rama oficial `X`.**

Propuesta (requiere tu aprobación, Q6):

| Rama | Origen | Contenido | Estado |
|---|---|---|---|
| `claude/fps-visual-fixes` | — | Referencia de trabajo. **No se modifica** | existe |
| `ccr-a95b7182-84gvwx-measure` (= `X`, oficial candidata) | `b66760db99adc088d6622f9934d9302fb9355c1a` | Núcleo de medición + validador + tests. Sin herramientas piloto | por crear |
| `ccr-a95b7182-84gvwx-pilot` (= `P`) | punta de `X` | `X` + 1 commit con solo `scripts/measurement_pilot/**` y su autoload | por crear (nombre aprobado por ti) |
| `ccr-a95b7182-84gvwx` | — | PR #5. **Intacta** | existe |

Relación: `P = X + 1 commit`; `git diff --name-only X P` solo puede listar rutas piloto y `project.godot`; `git rev-parse X:scripts/measurement == P:scripts/measurement`. Ninguna de las dos tiene PR.

## 2. Hallazgos de T0 (etiquetados)

| # | Hallazgo | Etiqueta | Consecuencia |
|---|---|---|---|
| 1 | Acciones de entrada: `move_forward/back/left/right`, `jump`, `sprint`, `fire`, `reload`. El arma lee `Input.is_action_pressed("fire")` y el jugador `Input.get_vector(...)` | [H] `project.godot`, `hitscan_weapon.gd:50-52`, `player_controller.gd:73,91,98` | La entrada automática (R23) puede hacerse con `Input.action_press/release` sin tocar gameplay |
| 2 | Escena de campaña candidata: `scenes/levels/test_arena.tscn` (hay `training_dummy`). Escena principal `scenes/boot/main.tscn` | [H] | La campaña usa la arena existente. Determinismo del comportamiento enemigo: [Pendiente] (comprobar semilla/IA en T2) |
| 3 | `PerfMonitor` es autoload, `process_mode ALWAYS`, `_process(delta)` con warm-up 5 s, ventana de 18 000, 6 fases y resumen cada 30 s | [H] `perf_monitor.gd:1-45` | Se mantiene y se declara (Q4). **No se le atribuye coste sin medición que lo aísle** |
| 4 | `project.godot`: sin `vsync`, `max_fps`, `physics_ticks` ni `delta_smoothing`. `config/build_commit="unknown"` (se sella solo en CI) | [H] | Las compilaciones locales registran `unknown`; el sistema nunca lo convierte en cifra |
| 5 | `export_presets.cfg`: `export_filter="all_resources"`, `exclude_filter="tests/*, docs/*"`, solo arm64-v8a, sin permiso de internet | [H] | `tests/` y `docs/` no van al APK. Que un JSON en `res://config/` se empaquete: [Hip], comprobar en A-tests |
| 6 | `ZIPPacker` ya se usa en `audit_report.gd:164` | [H] | Cierra el pendiente anterior: la clase existe y está en uso |
| 7 | Eventos de ciclo de vida: `NOTIFICATION_APPLICATION_PAUSED / FOCUS_OUT / RESUMED` en `app_lifecycle.gd:59-67`; `EventBus.gameplay_pause_changed` | [H] | Fuentes para `event_log.gd` sin modificar `AppLifecycle` |
| 8 | CI: `ci.yml` ejecuta `tools/ci/run_tests.sh` sobre `tests/test_runner.tscn` en `main`, `develop`, `claude/fps-visual-fixes` y PRs. `android-apk.yml` compila en `main`, `develop`, `ci/android-apk-cache`, `integration/**`, `claude/fps-visual-fixes`, tags y `workflow_dispatch` | [H] | **Ninguna rama `ccr-*` dispara CI de forma automática** (salvo PRs). Los tests de medición no se ejecutarían en CI salvo que se integren en el runner existente (Q7) |
| 9 | Directorios existentes: `tools/ci`, `tools/assets`, `docs/{adr,architecture,handoff}`. No existen `config/`, `tools/measurement`, `scripts/measurement` | [H] | La arquitectura propuesta no colisiona |
| 10 | Los scripts llevan fichero `.uid` (`*.gd.uid`) versionado | [H] | Cada `.gd` nuevo se acompaña de su `.uid`, como el resto del repo |
| 11 | Existe un `.gitignore` con `.godot/`, `build/`, `export/`, keystores | [H] | Sin conflicto |

## 3. Reconciliación de numeración

Hay tres numeraciones en juego. **Propuesta: numeración canónica = la del encargo original (C1–C6) + componente `CP` para campaña y APK piloto + C7 excluido.** La agrupación de mi v4 (C5 = manifiesto + validador; C6 = campaña) se retira porque fusionaba dos requisitos que tú habías separado.

| Encargo original (C1–C7) | Tu lista reciente | Mi v4 | **Canónica v4.1** |
|---|---|---|---|
| C1 Reloj monotónico | Captura y precisión temporal | C1 | **C1** Captura y precisión temporal |
| C2 Estadísticas (+ G1–G8) | Estadística y gates | C2 | **C2** Estadística y gates |
| C3 Instrumentación y coste | *(no figura en la lista)* | C3 | **C3** Instrumentación y coste (**se conserva**) |
| C4 Metadatos | Snapshot y metadatos | C4 | **C4** Snapshot y metadatos |
| C5 Manifiesto SHA-256 | Manifiesto SHA-256 | C5 (parte) | **C5** Manifiesto SHA-256 |
| C6 Validador offline | Validador independiente | C5 (parte) | **C6** Validador independiente |
| C7 Fire rate | *(excluido)* | excluido | **C7** excluido (pendiente de autorización independiente) |
| §7 Piloto y campaña · §8 Trazabilidad del APK | Campaña de medición y APK piloto | C6 | **CP** Campaña y APK piloto |

Observación importante: tu lista de seis puntos **omite C3** (coste de la instrumentación, modos FULL/MINIMAL/OFF). Lo mantengo como requisito propio para que no desaparezca; si preferías integrarlo en C1, basta con re-etiquetar.

### Desviaciones intencionadas de los gates respecto al encargo original

| Gate | Original | Aprobado v3/v4 | Motivo |
|---|---|---|---|
| G1 | media ≥ 30 FPS | `n·10⁶ ≥ 30·T`, exacto | D1 |
| G2 | P95 ≤ 34,33 ms | `≤ 34 330 µs`, **provisional** | A1/Q1 |
| G3 | P99 ≤ 41,7 ms; 41,7–50 REVIEW | igual, en µs enteros | D2 |
| G4 | > 50 ms ≤ 0,5 % | `c50·1000 ≤ 5·n` | D2 |
| G5 | 0 frames > 100 ms (estable) | igual; fase fría se informa aparte | D2 |
| G6 | racha ≤ 3 | ≤3 PASS / 4–5 REVIEW / ≥6 FAIL, **provisional** | Q2 |
| G7 | 1 s ≥ 24; 95 % ≥ 28; 5 s ≥ 28 | G7a/b/c, **informativos provisionales** | A3 |
| G8 | pérdida ≤ 3 % | **informativo provisional** | A4 |

## 4. Matriz de trazabilidad v4.1 (ningún requisito desaparece)

Tier: [M] verificado por el modelo/matemáticas · [P] provisional · [F] requiere medición física.
Origen: ítem del encargo original (C1–C6, §7–§8, G).

| Req | Componente | Requisito | Origen | Tier | Pruebas |
|---|---|---|---|---|---|
| R01 | C1 | Marcas con `Time.get_ticks_usec()` tras reloj inyectable; primera muestra y siguientes definidas | C1 | M | U-CLK |
| R02 | C1 | Buffers preasignados sin asignación por frame | C1/C3 | M/F | U-BUF, A-COST |
| R03 | C1 | Capturador con `process_priority` mínima; orden verificado con canarios | C1 | F | A-CANARY |
| R04 | C1 | Regímenes WARMUP / COLD / STEADY con `S0`, `E` enteros | C1 | M | U-REG |
| R05 | C1 | Registro de eventos (pausa, foco, perfil, segundo plano) | C1 | M | U-EV |
| R31 | C1 | `delta` conservado como serie de diagnóstico, nunca mezclada ni promediada con el reloj; comparación de ambas series informada | C1 | M | U-DELTA, A-STALL |
| R32 | C1/C2 | Detección de intervalos inválidos, negativos o anormalmente grandes; exclusión de inicialización; los hitches de fase fría se informan aparte y no contaminan G5 | C1, G5 | M | G-V1..V13, G-COLD, U-REG |
| R41 | C1/C2 | Ventanas medidas por tiempo real, no por número de frames (se retira la ventana de 18 000) | C1, C2 | M | G-N2, U-WIN |
| R06 | C2 | G1–G6 con enteros, igualdades exactas, sin tolerancias | C2/G | M | G-N*, G-E1..E6, P-D1, P-RANK |
| R07 | C2 | Política de fronteras A y validez de sesión | C2/G | M | G-B0..B6, G-V*, P-BND |
| R08 | C2 | G7a/b/c en `float64`, provisionales, fuera del veredicto | C2/G7 | P | G-E7..E9, U-TIER |
| R09 | C2 | G8 y S1 (tendencia de soak) informativos | C2/G8 | P | G-E10, G-M2, U-TIER |
| R30 | C2 | Media, P50/P95/P99, máximo, conteos > 34,33/50/100 ms, racha, tiempo sobre presupuesto, histograma; operaciones con ordenación frente a incrementales | C2 | M | G-ALL, U-HIST |
| R22 | C2/C6 | Conformidad GDScript ↔ oráculo Python con los mismos vectores | C2 | M | G-ALL |
| R11 | C3 | Controlador externo; en OFF el capturador no ejecuta código | C3 | M | I-OFF |
| R12 | C3 | Williams de 6 secuencias, equilibrio y semilla | C3 | M | P-WIL |
| R13 | C3 | Matriz de disponibilidad por modo; OFF solo con las 3 métricas permitidas | C3 | M | U-AVAIL, V-AVAIL |
| R14 | C3 | Análisis de coste: diferencias apareadas, IC 95 %, regla de parada | C3 | M/F | G-STAT, A-PILOT |
| R33 | C3 | Se mide el coste de la estadística y de la serialización/empaquetado; el trabajo pesado se pospone al fin de la captura y no bloquea el hilo principal en STEADY | C3 | M/F | I-DEFER, A-COST |
| R15 | C4 | Identidad de build (SHA 40, versión, rol, `pilot_tools`) | C4 | M | U-META |
| R16 | C4 | Dispositivo: modelo, Android, adaptador, resolución, refresco, vsync, `max_fps`, perfil, escala 3D, atlas | C4 | F | U-META, A-DEV |
| R36 | C4 | Catálogo de campos con API, tipo, unidad, fiabilidad en Android y valor cuando no está disponible; se distingue frecuencia física, configurada y FPS obtenidos; `unknown` nunca es una cifra | C4 | M | U-META, U-UNK |
| R17 | C4 | `session_id` aleatorio, ronda, `plan_sha256`, `criteria_sha256`, versión de esquema | C4 | M | U-HASH |
| R18 | C4 | Limitaciones explícitas: GPU, presentación, SurfaceFlinger, temperatura, batería | C4 | M | U-LIM |
| R37 | C4/CP | Cadena de trazabilidad del APK: commit, run de CI, `versionCode`, `versionName`, SHA del APK, SHA del instalado, `commit_sha` de cada ZIP (el `run_id` vive en el libro de campaña) | §8 | M/F | V-CHAIN, A-CHAIN |
| R19 | C5 | `session.json` canónico y determinista | C5 | M | U-CANON, I-DET |
| R20 | C5 | ZIP de medición independiente del de auditoría visual | C5 | M | I-SEP |
| R38 | C5 | Manifiesto: rutas relativas, tamaño y SHA-256 por fichero, se excluye a sí mismo, detecta ausentes/alterados/añadidos, rechaza rutas absolutas y `..`, representación estable; comportamiento ante fichero ilegible definido | C5 | M | U-MAN, V-TAMPER |
| R21 | C6 | Estados VALID / INVALID / REVIEW / LEGACY; ZIP sin manifiesto = LEGACY | C6 | M | V-LEGACY |
| R39 | C6 | Comprobaciones: integridad del ZIP, manifiesto, commit, hash del APK, perfil, ronda, duración, refresco, secuencia de sesiones, fases, campos obligatorios, compatibilidad con ZIP antiguos; salida estructurada y tabla resumen | C6 | M | V-ALL |
| R23 | CP | Entrada automática vía `Input`, semilla fija, sin tocar gameplay | §7 | F | I-DRV, A-CAMP, S-01 |
| R34 | CP | Tres rondas (LOW→MEDIUM→HIGH; MEDIUM→HIGH→LOW; HIGH→LOW→MEDIUM) y sesión de control final repitiendo el perfil inicial | §7 | M | U-PLAN, V-SEQ |
| R35 | CP | Condiciones de invalidación y de resultado no concluyente; soak de 600 s reales; deriva por S1; temperatura `NOT_MEASURED`; enfriamiento, brillo y batería registrados por el operador | §7 | M/F | U-INV, V-NONCONC |
| R24 | CP | Oficial y piloto comparten el mismo núcleo (OID de árbol) | §7 | M | S-02 |
| R25 | CP | El build oficial no contiene herramientas piloto | §7 | M | S-03 |
| R26 | CP | Sondas piloto: GPU, ruta del ejecutable, canarios, stalls | §7 | F | A-PROBE |
| R40 | CP | Los resultados del piloto no pueden aprobar la campaña oficial (roles) | §7 | M | U-CERT, V-ROLE |
| R43 | CP | La certificación se liga a commit + SHA-256 del APK + configuración de medición + versión de esquema + resultados de las sesiones; no se hereda | cond. 6 | M | U-CERT, V-BIND |
| R27 | transversal | Compatibilidad hacia delante, sin API privada; versión del motor registrada | objetivo | M | U-API |
| R28 | transversal | Alcance: sin cambios en armas, workflows, APK ni tests de gameplay | restricciones | M | S-01 |
| R29 | transversal | Conservación del modelo, vectores y hashes | cond. 5 | M | S-04 |
| R42 | C7 | Fire rate: **excluido**; solo referencia documental y modelo | C7 | — | S-01 |

Tras la reconciliación hay **43 requisitos**; los R30–R43 son los que mi v4 no tenía como filas propias y quedaban implícitos.

## 5. Ajustes al plan (resumen)

- Decisiones cerradas: Q1 (máximo `APPROVED_PROVISIONAL`), Q2 (G6 provisional, `calibrated=false`), Q3 (sin `workflow_dispatch` en esta fase; en T12 presentaré solicitud con workflow, parámetros, rama, commit, artefactos y consecuencias), Q4 (`PerfMonitor` se mantiene y se declara), Q5 (condicionado; ver §1).
- Estructura de ficheros: sin cambios, salvo que `tools/measurement/validator/` contiene dos módulos separados (manifiesto y validador) para reflejar C5/C6.
- La numeración de pruebas se mantiene; `U-META`/`U-UNK` cubren R36.

## 6. Decisiones nuevas que necesito

| Q | Pregunta | Recomendación |
|---|---|---|
| Q6 | La rama `ccr-a95b7182-84gvwx` es la cabeza de la PR #5. ¿Apruebas `ccr-a95b7182-84gvwx-measure` como `X` (desde `b66760d…`) y `ccr-a95b7182-84gvwx-pilot` como `P`, y permiso para empujar a ambas? | Sí |
| Q7 | Los tests de medición no correrían en CI si usan un runner propio (CI solo ejecuta `tests/test_runner.tscn`). ¿Autorizas añadir **una línea** en `tests/run_tests.gd` que invoque la suite de medición y subir el suelo en `tools/ci/min_assertions.txt` en un commit aparte? Sin tocar workflows ni tests de gameplay | Sí, en commit separado y revisable |
| Q8 | ¿Aceptas la numeración canónica de §3 (C1–C6 originales + CP, C3 conservado) y la retirada de mi agrupación v4? | Sí |

## 7. Qué NO se ha hecho

Nada en el repositorio, PRs, workflows, ramas, APK ni gameplay. T0 no cambió ningún fichero versionado.

## 8. Solicitud

Pido autorización para **iniciar la implementación**, empezando por: crear `X` desde `b66760d…`, T1 (golden y modelo en el repo) y T6a (congelar esquema), tras tus respuestas a Q6–Q8. Hasta entonces no hago nada más.
