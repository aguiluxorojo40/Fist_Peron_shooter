# First Person Shooter

A modular, browser-based first-person shooter built with modern web technologies.

> Project status: infrastructure bootstrap. Gameplay systems are not yet implemented.

## Development

### Requirements

- Node.js 24 LTS
- npm 11+
- Git

### Install and run

```bash
npm install
npm run dev
```

### Validation

```bash
npm run build
```

## Repository workflow

- `main`: stable, reviewed code.
- `develop`: integration branch.
- `feat/*`, `fix/*`, `refactor/*`, `docs/*`, `chore/*`: short-lived work branches.
- All changes target `develop) through pull requests; releases target `main`.

## Engineering principles

- Modular systems with explicit ownership and lifecycle.
- Deterministic update loop where practical.
- Finite State Machines for player, weapons, AI and game flow.
- Performance budgets and measurable profiling.
- Automated checks on every pull request.

## License

No license has been selected yet. All rights remain with the copyright holder until a license is added.
