"""Decisive / informative separation (corrects defect C1 of the v3 oracle).

The v3 functions gates.verdict() and session.evaluate_session()['verdict'] fold G7a/G7b/G7c/G8
(informative, tier [P]) into the verdict. SPEC v4.1 (A3, A4, R10) forbids that. This module
leaves gates.py and session.py byte-identical (historical evidence) and adds the corrected API:

  decisive set    = session validity + G1..G6            -> verdict_decisive
  informative set = G7a, G7b, G7c, G8 (+ S1 soak)        -> reported, never combined into the verdict

verdict_decisive is a statement about ONE session. It is NOT a certification state
(REJECTED / NOT_APPROVED_REVIEW / APPROVED_PROVISIONAL / CERTIFIED): those are derived later,
from a whole campaign, the calibration status and physical evidence (SPEC v4.1 section on certification).

verdict_decisive values: INVALID | FAIL | REVIEW | NOT_MEASURED | PASS
  INVALID  the session validity is INVALID (no gate is meaningful)
  FAIL     any of G1..G6 is FAIL
  REVIEW   no FAIL, and a decisive gate is REVIEW or the session validity is REVIEW (A2)
  PASS     validity VALID and G1..G6 all PASS
"""
import gates
import session

DECISIVE = ("G1", "G2", "G3", "G4", "G5", "G6")
INFORMATIVE = ("G7a", "G7b", "G7c", "G8")


def combine(states):
    """Worst-state-wins over an iterable of gate states."""
    s = set(states)
    for worst in ("FAIL", "REVIEW", "NOT_MEASURED"):
        if worst in s:
            return worst
    return "PASS"


def split(gate_states):
    return ({k: gate_states[k] for k in DECISIVE}, {k: gate_states[k] for k in INFORMATIVE})


def evaluate_l1(dts):
    r = gates.evaluate(dts)
    dec, inf = split(r["gates"])
    return dict(metrics=r["metrics"], decisive=dec, informative=inf, verdict_decisive=combine(dec.values()))


def evaluate_session(marks, S0, E, events=()):
    r = session.evaluate_session(marks, S0, E, events)
    if r["validity"] == "INVALID":
        return dict(validity="INVALID", codes=r["codes"], verdict_decisive="INVALID",
                    decisive=None, informative=None, metrics=None, boundary=None)
    dec, inf = split(r["gates"])
    # GATE_* codes are recomputed from the decisive set only; v3 also derived them from G7/G8.
    codes = [c for c in r["codes"] if not c.startswith("GATE_")]
    if "REVIEW" in dec.values():
        codes.append("GATE_REVIEW")
    if "NOT_MEASURED" in dec.values():
        codes.append("GATE_NOT_MEASURED")
    validity = "REVIEW" if codes else "VALID"
    verdict = combine(dec.values())
    if verdict == "PASS" and validity == "REVIEW":
        verdict = "REVIEW"
    return dict(validity=validity, codes=codes, verdict_decisive=verdict, decisive=dec, informative=inf,
                metrics=r["metrics"], boundary=r["boundary"])
