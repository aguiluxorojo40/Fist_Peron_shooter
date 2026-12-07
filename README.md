# Fist Peron Shooter

FPS modular en Godot Engine 4.7.2 Stable y GDScript. La rama de integración contiene el primer vertical slice jugable: arena 3D, jugador en primera persona, locomoción FSM, arma hitscan, enemigo de entrenamiento y HUD reactivo.

## Requisitos

- Godot Engine 4.7.2 Stable (versión estándar).
- Plantillas oficiales de exportación 4.7.2 para exportar localmente a Android.

## Ejecutar

Abrir `project.godot` con Godot 4.7.2 y ejecutar la escena principal.

## Controles de escritorio

| Acción | Control |
|---|---|
| Movimiento | WASD |
| Mirar | Ratón |
| Saltar | Espacio |
| Correr | Mayús |
| Disparar | Botón izquierdo |
| Recargar | R |
| Liberar/capturar ratón | Escape / clic |

## Arquitectura

- `PlayerController`: orientación de cámara, input, movimiento físico y salud.
- `StateMachine`: estados `Idle`, `Moving` y `Airborne`.
- `HitscanWeapon`: cadencia, munición y consultas de impacto.
- `TrainingDummy`: persecución, ataque a corta distancia y salud.
- `HUD`: observa señales de salud y munición.
- `GameState`, `EventBus`, `SceneManager`, `SaveManager`: servicios globales de runtime.

Los sistemas específicos de entidades permanecen locales; el EventBus no sustituye señales directas. La arena y sus modelos son blockout geométrico, no arte final.

## CI y Android

Cada PR y push a `main`/`develop` valida importación, pruebas headless y arranque. El editor Godot y los recursos importados se almacenan en caché por versión y huella de fuentes.

La exportación Android debug está separada de CI y se ejecuta manualmente o por etiqueta de versión. Todavía debe validarse de extremo a extremo. La capa táctil ya está integrada en la escena del HUD: joystick analógico, arrastre de cámara multitáctil y botones de disparo, salto, sprint y recarga. Se activa en dispositivos Android/iOS o con pantalla táctil. La exportación y la experiencia en dispositivo real siguen pendientes de validación; el HUD adaptativo y las pruebas de interacción Android son el siguiente bloque.

## Flujo Git

- `main`: estable.
- `develop`: integración.
- Trabajo en ramas `feat/*`, `fix/*`, `test/*`, `docs/*`, `ci/*`.
- No se fusiona sin revisión y validaciones correctas.

No se ha asignado una licencia al proyecto.
