# First Person Shooter

A modular, browser-based first-person shooter focused on maintainable architecture, deterministic gameplay systems, and a scalable rendering pipeline.

## Technology direction

- JavaScript ES modules
- WebGL 2 / Three.js for rendering
- Rapier for physics and collision detection
- Finite State Machines (FSM) for explicit gameplay state
- GitHub Actions for continuous integration

Dependencies will be introduced with committed lockfiles and verified CI builds.

## Requirements

- Node.js 24+
- npm 11+

## Development

```bash
npm run validate
```

The current commit establishes the application shell and repository quality gates. The rendering engine and gameplay systems will be introduced in subsequent reviewed changes.

## Repository workflow

- `main`: stable, reviewed history.
- `develop`: integration branch.
- `feat/*`: new functionality.
- `fix/*`: bug fixes.
- `refactor/*`: structural changes without behavior changes.
- `docs/*`: documentation-only changes.

All changes targeting `main` or `develop` should arrive through pull requests and pass required CI checks.

## Project structure

```text
.
├── .github/
│   ├── workflows/
│   ├── ISSUE_TEMPLATE/
│   └── PULL_REQUEST_TEMPLATE.md
├── css/
│   └── Styles.css
├── js/
│   └── main.js
├── index.html
├── package.json
└── README.md
```

## License

No license has been assigned yet. All rights remain with the copyright holder until a license is explicitly selected.
