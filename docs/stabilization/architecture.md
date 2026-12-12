# Arquitectura del sistema de diagnósticos (estabilización P0)

## Módulos y dependencias (dirección: de arriba abajo; sin ciclos)

```
DiagnosticsPanel (UI)  ──►  NavigationController (autoload Navigator)
PauseOverlay (UI)      ──►  DiagnosticOrchestrator ──► PerformanceProfiler ──► DiagnosticResult
        │                         │   ├─► GameplayValidator ─► DiagnosticResult
        │                         │   ├─► RuntimeMonitor    ─► DiagnosticResult
        │                         │   └─► (inyectados) VisualAudit · DiagnosticExportService · PerfMonitor · LogService
        └────────────────►  DiagnosticExportService ──► ExportBackend (Filesystem | AndroidMediaStore) · ExportJournal
                                  DiagnosticTools (ZIP atómico, nombres únicos, procedencia)
```

| Contrato pedido | Implementación | Estado |
|---|---|---|
| DiagnosticOrchestrator | `scripts/diagnostics/core/diagnostic_orchestrator.gd` (9 pasos, dependencias inyectadas, cancelación, sin reentrada) | nuevo |
| VisualInspector | `scripts/diagnostics/visual_audit.gd` (reutilizado; ERROR/CANCELLED, cancelación, tiempo límite, V19) | reutilizado y endurecido |
| PerformanceProfiler | `scripts/diagnostics/core/performance_profiler.gd` (G1–G8, aritmética entera µs) + serie cruda en `PerfMonitor` | nuevo |
| GameplayValidator | `scripts/diagnostics/core/gameplay_validator.gd` (lee V06/V07/V18; nunca PASS si falta o se omite) | nuevo (adaptador) |
| RuntimeMonitor | `scripts/diagnostics/core/runtime_monitor.gd` (diferencia de contadores de `LogService.error_summary()` entre inicio y fin del diagnóstico; sin datos = SKIP; no lee ni analiza el fichero de log) | nuevo |
| DiagnosticRepository | `ExportJournal` + `DiagnosticCatalog` (reutilizados; guardado atómico, `.bak`, `.corrupt`) | reutilizado |
| StorageBackend | `ExportBackend` / `FilesystemExportBackend` / `AndroidMediaStoreBackend` + plugin Java | reutilizado, sin cambios |
| DiagnosticCenter | `DiagnosticExportService` (cola, máquina de 13 estados, un trabajo a la vez) + `NavigationController` | reutilizado y reestructurado |

Una única fuente de verdad por estado: tarea → `DiagnosticExportService.task_snapshot()`; pantalla → `NavigationController.current`; auditoría en curso → `PauseOverlay._audit_running` (reflejado al panel por `set_audit_state`).

## Compatibilidad con la especificación G1–G8 (rama X, solo lectura)

Se leyó `docs/measurement/SPEC_v4_1.md` con `git show FETCH_HEAD:…`; la rama X no se modificó ni se fusionó. El perfilador es una reimplementación independiente de las definiciones de las puertas:

| Puerta | Decisiva | Implementada | Nota |
|---|---|---|---|
| G1 `n·10⁶ ≥ 30·T` | sí | sí | |
| G2 P95 ≤ 34330 µs | sí (provisional) | sí | rango de percentil `(p·n+99)//100` |
| G3 P99 ≤ 41700 PASS / ≤ 50000 REVIEW | sí | sí | |
| G4 `#{dt>50000}·1000 ≤ 5·n` | sí | sí | |
| G5 `#{dt>100000}=0` | sí | sí | |
| G6 racha de `dt>34330` ≤3 / 4–5 / ≥6 | sí (provisional) | sí | |
| G7a/b/c ventanas 1 s / 1 s fijas / 5 s | informativas | sí | |
| G8 `100·E ≤ 3·T` | informativa | NOT_MEASURED | no se mide E en esta build |

Serie primaria: intervalo entre ejecuciones de `_process` con `Time.get_ticks_usec()` (no `delta`, que está suavizado). Eventos invalidantes (pausa, reanudar, foco, cambio de perfil, segundo plano) cortan el segmento contiguo. El máximo resultado posible es `APPROVED_PROVISIONAL`. Tiempo de GPU y presentación: NOT_MEASURED. El paso de rendimiento del orquestador es SKIP (con los segundos que faltan) si no hay ≥115 s de juego continuo.

Los eventos invalidantes (pausa, calentamiento, foco perdido/ganado, segundo plano, reanudación, cambio de perfil) cortan el segmento en `PerfMonitor`; el último segmento largo cortado se conserva (`best_segment()`) para que el diagnóstico lanzado desde el menú de pausa tenga evidencia. No se tocó la jugabilidad.
