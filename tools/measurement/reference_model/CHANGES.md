# reference_model: changes after the v3 package (pre-T2 corrective phase)

The v3 package is preserved. `results/SHA256SUMS.v3-original` is the byte-exact original hash list
(commit `2b76574`); `results/SHA256SUMS` is the current list. Relative to v3:

| File | Change | Why |
|---|---|---|
| `model/gates.py`, `model/session.py`, `model/cases.py`, `model/c7.py` | **none** (hashes identical to v3) | historical evidence; `gates.verdict()` still folds G7/G8 (defect C1) and is kept only to reproduce golden/1 |
| `model/run_checks.py` | output directory is now mandatory; existing outputs are refused without `--overwrite`; writes go through `evidence_io` | a plain run used to overwrite `results/`. Original SHA-256: `2c962371149ded6206fd1138bcfac67460e9124a2a9de339c1a85d35558c1a5e`. Checks, order and stdout are unchanged: still 942 checks, 0 failures |
| `model/decision.py` (new) | `verdict_decisive` = validity + G1..G6; G7a/b/c, G8 reported separately | fixes C1 (A3, A4, R10) without editing v3 modules |
| `model/evidence_io.py` (new) | explicit-path / no-overwrite helpers | evidence protection |
| `results/*` (tables, results.json, run_output.txt) | **none** | historical evidence |

Note: no v3 check ever asserted `verdict`, which is why C1 passed 942 checks. The new tests in
`tools/measurement/tests/test_decision_v2.py` assert it.

`README.md` is a pinned v3 file and is intentionally NOT edited: its "Run" line still shows the old
optional `[outdir]`. The authoritative usage is `python3 model/run_checks.py OUTDIR [--overwrite]` (this file).
