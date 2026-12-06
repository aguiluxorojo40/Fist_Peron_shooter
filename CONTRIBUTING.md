# Contributing

## Branching

- Branch from `develop` for normal feature work.
- Use `feat/*`, `fix/*`, `refactor/*`, `test/*`, `docs/*`, or `ci/*`.
- Keep pull requests focused and do not push feature work directly to `main` or `develop`.

## Commits

Use Conventional Commits:

```text
<type>(<scope>): <imperative summary>
```

## Quality gates

Before requesting review:

1. Open the project with the pinned Godot 4.7.2 Stable editor.
2. Allow imports to finish.
3. Run the project and check the Output panel for errors.
4. Add or update tests for gameplay behavior changes.
5. Update architecture documentation when a system boundary or engine decision changes.

GitHub Actions performs headless import and startup validation on pull requests and pushes to integration branches.

## Android builds

Use the **Android APK** workflow for manual test builds. APKs from this workflow are debug builds and are not release-signed. Never commit keystores, passwords, Android SDK installations, or generated exports.
