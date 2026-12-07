# ADR-0014: FOV vertical centralizado y configurable

- Estado: Aceptada (desktop medido; Android pendiente)
- Fecha: 2026-12-07

## Contexto
`Camera3D` usa FOV vertical (keep_height). El jugador usaba el valor por defecto 75°, que da ~107.5° horizontales a 16:9 y ~119° a 20:9 (el teléfono de referencia).

## Problema
Un FOV horizontal >105° exagera la periferia y da el aspecto "gran angular / Doom". El valor estaba implícito y repartido (sin ajuste).

## Opciones consideradas
- 75° vertical (actual): 107.5° h a 16:9, 119.2° h a 20:9.
- 65° vertical: 97.1° / 109.5°.
- 60° vertical: 91.5° / 104.1°.
- FOV horizontal fijo calculado por aspecto: cambia la altura visible con cada pantalla; descartado como defecto.

## Decisión
`FovMath` (puro, probado) convierte vertical↔horizontal. `GameSettings` (autoload, `user://settings.cfg`) guarda `vertical_fov` (40–100, defecto **60**). `PlayerController` lo aplica al arrancar y al cambiar el ajuste. El FOV del arma sigue siendo independiente (ADR-0013). Velocidades y física no se tocan.

## Justificación
V14 mide en imagen el mismo escenario a 60/65/75 en 16:9 y 20:9 (`V14_fov*.png`): a 60° los objetos periféricos se ven más grandes y menos aplastados; 60° es el único candidato que deja el FOV horizontal ≤105° también a 20:9. El estiramiento angular a 30° fuera de eje (x1.16–1.17) no depende del FOV: el FOV decide cuánta periferia se muestra, no la distorsión por ángulo. La elección es una decisión de diseño sustentada en esas imágenes, no un defecto del renderer.

Adición: `FovMath.effective_vertical` reduce el FOV vertical cuando el horizontal superaría 100° (p. ej. 20:9: 60°→56.4°), de modo que el teléfono de referencia queda en 100° h y 16:9 se queda en 60° (91.5° h). Se reevalúa al cambiar el tamaño del viewport.

## Consecuencias
- (+) Sensación menos deformada; ajuste futuro desde ajustes de usuario sin tocar código.
- (−) Menos campo visual lateral (91.5° h a 16:9). Si se siente corto en dispositivo, subir a 65 en `FovMath.DEFAULT_VERTICAL`.
- (−) Sin UI de ajuste todavía (solo el archivo/código).

## Compatibilidad
Desktop y Android. Sin cambios de renderer.

## Pruebas necesarias
`_test_fov_settings` (10 aserciones), auditoría V04/V14, y validación subjetiva en el teléfono.
