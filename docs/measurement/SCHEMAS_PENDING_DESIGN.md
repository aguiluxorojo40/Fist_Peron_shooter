# Design (documentation only): validator report, campaign ledger, certification result

Status: **proposal for review. Nothing here is implemented and no schema file exists.** Common rules for the three
documents: JSON, canonical form of `tools/measurement/schema/SCHEMA.md` (integers only, ASCII strings, sorted keys),
`additionalProperties:false`, own `$id` `fist_peron.measurement.<name>/<N>` (N bumped on any change), SHA-256 of the canonical
bytes is the document identity, valid/invalid examples and shared byte vectors before any producer is written.

## 1. Validator report (`validation/1`) — R21, R39 (also R10, R38)
Produced by the offline validator (T7) from one measurement ZIP; never an input of the game.
| Field | Content |
|---|---|
| `subject` | `zip_sha256`, `manifest_sha256`, `session_id`, `schema_version` found |
| `validator` | `version`, `oracle` = golden/2 `SHA256SUMS` digest it conforms to |
| `archive_status` | `VALID` / `INVALID` / `REVIEW` / `LEGACY` (ZIP without manifest = LEGACY, R21) |
| `checks[]` | `{id, status: PASS/FAIL/REVIEW/SKIPPED, code, detail}` for: archive integrity, manifest (MISSING/ALTERED/SIZE_MISMATCH/UNEXPECTED/UNREADABLE/BAD_ARCHIVE_PATH), commit, APK hash, profile, round, duration, refresh, session sequence, phases, mandatory fields, legacy compatibility (R39) |
| `recomputed` | all statistics from `frames.i64le`: `decisive{G1..G6}`, `informative{G7a,G7b,G7c,G8,S1}` (tier P), `verdict_decisive` |
| `device_comparison` | device-reported vs recomputed results; any difference is a finding, the recomputed value wins |
| `summary_table` | stable, sorted textual table (R39) |
Relations: references one `session.json` and one `manifest.json`; is referenced by the ledger (`validation_report_sha256`) and by the certification.
Rule: `verdict_decisive` and `archive_status` are different fields; a `REVIEW` status can never produce `PASS`.

## 2. Campaign ledger (`campaign/1`) — R34, R35, R37 (also R40)
Written by the operator tooling (T10), append-only, each entry carrying `prev_entry_sha256` (hash chain).
| Field | Content |
|---|---|
| `campaign_id`, `plan_sha256`, `criteria_sha256`, `state` | `PLANNED / RUNNING / COMPLETE / ABORTED / NON_CONCLUSIVE` |
| `role` | `OFFICIAL` or `PILOT`; a PILOT ledger cannot feed a certification (R40) |
| `calibration` | per decisive threshold (G2, G3, G6 ...): `PROVISIONAL` / `CALIBRATED` + evidence reference |
| `apk_chain` (R37) | `commit_sha`, `ci_run_id`, `version_code`, `version_name`, `apk_sha256`, `installed_apk_sha256` (must equal), per-session `commit_sha` from each ZIP |
| `sessions[]` | `round` (3 rounds LOW>MEDIUM>HIGH, MEDIUM>HIGH>LOW, HIGH>LOW>MEDIUM + final control, R34), `position`, `profile`, `session_id`, `zip_sha256`, `manifest_sha256`, `validation_report_sha256`, `outcome` |
| `operator_log[]` | cooldown, brightness, battery (operator-entered); temperature, GPU, SurfaceFlinger = `NOT_MEASURED` unless an external capture hash is attached |
| `invalidations[]` / `inconclusive` | machine codes per R35 (soak 600 s, S1 drift, device throttling suspected) |
Relations: lists sessions by hash; the `session.json` `campaign.plan_sha256/criteria_sha256` must equal the ledger values.

## 3. Certification result (`certification/1`) — R43, R40, R10 (also R35)
Produced by the campaign aggregator (T11). It is the only place a certification state exists.
| Field | Content |
|---|---|
| `state` | `REJECTED` / `NOT_APPROVED_REVIEW` / `APPROVED_PROVISIONAL` / `CERTIFIED` |
| `binding` (R43) | `commit_sha`, `apk_sha256`, `measurement_config_sha256` (plan + criteria + C3 config), `session_schema_version`, `campaign_sha256`, list of `validation_report_sha256` |
| `decisive_basis` | per decisive gate: aggregate result, threshold, `calibration` (`PROVISIONAL`/`CALIBRATED`) |
| `informative` | G7a/b/c, G8, S1, costs — listed for the reader, **excluded from `state`** (R10); tier `P` |
| `physical_evidence` | [F] references (hash of external captures) or empty |
| `inherits_from` | must be `null`: a certification is never inherited by another commit/APK/config |
| `reasons[]` | codes explaining the state |
State rules: `CERTIFIED` needs every decisive threshold `CALIBRATED`, valid [F] evidence and role OFFICIAL; while any is
`PROVISIONAL` the maximum is `APPROVED_PROVISIONAL`; any decisive FAIL -> `REJECTED`; REVIEW or inconclusive -> `NOT_APPROVED_REVIEW`
(A2); pilot input -> refused (R40).

## 4. Requirement map
| Req | Covered by |
|---|---|
| R21 | validation `archive_status` |
| R35 | ledger `invalidations`/`inconclusive`/`operator_log`; aggregator rules |
| R37 | ledger `apk_chain` |
| R39 | validation `checks[]`, `summary_table` |
| R40 | ledger `role`; certification refuses PILOT |
| R43 | certification `binding`, `inherits_from: null` |
| R10 | certification `informative` separate from `state`; validation `recomputed.informative` |

## 5. Decisions needed from the owner
1. Is the operator wall-clock (`started_at`) allowed as an ASCII string in the ledger (it is not part of any hash input)?
2. Hash-chained append-only ledger vs. one signed file per campaign.
3. Where the external anchor (`HARDENING_PRE_T2.md`, section 4) lives.
4. Whether `verdict_decisive = REVIEW` for REVIEW-validity sessions (choice recorded in golden/2) is accepted.
