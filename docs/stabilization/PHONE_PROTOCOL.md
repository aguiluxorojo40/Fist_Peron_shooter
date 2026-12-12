# Protocolo de validación física (APK D) — solo con el teléfono

Requisitos: la APK D instalada **encima** de la APK C (misma firma; no desinstalar). Sin PC, sin ADB, sin Internet.
Registrar cada paso como OK / FALLA + captura de pantalla.

## 0. Antes de instalar
- Abrir la APK C, ejecutar una auditoría o recordar que existen `Download/FPS/visual_audit/VA001…` (historial previo). Anotar cuántos archivos hay en `Download/FPS/`.

## 1. Instalación y datos
1. Instalar la APK D sobre la C. Debe ofrecer "Actualizar", no "Instalar". (Si pide desinstalar: la firma no coincide → PARAR y avisar.)
2. Abrir el juego. Menú de pausa → Diagnóstico → Archivos e historial: deben seguir las auditorías anteriores (VA001…). Ninguna desaparece ni cambia de número.

## 2. Navegación (30 s)
3. Pausa → Diagnóstico: el botón **Atrás** se ve siempre arriba, sin desplazarse.
4. Entrar en cada tarjeta (Auditoría, Archivos, Estado, Avanzado): Atrás vuelve a la pantalla de diagnóstico; Atrás otra vez al menú de pausa; otra vez al juego.
5. Gesto/botón Atrás de Android en cada pantalla: hace lo mismo que el botón Atrás de la pantalla (nunca cierra la app ni pausa a la vez).
6. Archivos e historial: **tocar** una fila la selecciona (antes no respondía).

## 3. Rendimiento real (lo más importante)
7. Jugar **2 minutos seguidos** moviéndote, saltando y disparando, sin pausar ni salir de la app.
8. Pausa → Diagnóstico → Auditoría visual → **Diagnóstico completo (1 botón)**. Esperar a que termine (varios minutos; se puede cancelar con "Cancelar tarea").
9. Al acabar debe mostrar los 9 pasos. Anotar el veredicto de cada uno (ENV, STORAGE, PERF, VISUAL, MECH, ENGINE, REPORT, EXPORT, PRESENT):
   - STORAGE debe ser PASS (autoprueba MediaStore).
   - PERF debe indicar "antes de la interrupción" si se cortó por la pausa, con los P95/P99 reales. Un FAIL aquí es un dato, no un error del diagnóstico.
   - Un paso sin evidencia sale SKIP y el global INCONCLUSIVE: es correcto, no un fallo.
10. Repetir el paso 8 **sin** jugar antes: PERF debe salir SKIP con los segundos que faltan, nunca PASS.

## 4. Exportación
11. Abrir con un gestor de archivos `Download/FPS/diagnostics/`: hay un `DIAGnnn.zip` nuevo; abrirlo: contiene `REPORT.md`, `steps.json`, `audit/…zip`, `device.json`.
12. En la app: Archivos e historial → seleccionar el DIAG → **Compartir**: Android abre el selector (la app dice "solicitud enviada", no "hecho").
13. "Verificar archivos existentes": todo verificado. Borrar un archivo desde el gestor y repetir: debe marcar "falta" y permitir reintentar.

## 5. Interrupciones
14. Lanzar el diagnóstico completo y a mitad pulsar Inicio (minimizar) 10 s y volver: la app sigue, el diagnóstico continúa o queda cancelado de forma limpia (sin pantalla congelada ni panel duplicado).
15. Rotar el teléfono / girar la pantalla dentro del menú: Atrás sigue visible.

## 6. Enviar de vuelta
- El `DIAGnnn.zip` más reciente de `Download/FPS/diagnostics/` y capturas de los pasos 3, 8 y 9.
