# Informe de traspaso: FULL VISUAL AUDIT (instrumento de diagnostico permanente)

Para: ingeniero/IA que continue el proyecto. Rama: `claude/visual-audit` (parte de `integration/p0-p1-stabilization`).
ADR: `docs/architecture/ADR-0011-full-visual-audit.md`. Fecha: 2026-12-07.

## 1. Resumen ejecutivo

Se ha construido, dentro del propio APK, un instrumento que **mide** (no opina) si los defectos de aspecto/tacto
proceden de la camara, los materiales, el renderer, la entrada, la fisica o la falta de feedback. Un unico boton
**FULL VISUAL AUDIT** en el menu de pausa ejecuta 14 pruebas y genera un ZIP con capturas, mediciones, logs y
resultados por prueba. Los dos niveles que pidio el usuario estan separados de forma explicita:

- **Movimiento simulado** por interfaces internas (`apply_look`, `Input.action_press`, `HitscanWeapon.fire`, `Camera3D.fov`).
- **Imagen medida** sobre pixeles reales leidos del render target (`SubViewport.get_texture().get_image()`).
  Cada prueba guarda valor *predicho* (`unproject_position` / fisica analitica) y *medido* (imagen).

## 2. Estado y evidencias (reales)

| Hecho | Evidencia |
|---|---|
| Tests headless | `tools/ci/run_tests.sh`: **211 aserciones, 0 fallos** (suelo `min_assertions.txt` = 211; antes 144) |
| Mutation testing | 3 defectos introducidos a proposito (centroide sin +0.5, FAIL sin atribuir, imagen no SKIP en headless): **los 3 detectados**; suite restaurada en verde |
| Auditoria con render real | Ejecutada aqui con Mesa llvmpipe bajo Xvfb: capturas 1280x720 con contenido real, 14 resultados, ZIP ~734 KB |
| Android | **NO validado.** No hay dispositivo. El ZIP de escritorio es una linea base y prueba del pipeline, no evidencia de Android |
| Recuperacion del ZIP en el telefono | **Sin verificar** (ver seccion 7) |

Hallazgo de proceso: al escribir el test headless la auditoria se **colgaba** (en headless `frame_post_draw` nunca se
emite). Corregido con una espera acotada (`_after_draw`) y cubierto por test; el guard de timeout de `run_tests.sh` lo detecto.

## 3. Pruebas (id, que mide, capa sospechosa)

| Id | Prueba | Capa |
|---|---|---|
| V00 | Entorno/dispositivo (adaptador, driver, pantalla, DPI, ajustes de proyecto) | none |
| V01 | Autoprueba de captura + proyeccion de camara de referencia (9 marcadores unlit, predicho vs medido) | renderer |
| V02 | Rampa de grises/primarios unlit (tonemap, espacio de color) | renderer |
| V03 | Respuesta Lambert a la luz (0/30/60/80 grados) | material |
| V03S | Sombras con control (on/off) | renderer |
| V04 | FOV real de la camara del jugador medido en imagen + estiramiento periferico con esferas | camera |
| V05 | Convergencia de verticales (pilares) a 0/+45/-45 grados, predicho vs medido | camera/renderer |
| V06 | Cadena de mirada: 100 px -> estado interno -> giro medido en imagen; clamp +-88 | input/camera |
| V07 | Velocidad, aceleracion, parada, sprint, salto (pico, tiempo, fotografiado en el apice) | physics |
| V08 | Viewmodel: ocupacion de pantalla, recorte por plano `near`, comparativa a FOV 75/60/50 | camera |
| V09 | Feedback del disparo: logica registra (municion) vs imagen cambia (pixeles) | feedback |
| V10 | Filtrado de texturas (nearest / mipmaps / anisotropico) en suelo ajedrezado | renderer |
| V12 | La escena tal como se distribuye (`main.tscn` sin ejecutar `Game`): materiales y aspecto | material |
| V13 | Tiempo de frame durante la auditoria | renderer |

Resultado global: `PASS` / `WARN` / `FAIL`; con renderer ausente es `INCOMPLETE` (nunca PASS vacio).

## 4. Linea base medida en ESCRITORIO (llvmpipe, 1280x720; NO es Android)

**El renderer es fiel**: V01 error maximo de proyeccion 0.26 px; V02 error maximo de color 0.002; V03 Lambert dentro de 0.044 del coseno;
V03S sombra/iluminado = 0.06 con sombras y 1.0 en el control; V04 FOV medido 107.56 grados vs 107.51 esperado; V05 predicho == medido
(error de posicion 0.30 px, de inclinacion 0.10 grados). Por tanto **los defectos no son de renderizado en escritorio**: son de diseno/contenido.

| Sintoma del usuario | Prueba | Medicion | Atribucion |
|---|---|---|---|
| Perspectiva "Doom"/gran angular | V04 | FOV vertical 75 => horizontal **107.5 grados** a 16:9 (117.9 a 19.5:9, 119.2 a 20:9). Una esfera a 48 grados se ensancha x1.49 | **camera** (WARN) |
| Paredes que se inclinan | V05 | Nivelada: 0.0 grados. A +-45 grados las verticales convergen 29.7 grados; en el borde de pantalla la inclinacion es 53.7 grados (FOV 75) frente a 39.4 (FOV 50) | **camera**, fiel al modelo |
| "Brazo" raro | V08 | El arma es una **caja** que ocupa **15.1 %** de la pantalla; su punto mas cercano esta a **0.040 m** del ojo y el plano `near` es **0.050 m**: la caja queda **recortada** por la camara | **camera + contenido** (WARN) |
| Disparo sin efecto ("magia") | V09 | Municion 24 -> 23 (la logica dispara) pero **0.0000 %** de pixeles cambian en 1, 3 y 9 frames (ruido base 0.0000 %) | **feedback** (FAIL) |
| Salto bajo | V07 | Pico **1.17 m** (analitico 1.11) y 0.68 s de aire; el ojo sube de 1.58 a ~2.75 m y un marcador a 6 m solo se desplaza **12.6 %** de la altura de pantalla | **physics correcto; percepcion** (FOV + sin feedback) |
| Movimiento poco natural | V06/V07 | 100 px = 10.31 grados (un arrastre de pantalla completa de 1280 px = **132 grados**); aceleracion a 90 % en 0.20 s; parada en 0.22 s | **input** (sensibilidad alta, arranque/parada casi instantaneos) |
| Aspecto plano | V12 | 0 mallas con textura, 3 materiales para 7 mallas, luminancia media 0.19 | **material/contenido** (WARN) |
| Filtrado | V10 | Desviacion de luma al fondo: nearest 0.353 vs mipmaps 0.028: el renderer filtra bien; el juego no usa texturas | renderer OK |

Importante: son hallazgos del renderer de escritorio. En el telefono pueden diferir (otro driver GL, otro aspecto, DPI);
justo para eso existe el boton. **El siguiente paso real es ejecutarlo en el telefono y comparar el ZIP con esta linea base.**

## 5. Archivos

- `scripts/diagnostics/visual_audit.gd`: orquestador y las 14 pruebas. `image_probe.gd`: matematica de pixeles pura. `audit_report.gd`: resultados, atribucion, JSON/MD/CSV/ZIP. `audit_props.gd`: geometria, materiales y luces de referencia.
- `scripts/diagnostics/visual_audit_cli.gd` + `scenes/diagnostics/visual_audit_cli.tscn`: entrada de escritorio/CI.
- `scripts/ui/pause_overlay.gd`, `scenes/ui/pause_overlay.tscn`: boton FULL VISUAL AUDIT, miniatura y estado.
- `tools/ci/run_visual_audit.sh`; job `visual-audit` en `.github/workflows/ci.yml` (artefacto `visual-audit-desktop-baseline`).
- `tests/run_tests.gd`: 67 aserciones nuevas (ImageProbe sintetico, AuditReport y ZIP round-trip, degradacion headless, boton y reentrada).
- `ADR-0011`, `ANDROID_DIAGNOSTICS.md` (uso y como anadir pruebas).

## 6. Reglas y decisiones que debes respetar

1. Nunca presentes un valor predicho como observado: toda prueba de aspecto compara predicho vs medido.
2. Sin renderer real, `SKIP`, jamas inventar. El global sera `INCOMPLETE`.
3. La auditoria usa un `SubViewport` con `own_world_3d` y el jugador real; saca al jugador del sandbox del grupo `player`, restaura el modo de raton, libera las acciones y emite `hud_refresh_requested` al terminar.
4. `Input.action_press` real se usa para mover al jugador del sandbox; no lo hagas con el juego despausado.
5. Cualquier cambio de FOV, viewmodel, plano `near` o feedback debe volver a pasar por la auditoria y adjuntar el antes/despues.
6. Las politicas previas siguen vigentes: `.uid` se versionan; tests solo via `tools/ci/run_tests.sh`; no `godot --script`.

## 7. Riesgos y deuda

- **Android sin validar** y **retrieval del ZIP sin verificar**: `user://` en Android puede no ser accesible sin adb; la copia a Downloads puede ser rechazada por scoped storage (se registra el resultado en pantalla). Plan B: portapapeles (resumen) o adb `run-as` (ver `ANDROID_DIAGNOSTICS.md`). Si no funciona, el siguiente paso es un `ShareIntent` via plugin: no se ha hecho.
- Los bucles de pixeles en GDScript son lentos en telefonos; se limitan a ventanas y a `step`. No medido en dispositivo.
- La auditoria usa el aspecto del *visible rect* del root (con `keep` queda 16:9 aunque el telefono sea 20:9): reproduce lo que el juego dibuja, pero oculta el aspecto fisico (V00 registra ambos).
- V07: el pico medido (1.17 m) difiere 5 % del analitico (1.11) por integracion discreta; la tolerancia es 0.08 m.
- V08 mide una caja (no hay modelo de brazos); si se sustituye, los umbrales siguen siendo validos pero `has_arms_or_hands_model` esta fijo a `false`.
- Se pulsa Atras durante una auditoria: el juego se reanuda mientras sigue corriendo la auditoria (no se ha bloqueado).
- El job de CI `visual-audit` es nuevo y **su primer resultado en GitHub no esta verificado** hasta que corra.
- No se ha corregido ningun defecto del juego: solo se instrumento. Las correcciones propuestas (FOV 60-65, camara de viewmodel con FOV propio y `near` menor, fogonazo/trazador/impacto, sensibilidad tactil) **no estan autorizadas**.

## 8. Siguiente paso recomendado

1. Instalar el APK de la rama, pulsar FULL VISUAL AUDIT en el telefono y recuperar el ZIP.
2. Comparar `V00`, `V01`, `V04`, `V13` con esta linea base (adaptador, aspecto, FOV horizontal real, FPS).
3. Con el usuario, decidir y autorizar las correcciones (cada una con su ADR) y re-ejecutar la auditoria como prueba de aceptacion.


---

# Addendum: corrección visual, cámara y feedback (rama `claude/fps-visual-fixes`)

## Diagnóstico inicial (auditoría en teléfono Xiaomi 23021RAA2Y)
El renderer es fiel (predicho = medido). Defectos de diseño: V08 arma recortada por el near plane (~15 % de pantalla); V09 disparo sin feedback (0 píxeles); FOV 75° vertical = 107.5° h (119° a 20:9); mirada táctil ~132° por barrido; controles solapando el arma; escenario sin texturas; viewport 16:9 con `keep` (barras negras en 20:9, confirmado midiendo 2400×1080).

## Cambios por fase (un commit cada una, revertibles)
| Fase | Commit | Resumen | ADR |
|---|---|---|---|
| A | 5e290db | Feedback de disparo: fogonazo, retroceso, trazador, impacto, seco/recarga distinguidos; pooling; señales `fired/dry_fired/reloaded` | 0012 |
| B | 70e38cb | Cámara de arma independiente (SubViewport transparente, FOV 50, near 0.02) | 0013 |
| C | 90313a5 | `FovMath`, `GameSettings`; FOV 60° vertical, acotado a 100° h por aspecto | 0014 |
| D | 5f5073e | `stretch/aspect=expand`, `SafeArea` en HUD y controles, V15 | 0015 |
| E | 0ff70d5 | `TouchLook` (grados por altura de pantalla, X/Y separados, sin aceleración, suavizado off), toques cancelados, V16 | 0016 |
| F | 4c06ea4 | Texturas procedurales triplanares, 4 cajas | 0017 |
| P | último | `PerfStats`/`PerfMonitor`/sonda de juego | 0018 |

## Pruebas
- Suite: 281 aserciones, 0 fallos (suelo `min_assertions.txt` = 281; antes 235).
- Auditoría de escritorio (GL por software): 16 resultados, V08 PASS, V09 PASS, V04/V05/V06/V07 PASS, V14 (FOV 60/65/75 a 16:9 y 20:9) PASS, V15 PASS a 2400×1080 con `expand` (WARN con `keep`: barras ~20 %), V16 PASS.
- CI de GitHub (Godot CI) y APK (`Android APK`) en verde para esta rama.
- Rendimiento en juego (llvmpipe, NO Android): 19.4 FPS a 720p y 8.5 FPS a 1080×2400; el rig del arma cuesta ~15 %; render del arma limitado a 1280 px.

## Límites pendientes (no se declaran resueltos)
1. **Nada de esto está validado en Android.** Falta ejecutar FULL VISUAL AUDIT en el teléfono con el APK nuevo y leer `perf.summary` del log.
2. Coste de relleno del SubViewport del arma en Adreno 610 sin medir.
3. Valores por defecto de FOV (60) y sensibilidad táctil (67°/54° por altura) son estimaciones; no hay UI de ajustes.
4. El arma sigue siendo geometría provisional. El modelo P50 aportado por el usuario no se incluyó: licencia prohíbe redistribuir archivos originales y el repositorio es público; el GLB subido está truncado y usa Draco; 57k triángulos y texturas 4K requieren reducción.
5. Cielo/techo negro en la arena; sin audio de armas (no existe infraestructura de audio).
