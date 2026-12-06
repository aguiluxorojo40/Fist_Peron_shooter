# Fist Peron Shooter

FPS 3D modular construido con **Godot Engine 4.7.2 Stable** y GDScript tipado. El proyecto prioriza sistemas desacoplados, FSM independientes, rendimiento medible y una canalización reproducible de validación y exportación Android.

## Requisitos

- Godot Engine 4.7.2 Stable (versión estándar, no .NET).
- Plantillas de exportación oficiales de Godot 4.7.2 para exportar localmente a Android.
- OpenJDK 17 y Android SDK para exportar a Android desde escritorio.

## Ejecutar

1. Clonar el repositorio.
2. Abrir `project.godot` con Godot 4.7.2.
3. Permitir la importación inicial de recursos.
4. Ejecutar el proyecto con F6/F5 o desde el editor.

La escena de inicio está en `scenes/boot/main.tscn`.

## Arquitectura actual

- `GameState`: fases globales y transiciones legales del runtime.
- `EventBus`: notificaciones realmente transversales; no sustituye señales locales.
- `SceneManager`: punto único de entrada para cambios de escena.
- `SaveManager`: persistencia JSON versionada con escritura temporal y rollback.
- `StateMachine` / `FsmState`: base reutilizable para FSM independientes de jugador, armas y enemigos.

Las entidades de gameplay mantendrán sus datos y estados locales. No se introducirán singletons para lógica específica de actores.

## Estructura

```text
.
├── .github/
│   ├── actions/setup-godot/
│   └── workflows/
├── assets/
├── docs/architecture/
├── resources/
├── scenes/
│   ├── boot/
│   ├── enemies/
│   ├── interactables/
│   ├── levels/
│   ├── player/
│   ├── ui/
│   └── weapons/
├── scripts/
│   ├── core/
│   ├── enemies/
│   ├── fsm/
│   ├── player/
│   ├── portals/
│   ├── systems/
│   └── weapons/
├── tests/
├── export_presets.cfg
└── project.godot
```

Las carpetas de contenido se crearán cuando incorporen recursos reales; no se versionan directorios vacíos como decoración.

## Integración continua y caché

Cada Pull Request y cada push a `main` o `develop` ejecuta importación headless, pruebas deterministas y validación de arranque. La caché del editor Godot se fija a la versión exacta; los recursos importados usan una clave basada en la huella de los archivos fuente.

La validación ordinaria no exporta APK. La workflow **Android APK** se ejecuta manualmente o mediante etiqueta `vX.Y.Z`, reutiliza las plantillas oficiales y publica un APK de depuración como artefacto durante 14 días.

La exportación Android aún debe validarse de extremo a extremo. El APK de depuración no es una publicación firmada para Google Play; para nuevas publicaciones en Play se preparará una workflow AAB con firma protegida mediante GitHub Actions Secrets.

## Flujo Git

- `main`: versiones estables.
- `develop`: integración.
- `feat/*`, `fix/*`, `refactor/*`, `test/*`, `docs/*`, `ci/*`: trabajo aislado.
- No se fusiona a `main` sin revisión y validaciones correctas.

## Licencia

No se ha asignado una licencia. Todos los derechos permanecen reservados hasta que se decida expresamente.
