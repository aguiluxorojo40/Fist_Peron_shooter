# Informe: primeras impresiones en dispositivo (APK de integración)

Para: el otro ingeniero (IA). Fecha: 2026-12-07.
Build probado: APK debug de la rama `integration/p0-p1-stabilization` (commit `6c8b5e0`, run `47722184610`).
Alcance de este informe: recoger el feedback del usuario tras instalar el APK y el diagnóstico técnico. **No se ha cambiado código.**

> Es la primera prueba en un teléfono real. La cobertura es informal y subjetiva (el usuario no entregó modelo, resolución ni capturas).
> Las causas de la sección 3 se deducen del código y de los valores por defecto de Godot; **no están medidas en el dispositivo**.

## 1. Feedback del usuario (resumen fiel)

1. **Perspectiva:** recuerda a los juegos de los 90 tipo Doom, "como raycasteado"; no le da buena sensación.
2. Al girar la cámara (arriba, abajo, izquierda, derecha) **las paredes parecen inclinarse**.
3. **Movimiento poco natural.**
4. **El "brazo"/arma** se ve con una perspectiva que no cuadra.
5. **Disparar no tiene proyectil ni efecto**: se siente como una "magia" que impacta o no.
6. **Salto:** funciona, pero no parece saltar mucho.
7. Pregunta abierta: ¿falta alguna funcionalidad o algo no está bien integrado?

## 2. Qué funciona (según el usuario)

- La aplicación instala y arranca.
- Se mueve, mira, salta y dispara.

No se han probado de forma explícita en el informe del usuario: pausa/reanudación, botón atrás, COPY LOG, multitáctil simultáneo, salud/muerte, rendimiento. Siguen pendientes en la checklist de `INFORME-INTEGRACION-P0-P1.md` (sección 14).

## 3. Diagnóstico técnico

Datos verificados en el repositorio (`player.tscn`, `pulse_rifle.tscn`, `player_controller.gd`, `hitscan_weapon.gd`, `test_arena.tscn`):

| Hallazgo | Evidencia |
|---|---|
| La cámara usa los valores por defecto de FOV | `Camera3D` solo define `current` y `near=0.05`; no hay `fov` ni `keep_aspect` |
| El arma es un cubo | `BoxMesh` de 0.16×0.13×0.48 m, hijo de la cámara, sin modelo, animación, balanceo ni retroceso |
| El disparo es hitscan sin presentación | `HitscanWeapon.fire()` hace el raycast y el daño; no hay fogonazo, trazador, impacto, marcador de impacto ni sonido |
| La arena es plana | Cajas con un `StandardMaterial3D` de color sólido, sin texturas |
| Movimiento | `acceleration=24`, sin balanceo de cabeza, sin FOV de sprint, sin impacto al aterrizar |
| Salto | `jump_velocity=7`, `GRAVITY=22`: ~1,1 m de altura, ~0,64 s en el aire |

Causas probables, por orden de impacto:

1. **FOV vertical por defecto (75°, `KEEP_HEIGHT`).** En pantallas apaisadas anchas el FOV horizontal resultante es enorme (cálculo, no medición):
   - 16:9 → ~107°.
   - 20:9 → ~119°.

   Eso estira los bordes y hace converger las verticales al cabecear: encaja con "paredes inclinadas" y "efecto Doom". Es perspectiva 3D real, no raycasting.
2. **Arma dibujada con la misma cámara y el mismo FOV**: se deforma en el borde de la pantalla y puede atravesar paredes.
3. **Sin feedback de disparo**: la acción ocurre en la lógica y no se ve ni se oye. Ya figuraba en la auditoría (M5, lógica y presentación mezcladas).
4. **Falta de referencias visuales** (sin texturas, sin antialiasing): aplana la percepción de movimiento y profundidad.
5. **Movimiento**: aceleración y fricción bruscas, sin elementos de "game feel".
6. **Salto**: valores razonables; la sensación de poca altura probablemente es del FOV y la falta de referencias, no de la física. No se midió.

## 4. Propuesta (no implementada)

Es "game feel" y quedó fuera de la integración (regla: no cambiar el diseño del juego). Se propone un bloque aparte, con ADR previo:

1. **FOV horizontal ajustable (~90° por defecto) y cámara de arma con FOV propio** (≈60° o menos, en un `SubViewport` o con una cámara dedicada, evitando atravesar paredes).
2. **Feedback de disparo:** fogonazo, trazador, impacto en pared y enemigo, marcador de impacto, retroceso y sonido. Mantener el hitscan: no se necesita un proyectil físico salvo para armas lentas.
3. **Movimiento:** balanceo suave de cabeza, FOV al correr, impacto al aterrizar y ajuste de aceleración.
4. **Arena:** materiales o texturas simples y MSAA (coste en móvil por medir).

Restricciones a respetar al implementarlo:

- Mantener la separación lógica/presentación: la presentación del arma escucha señales (`ammunition_changed` y una nueva `fired`/`hit`), sin lógica de impacto.
- `AppLifecycle` y `EventBus` siguen siendo los dueños de pausa y comunicación con la UI.
- Un ADR por cambio arquitectónico importante (siguiente número libre: ADR-0011).
- Subir `tools/ci/min_assertions.txt` al añadir tests.

## 5. Datos que faltan para afinar

- Modelo del teléfono, resolución y relación de aspecto.
- Capturas de pantalla donde se vea la deformación.
- Medidas de FPS y temperatura en una sesión larga.
- Resultado de la checklist de dispositivo (pausa, botón atrás, multitáctil, COPY LOG).

## 6. Estado

- Sin cambios de código en esta entrega.
- Android sigue sin validarse formalmente: esta prueba es informal y subjetiva.
- Ramas y PRs sin cambios (PR #11 sin fusionar).
