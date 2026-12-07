# ADR-0015: Viewport expandido y zona segura

- Estado: Aceptada (medida en escritorio a 2400x1080; Android pendiente)
- Fecha: 2026-12-07

## Contexto
`stretch/mode=canvas_items` con `aspect=keep` (por defecto) y base 1280x720. El teléfono de referencia es 2400x1080 (20:9).

## Problema
Con `keep` el juego ocupa un 16:9 centrado y deja barras negras. No se había confirmado en el dispositivo.

## Opciones consideradas
- `keep`: barras negras (medido: ventana 2.22, juego 1.78, ~20 % de barras).
- `keep_height` / `expand`: el viewport crece al aspecto de la ventana.
- Fijar 20:9 como obligatorio: descartado, no se asume ningún aspecto.

## Decisión
`display/window/stretch/aspect="expand"`. Nuevo `SafeArea` convierte `DisplayServer.get_display_safe_area()` a coordenadas del viewport; el HUD añade el margen seguro y los controles táctiles se colocan dentro del rectángulo seguro (posiciones normalizadas respecto a él). La cámara usa KEEP_HEIGHT: más ancho = más FOV horizontal, acotado por ADR-0014.

## Justificación
Medido con la auditoría (V15) a 2400x1080: `keep` → WARN con barras; `expand` → PASS, rect visible 1600x720 (2.22). Los controles caben en pantalla de 4:3 a 21:9 (prueba unitaria).

## Consecuencias
- (+) Sin barras negras; HUD y controles dentro de la zona segura.
- (−) Con `expand` el HUD/controles anclados a bordes se mueven con el aspecto; el contenido 3D muestra más a los lados en pantallas anchas.
- (−) El render target del arma se dimensiona al tamaño físico (ADR-0013).

## Compatibilidad
Escritorio y Android. No toca el renderer.

## Pruebas necesarias
`_test_safe_area`, auditoría V15 a 16:9, 20:9 y tamaños intermedios, y confirmación en el teléfono.
