# Fist_Peron_shooter - measurement spec v3: executable reference model

Outside the game repository. Nothing here touches the repo, PRs, workflows or APKs.

* Python 3.13.18 (tested). Needs Python >= 3.8. Standard library only (fractions, bisect, random, struct, json, hashlib).
* Run:  `cd model && python3 run_checks.py [outdir]`   (default outdir `../results`, ~15 s, exit code 0 = every check passed)
* `model/gates.py`   exact L1 statistics and gates G1-G8 (integers / Fractions, no float in any verdict)
* `model/session.py` L2: STEADY selection policy A (+ old 'IN' and 'CLIP' policies kept only to prove they hide hitches), events, validity
* `model/c7.py`      C7 fire-rate controller with injected clock (integer microseconds)
* `model/cases.py`   exact synthetic series with hand-derived expectations
* `model/run_checks.py` runs catalogue, properties, regressions, C7 tables and simulations
* `results/run_output.txt` full stdout of the last run; `results/results.json`; `results/cases_table.md`; `results/c7_table.md`; `results/c7_sim_table.md`; `results/SHA256SUMS`
