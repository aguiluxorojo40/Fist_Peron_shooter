# Especificación de medición FPS Android — v4.1 (plan aprobado con condiciones)

Estado: **documento; no hay código implementado.** Base: v3 + aprobaciones del 2026-12-08 (A1–A11, Q1–Q5). Numeración canónica: ver `T0_REPORT.md` §3. Origen de trabajo: `claude/fps-visual-fixes` @ `b66760db99adc088d6622f9934d9302fb9355c1a` (verificado en T0).
Oráculo de pruebas: `reference_model/` (Python 3.13.18, 942 comprobaciones, 0 fallos, salida reproducible byte a byte).

## 0. Alcance y límites duros

- **C7 (cadencia de disparo) queda EXCLUIDO.** No se modifica `scripts/weapons/**`, cooldown, pausa de arma ni tests de gameplay. `reference_model/model/c7.py` se conserva solo como referencia documental; no se porta a GDScript.
- No se fusiona ninguna PR, no hay force-push, no se tocan ramas protegidas, workflows, el APK de referencia ni la rama oficial. Ninguna PR existente se cierra.
- Todo el desarrollo ocurre en una rama de trabajo aislada y revisable (ver PLAN §3).
- Guardia de alcance (prueba S-01, automatizable): `git diff --name-only <base>..HEAD` no puede incluir `scripts/weapons/`, `.github/`, ni los ficheros de tests de gameplay existentes.

## 1. Niveles de evidencia (etiqueta obligatoria en cada métrica, umbral y campo)

| Etiqueta | Significado | Ejemplos |
|---|---|---|
| **[M]** verificado matemáticamente / por el modelo | Lógica de gates, política A, selección de intervalos, ventanas exactas | G1 exacto, G3/G4/G5, G6, política A |
| **[P]** provisional / hipótesis pendiente de calibración | Umbral o criterio aprobado como provisional | G2 ≤ 34 330 (A1), G7a/b/c (A3), G8 (A4), S1 (A5), umbrales de coste de C3 |
| **[F]** medición física | Solo existe tras medir en el dispositivo | coste real de instrumentación, refresco efectivo, orden del capturador |
| **NOT_MEASURED** | No obtenible con el motor/plataforma actual | GPU, presentación real, SurfaceFlinger (si no hay ADB), temperatura, batería |

Cada entrada de `criteria_v4.json` lleva `origin` (`owner-nominal` | `proposal`) y `calibrated` (`true|false`). El informe imprime la etiqueta junto a cada valor.

## 2. Registro de decisiones incorporadas

| ID | Decisión (aprobada 2026-12-08) |
|---|---|
| A1 | G2: `P95 ≤ 34 330 µs`, umbral **provisional** [P] |
| A2 | REVIEW nunca equivale a APROBADO |
| A3 | G7a/b/c instrumentados y registrados como métricas provisionales [P]; **no bloquean** la certificación oficial hasta su calibración física |
| A4 | G8 informativo [P] |
| A5 | S1 (soak) como hipótesis provisional [P] |
| A6 | STEADY de 120 s y de 600 s |
| A7 | Política de fronteras A (SPEC §5) |
| A8 | Rama oficial `X` y rama piloto `P`, separadas |
| A9 | Entrada de campaña automática |
| A10 | Sondas adicionales exclusivamente en el piloto |
| A11 | Diseño C3 con controlador externo y secuencias Williams |
| Q1 | Hasta calibrar G2 el máximo resultado es `APPROVED_PROVISIONAL`; `CERTIFIED` exige umbrales decisorios calibrados y aprobados |
| Q2 | G6 racha ≤3 PASS / 4–5 REVIEW / ≥6 FAIL, **provisional**; no se hace definitivo antes de calibrar |
| Q3 | `workflow_dispatch` NO autorizado; en T12 se presenta solicitud específica (workflow, parámetros, rama, commit, artefactos, consecuencias) |
| Q4 | `PerfMonitor` se mantiene; se declara presencia y configuración; no se le atribuye coste sin medición que lo aísle |
| Q5 | Base `claude/fps-visual-fixes`; SHA verificado; rama piloto `ccr-a95b7182-84gvwx-pilot`; la rama oficial no se modifica |
| — | C7 excluido; sin cambios de workflow ni APK |

## 3. Semántica de certificación (condición 3)

Conjuntos de métricas:
- **Conjunto decisorio (D):** validez de sesión + G1, G2, G3, G4, G5, G6.
- **Conjunto informativo (I):** G7a, G7b, G7c, G8, S1, `g1_within_clock_resolution`, `boundary.*`, costes de C3, métricas de dispositivo.

Reglas:
1. Las métricas de I **no entran en ningún veredicto**. Se registran con su etiqueta [P]/[F].
2. Una sesión aporta al veredicto solo si su validez es VALID. REVIEW o INVALID nunca suman aprobación.
3. Veredicto de perfil: **APROBADO** requiere 3 sesiones VALID con D todo en PASS.
4. Estado de certificación del perfil:
   - `REJECTED`: alguna sesión VALID con un gate de D en FAIL.
   - `NOT_APPROVED_REVIEW`: ningún FAIL pero hay REVIEW o sesiones no VALID.
   - `APPROVED_PROVISIONAL`: perfil aprobado según la regla 3 pero algún umbral de D tiene `calibrated=false`.
   - `CERTIFIED`: perfil aprobado **y** todos los umbrales de D tienen `calibrated=true` y la campaña está completa.
5. Con A1 (G2 provisional) y Q2 (G6 provisional) el máximo alcanzable hoy es `APPROVED_PROVISIONAL` (confirmado, Q1).
8. La certificación se liga exactamente a: commit de 40 caracteres, SHA-256 del APK, configuración de medición (`plan_sha256`, `criteria_sha256`), versión del esquema y resultados de las sesiones físicas. No se hereda entre commits ni APK distintos.
6. Cada certificación se refiere a la pareja exacta (commit de 40 caracteres, SHA-256 del APK). Un commit nuevo no hereda nada.
7. Una sesión piloto (`role=PILOT`) o de humo (`role=SMOKE`) nunca cuenta para una certificación oficial.

## 4. Gates (definiciones [M]; detalle exacto en v3 y en `reference_model/model/gates.py`)

Todo entero en µs; percentil por rango más cercano `rank=(p·n+99)//100`.

| Gate | Condición | Estados | Conjunto | Umbral |
|---|---|---|---|---|
| G1 | `n·10⁶ ≥ 30·T` | PASS/FAIL | D | owner-nominal, calibrado |
| G2 | `P95 ≤ 34 330` | PASS/FAIL | D | **provisional [P]** (A1) |
| G3 | `P99 ≤ 41 700` PASS; `≤ 50 000` REVIEW; si no FAIL | PASS/REVIEW/FAIL | D | owner-nominal |
| G4 | `#{dt>50 000}·1000 ≤ 5·n` | PASS/FAIL | D | owner-nominal |
| G5 | `#{dt>100 000} = 0` | PASS/FAIL | D | owner-nominal |
| G6 | racha de `dt>34 330`: ≤3 PASS, 4–5 REVIEW, ≥6 FAIL | PASS/REVIEW/FAIL | D | racha 3/5: **provisional [P], `calibrated=false`** (Q2 aprobada) |
| G7a | `min φ(1 s deslizante) ≥ 24` | PASS/FAIL/NOT_MEASURED | I [P] | |
| G7b | ventanas fijas 1 s: `ok·100 ≥ 95·W`, `ok=#{φ≥28}` | idem | I [P] | |
| G7c | `min φ(5 s deslizante) ≥ 140` | idem | I [P] | |
| G8 | `100·E ≤ 3·T` | PASS/FAIL | I [P] | |

Sin tolerancias ocultas ni redondeos previos a la comparación. En dispositivo, G1–G6 se calculan con enteros de 64 bits; G7 con `float64` y se etiqueta `provisional_device`. La autoridad es el validador sin conexión (fracciones exactas).

## 5. Política de fronteras A [M]

`S0`, `E = S0 + D` enteros µs (reloj monotónico). `fs` = última marca ≤ `S0`; `le` = primera marca ≥ `E`. `S` = todos los intervalos entre `marks[fs]` y `marks[le]`; `n=|S|`; `T=marks[le]−marks[fs] ≥ D`.

- Evento invalidante (PAUSE, RESUME, FOCUS_LOST, FOCUS_GAINED, PROFILE_CHANGE, APP_BACKGROUND) con `marks[fs] < t ≤ marks[le]` → INVALID. En `[marks[fs]−2 s, marks[fs]]` → REVIEW.
- Falta `fs` o `le` → `INVALID_DURATION`. Marcas no crecientes → `INVALID_NONPOS`. `T < D` → `INVALID_INCONSISTENT`.
- Intervalo ≥ 5 s sin evento → REVIEW (`SUSPECT_LONG`).
- El calendario de campaña no programa eventos en ±2 s de `S0` y `E`. Se publica `entry_dt`, `exit_dt`, `entry_overhang`, `exit_overhang`.
- Demostrado: ningún hitch que solape STEADY puede desaparecer (casos B0–B6, propiedad P4).

## 6. Arquitectura temporal y limitaciones explícitas (condición 7)

| Nivel | Señal | ¿Medido? |
|---|---|---|
| 1 | Intervalo entre ejecuciones de `_process` del capturador (reloj `Time.get_ticks_usec()`) | Sí. Serie primaria. **No es presentación** |
| 2 | `RenderingServer.frame_post_draw` | Solo piloto. Ocurre en CPU **antes** del swap real en Android+GLES. No es presentación |
| 3 | Presentación real en pantalla | **NOT_MEASURED** en la app. Requiere instrumentación externa |

Limitaciones que el informe debe imprimir en cada sesión:
- **GPU:** `viewport_get_measured_render_time_gpu` existe, pero en el backend GLES de Android el motor no emite consultas de marca de tiempo; el valor esperado es 0. Se registra `gpu_time = NOT_MEASURED` con `reason = "backend_gles_android_no_timestamp_queries"`. La sonda del piloto verifica esa hipótesis [F].
- **Presentación real:** ninguna API de Godot da marcas de presentación. `NOT_MEASURED`.
- **SurfaceFlinger:** solo con ADB y capa accesible. Si no está disponible: `NOT_MEASURED`. Si lo está, se registra como serie externa, fuera de los veredictos. Disponibilidad y nombre de capa: [F].
- **Temperatura/batería:** sin API en `OS`. `NOT_MEASURED` salvo registro externo del operador.
- `delta` de `_process` se guarda solo como diagnóstico: el motor lo suaviza y puede recortarlo; no es fuente de veredicto.
- Un periodo de `_process` no equivale al tiempo de presentación; el informe no usa la palabra «frametime de presentación».

## 7. C3: FULL / MINIMAL / OFF (condición 6)

Controlador externo (`MeasurementController`) registra `t` y `Engine.get_process_frames()` en cada frontera de segmento y activa o desactiva el capturador con `set_process`. En OFF el capturador no ejecuta código durante la ventana (prueba I-OFF: contador de llamadas = 0).

**Matriz de disponibilidad por modo (la comparación solo usa celdas «sí»):**

| Métrica | FULL | MINIMAL | OFF |
|---|---|---|---|
| Frames y ΔT del segmento (del controlador) | sí | sí | sí |
| Periodo medio ΔT/Δframes | sí | sí | sí |
| Distribución por frame, P95/P99 exactos, rachas | sí | **no** (bins) | **NOT_MEASURED** |
| Percentiles aproximados (bins) | — | sí | **NOT_MEASURED** |
| Ventanas G7, G8, serie `delta` | sí | **NOT_MEASURED** | **NOT_MEASURED** |
| Tiempo propio del hook | sí | sí | **NOT_MEASURED** (no hay hook) |

Comparaciones permitidas: periodo medio en los tres modos; P95/P99 solo FULL vs MINIMAL (con la resolución de los bins declarada); hook solo FULL vs MINIMAL. El validador **rechaza** cualquier celda de OFF distinta de las tres primeras filas.

Diseño estadístico: Williams de 6 secuencias (ABC, BCA, CAB, ACB, CBA, BAC); sesión = reinicio + 10 s de estabilización + 3 segmentos (5 s excluidos + 60 s analizados); bloque = 6 sesiones; mínimo 1, máximo 3 bloques; regla de parada por semiancho del IC 95 % (≤ 0,10 ms en periodo medio FULL−OFF; ≤ 0,25 ms en P95 FULL−MINIMAL); si no se cumple en 3 bloques, `NON_CONCLUSIVE`. Umbrales de coste: [P] hasta medir.

## 8. Trazabilidad e integridad (campos obligatorios; tier entre corchetes)

`session.json` (JSON canónico, claves ordenadas, sin marcas de tiempo dentro de las partes hasheadas):
- Build: `commit_sha` (40) [M], `version_name`, `engine_version`, `role` (OFFICIAL/SMOKE/PILOT), `build_flags.pilot_tools` (calculado por existencia del autoload, no editable).
- Dispositivo: modelo, versión Android (`OS.get_version()`; valor en Android [F]), adaptador, resolución, refresco (`screen_get_refresh_rate`, −1 si falla) [F], vsync, `max_fps`, perfil de calidad, `scaling_3d_scale`, atlas de sombras.
- Sesión: `session_id` (16 bytes aleatorios), `plan_sha256`, `criteria_sha256`, `validator_min_version`, ronda, perfil.
- Medición: marcas por frame, regímenes, eventos, modo (FULL/MINIMAL/OFF), `legacy_perf_monitor_active` (el `PerfMonitor` existente sigue activo y se declara).
- Limitaciones: GPU, presentación, SurfaceFlinger, temperatura, batería (`NOT_MEASURED` + motivo).
- `manifest.json`: SHA-256 de cada fichero del ZIP y del propio `session.json`. ZIP independiente del ZIP de auditoría visual.
- Fuera de la app (libro de campaña): run ID, `versionCode`, SHA-256 del APK, SHA-256 del APK instalado (`adb pull` si hay ADB).

Validador sin conexión: `VALID`, `INVALID`, `REVIEW`, `LEGACY` (formato previo a este esquema; no emite veredicto). Un ZIP manipulado (hash que no coincide) es INVALID.

## 9. Clarificación de la transición de la fila 10 de C7 (solo documental)

Referencia: `reference_model/results/c7_table.md`, filas 10.1–10.3. `rpm=600`, `I=100 000 µs`.

1. Estado previo (tras el primer disparo en `t=0`): `anchor=0, k=1, next=100 000`.
2. **Pausa en `t=130 000`.** El instante ideal (100 000) ya pasó. `remaining = max(next − now, 0) = 0`. No se guarda ningún «crédito» de retraso: el retraso de 30 000 µs previo a la pausa se descarta. Estado: pausado, `anchor=0, k=1`.
3. **Reanudación en `t=500 000`.** `anchor' = now + remaining − ceil(k·I) = 500 000 + 0 − 100 000 = 400 000`; `next = 400 000 + 100 000 = 500 000`. El arma queda lista **exactamente en el instante de reanudación**.
4. **Primer disparo.** Ocurre en la primera actualización con el disparo pulsado en `t ≥ 500 000`. Si esa actualización es en 500 000: `late = 0`, `FIRE_KEEP`, estado nuevo `anchor=400 000, k=2, next=600 000`. Si es en `500 000 + δ` con `δ < I`: `late = δ`, se dispara, `k=2`, `next=600 000`. Si `δ ≥ I`: se dispara y se re-ancla (`anchor=now, k=1`).
5. La pausa nunca consume ni genera cooldown. Un tiempo de pausa arbitrariamente largo no altera `remaining`.
6. Si el disparo no está pulsado al reanudar, no se dispara y el estado permanece `anchor=400 000, k=1, next=500 000`.

Esto es especificación de referencia. **No se implementa C7.**

## 10. Interacción con el código existente

- `PerfMonitor`/`PerfStats` (float32, umbral 33,3 ms) y `visual_audit.gd` **no se modifican**. Son legado. El sistema nuevo vive en `scripts/measurement/` y no los importa.
- El `PerfMonitor` sigue consumiendo CPU por frame: se declara en `session.json` y entra como constante en el piloto de coste. Decisión Q4: se mantiene y se declara; no se le atribuye un coste propio sin una medición que lo aísle.

## 11. Preguntas abiertas

Q6–Q8 en `T0_REPORT.md` §6 (nombre de la rama oficial, integración con el runner de CI, numeración canónica).
