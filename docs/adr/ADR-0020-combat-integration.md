# ADR-0020: Integración de combate, audio, arma y escenario

- Estado: Aceptada (escritorio probado; Android pendiente)
- Fecha: 2026-12-07

## Contexto
La cadena entrada → arma → raycast → daño existía pero el enemigo moría de golpe sin reacción, no había confirmación de impacto, ni feedback de daño recibido, ni audio (sin infraestructura).

## Decisión
- Eventos nuevos en `EventBus`: `hit_confirmed(killed)` y `player_damaged(amount)` (solo el arma/jugador local). El daño sigue en `HitscanWeapon`; la presentación escucha.
- `TrainingDummy`: material propio por instancia, destello al recibir daño, `damaged`/`died`, muerte con tween (cae y encoge, sin colisión inmediata, sale del grupo `enemies`).
- HUD: marcador de impacto (rojo y mayor si mata), destello rojo de daño (oculto cuando no hay), sonidos de muerte y daño.
- Audio: `SfxPool` (6 voces, sin asignaciones por sonido) y 6 efectos WAV sintetizados por `tools/assets/generate_audio.py` (originales, ~75 KB). Disparo, impacto, seco, recarga, muerte y daño.
- Arma: `pulse_rifle_model.tscn` generado por `tools/assets/generate_rifle_model.py` (24 piezas, 6 materiales, detalles cian emisivos); el rig carga cualquier escena de modelo, lo que permite añadir armas sin tocar el controlador. FOV del arma 42°, pose recalculada, JUMP/RELOAD reubicados.
- Escenario: cielo procedural, niebla ligera, 4 pilares, 6 barreras, 6 barriles, franjas cian, anillo central, 3 enemigos.

## Consecuencias
- (+) Cada eslabón es verificable: `_test_combat_chain` (estado + HUD + audio) y V18 (estado + imagen: 5 889 → 0 píxeles rojos tras la muerte, flash en el 49 % de la región).
- (−) El audio es provisional (sintético). El modelo del arma sigue siendo de primitivas; la P50 está pendiente de decisión de licencia (ADR-0017).
- (−) No hay proyectiles ni animación esquelética del arma: el retroceso es procedural.

## Pruebas necesarias
Suite (307 aserciones), V08/V09/V18 en escritorio, auditoría en teléfono.
