# Informe de estabilización P0 — diagnósticos, navegación y exportación

Rama: `fix/diagnostics-stabilization` (desde `bb6fc6d`). No se fusionó ningún PR; `main`, `develop` y la rama X no se tocaron. **No se ha compilado ni lanzado ninguna APK firmada.** No se declara estabilidad: lo verificado y lo no verificado están separados abajo.

## 1. Matriz PASS / FAIL / NOT TESTED

Entorno de las pruebas: Godot 4.7.2 en Linux (headless para lógica; Xvfb + Mesa llvmpipe para render real). Ninguna prueba se ejecutó en el OPPO ni en un emulador Android.

| Área | Resultado | Evidencia |
|---|---|---|
| Navegación: Atrás visible fuera del scroll, Android Back y Escape por el mismo controlador, submenú→padre, una sola pantalla, sin paneles duplicados | PASS (escritorio, eventos táctiles/teclado reales inyectados) | `tests/navigation_ui_tests.gd`, 1753 aserciones |
| Geometría 480×270, 1280×720, 1600×720, 2400×1080, 1024×768 | PASS | idem |
| Historial con 0 y 1000 entradas, pulsaciones rápidas, cierre durante tarea | PASS | idem |
| Toque en la lista del historial | PASS tras corregir D16 (era FAIL real) | mutación `stock_itemlist_no_touch` KILLED |
| Máquina de 13 estados de tarea, datos del servicio real, sin porcentajes inventados | PASS | `tests/stabilization_tests.gd` |
| Trabajos duplicados, un trabajo a la vez, `get_status()` nunca bloquea (<80 ms) | PASS | idem |
| Cancelar durante copia, salir del árbol durante un trabajo, selftest serializado | PASS | idem |
| Sin espacio / fallo de índice / diario no guardable / diario corrupto (`.corrupt`) | PASS | idem |
| Borrado o modificación externa (`public_missing`, `public_modified`) | PASS | idem |
| Origen ambiguo, procedencia (sintético A→B, ZIP válido ≠ auditoría completa), portapapeles sin ruta privada | PASS | idem |
| ZIP atómico, nombres únicos, directorios ausentes | PASS | idem |
| Auditoría: ERROR/CANCELLED, tiempo límite por paso, cancelación, V19 aislamiento | PASS (lógica); límite: el tiempo límite solo actúa en los puntos `_grab`/`_physics_frames` | idem |
| Perfilador G1–G6 decisivos, G7 informativos, G8 NOT_MEASURED | PASS con vectores calculados a mano | idem |
| Esquema de resultados: PASS sin evidencia → SKIP; ausencia nunca PASS | PASS | idem |
| Diagnóstico completo de 9 pasos (cancelación, reentrada, fallos por paso) | PASS con colaboradores falsos; **NOT TESTED** con la auditoría real encadenada | idem |
| Secuencias aleatorias con semilla + invariantes (semillas 11, 4242, 90210, 20260101) | PASS | idem |
| Resistencia: 60 diagnósticos, 25 verify/selftest, 40 auditorías exportadas sin crecimiento de nodos/huérfanos | PASS | `_t_endurance` |
| Mutaciones | 36 mutaciones, 36 KILLED, 0 BROKEN (34 en la pasada completa + 2 corregidas y re-ejecutadas) | `tools/ci/mutation_tests.py` |
| Suite completa | PASS: 5541 aserciones, 0 fallos (suelo CI 5500) | `tools/ci/run_tests.sh` |
| Auditoría real (render software) | PASS: 20 resultados, V17 SKIP (necesita ≥115 s de juego), V19 PASS | `tools/audit/run_audit.tscn` |
| Capturas reales | PASS (render software, 1280×720 y 1600×720, 7 pantallas) | `tools/screenshots/tour.tscn`, subidas por CI como artefacto |
| Plugin nativo Java, MediaStore, compartir/abrir carpeta en Android | NOT TESTED en esta fase (sin cambios en Java; CI `android-plugin.yml` no se ha ejecutado sobre esta rama) | — |
| Minimizar/recuperar foco con exportación en curso en dispositivo | NOT TESTED (lógica del navegador probada en escritorio) | — |
| Reinicio de la app durante exportación (diario pendiente) | NOT TESTED como prueba de proceso; el diario atómico y la reanudación se prueban a nivel de servicio | — |
| Memoria en sesión larga en dispositivo, 3 auditorías reales consecutivas | NOT TESTED | — |
| Rendimiento real G1–G8 en el OPPO | NOT TESTED | — |

## 2. Archivos modificados / creados respecto a `bb6fc6d` (SHA-256 del contenido actual)

```
f26b03a4a8bccdb1d5f366c2fc769bd8387c154ed741bb8338ecbbeffdb07940  .github/workflows/ci.yml
a2c58855b7f492abba359e4a1ab72d79da14b131d575c8f625d0eb9812a8adaa  docs/stabilization/defect-inventory.md
95d2121ab71d72e69f93d11e98fd91668f8632e59dcd6dc384e6f08bf3b39b4d  not_writable/x.zip
70df541795ff9a6a3801185cb123278fff206e43c23acc4625d06f03ce78182a  project.godot
ed05f325f53e1eef1713887a730ec57308b90bd55b064e714e21af0e43da2a8f  scenes/ui/pause_overlay.tscn
06d6b03cf404456984440b4c9e4f735044b81157f069d1b23c8a715d630abc67  scripts/core/app_lifecycle.gd
cb5e70eb566b3ffd90eafc7c1c3e5e7e0a042872c2c49a311b2ac318ae3718aa  scripts/core/navigation_controller.gd
34d7a5a385cdf77dc6fd652902cced7d76e1855951c0468d2eda2d89319d409a  scripts/core/perf_monitor.gd
93ee2f3569a1d1d8ae1a16fe88981e0110dbca7ed36c72d25e5abd5848859e78  scripts/diagnostics/audit_report.gd
e6111edf79ad13ec48a116cdf25aed1cd8005605ce1c46eaf9cb1549e5be9986  scripts/diagnostics/core/diagnostic_orchestrator.gd
81d9db5b6ca5b61f8bdc9f2de1454b8705f0aefbf3ddc5a702741bc3d83238d3  scripts/diagnostics/core/diagnostic_result.gd
680c558c7dad31a3f1aa14c7c4b26cd55ae919b00111f5e67a2dbf232445cefd  scripts/diagnostics/core/gameplay_validator.gd
d44e43e031d3ecf25cb71201603c4b6d70d6b1d63c1378ab1bff52131da9e237  scripts/diagnostics/core/performance_profiler.gd
fc86d0cb9625b2faf43248b6e330451a9f0243b76854a157a764d4d8d990afd1  scripts/diagnostics/core/runtime_monitor.gd
bb362569c5fc0c0ffde220767d2926016c24c9d7b23c16a88f56a9ccb3d99f6b  scripts/diagnostics/export/diagnostic_export_service.gd
5d32f7e271d35e2d2a1a8039955ad20c3f3dc1730a4532ca562c084b55e3f41d  scripts/diagnostics/export/diagnostic_tools.gd
34aa9742c5a539e6dd6fec77a27f909d1ea9c3ad1ffcf2a6a76405fb9251ddb4  scripts/diagnostics/export/export_journal.gd
385db4bf166c6f0899ec0e6c5b069254025841c85c259d5b3af3e65c3f024ec6  scripts/diagnostics/visual_audit.gd
85c033e31d98339c0f5ed4f6e7ccad85528b239c9cdd66dc32baa8ec932cad9c  scripts/ui/diagnostics_panel.gd
39a074ca5cca688084d1d2a3d9f985ab44a9b9b1eb858c08796ac440d9b2f58a  scripts/ui/pause_overlay.gd
c9cb353f2bba139a04593752568853fa6f79b3d83b8fd5a4f88d3c2a61060910  scripts/ui/touch_item_list.gd
b95d9b8bcf1309c1ad015d6f535f8967b5ca534e063e6c9fbd0a5b323648998a  tests/diagnostic_export_tests.gd
28bf18a211574e32a7b59542a2e70f6274961f6c370c6fc9529e77b74a81724c  tests/navigation_ui_tests.gd
6d1e95e2d837ae069dc1337f8c9e9a4824ee263fe9ef7f920e4e291d4c4f5bd5  tests/run_tests.gd
7deb5c9893574f512d71e16ff76550cc41d89050a3070c1e0f73c2f4f73dfccd  tests/stabilization_tests.gd
98785cb60f5ac43458128024895849fe4bb6300645dd325925ded11c28fa7e24  tools/audit/run_audit.gd
c33263315916e966bce10dba12efcbd8c5e85a72ac0651dd722d95619a293cb3  tools/audit/run_audit.tscn
8666d4223a3433f36c506421682f6869e77a3865a6b0fcf98ca685344f578bd8  tools/ci/min_assertions.txt
af8f9fe0dd6ba83381ccd471f3ebb08cbbbb8262ba1c5eb5aa4485c8435fdd74  tools/ci/mutation_tests.py
ca361504d72242244852b692012e4e5f7f11ce3b8e84c7063106e15194d8d09e  tools/screenshots/tour.gd
f5be83e51f8314bed20ee31e853a6ec4779852c9ee37976a9c3fee1d4cca8e39  tools/screenshots/tour.tscn
1a6616ac5a67ffdd8dcd70c13c8b28b65f2bd698eeb64484ef50e1309c69e2da  docs/stabilization/architecture.md
```

## 3. Problemas abiertos

1. El tiempo límite de pasos de la auditoría no puede interrumpir un paso bloqueado fuera de `_grab`/`_physics_frames`.
2. V09 no usa aleatoriedad (reproducible por construcción, pero no explora casos); las `measurements` de los pasos siguen siendo de formato libre.
3. V17 y el paso PERF exigen ≥115 s de juego continuo; si no, el diagnóstico completo queda INCONCLUSIVE (por diseño).
4. Los eventos de foco/perfil no se inyectan aún en la serie de `PerfMonitor`; solo la pausa y el calentamiento cortan el segmento.
5. Incidente registrado previo (sin tocar): perfil HIGH ≈ 18,86 FPS.
6. Aviso al salir de Godot: "9 ObjectDB instances leaked" (eran 7 antes de esta fase); procede de fixtures de pruebas, no de la ejecución del juego; no investigado a fondo.
7. El diagnóstico completo con la auditoría real y el export Android real no se ha ejecutado de extremo a extremo.
8. CI: `ci.yml` ahora corre en esta rama y sube capturas; `android-plugin.yml` solo se activa en `feat/diagnostic-export`.

## 4. Plan breve de validación en el OPPO (tras autorización de APK)

1. Instalar sobre la versión actual (misma firma `4D9D3B44…3030`; `adb -s e330babd`); comprobar que los datos e historial siguen.
2. Abrir Diagnóstico: Atrás visible; Atrás/gesto Android/Escape; minimizar y volver con una tarea en curso.
3. Historial: tocar entradas (D16), exportar, verificar, borrar un archivo de Descargas y verificar de nuevo.
4. "Diagnóstico completo" tras ≥2 min de juego; comprobar PERF (G1–G6), auditoría, ZIP exportado y su SHA.
5. Compartir / abrir carpeta (mensaje "solicitud enviada", no "hecho").
6. Capturas reales del móvil de cada pantalla; log y ZIP de vuelta para revisión.

## 5. Conservación de datos y firma

- Sin cambios en `android_plugin/`, `addons/fps_export/`, keystore, secretos ni `tools/ci/signing_cert_sha256.txt`.
- El diario se migra sin perder entradas; un diario corrupto se conserva como `<ruta>.corrupt` y existe `.bak`; no se borró ni renumeró ningún diagnóstico existente (VA001–VA006 intactos).
- No se lanzó `android-apk.yml`; no hay APK nueva.

## 6. Informe de relevo (siguiente ingeniero)

- Punto de entrada UI: `scripts/ui/diagnostics_panel.gd` (`ACTIONS`/`action_state` son la matriz de botones). Navegación: `scripts/core/navigation_controller.gd` (autoload `Navigator`).
- Servicio: `scripts/diagnostics/export/diagnostic_export_service.gd` (todas las operaciones devuelven `{accepted, task_id, reason}`).
- Nuevo: `scripts/diagnostics/core/*` (orquestador, perfilador, validador de mecánicas, monitor de errores, esquema de resultados).
- Pruebas: `TEST_ONLY=export|native|stab|nav` + `tools/ci/run_tests.sh`; mutaciones: `GODOT_BIN=… python3 tools/ci/mutation_tests.py`.
- Trampas de Godot: ver defect-inventory; en especial `ItemList` y toque, `JSON.new().parse`, `preload` para clases nuevas, y grep de `SCRIPT ERROR` (un error de parseo devuelve rc=0).
- Siguiente: ejecutar el diagnóstico completo en el OPPO, conectar eventos de foco a `PerfMonitor`, ejecutar `android-plugin.yml` sobre la rama.
