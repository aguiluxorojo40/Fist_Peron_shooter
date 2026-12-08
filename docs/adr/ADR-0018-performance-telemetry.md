# ADR-0018: Telemetría de rendimiento independiente de la auditoría

- Estado: Aceptada (desktop medido con GL por software; Android pendiente)
- Fecha: 2026-12-07

## Contexto
La auditoría visual midió 30.5 FPS en el teléfono, pero esa cifra incluye el coste de la propia auditoría (captura, lectura de píxeles). No describe el juego.

## Decisión
- `PerfStats` (puro, probado): ventana de 600 muestras, media, FPS, P95/P99, máximo y picos (>33.4 ms).
- `PerfMonitor` (autoload, siempre activo, coste de una suma por frame): añade memoria estática, nº de objetos/nodos, tiempo de física, draw calls, plataforma y renderer; escribe `perf.summary` en el log al pausar y cada 30 s.
- `perf_probe_cli.tscn`: carga la escena real, ejecuta un bucle (andar, girar, saltar, disparar, recargar) y vuelca el snapshot JSON. Admite `--no-rig` para medir el coste del viewmodel.

## Medición (Mesa llvmpipe, Xvfb; NO representativa de Android)
| Resolución | Con rig del arma | Sin rig | Con rig, render del arma ≤1280 px |
|---|---|---|---|
| 1280×720 | 19.4 FPS (P95 57 ms) | 23.0 FPS | 20.9 FPS |
| 2400×1080 | 8.5 FPS (P95 139 ms) | 10.1 FPS | 9.2 FPS |
Física: ~0.5 ms/frame. 14–15 draw calls. 41 MB de memoria estática. El coste escala con los píxeles (limitado por relleno por CPU); el viewmodel añade ~15 %. Se bajó `max_render_width` del arma de 1920 a 1280.

## Consecuencias
- (+) Cifras de juego reales, repetibles en CI, comparables escritorio vs Android cuando se ejecute en el teléfono (log `perf.summary`).
- (−) No hay cifra de Android todavía: **el riesgo de relleno en Adreno 610 sigue sin medir**. Si resulta alto, opciones: render del arma a 960 px, o volver a cámara compartida con `near` menor solo para el arma.
- (−) El overlay de pausa aún no muestra el resumen en pantalla (solo log).

## Pruebas necesarias
`_test_perf_stats` (9 aserciones); ejecutar la sonda y leer `perf.summary` en el teléfono (adb logcat o `user://logs`).
