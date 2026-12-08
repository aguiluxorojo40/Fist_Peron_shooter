# ADR-0004: Entrada táctil multiplataforma

## Estado

Implementado en la rama `feat/android-touch-controls`; pendiente de validación CI y dispositivo físico.

## Contexto

El primer vertical slice utilizaba exclusivamente teclado y ratón. Duplicar el movimiento, el disparo o la lógica de cámara para Android produciría comportamientos divergentes y acoplaría el gameplay a la interfaz.

## Decisión

- Mantener `InputMap` como contrato común de entrada para escritorio y móvil.
- Implementar una capa táctil independiente en `MobileControls`.
- Traducir joystick, botones y gestos multitáctiles a las mismas acciones `move_*`, `jump`, `sprint`, `fire` y `reload`.
- Compartir la rotación de cámara mediante `PlayerController.apply_look()`.
- Activar la capa solo en dispositivos con soporte móvil o pantalla táctil.
- Mantener la FSM y los sistemas de movimiento/armas independientes de la plataforma.

## Consecuencias

- La lógica de juego no necesita bifurcaciones Android/escritorio.
- Se admiten varios dedos simultáneos para mover, mirar y accionar botones.
- Las posiciones actuales de los controles son proporcionales al viewport.
- La ergonomía, safe areas, escalado fino y sensibilidad deben verificarse en dispositivos reales antes de declarar Android listo.
- La exportación APK y las pruebas automatizadas de entrada táctil permanecen como validaciones obligatorias.
