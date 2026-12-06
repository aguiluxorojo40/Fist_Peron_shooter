# ADR-0001: Godot runtime and Android CI

- Status: Accepted
- Date: 2026-12-06

## Context

The project is a native 3D FPS and must produce installable Android test builds without paying the cost of downloading the engine and export templates on every CI execution.

## Decisions

1. Use Godot 4.7.2 Stable (standard build) and typed GDScript. Pin the editor and export templates to the same exact release.
2. Use the Compatibility renderer as the initial Android baseline to maximize device coverage. Renderer changes require a tested device matrix and an explicit architecture decision.
3. Use Godot's official prebuilt Android export templates. CI must never compile the Godot engine or templates from source.
4. Cache the Godot editor and matching export templates by operating system, architecture, and exact engine version.
5. Cache the project's `.godot/` imported-resource data using a key derived from the project and asset source files. Generated data remains excluded from Git.
6. Keep ordinary PR validation separate from APK export. Pull requests perform headless import and startup validation; APK export is manual or tag-triggered.
7. Publish debug APKs as short-lived workflow artifacts. Production signing credentials must be stored as GitHub Actions secrets and must never enter the repository.

## Consequences

- The first Android build downloads the pinned editor, export templates, Java and Android SDK components. Subsequent runs reuse GitHub Actions caches where keys match.
- A Godot version change intentionally invalidates the engine and export-template caches.
- APKs from the current workflow are development builds, not Play Store release artifacts.
- AAB export and release signing will be added when distribution requirements are defined.
