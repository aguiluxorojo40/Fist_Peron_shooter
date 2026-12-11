# Inventario de defectos — estabilización de diagnósticos (base bb6fc6d)

Reproducidos con una escena headless temporal (Godot 4.7.2) sobre la base `bb6fc6d`.
Estado: R = reproducido, C = hallado por lectura de código (se cubre con prueba al corregir).

| Id | Estado | Defecto | Causa raíz | Corrección prevista |
|----|--------|---------|-----------|---------------------|
| D01 | R | Botón CERRAR fuera de la pantalla (rect y=809..873 con viewport lógico 720) | Es el último hijo del VBox dentro del ScrollContainer; el ItemList expand-fill captura los arrastres táctiles | Cabecera fija con Atrás fuera del scroll |
| D02 | R | Escape / Atrás de Android con Diagnóstico abierto alterna la pausa del juego y deja el panel vivo | `AppLifecycle` enlaza Atrás a `toggle_pause()` sin consultar a nadie; el panel no procesa `ui_cancel` | `Navigator.handle_back()` único |
| D03 | R | `get_status()` bloquea el hilo principal 679 ms | `_register` hace E/S del backend (`_find_public_duplicate`) y `journal.save()` con `_mutex` tomado | E/S fuera del mutex |
| D04 | R | 5 pulsaciones de "exportar todo" dejan 5 trabajos en cola | Sin coalescencia de trabajos idénticos | Coalescer / rechazar |
| D05 | C | `Thread.start()` sin comprobar; `_busy` puede quedar en true para siempre | `_pump` ignora el error | Comprobar y recuperar |
| D06 | C | Segundo selftest sobrescribe el Thread; nunca se hace `wait_to_finish`; callback sobre nodo liberado | Hilo en el panel sin guardia | Selftest único, limpieza en `_exit_tree` |
| D07 | C | `journal.save()` falla en silencio | Retorno ignorado en `_mark/_register/set_hold` | Registrar y exponer `journal_error` |
| D08 | C | `describe_origin` ambiguo con importaciones del mismo nombre | Coincide solo por nombre de fichero | Coincidir por SHA |
| D09 | C | Verificación obsoleta si el archivo se borra/modifica fuera | Solo se guarda `dest_sha` | Acción "verificar existentes" |
| D10 | C | `create_diag_bundle`/`snapshot_log` sobre directorios inexistentes | `get_files_at` sin guardia | Guardia `dir_exists_absolute` |
| D11 | C | `_diagnostics` de PauseOverlay nunca se limpia al liberarse el panel | `closed` no conectada | Gestión por Navigator |
| D12 | C | El portapapeles incluye la ruta privada del ZIP | Texto `"…\nZIP: <zip_path>"` | Ruta pública si confirmada, si no "exportación pendiente" |
| D13 | C | Mezcla ES/EN en el panel | Cadenas heterogéneas | Unificar en español |
| D14 | C | Botones A→B siempre visibles | Sin modo desarrollo | Solo con modo interno |
| D15 | C | Sin estado observable de tarea | Solo `changed` genérico | Máquina de estados de tareas |
| D16 | R | La lista de historial no respondía a toques en el móvil | `ItemList` estándar ignora `InputEventScreenTouch` con `emulate_mouse_from_touch=false`; descubierto al inyectar eventos táctiles reales | `TouchItemList` (toque = seleccionar, arrastre = desplazar) |
| D17 | R | V19 (aislamiento) fallaba falsamente (`mouse_mode` 0→2) | Se comparaba el estado antes de restaurar entradas/ratón | Restaurar primero, comparar después |
| D18 | R | Un `cancel()` previo a `run()` se perdía | `run()` reiniciaba el indicador al empezar | Reiniciar al terminar |
| D19 | R | La auditoría no distinguía ERROR/CANCELLED ni dejaba tiempo límite por paso | Solo PASS/WARN/FAIL/INFO/SKIP | Veredictos ERROR y CANCELLED, `step_timeout_ms`, `cancel()` |
| D20 | R | Nombres de ZIP con sello de 1 s podían colisionar; escritura de ZIP sin comprobar ni atómica | `Time` en segundos, `ZIPPacker` sin comprobar | `unique_path` (ms + contador), `write_zip_atomic` |
| D21 | R | Texto "18 pruebas" fijo en la pantalla de auditoría (ya son 20) | Cadena literal | Sin número fijo |
