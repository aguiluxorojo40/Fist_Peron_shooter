# tools/measurement

Official measurement system support files (spec v4.1, see `docs/measurement/`). Nothing here is shipped in the APK.

| Path | Purpose | Requirement |
|---|---|---|
| `reference_model/` | Python oracle for gates G1-G8, boundary policy A, session validity and the C7 reference (C7 is **not implemented** in the game). Preserved byte-for-byte from the v3 reference package; `results/SHA256SUMS` pins every file | R22, R29 |
| `golden/` | **golden/1** (historical data, never edited): `cases.json`, `golden.sha256`; `gen_golden.py` regenerates it. **golden/2** (`v2/`): corrected expectations after defect C1, `v1_to_v2.json`, `DIFF.md`, `SHA256SUMS`, `gen_golden_v2.py`. Generators need an explicit output path and refuse to overwrite | R22, R29 |
| `schema/` | **Frozen v1** JSON Schemas for `session.json` and `manifest.json`, `schema_check.py` (reference rules: validation, canonical JSON, manifest verification), valid/invalid examples, `schema.sha256`, `SCHEMA.md` | R17-R20, R36, R38 |
| `tests/` | Python (stdlib only) integrity and schema tests | R29, S-04 |

Pre-push procedure, hash anchoring and assertion-floor analysis: `docs/measurement/HARDENING_PRE_T2.md`.
Run everything: `python3 -B -m unittest discover -s tools/measurement/tests -v` (about 45 s).
Python 3.13.18 tested; 3.8+ declared. No third-party dependencies.

Change rule: modifying a file under `reference_model/` or regenerating `golden/` requires updating the
SHA-256 files in the same commit and an explicit approval, because the golden vectors are the conformance
contract for the GDScript implementation and the offline validator.
