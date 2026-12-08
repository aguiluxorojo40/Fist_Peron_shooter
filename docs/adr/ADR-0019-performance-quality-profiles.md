# ADR-0019: Rendimiento: perfiles de calidad y fusión de mallas

- Estado: Aceptada (medida en escritorio con GL por software; Android pendiente)
- Fecha: 2026-12-07

## Contexto
En el teléfono (Adreno 610, 2400×1080) el juego iba a ~35 FPS y bajaba a ~26 con 63 draw calls y 170 nodos. V13 mide la propia auditoría (19 FPS) y no sirve como rendimiento de juego.

## Diagnóstico (palancas medidas con la sonda de juego, llvmpipe, 2400×1080)
| Palanca | FPS | Efecto |
|---|---|---|
| Línea base (sombras 4 splits, escala 1.0) | 8.9 | — |
| `scaling_3d_scale = 0.6` | 12.6 | +42 % (el coste es de relleno; el renderer Compatibility sí soporta la escala 3D) |
| Sin sombras | 16.0 | +80 % (sombra direccional de 4 splits a 4096) |
| Weapon render 1920→1280 | +9 % | |
| Triplanar → UV en suelo/paredes | ~+3 % | menos muestreos por fragmento |
| Fusión de mallas por material | draw calls 32 → 16 | |

El cuello de botella es el relleno de píxeles (resolución × sombras × segundo render del arma), no la lógica: física ≈0.5 ms/frame.

## Decisión
- `QualityProfile` (low/medium/high) con ajustes reales: sombras (on/off, 1/2/4 splits, distancia, atlas), escala 3D (0.67/0.85/1.0) y resolución del render del arma (960/1280/1280). `GameSettings.quality` por defecto: **medium en móvil, high en escritorio**. El perfil se aplica desde `Game` y al cambiar el ajuste.
- `MeshBaker`: fusiona mallas estáticas por material (arena: `ArenaBatcher`; arma: `WeaponViewModel`). Colisiones intactas.
- Texturas del escenario UV-tileadas (sin triplanar), 512 px a 2 m/tile.
- No se toca la física (60 ticks) ni se falsean métricas; `PerfMonitor` ignora los frames de pausa.

## Resultados (software GL, NO Android)
| Perfil | 1280×720 FPS (P95 ms) | 2400×1080 FPS (P95 ms) | draws |
|---|---|---|---|
| high | 15.5 (79) | 8.1 (139) | 16–19 |
| medium | 25.8 (44) | 10.6 (114) | 17–18 |
| low | 42.5 (29) | 18.2 (65) | 13 |
Antes de esta pasada: 14 draws con la escena vacía; con la escena nueva sin fusión: 32.

## Consecuencias
- (+) Tres niveles verificables; medium reduce el coste de sombras y relleno sin tocar el diseño.
- (−) Medium renderiza al 85 % en móvil: menos nitidez 3D; el HUD no se ve afectado.
- (−) Las cifras de llvmpipe indican proporciones, no FPS de un Adreno 610. La meta de 30 FPS estables **no está verificada en el teléfono**: V17 la medirá con el APK.
- La fusión desactiva el culling por objeto del arena (es pequeña y casi siempre visible).

## Pruebas necesarias
`_test_quality_profiles`, V17 en el teléfono (jugar unos segundos y pulsar la auditoría), comparar perfiles en el dispositivo, comprobar temperatura en sesiones largas (no medido).
