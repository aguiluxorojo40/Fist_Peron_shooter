# ADR-0017: Materiales y contenido del escenario

- Estado: Aceptada (desktop visto en capturas; Android pendiente)
- Fecha: 2026-12-07

## Contexto
El escenario era color plano (suelo/paredes sin textura) y vacío: sin referencias de escala ni profundidad.

## Decisión
- Tres texturas 256×256 tileables **originales** generadas por `tools/assets/generate_textures.py` (baldosa de suelo, panel de pared, caja). ~150 KB en total.
- Materiales `StandardMaterial3D` con `uv1_triplanar` y escala 0.25/m (baldosa de 4 m) para que los `BoxMesh` de 32 m no estiren la textura. Compatible con `gl_compatibility`.
- Cuatro cajas con colisión como props de cobertura/profundidad.
- Sin mapas normales: a 256 px y con iluminación simple no aportan frente a su coste de muestreo; se reevaluará con el modelo final del arma.

## Modelo de pistola P50 (aportado por el usuario)
Evaluado, **no incluido en el repositorio**:
- La licencia (CuiGames Free Asset License) permite empaquetarlo en el juego compilado pero **prohíbe redistribuir los archivos originales o modificados**; el repositorio es **público**, así que subirlos equivaldría a redistribuirlos.
- El GLB subido está truncado (39,8 de 40,0 MB) y usa Draco, que Godot no decodifica; el FBX se importa bien (ufbx).
- Coste: 57 450 triángulos, 42 mallas, texturas de 4K (≈52 MB). Para un viewmodel en Adreno 610 habría que reducir texturas a ≤1K y mallas, y empaquetar ORM.
- Para integrarlo hace falta que el usuario decida: repositorio privado, o añadirlo solo en el build (artefacto privado), o un arma propia.

## Consecuencias
- (+) Escenario legible con profundidad (V12 antes/después).
- (−) Texturas procedurales: aspecto sencillo. Triplanar cuesta algo más de shader (sin medir en teléfono).
- (−) El arma sigue siendo geometría provisional.

## Compatibilidad
Desktop y Android (Compatibility). Sin dependencias nuevas (Pillow solo en el script de generación).

## Pruebas necesarias
Captura V12 (`V12_game_*.png`), tests existentes, y rendimiento en teléfono (ver ADR-0018).
