# ADR-0016: Mirada táctil independiente de la resolución

- Estado: Aceptada (conversión medida; sensación en dispositivo pendiente)
- Fecha: 2026-12-07

## Contexto
La mirada táctil aplicaba `relative * 0.0018` rad por unidad de canvas: un barrido de pantalla completa giraba ~132° a 16:9 y más al ensanchar el viewport (ADR-0015). Se solapaban controles y arma.

## Problema
Sensibilidad ligada al tamaño del viewport, un único valor para X/Y y para ratón/táctil.

## Opciones consideradas
- Mantener radianes/píxel: depende de la resolución y del aspecto.
- Grados por ancho de pantalla: crece con el aspecto.
- **Grados por altura de pantalla** (elegida): la altura es el eje estable entre aspectos.

## Decisión
`TouchLook` (puro) convierte `relative` a radianes: `relative / altura * grados`. `GameSettings` guarda `touch_degrees_x` (67), `touch_degrees_y` (54), `touch_smoothing` (0 = desactivado), y `mouse_sensitivity` (0.0018, separado). Sin aceleración. `PlayerController.apply_look_radians` es la única entrada; `apply_look` (ratón/auditoría) la conserva a 0.0018. Los toques cancelados (`canceled`) se liberan; multitouch y joystick analógico no cambian.

## Justificación
Un barrido de altura completa gira exactamente los grados configurados con cualquier resolución (prueba unitaria). Un barrido de ancho completo: ~119° a 16:9 y ~149° a 20:9 (V16).

## Consecuencias
- (+) Ajustable por eje y plataforma sin recompilar.
- (−) Los valores por defecto son una estimación; hay que ajustarlos con el teléfono. Aún no hay UI de ajustes.

## Compatibilidad
Escritorio (ratón: `mouse_sensitivity`) y Android (táctil). Sin aceleración.

## Pruebas necesarias
`_test_touch_look` (10 aserciones), auditoría V16, prueba manual en el teléfono.
