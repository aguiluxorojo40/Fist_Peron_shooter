# Traceability matrix R01-R43 (branch `ccr-a95b7182-84gvwx-measure`)

Revised in the pre-T2 corrective phase (R10, R12, R20 corrected to PENDING; evidence cells now cite real files, checked by `tools/measurement/tests/test_traceability.py`).
Source: `T0_REPORT.md` section 4 (spec v4.1) plus R10 from `PLAN_v4_1.md` (the T0 table omitted that row; it is restored here, 43 total).
Tier: [M] model/mathematics, [P] provisional, [F] needs physical measurement.
State: DONE = implemented and tested in X; PARTIAL = part exists (model/schema); PENDING = authorized later task; EXCLUDED = out of scope.
No requirement is marked DONE on the strength of a [F] measurement that has not been made.

| Req | Component | Requirement | Origin | Tier | Planned tests | State | Evidence / next task |
|---|---|---|---|---|---|---|---|
| R01 | C1 | Marcas con `Time.get_ticks_usec()` tras reloj inyectable; primera muestra y siguientes definidas | C1 | M | U-CLK | PENDING | authorized later (T2-T12) |
| R02 | C1 | Buffers preasignados sin asignación por frame | C1/C3 | M/F | U-BUF, A-COST | PENDING | authorized later (T2-T12) |
| R03 | C1 | Capturador con `process_priority` mínima; orden verificado con canarios | C1 | F | A-CANARY | PENDING | authorized later (T2-T12) |
| R04 | C1 | Regímenes WARMUP / COLD / STEADY con `S0`, `E` enteros | C1 | M | U-REG | PENDING | authorized later (T2-T12) |
| R05 | C1 | Registro de eventos (pausa, foco, perfil, segundo plano) | C1 | M | U-EV | PENDING | authorized later (T2-T12) |
| R06 | C2 | G1–G6 con enteros, igualdades exactas, sin tolerancias | C2/G | M | G-N*, G-E1..E6, P-D1, P-RANK | PARTIAL | `tools/measurement/reference_model/model/gates.py` (G1-G6, integer arithmetic) + `tools/measurement/golden/v2/expectations.json`; GDScript port missing (T2) |
| R07 | C2 | Política de fronteras A y validez de sesión | C2/G | M | G-B0..B6, G-V*, P-BND | PARTIAL | `tools/measurement/reference_model/model/session.py` (policy A, validity) + golden/2; GDScript port missing (T2) |
| R08 | C2 | G7a/b/c en `float64`, provisionales, fuera del veredicto | C2/G7 | P | G-E7..E9, U-TIER | PARTIAL | `tools/measurement/reference_model/model/gates.py` G7a/b/c (exact Fractions, not float64 as the spec says) kept out of the verdict by `tools/measurement/reference_model/model/decision.py`; port missing |
| R09 | C2 | G8 y S1 (tendencia de soak) informativos | C2/G8 | P | G-E10, G-M2, U-TIER | PARTIAL | `tools/measurement/reference_model/model/gates.py` G8 and `soak_s1`; separated by `tools/measurement/reference_model/model/decision.py`; port missing |
| R10 | C2/C5 | Un resultado informativo nunca entra en la certificación (G7a/b/c, G8, S1 y costes no cambian el estado) | C2/C5 | M | U-CERT (matriz de combinaciones) | PENDING | decisive/informative separation exists only in the Python oracle (`decision.py`); certification states and campaign aggregation do not exist (T7/T10) |
| R11 | C3 | Controlador externo; en OFF el capturador no ejecuta código | C3 | M | I-OFF | PENDING | authorized later (T2-T12) |
| R12 | C3 | Williams de 6 secuencias, equilibrio y semilla | C3 | M | P-WIL | PENDING | Williams planner appears only in SPEC/PLAN prose; no model, no code (T4) |
| R13 | C3 | Matriz de disponibilidad por modo; OFF solo con las 3 métricas permitidas | C3 | M | U-AVAIL, V-AVAIL | PARTIAL | `tools/measurement/schema/session.schema.json` (segments oneOf FULL/MINIMAL/OFF); availability logic missing (T3) |
| R14 | C3 | Análisis de coste: diferencias apareadas, IC 95 %, regla de parada | C3 | M/F | G-STAT, A-PILOT | PENDING | authorized later (T2-T12) |
| R15 | C4 | Identidad de build (SHA 40, versión, rol, `pilot_tools`) | C4 | M | U-META | PARTIAL | `tools/measurement/schema/session.schema.json` build block; collector missing (T5) |
| R16 | C4 | Dispositivo: modelo, Android, adaptador, resolución, refresco, vsync, `max_fps`, perfil, escala 3D, atlas | C4 | F | U-META, A-DEV | PARTIAL | `tools/measurement/schema/session.schema.json` device/display blocks; collector missing (T5) |
| R17 | C4 | `session_id` aleatorio, ronda, `plan_sha256`, `criteria_sha256`, versión de esquema | C4 | M | U-HASH | PARTIAL | `tools/measurement/schema/session.schema.json` campaign block; producer missing (T5/T6) |
| R18 | C4 | Limitaciones explícitas: GPU, presentación, SurfaceFlinger, temperatura, batería | C4 | M | U-LIM | PARTIAL | `tools/measurement/schema/session.schema.json` limitations + `tools/measurement/tests/test_schema_frozen.py`; producer missing (T5) |
| R19 | C5 | `session.json` canónico y determinista | C5 | M | U-CANON, I-DET | PARTIAL | `tools/measurement/schema/schema_check.py` canonical_json (Python only); GDScript writer and shared byte vectors missing (T6) |
| R20 | C5 | ZIP de medición independiente del de auditoría visual | C5 | M | I-SEP | PENDING | ZIP layout described in `tools/measurement/schema/SCHEMA.md` only; no exporter (T6) |
| R21 | C6 | Estados VALID / INVALID / REVIEW / LEGACY; ZIP sin manifiesto = LEGACY | C6 | M | V-LEGACY | PENDING | authorized later (T2-T12) |
| R22 | C2/C6 | Conformidad GDScript ↔ oráculo Python con los mismos vectores | C2 | M | G-ALL | PARTIAL | `tools/measurement/golden/v2/expectations.json` (contract); no GDScript implementation yet (T2) |
| R23 | CP | Entrada automática vía `Input`, semilla fija, sin tocar gameplay | §7 | F | I-DRV, A-CAMP, S-01 | PENDING | authorized later (T2-T12) |
| R24 | CP | Oficial y piloto comparten el mismo núcleo (OID de árbol) | §7 | M | S-02 | PENDING | authorized later (T2-T12) |
| R25 | CP | El build oficial no contiene herramientas piloto | §7 | M | S-03 | PENDING | authorized later (T2-T12) |
| R26 | CP | Sondas piloto: GPU, ruta del ejecutable, canarios, stalls | §7 | F | A-PROBE | PENDING | authorized later (T2-T12) |
| R27 | transversal | Compatibilidad hacia delante, sin API privada; versión del motor registrada | objetivo | M | U-API | PENDING | authorized later (T2-T12) |
| R28 | transversal | Alcance: sin cambios en armas, workflows, APK ni tests de gameplay | restricciones | M | S-01 | DONE | `tests/run_tests.gd` and `tools/ci/min_assertions.txt` are the only files outside measurement folders changed vs b66760d (plus `.gitignore`/`.gitattributes`); no gameplay, weapon, workflow or APK file |
| R29 | transversal | Conservación del modelo, vectores y hashes | cond. 5 | M | S-04 | DONE | `tools/measurement/tests/test_model_integrity.py`, `tools/measurement/tests/test_decision_v2.py`, `tests/measurement/measurement_suite.gd` (hash pins). Hashes are not externally anchored yet (see HARDENING_PRE_T2.md) |
| R30 | C2 | Media, P50/P95/P99, máximo, conteos > 34,33/50/100 ms, racha, tiempo sobre presupuesto, histograma; operaciones con ordenación frente a incrementales | C2 | M | G-ALL, U-HIST | PARTIAL | `tools/measurement/reference_model/model/gates.py`: P50/P95/P99, c50/c100, run, E only; mean, max, histogram absent |
| R31 | C1 | `delta` conservado como serie de diagnóstico, nunca mezclada ni promediada con el reloj; comparación de ambas series informada | C1 | M | U-DELTA, A-STALL | PENDING | authorized later (T2-T12) |
| R32 | C1/C2 | Detección de intervalos inválidos, negativos o anormalmente grandes; exclusión de inicialización; los hitches de fase fría se informan aparte y no contaminan G5 | C1, G5 | M | G-V1..V13, G-COLD, U-REG | PARTIAL | `tools/measurement/reference_model/model/session.py` validity rules; WARMUP/COLD regimes (R04) absent |
| R33 | C3 | Se mide el coste de la estadística y de la serialización/empaquetado; el trabajo pesado se pospone al fin de la captura y no bloquea el hilo principal en STEADY | C3 | M/F | I-DEFER, A-COST | PENDING | authorized later (T2-T12) |
| R34 | CP | Tres rondas (LOW→MEDIUM→HIGH; MEDIUM→HIGH→LOW; HIGH→LOW→MEDIUM) y sesión de control final repitiendo el perfil inicial | §7 | M | U-PLAN, V-SEQ | PENDING | authorized later (T2-T12) |
| R35 | CP | Condiciones de invalidación y de resultado no concluyente; soak de 600 s reales; deriva por S1; temperatura `NOT_MEASURED`; enfriamiento, brillo y batería registrados por el operador | §7 | M/F | U-INV, V-NONCONC | PENDING | authorized later (T2-T12) |
| R36 | C4 | Catálogo de campos con API, tipo, unidad, fiabilidad en Android y valor cuando no está disponible; se distingue frecuencia física, configurada y FPS obtenidos; `unknown` nunca es una cifra | C4 | M | U-META, U-UNK | PARTIAL | `tools/measurement/schema/SCHEMA.md` field catalog + wrapper types in `tools/measurement/schema/session.schema.json`; collector missing (T5) |
| R37 | C4/CP | Cadena de trazabilidad del APK: commit, run de CI, `versionCode`, `versionName`, SHA del APK, SHA del instalado, `commit_sha` de cada ZIP (el `run_id` vive en el libro de campaña) | §8 | M/F | V-CHAIN, A-CHAIN | PENDING | authorized later (T2-T12) |
| R38 | C5 | Manifiesto: rutas relativas, tamaño y SHA-256 por fichero, se excluye a sí mismo, detecta ausentes/alterados/añadidos, rechaza rutas absolutas y `..`, representación estable; comportamiento ante fichero ilegible definido | C5 | M | U-MAN, V-TAMPER | PARTIAL | `tools/measurement/schema/schema_check.py` manifest_rules/verify_listing + `tools/measurement/tests/test_schema_frozen.py`; no exporter or GDScript (T6) |
| R39 | C6 | Comprobaciones: integridad del ZIP, manifiesto, commit, hash del APK, perfil, ronda, duración, refresco, secuencia de sesiones, fases, campos obligatorios, compatibilidad con ZIP antiguos; salida estructurada y tabla resumen | C6 | M | V-ALL | PENDING | authorized later (T2-T12) |
| R40 | CP | Los resultados del piloto no pueden aprobar la campaña oficial (roles) | §7 | M | U-CERT, V-ROLE | PENDING | authorized later (T2-T12) |
| R41 | C1/C2 | Ventanas medidas por tiempo real, no por número de frames (se retira la ventana de 18 000) | C1, C2 | M | G-N2, U-WIN | PARTIAL | `tools/measurement/reference_model/model/gates.py` time-based windows; capture-side windows missing (T2/T3) |
| R42 | C7 | Fire rate: **excluido**; solo referencia documental y modelo | C7 | — | S-01 | EXCLUDED | C7 not implemented; `tools/measurement/reference_model/model/c7.py` is documentation-only reference |
| R43 | CP | La certificación se liga a commit + SHA-256 del APK + configuración de medición + versión de esquema + resultados de las sesiones; no se hereda | cond. 6 | M | U-CERT, V-BIND | PENDING | authorized later (T2-T12) |
