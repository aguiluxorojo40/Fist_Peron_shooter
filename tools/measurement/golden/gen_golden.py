#!/usr/bin/env python3
"""Generates the golden vectors (golden/cases.json) from the Python reference model.

The vectors are the single conformance contract for every other implementation
(GDScript on device, offline validator). Every expected value is produced by running the
reference model, never typed by hand; run_checks.py separately proves that the model agrees
with the hand-derived expectations of cases.py.

Usage: python3 gen_golden.py OUTPUT_PATH [--overwrite]
OUTPUT_PATH is mandatory. The committed cases.json is the historical golden/1 evidence: it is never
written by default and an existing file is refused unless --overwrite is given.
Deterministic: same model + same Python semantics => byte-identical output.
Series are stored run-length encoded: [[value, count], ...].
Rational numbers are strings: "24" for integers, "p/q" otherwise (never floats).
"""
import hashlib
import json
import os
import sys
from fractions import Fraction

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "reference_model", "model"))
import evidence_io  # noqa: E402
import cases        # noqa: E402
import gates as g   # noqa: E402
import session      # noqa: E402

FORMAT = "fist_peron.measurement.golden/1"


def rle(values):
    out = []
    for v in values:
        if out and out[-1][0] == v:
            out[-1][1] += 1
        else:
            out.append([v, 1])
    return out


def fr(x):
    if x is None:
        return None
    x = Fraction(x)
    return str(x.numerator) if x.denominator == 1 else "%d/%d" % (x.numerator, x.denominator)


def metrics_out(m):
    keys_int = ("n", "T", "P50", "P95", "P99", "c50", "c100", "run", "E", "W", "ok", "bad",
                "tail_us", "g1_lhs", "g1_rhs", "g1_slack_x30")
    out = {k: int(m[k]) for k in keys_int}
    out["w1"] = fr(m["w1"])
    out["w5"] = fr(m["w5"])
    return out


def build():
    out = {"format": FORMAT, "cases": [], "d1": [], "soak": []}
    for c in cases.catalogue():
        entry = {"id": c["id"], "layer": c["layer"], "desc": c["desc"]}
        if c["layer"] == "L1":
            entry["intervals_us"] = rle(c["dts"])
            r = g.evaluate(c["dts"])
            entry["expected"] = {"gates": r["gates"], "metrics": metrics_out(r["metrics"])}
        else:
            s = c["session"]
            marks = s["marks"]
            entry["marks0_us"] = marks[0]
            entry["steps_us"] = rle([b - a for a, b in zip(marks, marks[1:])])
            entry["S0_us"] = s["S0"]
            entry["E_us"] = s["E"]
            entry["events"] = [[t, typ] for (t, typ) in s["events"]]
            r = session.evaluate_session(marks, s["S0"], s["E"], s["events"])
            exp = {"validity": r["validity"], "codes": r["codes"], "verdict": r["verdict"]}
            if r["gates"] is not None:
                exp["gates"] = r["gates"]
                exp["metrics"] = metrics_out(r["metrics"])
                exp["boundary"] = r["boundary"]
            entry["expected"] = exp
        out["cases"].append(entry)
    for n, T in ((3600, 120_000_000), (3599, 120_000_000), (3600, 120_000_001), (3600, 119_999_999),
                 (3600, 120_004_000), (18000, 600_000_000), (17999, 600_000_000), (18000, 600_000_001),
                 (1, 33_333), (1, 33_334), (2, 66_666), (2, 66_667), (160_000, 635_000_000)):
        out["d1"].append({"n": n, "T_us": T, "g1": "PASS" if n * 1_000_000 >= 30 * T else "FAIL"})
    for sid, dts in (("M2", [28_000] * 4286 + [30_000] * 12000 + [33_000] * 3636), ("M3", [30_000] * 20000)):
        s1 = g.soak_s1(dts)
        out["soak"].append({"id": sid, "intervals_us": rle(dts), "s1": "PASS" if s1["ok"] else "FAIL",
                            "f_first": fr(s1["f_first"]), "f_last": fr(s1["f_last"])})
    return out


def dumps(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=True) + "\n"


def main():
    path, overwrite = evidence_io.parse_args(sys.argv, "gen_golden.py OUTPUT_PATH [--overwrite]")
    evidence_io.refuse_existing([path], overwrite)
    text = dumps(build())
    evidence_io.write_text(path, text, overwrite)
    print("%s  %d bytes  sha256=%s" % (path, len(text), hashlib.sha256(text.encode()).hexdigest()))


if __name__ == "__main__":
    main()
