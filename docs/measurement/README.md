# docs/measurement

Specification v4.1 of the official FPS measurement system (C1-C6 + CP; C7 excluded).

- `SPEC_v4_1.md` - specification. `PLAN_v4_1.md` - task plan T0-T12. `T0_REPORT.md` - remote state, reconciliation and the 43-requirement matrix.
- `HARDENING_PRE_T2.md` - C1 fix, evidence protection, manual test procedure, hash-anchor proposal, assertion-floor analysis. `SCHEMAS_PENDING_DESIGN.md` - design only of validator report, campaign ledger and certification result.
- `T2_CORE.md` - T2 architecture, test classes (unit / conformance / Android-required) and STEADY path analysis.
- `TRACEABILITY.md` - R01-R43 matrix with implementation state in this branch (checked by `tests/measurement/measurement_suite.gd`).
- Machine-readable artifacts live in `tools/measurement/` (oracle, golden vectors, frozen schema).
