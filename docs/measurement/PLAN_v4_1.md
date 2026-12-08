# Plan de implementación — v4.1 (aprobado con condiciones; sin código)

> **Sustituye la numeración y la matriz de esta v4 por las de `T0_REPORT.md` §3–§4 (numeración canónica C1–C6 + CP, 43 requisitos).** Las secciones 2, 4, 5 y 6 siguen vigentes con los ajustes de `T0_REPORT.md` §5.

> Numeración C1–C6: la he reconstruido así (si la tuya difiere, se re-etiqueta sin cambiar el contenido):
> **C1** captura y regímenes · **C2** estadística y gates · **C3** modos FULL/MINIMAL/OFF y controlador · **C4** metadatos y trazabilidad · **C5** exportación, manifiesto y validador sin conexión · **C6** campaña automática y separación oficial/piloto. **C7 excluido.**

## 1. Matriz de trazabilidad

Pruebas: **U** unitaria · **P** propiedad · **G** golden (vectores del modelo Python) · **I** integración headless · **A** Android · **S** guardia de alcance.

| Req | Requisito | C | Tier | Pruebas |
|---|---|---|---|---|
| R01 | Marcas con `Time.get_ticks_usec()` detrás de un reloj inyectable | C1 | M | U-CLK, G-N* |
| R02 | Buffers preasignados (`PackedInt64Array`), sin asignación por frame | C1 | M/F | U-BUF, A-COST |
| R03 | Capturador con `process_priority` mínima; orden verificado con nodos canario | C1 | F | A-CANARY (piloto) |
| R04 | Regímenes WARMUP / COLD / STEADY con `S0`, `E` enteros | C1 | M | U-REG, G-B* |
| R05 | Registro de eventos (pausa, foco, perfil, segundo plano) con marca de tiempo | C1 | M | U-EV, G-V3..V7 |
| R06 | G1–G6 con enteros, igualdades exactas, sin tolerancias | C2 | M | G-N*, G-E1..E6, P-D1, P-RANK |
| R07 | Política de fronteras A y estados de validez | C2 | M | G-B0..B6, G-V1..V13, P-BND |
| R08 | G7a/b/c en `float64`, etiquetados provisionales, fuera del veredicto | C2 | P | G-E7..E9 (tolerancia 1e-9), U-TIER |
| R09 | G8 y S1 informativos, fuera del veredicto | C2 | P | G-E10, G-M2, U-TIER |
| R10 | Un resultado informativo nunca entra en la certificación | C2/C5 | M | U-CERT (matriz de combinaciones) |
| R11 | Controlador externo; en OFF el capturador no ejecuta código | C3 | M | I-OFF (contador = 0) |
| R12 | Planificador Williams: equilibrio de posiciones y pares, aleatorización con semilla | C3 | M | P-WIL |
| R13 | Matriz de disponibilidad por modo; celdas imposibles = NOT_MEASURED | C3 | M | U-AVAIL, V-AVAIL (validador) |
| R14 | Análisis de coste (diferencias apareadas, IC 95 %, regla de parada) | C3/C5 | M/F | G-STAT (vectores del modelo), A-PILOT |
| R15 | Identidad de build (SHA 40, versión, rol, `pilot_tools`) | C4 | M | U-META, I-E2E |
| R16 | Dispositivo: modelo, Android, adaptador, resolución, refresco, vsync, `max_fps`, perfil | C4 | F | U-META, A-DEV |
| R17 | `session_id` aleatorio, `plan_sha256`, `criteria_sha256` | C4 | M | U-HASH |
| R18 | Limitaciones explícitas: GPU, presentación, SurfaceFlinger, temperatura, batería | C4 | M | U-LIM (el informe contiene los 5 `NOT_MEASURED`) |
| R19 | `session.json` canónico y determinista | C5 | M | U-CANON, I-DET |
| R20 | Manifiesto SHA-256 y ZIP independiente del de auditoría visual | C5 | M | I-ZIP, I-SEP |
| R21 | Validador: VALID / INVALID / REVIEW / LEGACY | C5 | M | G-ALL, V-TAMPER, V-LEGACY |
| R22 | Conformidad GDScript ↔ oráculo Python | C2/C5 | M | G-ALL (mismos vectores en ambos) |
| R23 | Entrada automática de campaña vía `Input`, semilla fija, sin tocar gameplay | C6 | F | I-DRV, A-CAMP, S-01 |
| R24 | Oficial y piloto comparten el mismo núcleo (`git rev-parse X:scripts/measurement` = ídem en `P`) | C6 | M | S-02 |
| R25 | El build oficial no contiene herramientas piloto | C6 | M | S-03 (grep + ls-tree + cadenas del APK) |
| R26 | Sondas piloto: GPU (espera 0), ruta del ejecutable/hash propio, canarios, stalls inyectados | C6 | F | A-PROBE |
| R27 | Compatibilidad hacia delante: sin API privada; contrato de API comprobado al arrancar | C1–C6 | M | U-API (verifica que existan las APIs usadas), `engine_version` registrada |
| R28 | Alcance: sin cambios en armas, workflows, APK ni tests de gameplay; C7 ausente | — | M | S-01 |
| R29 | Conservación del modelo, vectores y hashes | — | M | S-04 (regenera vectores y compara hash) |

## 2. Arquitectura de ficheros y componentes Godot

```
scripts/measurement/                     # NÚCLEO COMPARTIDO (idéntico en X y P, mismo OID de árbol)
  core/        clock.gd  mark_buffer.gd  regime.gd  event_log.gd
  stats/       gates.gd  windows.gd  session_eval.gd  s1_soak.gd        # funciones estáticas puras, sin Node
  capture/     frame_capturer.gd                                           # Node; process_priority mínima
  control/     measurement_controller.gd (autoload)  segment_plan.gd  williams.gd
  meta/        build_info.gd  device_info.gd  limitations.gd  criteria.gd
  export/      canonical_json.gd  manifest.gd  session_writer.gd  zip_exporter.gd
  campaign/    campaign_driver.gd  campaign_plan.gd                       # entrada automática vía Input
scripts/measurement_pilot/               # SOLO RAMA P (autoload propio; el núcleo no lo referencia)
  stall_injector.gd  probes.gd  order_canaries.gd  frame_post_draw_probe.gd
config/measurement/
  criteria_v4.json  campaign_plan_v4.json                               # hasheados; cada umbral con origin/calibrated
tools/measurement/
  validator/   validate.py (VALID/INVALID/REVIEW/LEGACY)  checks_*.py  conformance.py
  reference_model/   gates.py session.py c7.py (solo referencia)  cases.py  run_checks.py  results/ + SHA256SUMS
  golden/      cases.json (vectores generados por el modelo)  gen_golden.py  golden.sha256
tests/measurement/
  run_measurement_tests.gd (runner propio, no modifica tests/run_tests.gd)  test_*.gd
docs/measurement/  SPEC_v4.md  PLAN_v4.md  TRACEABILITY.md  CAMPAIGN_PROTOCOL.md
```

Reglas de arquitectura:
- `stats/` no depende de Node ni de `Engine`: se prueba headless con vectores.
- El núcleo **no** importa `PerfMonitor`, `PerfStats` ni `visual_audit.gd`; no modifica `project.godot` salvo añadir el autoload `MeasurementController` (y, en P, el autoload piloto).
- Todo acceso a tiempo pasa por `clock.gd` (inyectable en tests).
- JSON: los enteros se leen con `int()` (el parser de Godot devuelve números como `float`; todos los valores de este sistema son < 2⁵³).
- Sin `Engine.get_version_info()` ni APIs experimentales sin comprobación en `U-API`; la versión del motor se registra en cada sesión.

## 3. Ramas

| Rama | Uso | Estado |
|---|---|---|
| `ccr-a95b7182-84gvwx` | **No usar**: es la cabeza de la PR #5 (verificado en T0) | intacta |
| `ccr-a95b7182-84gvwx-measure` | `X`, desde `b66760db99adc088d6622f9934d9302fb9355c1a` | pendiente (Q6) |
| `ccr-a95b7182-84gvwx-pilot` | `P = X + 1 commit` (solo `scripts/measurement_pilot/**` y su autoload) | **Requiere permiso expreso**: mi regla de sesión solo permite empujar a la rama de trabajo |

No toco `main`, `develop`, `integration/**`, ni la rama de PR #12. El clon local está 7 commits por detrás: lo primero será un `git fetch` de solo lectura.

## 4. Dependencias y orden

```
T0 inspección de solo lectura ─┐
T1 preservar oráculo + golden ─┼─> T3 stats (gates, windows, session_eval) ─┐
T2 core (clock, buffer, regime, eventos) ─┘                               ├─> T8 controlador + capturador + modos (C3)
T4 criteria.gd + criteria/plan JSON (hash) ───────────────────────────────┤
T5 meta (build, device, limitaciones) ────────────────────────────────────┤
T6a congelar esquema session/manifest ─> T6 export (C5) ─> T7 validador ──┼─> T11 integración E2E headless
T9 campaña automática (C6) ───────────────────────────────────────────────┤
T10 herramientas piloto (rama P) ─────────────────────────────────────────┘ ─> T12 validación Android
```

Orden de ejecución: T0 → T1 → T6a (esquema, antes de escribir exportador y validador) → T2 → T4 → T3 → T5 → T8 → T6 → T7 → T9 → T10 → T11 → T12. T0 comprueba además: nombres de acciones de `Input`, escena de campaña, disponibilidad del binario de Godot en el contenedor, y qué escribe `OS.get_version()`.

Criterio de cierre de cada tarea: sus pruebas pasan, se actualiza `TRACEABILITY.md`, y se redacta el informe de traspaso (qué se hizo, qué no, pruebas, riesgos).

## 5. Estrategia de pruebas

**Unitarias (U).** GDScript headless con reloj inyectado: buffers, regímenes, eventos, canonicalización JSON, hashes, matriz de disponibilidad, etiquetas de tier, matriz de certificación `U-CERT` (todas las combinaciones de {D en PASS/REVIEW/FAIL, I en cualquier estado, calibrated true/false, rol, validez} → estado esperado).

**Golden / conformidad (G).** `gen_golden.py` ejecuta el modelo Python y escribe `cases.json` (70 casos con series exactas, y los resultados esperados que el modelo calcula) más `golden.sha256`. El runner GDScript y el validador Python leen los mismos vectores. Comparación: G1–G6, validez, n, T, P95, P99, rachas: iguales exactos. G7/G8 en dispositivo: tolerancia 1e-9 y etiqueta `provisional_device`; el validador usa fracciones exactas.

**Propiedades (P).** Ya existen en el modelo (D1, percentil, ventanas, política A, G3⇒G4). Se añaden: equilibrio Williams, determinismo del ZIP, invariantes de buffers.

**Integración headless (I).** Un reloj sintético alimenta capturador → controlador → exportador; el validador lee el ZIP resultante y debe reproducir los veredictos del oráculo. `I-OFF`: contador de llamadas del capturador = 0 en segmentos OFF. `I-DET`: misma entrada, dos ejecuciones ⇒ ficheros hasheados idénticos byte a byte. `I-SEP`: el ZIP de medición y el de auditoría visual no comparten ficheros.

**Negativas.** ZIP manipulado → INVALID; fichero de formato previo → LEGACY; `pilot_tools=true` en rol OFFICIAL → INVALID; celda de OFF distinta de las tres permitidas → rechazada; plan o criterios con hash distinto al declarado → INVALID.

**Android (A).** Solo con APK compilado desde `X` y `P` (ver Q3):
1. `A-DEV`: `device.json` completo; valores reales de versión Android, refresco, vsync.
2. `A-CANARY`: tres canarios (prioridad mínima, 0, máxima); violaciones de orden = 0.
3. `A-PROBE`: GPU = 0 (hipótesis), ruta del ejecutable y hash propio, `frame_post_draw` vs `_process`.
4. `A-COST`/`A-PILOT`: campaña C3 con Williams (1–3 bloques, regla de parada).
5. `A-STALL`: stalls inyectados de 50/100/150/300/600 ms: el intervalo medido ≈ duración inyectada; se cuantifica cuánto recorta `delta`.
6. `A-CAMP`: sesión de humo oficial; el ZIP se extrae y valida offline.
7. Cadena de hashes: APK de CI = APK instalado (con ADB).

Nada de Android se declara verificado sin estas sesiones físicas. Los umbrales [P] solo pasan a calibrados con datos reales y con tu aprobación.

**Guardia de alcance (S).** S-01: el diff no toca armas, workflows ni tests de gameplay. S-02: igualdad de OID del núcleo entre X y P. S-03: el build oficial no contiene `measurement_pilot`. S-04: los vectores regenerados coinciden con `golden.sha256`.

## 6. Conservación del modelo (condición 5)

1. **Hoy (sin tocar el repo):** paquete `measurement_reference_v3_2026-12-08.tar.gz` con modelo, resultados, `SHA256SUMS` y su hash. Se te entrega como fichero adjunto. Al correr de nuevo, el modelo produce salida idéntica (comprobado: `diff` vacío).
2. **En la rama de trabajo (tras tu aprobación):** `tools/measurement/reference_model/` con `results/` y `SHA256SUMS`, y `golden/` generado. Es el oráculo de pruebas del validador.
3. **Con cada cambio del modelo:** nueva versión de resultados y hashes; el validador declara `oracle_sha256` que soporta.
4. **Versión de Python:** 3.13.18 probada; `>=3.8` declarada.
5. El tarball se archiva además fuera de GitHub (la retención de artefactos CI es de 14 días).

## 7. Riesgos y límites que se mantienen

- No hay medición alguna de `b66760d`; el coste real, el refresco y el orden del capturador siguen siendo [F].
- G7, G8 y S1 pueden cambiar de umbral tras calibrar; por eso están fuera del veredicto.
- Dos escrituras por frame (`PerfMonitor` + capturador) podrían contaminar: se declara y se prueba en el piloto.
- El `run_id` de CI no se estampa en el APK (sería un cambio de workflow): el libro de campaña es el vínculo.

## 8. Informe de traspaso para el otro ingeniero

- Hecho: v3 verificada (942 comprobaciones), v4 documentada, plan y matriz presentados, modelo empaquetado con hash.
- No hecho: nada de código del juego, ramas, commits, PRs, workflows ni APK.
- Siguiente: aprobación del plan y respuestas Q1–Q5; después T0.

## 9. Preguntas que necesito que resuelvas antes de empezar

| Q | Pregunta | Mi recomendación |
|---|---|---|
| Q1 | G2 es provisional (A1) y la condición 3 prohíbe certificar con métricas provisionales. ¿Confirmas que, hasta calibrar G2, el máximo resultado es `APPROVED_PROVISIONAL` y no `CERTIFIED`? | Sí. Es la lectura estricta de tus condiciones |
| Q2 | G6: ¿apruebas los límites de racha 3 (PASS) / 4–5 (REVIEW) / ≥6 (FAIL)? Son propuesta mía; no figuran entre tus límites nominales | Aprobar como provisionales [P] y marcarlos `calibrated=false` |
| Q3 | Los workflows no compilan APK para ramas `ccr-*` (solo `claude/fps-visual-fixes`, `integration/**`, etc.) y no puedo cambiarlos. Para obtener APK de X y P haría falta un `workflow_dispatch` manual sobre esas ramas, que es una acción en GitHub. ¿Lo autorizas cuando llegue a T12? | Autorizar solo en T12, por separado |
| Q4 | ¿Se desactiva `PerfMonitor` en el build de medición o se mantiene y se declara? | Mantener y declarar; el piloto mide su coste |
| Q5 | Rama piloto `…-pilot` (A8): ¿permiso para crearla y empujar a ella? Y base de `X`: ¿la cabeza remota de `claude/fps-visual-fixes`? | Sí a ambas, sin tocar esa rama |

No empiezo T0 ni nada posterior hasta tu aprobación expresa.
