# Estado de calidad por funcionalidad

Etiquetas: **VERIFICADO** = probado de extremo a extremo con colaboradores reales y con una prueba que falla si la implementación es incorrecta (mutación detectada).
**IMPLEMENTADO** = código presente y probado solo con simulaciones o en parte. **PARCIAL** = funciona con limitaciones documentadas. **NO PROBADO** = sin ejecución en el entorno que importa (OPPO).
Ninguna prueba se ha relajado para pasar; donde un criterio cambió de sitio (p. ej. V17 → PerformanceProfiler) se mantiene el mismo rigor o más (G1–G6 en lugar de media/P95).

| Funcionalidad | Estado | Evidencia y límites |
|---|---|---|
| Navegación (Atrás fijo, Android Back = Escape, un solo panel, foco) | VERIFICADO en escritorio | Eventos táctiles/teclado reales inyectados, 5 resoluciones, mutaciones. **NO PROBADO en OPPO** (gesto de Android real) |
| Toque en el historial (D16) | VERIFICADO en escritorio | Toque real inyectado + mutación. NO PROBADO en pantalla táctil física |
| Cola de tareas, 13 estados, duplicados, cancelación, recuperación | VERIFICADO (servicio real, backend de ficheros) | Pruebas de concurrencia, secuencias con semilla, mutaciones |
| Exportación MediaStore / SAF / plugin Java | VERIFICADO en emulador API 29 y 34 (CI) | NO PROBADO en el OPPO ni con almacenamiento lleno real |
| Integridad: ZIP atómico, diario, `.corrupt`, verificación tras borrado externo | VERIFICADO (ficheros) | Falta reinicio real del proceso a mitad de exportación en dispositivo: NO PROBADO |
| Línea de log truncada tras matar el proceso | VERIFICADO | Defecto hallado con colaboradores reales; prueba + 2 mutaciones |
| Estadísticas de rendimiento (caché, sumas, segmentos) | VERIFICADO contra modelo de referencia | Coste medido en escritorio; NO medido en Android |
| Perfilador G1–G6 / G7 / G8 | G1–G6 VERIFICADO con vectores calculados a mano; G7 IMPLEMENTADO (informativo); G8 NO MEDIDO por diseño | Umbrales G2 y G6 siguen siendo provisionales (máximo APPROVED_PROVISIONAL) |
| Invalidación de la medición (pausa, foco, segundo plano, perfil) | IMPLEMENTADO y VERIFICADO con notificaciones sintéticas del motor | Los eventos reales de foco/segundo plano de Android: NO PROBADO |
| Diagnóstico completo de 9 pasos | VERIFICADO en escritorio con colaboradores reales (auditoría, servicio, PerfMonitor, LogService, 125 s de juego real) | Resultado de esa ejecución: STORAGE SKIP (el backend de ficheros no tiene autoprueba), PERF FAIL (render por software, no representativo). **STORAGE con MediaStore real y PERF en el móvil: NO PROBADO** |
| Informe autocontenido y exportado a `Download/FPS/diagnostics/` | VERIFICADO en escritorio (publicado y releído) | En Android: NO PROBADO |
| Cancelación del diagnóstico completo | IMPLEMENTADO; la lógica del orquestador está VERIFICADA con simulación. Cancelar con la auditoría real en marcha: NO PROBADO | Sin evidencia real, no se declara verificado |
| Auditoría visual V00–V19 | VERIFICADO en render por software | V17 solo emite veredicto con ≥115 s de juego; sin ellos es SKIP. Representatividad en móvil: NO PROBADO |
| Mecánicas (V06, V07, V18) | PARCIAL | Son escenarios sintéticos de la auditoría; no equivalen a interacción táctil real de un jugador |
| Contadores de errores del Logger | VERIFICADO | Un error de motor durante el diagnóstico lo hace fallar (prueba + mutación) |
| Monitores `FPS/*` en Debugger | VERIFICADO que se registran, leen y des-registran; NO PROBADO en una sesión de depuración remota real | |
| Preset de ingeniería Android | IMPLEMENTADO (script; el diff exacto se valida) | NO PROBADO: no se ha exportado ni instalado |
| Eliminación de redundancias | VERIFICADO (suite, mutaciones y CI en verde tras cada retirada) | El código de producción total ha crecido respecto a la APK C; no se ha reducido |
| APK D firmada | **NO GENERADA**: el environment de firma rechaza la rama | Pendiente de la decisión del propietario |

Pruebas simuladas que existen y para qué sirven: los colaboradores falsos del orquestador solo prueban la lógica de decisión (SKIP nunca PASS, propagación de FAIL, cancelación); no se usan como prueba de funcionamiento real, que se aporta con `tools/audit/run_full_diag.tscn`.
