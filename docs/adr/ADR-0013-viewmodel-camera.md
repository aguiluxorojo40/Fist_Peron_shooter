# ADR-0013: Cámara de arma independiente (viewmodel)

- Estado: Aceptada (desktop validado; Android pendiente de auditoría en dispositivo)
- Fecha: 2026-12-07

## Contexto
La auditoría V08 mostró el arma recortada por el near plane de la cámara del mundo (near 0.05): una cuña blanca de ~15 % de la pantalla.

## Problema
El arma compartía cámara, FOV y near plane con el mundo. Acercar el near plane del mundo degrada la precisión de profundidad de toda la escena (Adreno 610, depth 16/24 bit).

## Opciones consideradas
1. Reducir `near` de la cámara del mundo: afecta z-fighting en todo el mundo.
2. Alejar el arma: se ve minúscula y atraviesa paredes igualmente.
3. Segunda cámara en un `SubViewport` transparente compuesto sobre el mundo (elegida).
4. Segunda cámara con `cull_mask` y mismo viewport: Godot 4 no permite dos cámaras con depth clear en un mismo viewport en Compatibility.

## Decisión
`ViewModelRig` (CanvasLayer capa 0, bajo HUD y overlay de pausa) contiene un `SubViewport` (own_world_3d, fondo transparente) con `WeaponCamera` (FOV 50, near 0.02, far 4), luz propia y `WeaponViewModel`. `WeaponPresentationController` ajusta la resolución del render target al tamaño físico (máx. 1920 px), aplica bob/salto y entrega al `WeaponFeedbackController` el pivote de retroceso y el cañón. La lógica (`HitscanWeapon`) no cambia.

## Justificación
FOV, near, posición y escala del arma pasan a ser independientes del mundo. El arma nunca atraviesa geometría. El renderer no se modifica.

## Consecuencias
- (+) V08 PASS: despeje 0.38 m sobre near 0.02, sin solape con controles a 16:9 ni 20:9.
- (−) Un render target extra a resolución física: coste de relleno en Adreno 610 sin medir (ver ADR-0018, telemetría).
- (−) Trazadores/impactos se proyectan desde la cámara del mundo vía `_world_muzzle_point`.
- El arma real es provisional (cajas); la pose deja el cañón visible pero corto.

## Compatibilidad
Desktop y Android (Compatibility). HUD (capa ≥1) y pausa (capa 10) quedan por encima. Botón JUMP movido a (0.73, 0.60) y RUN a (0.33, 0.87) para no solapar el arma.

## Pruebas necesarias
`_test_viewmodel_rig` (8 aserciones), auditoría V08/V09 en 16:9 y 20:9, y auditoría en teléfono (pendiente).
