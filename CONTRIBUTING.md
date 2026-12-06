# Contributing

## Branching

- Branch from `develop` for normal feature work.
- Use `feat/<short-name>`, `fix/<short-name>`, `refactor/<short-name>`, or `docs/<short-name>`.
- Keep pull requests focused and reasonably small.
- Do not push feature work directly to `main` or `develop`.

## Commits

Use Conventional Commits:

```text
<type>(<scope>): <imperative summary>
```

Common types: `feat`, `fix`, `refactor`, `perf`, `test`, `docs`, `build`, and `chore`.

## Quality gates

Before requesting review:

1. Run `npm run validate`.
2. Keep changes formatted and free of unrelated edits.
3. Add or update tests for behavior changes.
4. Update documentation when architecture or workflows change.

## Pull requests

- Explain the motivation and implementation.
- Link related issues.
- Include test evidence.
- Call out performance, compatibility, or security implications.
- Do not merge while required checks are failing.
