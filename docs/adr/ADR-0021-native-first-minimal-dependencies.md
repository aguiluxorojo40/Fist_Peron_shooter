# ADR-0021: Native first, dependencias mínimas

- Estado: Aceptada
- Fecha: 2026-12-11
- Aplica a: el juego FPS y sus herramientas reutilizables

## Contexto
El sistema de diagnósticos (registro, telemetría, auditoría, exportación, interfaz) fue creciendo hasta duplicar capacidades que
Godot ya ofrece (depurador, perfilador, monitores, Logger). Cada capa propia añade código que mantener, coste de ejecución y
superficie de fallos.

## Decisión
Orden de preferencia para cualquier necesidad técnica:
1. Capacidad nativa de Godot (Debugger, Profiler, Visual Profiler, `Performance` y sus monitores personalizados, `Logger`/`OS.add_logger`,
   `EngineDebugger`, `ZIPPacker`/`ZIPReader`, `FileAccess.get_sha256`, `DirAccess.copy_absolute`).
2. API oficial de Android (MediaStore, SAF, intents) a través del plugin Java ya existente.
3. Biblioteca externa de código abierto, solo con ventaja técnica demostrada, versión fijada y actualización validada.
4. Desarrollo propio, solo para lo que no cubre nada de lo anterior.

Lo que se queda como propio (sin equivalente nativo): auditoría visual y de mecánicas (V00–V19), percentiles y puertas de aceptación
G1–G8 (`PerformanceProfiler`), esquema de resultados, orquestador del diagnóstico completo, diario y exportación verificada a
`Download/FPS/`, e informes autónomos en el teléfono.

## Reglas operativas
- Una responsabilidad, una implementación: al sustituir algo por una capacidad nativa se elimina lo anterior (código, escenas,
  señales, pruebas y documentación) en el mismo cambio, tras comprobar a sus consumidores.
- Sin capas de compatibilidad permanentes. Los datos históricos (auditorías, diario) se conservan; el código que los producía no.
- Sin plugins externos ni servicios obligatorios. El diagnóstico autónomo no depende de editor, ADB, PC, root ni Internet.
- La APK autónoma conserva su firma persistente y sus permisos (sin INTERNET). La depuración remota usa una variante de ingeniería
  con otro id de paquete (`tools/dev/engineering_preset.sh`); nunca sustituye a la APK instalada.
- Toda simplificación se acompaña de una prueba o medición antes/después.

## Consecuencias
- Los monitores `FPS/*` se registran en `Performance` y aparecen en Debugger > Monitors, local o remoto; sin depurador no se evalúan.
- No se construye un `EditorDebuggerPlugin` por ahora (ver `docs/stabilization/native-first-matrix.md`, criterio de reapertura).
- Revisar esta ADR si Godot cambia las API usadas (se comprueban en `tests/native_godot_tests.gd` contra el binario exacto de CI).
