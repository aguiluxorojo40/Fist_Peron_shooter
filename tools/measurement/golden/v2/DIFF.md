# golden/1 -> golden/2 differences (generated, do not edit)

Cause: defect C1. v3 `verdict()` folded informative gates G7a/G7b/G7c/G8 into the verdict;
SPEC v4.1 (A3, A4, R10) keeps them out. golden/1 is preserved unchanged; golden/2 is the corrected contract.

Unchanged by design: every gate state, every metric, `d1` and `soak` vectors, validity of VALID/INVALID sessions.

## Cases whose decisive verdict changed

| Case | v1 verdict | v2 verdict_decisive | Reason |
|---|---|---|---|
| E7b | FAIL | PASS | VERDICT_INFORMATIVE_REMOVED |
| E8b | FAIL | PASS | VERDICT_INFORMATIVE_REMOVED |
| E8c | FAIL | PASS | VERDICT_INFORMATIVE_REMOVED |
| E9b | FAIL | PASS | VERDICT_INFORMATIVE_REMOVED |
| E10b | FAIL | PASS | VERDICT_INFORMATIVE_REMOVED |
| V4 | PASS | REVIEW | VERDICT_VALIDITY_REVIEW_APPLIED |

## Counts by change class (all 70 cases)

- `INVALID_VERDICT_MADE_EXPLICIT`: 6
- `L1_FIELD_ADDED`: 38
- `NONE`: 20
- `VERDICT_INFORMATIVE_REMOVED`: 5
- `VERDICT_VALIDITY_REVIEW_APPLIED`: 1

`VERDICT_INFORMATIVE_REMOVED`: only informative gates (G7a/G7b/G7c/G8) failed; decisive verdict no longer FAIL.
`VERDICT_VALIDITY_REVIEW_APPLIED`: gates G1-G6 PASS but session validity is REVIEW; decisive verdict is REVIEW (A2).
`L1_FIELD_ADDED`: golden/1 had no verdict for L1 cases; golden/2 adds `verdict_decisive`.
`INVALID_VERDICT_MADE_EXPLICIT`: golden/1 had `verdict: null`; golden/2 states `verdict_decisive: INVALID`.
