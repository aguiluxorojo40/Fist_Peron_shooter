# Fist Peron Shooter

FPS 3D modular construido con **Godot Engine 4.7.2 Stable** y GDScript tipado. El proyecto prioriza sistemas desacoplados, estados explícitos mediante FSM, rendimiento medible y una canalización reproducible de validación y exportación Android.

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

## Exportación Android en GitHub

La workflow **Android APK** permite generar un APK de depuración desde Actions mediante ejecución manual o al publicar una etiqueta `vX.Y.Z`.

El APK se publica como artefacto descargable durante 14 días. Las plantillas oficiales de Godot y los recursos importados se almacenan en caché, identificados por versión del motor y huella del contenido. Una actualización de Godot invalida automáticamente la caché correspondiente.

La exportación actual es de depuración y no está firmada para distribución en Google Play. La firma de publicación se incorporará cuando se configure un keystore mediante GitHub Actions Secrets. Google Play requiere AAB para nuevas publicaciones.

## Integración continua

Cada Pull Request y cada push a `main` o `develop` ejecuta:

- Importación headless de recursos.
- Validación de arranque del proyecto.
- Reutilización de la caché de Godot y de recursos importados.

La validación ordinaria no exporta APK; así evitamos gastar minutos de runner y transferencias de caché en cada cambio.

## Arquitectura

```text
.
├── .github/
│   ├── actions/setup-godot/
│   └── workflows/
├── addons/
├── assets/
│   ├── animations/
│   ├── audio/
│   ├── materials/
│   ├── models/
│   └── textures/
├── docs/architecture/
├── resources/
│   ├── enemies/
│   ├── gameplay/
│   └── weapons/
├── scenes/
│   ├── boot/
│   ├── enemies/
│   ├── interactables/
│   ├── levels/
│   ├── player/
│   ├── ui/
│   └── weapons/
├── scripts/
│   ├── ai/
│   ├── combat/
│   ├── core/
│   ├── enemies/
│   ├── fsm/
│   ├── player/
│   ├── portals/
│   ├── systems/
│   └── weapons/
├── tests/
├── project.godot
└── README.md
```

## Flujo Git

- `main`: versiones estables.
- `develop`: integración.
- `feat/*`, `fix/*`, `refactor/*`, `test/*`, `docs/*`, `ci/*`: trabajo aislado.
- No se fusiona a `main` sin revisión y validaciones correctas.

## Licencia

No se ha asignado una licencia. Todos los derechos permanecen reservados hasta que se decida expresamente.
