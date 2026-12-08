# Pre-T2 corrective phase: C1 fix, hardening and procedures

## 1. Defect C1 and its correction
`gates.verdict()` (v3 oracle) folded G7a/G7b/G7c/G8 into the verdict, contradicting A3, A4, R10 and the decisive set
D = validity + G1..G6 of SPEC v4.1. No v3 check asserted `verdict`, so 942 checks passed anyway.

- `gates.py`, `session.py` are **byte-identical to v3** (historical evidence; golden/1 still reproduces from them).
- `reference_model/model/decision.py` is the corrected oracle: `verdict_decisive` (validity + G1..G6) and
  `decisive` / `informative` reported separately. Informative gates are computed, recorded and visible, never combined.
- `verdict_decisive` is a **session** verdict (INVALID / FAIL / REVIEW / NOT_MEASURED / PASS). It is not a certification
  state (REJECTED / NOT_APPROVED_REVIEW / APPROVED_PROVISIONAL / CERTIFIED), which needs a whole campaign, the calibration
  status of every decisive threshold and physical evidence [F] (see `SCHEMAS_PENDING_DESIGN.md`).
- Behavioural side effect, also a v3 defect: v3 raised the code `GATE_NOT_MEASURED` (session validity REVIEW) when an
  informative gate was NOT_MEASURED (e.g. a window shorter than 1 s). v2 derives `GATE_*` codes from G1..G6 only.
- Choice to be reviewed: a REVIEW-validity session whose G1..G6 all PASS gets `verdict_decisive = REVIEW` (A2: REVIEW
  never reads as PASS). golden/1 said PASS for that case (V4).

golden/2 = `tools/measurement/golden/v2/` (`expectations.json`, `v1_to_v2.json`, generated `DIFF.md`, `SHA256SUMS`).
Inputs stay in golden/1 (pinned by SHA-256); golden/1 is untouched. Only 6 of 70 cases change verdict (E7b, E8b, E8c,
E9b, E10b: FAIL -> PASS; V4: PASS -> REVIEW). No gate state or metric changes anywhere.

## 2. Evidence protection
`run_checks.py`, `gen_golden.py`, `gen_golden_v2.py` need an explicit output location (exit 2 otherwise), refuse existing
outputs before doing any work (exit 3) and replace them only with `--overwrite`. Pinned `run_checks.py` therefore
changed; `reference_model/CHANGES.md` and `results/SHA256SUMS.v3-original` document it (v3 list preserved byte for byte).

## 3. Manual procedure before every push (no workflow runs the Python tests)
```sh
python3 -B -m unittest discover -s tools/measurement/tests          # ~45 s, must end in OK
godot --headless --editor --path . --import                         # first run / after asset changes
GODOT_BIN=godot tools/ci/run_tests.sh                               # 0 failures, count >= tools/ci/min_assertions.txt
git status --short                                                  # nothing unexpected, no __pycache__
```
Regenerating evidence is always explicit and goes to a scratch directory first, then is compared (`cmp`/`diff`) with the
committed copy; replacing committed evidence needs owner approval and a new hash list.
Record the anchor digest (section 4) in the handoff report of every push that touches `tools/measurement/`.

## 4. External hash anchoring (proposal, nothing created)
In-repo hashes only detect accidental damage: a coherent edit of file + hash list passes (shown in the audit).
Proposal for review:
1. **Anchor digest** = `sha256( reference_model/results/SHA256SUMS || golden/golden.sha256 || golden/v2/SHA256SUMS || schema/schema.sha256 )`
   (concatenated bytes, that order, run from `tools/measurement/`). One 64-hex value covers every pinned artifact.
2. Publish it **outside the branch**: (a) in the owner's handoff/approval message for each phase (zero tooling, recommended
   now); (b) later, in a signed annotated tag on the approved commit; (c) later, in the release notes of the first
   certification candidate. Tags/releases are NOT created in this phase.
3. A verifier recomputes the digest from the commit and compares it with the externally recorded one.
Open point for the owner: who holds the external record and whether tags are acceptable once T12 starts.

## 5. Fragility of the assertion floor (400 -> now equal to the measured count)
The floor equals the exact count, so it also trips on legitimate growth in data-driven loops (one more line in a hash
list, one more invalid example changes the count). It also protects against the opposite failure: a silently skipped block.
Recommendation (no coverage reduction):
- keep the floor as a ratchet, raised deliberately with each suite change (current practice);
- make data-driven loops assert **exact entry counts as constants** (done in this phase: 13 / 2 / 7 hash entries, 70 cases,
  43 requirements), so a removed entry fails loudly instead of lowering the count;
- when the suite grows past T2, split reporting (`measurement: N assertions`) from the floor, so a reviewer sees which
  suite moved the number. Not implemented: it needs a change to `tools/ci/run_tests.sh`, outside this phase.
