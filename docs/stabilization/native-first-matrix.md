# Matriz de sustitución "Godot nativo primero"

Estado: rama `fix/diagnostics-stabilization`. KEEP = se conserva tal cual; DELEGATE = lo hace Godot; SIMPLIFY = se reduce reutilizando
lo nativo; REPLACE = se reescribe; REMOVE = se elimina. "Hecho" solo si hay prueba.

## 1. Inventario y decisión por componente (dependencias verificadas por búsqueda en todo el repositorio)

| Componente | Consumidores | Decisión | Estado / evidencia |
|---|---|---|---|
| `LogService` (autoload) | pause_overlay, app_lifecycle, scene_manager, save_manager, game, game_state, fsm, perf_monitor, visual_audit, export service, tests | SIMPLIFY | **Hecho**: manejador de fichero persistente, tamaño llevado en memoria (antes: reabrir y leer el fichero entero en cada registro), `flush` solo en WARNING/ERROR, al pasar a segundo plano y al salir; guardia de reentrada en hilos del Logger. 77 → 9 µs/registro. Pruebas `native_godot_tests` + 3 mutaciones muertas |
| `EngineErrorLogger` | solo `LogService` | KEEP | Es la capa nativa (`Logger` + `OS.add_logger`), 19 líneas |
| `PerfMonitor` (autoload) | pause_overlay, perf_probe_cli, visual_audit, tests | SIMPLIFY | **Hecho**: serie primaria = intervalo real entre `_process` (no `delta`); se elimina el búfer µs duplicado; se retiran las notas constantes de "no disponible" (GPU, batería, logcat) que ya recoge `PerformanceProfiler.LIMITATIONS`; 6 monitores personalizados `FPS/*` |
| `PerfStats` | perf_monitor, tests | SIMPLIFY | **Hecho**: sumas acumuladas, un único ordenamiento cacheado por resumen, segmento contiguo (`mark_break`, `segment_us`); retirado `meets_30fps_target` (sustituido por G2 del perfilador) |
| `VisualAudit` + `AuditReport` | pause_overlay, CLI, orquestador, tests | KEEP | Sin equivalente nativo (imagen, cámara, locomoción, combate). Aislado (V19), cancelable |
| `DiagnosticTools` | export service, visual_audit, audit_report, orquestador | SIMPLIFY | **Hecho**: copia del log con `DirAccess.copy_absolute`; ZIPs con `ZIPPacker` (ya nativo) |
| `DiagnosticCatalog.sha256_file` | backend, service, tests | SIMPLIFY | **Hecho**: usa `FileAccess.get_sha256` salvo cuando hace falta cancelar (importaciones grandes) |
| `DiagnosticExportService`, `ExportJournal`, backends, plugin Java MediaStore | UI, tests | KEEP | MediaStore/SAF es la API oficial de Android; sin cambios en Java |
| `DiagnosticsPanel`, `PauseOverlay` | main.tscn, tests | REPLACE | **Hecho** en la fase de estabilización (panel único, Atrás fijo, un botón de diagnóstico completo) |
| `NavigationController`, `AppLifecycle` | UI, tests | KEEP | Back/Escape/foco: no hay equivalente nativo de alto nivel |
| `PerformanceProfiler`, `DiagnosticResult`, `DiagnosticOrchestrator`, `GameplayValidator`, `RuntimeMonitor` | UI, tests | KEEP | Criterios de aceptación y flujo autónomo: dominio propio |
| `perf_probe_cli`, `visual_audit_cli` | CI, ADR-0018/0011 | KEEP | Modos CLI exigidos; ahora excluidos de la APK (`export_presets.cfg`) |
| Botones/generador A→B (`create_ab_test_audit`, `ab_make`, `ab_release`) | solo modo desarrollo interno, tests | REMOVE (diferido) | Andamiaje de la prueba de actualización A→B ya hecha. No se borra aún: sus pruebas protegen el contrato de "archivo sintético no se exporta". Candidato a eliminar tras la validación en el OPPO |

## 2. Capacidades nativas: comprobación en el binario exacto (Godot 4.7.2-stable, el de CI)

`tests/native_godot_tests.gd` (56 aserciones, también en CI): existen `Performance.add/remove/has/get_custom_monitor(s)`,
`OS.add_logger`, `EngineDebugger.register_message_capture/has_capture/send_message/is_active`, `ScriptBacktrace`; los monitores
personalizados se leen con `Performance.get_custom_monitor`, se des/registran con el árbol y **no se evalúan si nadie los lee**
(coste cero sin depurador); un `Logger` recibe `print` y `push_warning`. `EditorDebuggerPlugin` y `EditorDebuggerSession` existen
en el binario del editor.

## 3. EditorDebuggerPlugin mínimo: ¿hace falta?

No ahora. Razones: (1) las auditorías ya se ejecutan desde el editor por CLI (`tools/ci/run_visual_audit.sh`, `tools/audit/run_audit.tscn`);
(2) los monitores `FPS/*` dan métricas en vivo en Debugger > Monitors, local y remoto; (3) un addon de editor es código nuevo que mantener
y ningún defecto encontrado en esta fase lo habría detectado. Se reabre si se necesita lanzar el diagnóstico completo de una sesión remota
en el teléfono desde el editor: entonces bastan `EngineDebugger.register_message_capture` en el juego y un `EditorDebuggerPlugin`
de ~40 líneas (las dos API están verificadas arriba). Las clases del editor no existen en las plantillas de exportación de Android.

## 4. Qué aportan las herramientas nativas sobre defectos reales (y qué no se ha podido demostrar)

- `Performance` (OBJECT_NODE_COUNT, ORPHAN_NODE_COUNT) es lo que usan las pruebas de resistencia para detectar fugas de nodos del panel/servicio.
- El `Logger` nativo capturó los errores de script que rompieron la suite (el grep de `SCRIPT ERROR` en CI).
- No demostrado: Remote Scene Tree / Remote Inspector / Visual Profiler sobre el OPPO (requieren sesión de editor con teléfono; **NOT TESTED**).
- Opción evaluada y no aplicada: activar el log de archivo nativo de Godot en móvil (`debug/file_logging`) y que `RuntimeMonitor` lo lea,
  retirando `record_engine_event` y el JSON de errores. Se pospone: cambia el formato de las evidencias exportadas y habría que medir
  antes su coste y su cobertura en Android.

## 5. Antes / después (medido)

Coste de ejecución (`tools/bench/telemetry_bench.tscn`, headless, 3 ejecuciones cada una, CPU de la sesión de CI local):

| Operación | Antes (f400621) | Después | Cambio |
|---|---|---|---|
| Añadir un registro al log (fichero ya grande) | 76–81 µs | 9,1–9,3 µs | −88 % |
| `PerfStats` por fotograma con resumen cada 60 fotogramas | 77–80 µs | 19–22 µs | −74 % |
| Un `summary()` repetido sin muestras nuevas | 5,0–5,3 ms | 6,9–8,9 µs | caché (no representa el caso con muestras nuevas) |

Nota: el recorte del búfer de `PerfStats` no copiaba el búfer "en cada fotograma" como se temía: lo hacía por lotes de 600 (≈ cada 10 s). Lo que sí
era caro eran los 6 ordenamientos completos por resumen y la lectura completa del log en cada escritura.

Tamaño de código (líneas, `scripts/` y `tests/`):

| | APK C `bb6fc6d` | Ahora |
|---|---|---|
| `scripts/**/*.gd` | 7094 | 9154 |
| `tests/**/*.gd` | 2934 | 4661 |
| Archivos en `scripts/` | 108 | 115 |

**El código propio total ha crecido respecto a la APK C**: la fase de estabilización añadió funcionalidad (panel nuevo, navegación, orquestador,
perfilador, tareas observables). La migración nativa en sí eliminó duplicidades (búfer µs, notas constantes, criterio 30 FPS, copia manual del log, hash manual)
y 11,5 KB de scripts de desarrollo que viajaban dentro de la APK, pero no reduce por sí sola el total. No se afirma lo contrario.

No medido: tamaño de la APK (no se compila ninguna APK sin autorización; el filtro de exportación retira ≈ 11,5 KB de fuentes), coste en Android.

## 6. CI: por qué no se ejecutaba por push

`.github/workflows/ci.yml` limita `push` a `[main, develop, "claude/fps-visual-fixes"]` y solo ejecuta `pull_request` cuando hay PR. La rama
`fix/diagnostics-stabilization` no estaba en la lista y no tiene PR, así que ningún evento la disparaba. Corrección aplicada en `f400621`
(una línea: añadir la rama a `push.branches`, más pasos de capturas): ejecución 48901422489 completada con éxito (validación con la suite
completa y auditoría visual de escritorio; artefactos `visual-audit-desktop-baseline` y `diagnostics-screen-tour`). Si ese archivo cuenta como
protegido, la reversión es un commit que restaure la versión de `bb6fc6d`; la alternativa sin tocarlo es abrir un PR (dispara `pull_request`).
`android-apk.yml` (firmado) no se dispara en esta rama.

## 7. Código muerto y referencias huérfanas

Análisis por script (funciones definidas con una sola aparición en todo el repositorio; archivos de `scripts/` sin referencias; funciones solo usadas por pruebas):
- Sin archivos huérfanos en `scripts/`.
- Sin funciones de producción sin uso salvo `SceneManager.change_scene` (ajena a diagnósticos, no tocada).
- Solo usadas por pruebas (utilidades de observación, se conservan): `wait_idle`, `run_job`, `result_text`, `hint_text`, `selected_sha`, `select_sha`, `is_open`, `run_step`, `screen_name`, `input_blocked`, `last_error`, `get_visual_rect`, `get_quality_button`, `is_audit_running`.
- Eliminados: `NavigationController.remember_focus` (sin llamadas), `PerfStats.meets_30fps_target`, búfer `_raw_us` de `PerfMonitor`, `LogService._rotate_log_if_needed` (lectura completa), campos constantes `gpu_time_*`/`battery_*`/`logcat_*` del snapshot, copia por bloques del log, bucle de hash cuando no hace falta cancelar.

## 8. Evidencia de verificación de esta fase

- Suite completa: 5594 aserciones, 0 fallos (headless, Godot 4.7.2).
- Mutaciones: 41 en total (36 anteriores + 5 nuevas de esta fase: caché de percentiles, suma acumulada, guardia de reentrada, flush de errores, des-registro de monitores), todas detectadas.
- Auditoría visual real tras la migración (Xvfb, render software): 20 resultados, PASS global, V17 SKIP (necesita 115 s de juego), V19 PASS, sin errores de script.
- Preset de ingeniería: `tools/dev/engineering_preset.sh` genera una copia fuera del repositorio que cambia exactamente 4 líneas (id de paquete `.eng`, nombre, INTERNET, ruta de salida) y falla si el diff no es ese. **NOT TESTED**: no se ha exportado ni instalado (sin plantillas de exportación en esta sesión).
- NOT TESTED: depuración remota real, Remote Scene Tree/Inspector/Visual Profiler sobre el OPPO, tamaño de APK, coste en Android.
