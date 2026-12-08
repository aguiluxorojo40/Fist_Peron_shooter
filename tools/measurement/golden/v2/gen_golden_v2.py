#!/usr/bin/env python3
"""Generates golden/2 (decisive / informative separation) from the historical golden/1 inputs.

Usage: python3 gen_golden_v2.py OUTDIR [--overwrite]
Writes OUTDIR/{expectations.json, v1_to_v2.json, DIFF.md, SHA256SUMS}. OUTDIR is mandatory; existing
files are refused unless --overwrite is given. golden/1 (../cases.json) is only read, never written.

golden/2 keeps the inputs of golden/1 by reference (id + SHA-256 pin) and stores corrected expectations:
the corrected oracle is model/decision.py. Deterministic: same golden/1 + same model => identical bytes.
"""
import hashlib
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))            # tools/measurement
sys.path.insert(0, os.path.join(ROOT, "reference_model", "model"))
import evidence_io  # noqa: E402
import decision     # noqa: E402
import gates as g   # noqa: E402

FORMAT = "fist_peron.measurement.golden/2"
V1_FORMAT = "fist_peron.measurement.golden/1"
V1_PATH = os.path.join(ROOT, "golden", "cases.json")
SOURCES = ("golden/cases.json", "reference_model/model/decision.py", "reference_model/model/evidence_io.py",
           "golden/v2/gen_golden_v2.py")
OUTPUTS = ("expectations.json", "v1_to_v2.json", "DIFF.md", "SHA256SUMS")


def sha256_file(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def dumps(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=True) + "\n"


def unrle(pairs):
    out = []
    for v, c in pairs:
        out.extend([v] * c)
    return out


def metrics_out(m):
    keys_int = ("n", "T", "P50", "P95", "P99", "c50", "c100", "run", "E", "W", "ok", "bad",
                "tail_us", "g1_lhs", "g1_rhs", "g1_slack_x30")
    out = {k: int(m[k]) for k in keys_int}
    for k in ("w1", "w5"):          # same rational-as-string encoding as golden/1
        x = m[k]
        out[k] = None if x is None else (str(x.numerator) if x.denominator == 1 else "%d/%d" % (x.numerator, x.denominator))
    return out


def build(v1):
    assert v1["format"] == V1_FORMAT
    cases, mapping = [], []
    for c in v1["cases"]:
        e1 = c["expected"]
        if c["layer"] == "L1":
            r = decision.evaluate_l1(unrle(c["intervals_us"]))
            assert {**r["decisive"], **r["informative"]} == e1["gates"], c["id"]
            assert metrics_out(r["metrics"]) == e1["metrics"], c["id"]
            exp = dict(decisive=r["decisive"], informative=r["informative"], metrics=metrics_out(r["metrics"]),
                       verdict_decisive=r["verdict_decisive"])
            change = "L1_FIELD_ADDED"       # golden/1 had no verdict for L1 cases
            old = dict(verdict=None)
            new = dict(verdict_decisive=r["verdict_decisive"])
        else:
            marks = g.marks_from(unrle(c["steps_us"]), c["marks0_us"])
            r = decision.evaluate_session(marks, c["S0_us"], c["E_us"], [(t, typ) for t, typ in c["events"]])
            exp = dict(validity=r["validity"], codes=r["codes"], verdict_decisive=r["verdict_decisive"])
            if r["decisive"] is not None:
                exp.update(decisive=r["decisive"], informative=r["informative"],
                           metrics=metrics_out(r["metrics"]), boundary=r["boundary"])
                assert {**r["decisive"], **r["informative"]} == e1["gates"], c["id"]
                assert metrics_out(r["metrics"]) == e1["metrics"], c["id"]
            old = dict(validity=e1["validity"], codes=e1["codes"], verdict=e1["verdict"])
            new = dict(validity=r["validity"], codes=r["codes"], verdict_decisive=r["verdict_decisive"])
            if e1["validity"] == "INVALID":
                change = "INVALID_VERDICT_MADE_EXPLICIT"
            elif r["codes"] != e1["codes"] or r["validity"] != e1["validity"]:
                change = "VALIDITY_OR_CODES_CHANGED"
            elif e1["verdict"] == "PASS" and r["verdict_decisive"] == "REVIEW":
                change = "VERDICT_VALIDITY_REVIEW_APPLIED"     # A2: a REVIEW session never reads as PASS
            elif e1["verdict"] != r["verdict_decisive"]:
                change = "VERDICT_INFORMATIVE_REMOVED"
            else:
                change = "NONE"
        cases.append(dict(id=c["id"], layer=c["layer"], expected=exp))
        mapping.append(dict(id=c["id"], layer=c["layer"], v1=old, v2=new, change=change))
    out = dict(format=FORMAT, replaces=V1_FORMAT, inputs=dict(path="golden/cases.json", sha256=sha256_file(V1_PATH),
               note="Inputs (intervals, marks, events) are those of golden/1, addressed by case id."),
               decisive_gates=list(decision.DECISIVE), informative_gates=list(decision.INFORMATIVE),
               cases=cases, d1=v1["d1"], soak=v1["soak"])
    return out, mapping


def diff_md(mapping):
    changed = [m for m in mapping if m["change"] not in ("NONE", "L1_FIELD_ADDED", "INVALID_VERDICT_MADE_EXPLICIT")]
    lines = ["# golden/1 -> golden/2 differences (generated, do not edit)", "",
             "Cause: defect C1. v3 `verdict()` folded informative gates G7a/G7b/G7c/G8 into the verdict;",
             "SPEC v4.1 (A3, A4, R10) keeps them out. golden/1 is preserved unchanged; golden/2 is the corrected contract.", "",
             "Unchanged by design: every gate state, every metric, `d1` and `soak` vectors, validity of VALID/INVALID sessions.", "",
             "## Cases whose decisive verdict changed", "", "| Case | v1 verdict | v2 verdict_decisive | Reason |", "|---|---|---|---|"]
    for m in changed:
        lines.append("| %s | %s | %s | %s |" % (m["id"], m["v1"].get("verdict"), m["v2"]["verdict_decisive"], m["change"]))
    counts = {}
    for m in mapping:
        counts[m["change"]] = counts.get(m["change"], 0) + 1
    lines += ["", "## Counts by change class (all %d cases)" % len(mapping), ""]
    for k in sorted(counts):
        lines.append("- `%s`: %d" % (k, counts[k]))
    lines += ["", "`VERDICT_INFORMATIVE_REMOVED`: only informative gates (G7a/G7b/G7c/G8) failed; decisive verdict no longer FAIL.",
              "`VERDICT_VALIDITY_REVIEW_APPLIED`: gates G1-G6 PASS but session validity is REVIEW; decisive verdict is REVIEW (A2).",
              "`L1_FIELD_ADDED`: golden/1 had no verdict for L1 cases; golden/2 adds `verdict_decisive`.",
              "`INVALID_VERDICT_MADE_EXPLICIT`: golden/1 had `verdict: null`; golden/2 states `verdict_decisive: INVALID`.", ""]
    return "\n".join(lines)


def main():
    outdir, overwrite = evidence_io.parse_args(sys.argv, "gen_golden_v2.py OUTDIR [--overwrite]")
    evidence_io.refuse_existing([os.path.join(outdir, n) for n in OUTPUTS], overwrite)
    with open(V1_PATH, "r") as f:
        v1 = json.load(f)
    exp, mapping = build(v1)
    texts = {"expectations.json": dumps(exp), "v1_to_v2.json": dumps(dict(format="fist_peron.measurement.golden.v1_to_v2/1", cases=mapping)),
             "DIFF.md": diff_md(mapping)}
    sums = []
    for rel in SOURCES:
        sums.append("%s  %s" % (sha256_file(os.path.join(ROOT, rel)), rel))
    for name in ("expectations.json", "v1_to_v2.json", "DIFF.md"):
        sums.append("%s  golden/v2/%s" % (hashlib.sha256(texts[name].encode("ascii")).hexdigest(), name))
    texts["SHA256SUMS"] = "\n".join(sums) + "\n"
    os.makedirs(outdir, exist_ok=True)
    for name in OUTPUTS:
        evidence_io.write_text(os.path.join(outdir, name), texts[name], overwrite)
        print("%s  %d bytes" % (os.path.join(outdir, name), len(texts[name])))


if __name__ == "__main__":
    main()
