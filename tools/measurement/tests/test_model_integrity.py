"""Integrity and reproducibility tests for the preserved reference model and golden vectors.
Requirements: R22, R29 (S-04). Standard library only.   Run:  python3 -m unittest discover -s tools/measurement/tests -v
"""
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from fractions import Fraction

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
MODEL = os.path.join(ROOT, "reference_model")
GOLDEN = os.path.join(ROOT, "golden")
sys.path.insert(0, os.path.join(MODEL, "model"))
sys.path.insert(0, GOLDEN)
import gates as g        # noqa: E402
import session           # noqa: E402
import gen_golden        # noqa: E402


def sha256_file(p):
    with open(p, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def unrle(pairs):
    out = []
    for v, c in pairs:
        out.extend([v] * c)
    return out


class ReferenceModelIntegrity(unittest.TestCase):
    def test_sha256sums_file_matches_every_listed_file(self):
        n = 0
        with open(os.path.join(MODEL, "results", "SHA256SUMS")) as f:
            for line in f:
                digest, rel = line.strip().split("  ", 1)
                self.assertEqual(sha256_file(os.path.join(MODEL, rel)), digest, rel)
                n += 1
        self.assertEqual(n, 13)   # 11 v3 files + decision.py + evidence_io.py

    def test_run_checks_passes_and_reproduces_committed_results(self):
        with tempfile.TemporaryDirectory() as out:
            r = subprocess.run([sys.executable, "-B", os.path.join(MODEL, "model", "run_checks.py"), out],
                               capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stdout[-2000:])
            self.assertIn("942 checks, 0 failures", r.stdout)
            for name in ("cases_table.md", "c7_table.md", "c7_sim_table.md"):
                self.assertEqual(open(os.path.join(out, name)).read(),
                                 open(os.path.join(MODEL, "results", name)).read(), name)
            new = json.load(open(os.path.join(out, "results.json")))
            old = json.load(open(os.path.join(MODEL, "results", "results.json")))
            self.assertEqual(new["cases"], old["cases"])
            self.assertEqual(new["checks"], old["checks"])
            # run_output.txt: first line carries interpreter/platform; the rest must be identical
            self.assertEqual(r.stdout.splitlines()[1:],
                             open(os.path.join(MODEL, "results", "run_output.txt")).read().splitlines()[1:])


class GoldenVectors(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.path = os.path.join(GOLDEN, "cases.json")
        cls.doc = json.load(open(cls.path))

    def test_hash_file_matches(self):
        self.assertEqual(open(os.path.join(GOLDEN, "golden.sha256")).read().strip(), sha256_file(self.path))

    def test_regeneration_is_byte_identical(self):
        self.assertEqual(gen_golden.dumps(gen_golden.build()).encode(), open(self.path, "rb").read())

    def test_format_and_sizes(self):
        self.assertEqual(self.doc["format"], "fist_peron.measurement.golden/1")
        self.assertEqual(len(self.doc["cases"]), 70)
        ids = [c["id"] for c in self.doc["cases"]]
        self.assertEqual(len(ids), len(set(ids)))

    def test_decoded_inputs_reproduce_expected_outputs(self):
        """The golden file alone (no catalogue) must carry enough information to recompute every expectation."""
        for c in self.doc["cases"]:
            exp = c["expected"]
            if c["layer"] == "L1":
                r = g.evaluate(unrle(c["intervals_us"]))
                self.assertEqual(r["gates"], exp["gates"], c["id"])
                self.assertEqual(gen_golden.metrics_out(r["metrics"]), exp["metrics"], c["id"])
            else:
                marks = g.marks_from(unrle(c["steps_us"]), c["marks0_us"])
                ev = [(t, typ) for t, typ in c["events"]]
                r = session.evaluate_session(marks, c["S0_us"], c["E_us"], ev)
                self.assertEqual(r["validity"], exp["validity"], c["id"])
                self.assertEqual(r["codes"], exp["codes"], c["id"])
                if "gates" in exp:
                    self.assertEqual(r["gates"], exp["gates"], c["id"])
                    self.assertEqual(gen_golden.metrics_out(r["metrics"]), exp["metrics"], c["id"])

    def test_d1_vectors_use_exact_integer_arithmetic(self):
        for v in self.doc["d1"]:
            exact = Fraction(v["n"] * 1_000_000, v["T_us"]) >= 30
            self.assertEqual(v["g1"], "PASS" if exact else "FAIL", v)

    def test_soak_vectors(self):
        by = {s["id"]: s for s in self.doc["soak"]}
        self.assertEqual(by["M2"]["s1"], "FAIL")
        self.assertEqual(by["M3"]["s1"], "PASS")

    def test_no_float_literals_in_golden(self):
        def walk(x):
            if isinstance(x, float):
                self.fail("float found in golden")
            elif isinstance(x, dict):
                [walk(v) for v in x.values()]
            elif isinstance(x, list):
                [walk(v) for v in x]
        walk(self.doc)


if __name__ == "__main__":
    unittest.main()
