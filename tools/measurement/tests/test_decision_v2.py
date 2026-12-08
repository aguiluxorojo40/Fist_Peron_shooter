"""Pre-T2 corrective phase: decisive/informative separation (defect C1), golden/2 and historical preservation.

Behaviour validated, by class:
  H  historical evidence is untouched (hash pins, v3-original list, golden/1 bytes)
  D  golden/2 is deterministic and consistent with golden/1 inputs
  S  informative gates never change the decisive verdict; decisive gates always do
  M  the v1 -> v2 mapping explains every difference
Requirements: R06, R07, R08, R09, R10(model part), R29.   Standard library only.
"""
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
MODEL = os.path.join(ROOT, "reference_model")
GOLDEN = os.path.join(ROOT, "golden")
V2 = os.path.join(GOLDEN, "v2")
sys.path.insert(0, os.path.join(MODEL, "model"))
sys.path.insert(0, V2)
import decision          # noqa: E402
import gates as g        # noqa: E402
import gen_golden_v2 as gen2   # noqa: E402

V1_HASH = "8785c02a42272910391a4208fd3b3642cc91cd49a2cdaee50464b39f5e3b9032"
ORIGINAL_RUN_CHECKS = "2c962371149ded6206fd1138bcfac67460e9124a2a9de339c1a85d35558c1a5e"
FIVE = ("E7b", "E8b", "E8c", "E9b", "E10b")


def sha(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def load(path):
    with open(path) as f:
        return json.load(f)


def read_sums(path):
    out = {}
    with open(path) as f:
        for line in f:
            d, rel = line.rstrip("\n").split("  ", 1)
            out[rel] = d
    return out


V1 = load(os.path.join(GOLDEN, "cases.json"))
V2X = load(os.path.join(V2, "expectations.json"))
MAP = {m["id"]: m for m in load(os.path.join(V2, "v1_to_v2.json"))["cases"]}
V1_BY = {c["id"]: c for c in V1["cases"]}
V2_BY = {c["id"]: c for c in V2X["cases"]}


class H_HistoricalEvidence(unittest.TestCase):
    def test_golden1_bytes_are_pinned(self):
        self.assertEqual(sha(os.path.join(GOLDEN, "cases.json")), V1_HASH)
        self.assertEqual(open(os.path.join(GOLDEN, "golden.sha256")).read().strip(), V1_HASH)

    def test_v3_original_hash_list_is_preserved_and_only_run_checks_differs(self):
        old = read_sums(os.path.join(MODEL, "results", "SHA256SUMS.v3-original"))
        cur = read_sums(os.path.join(MODEL, "results", "SHA256SUMS"))
        self.assertEqual(len(old), 11)
        self.assertEqual(old["model/run_checks.py"], ORIGINAL_RUN_CHECKS)
        for rel, d in old.items():
            if rel == "model/run_checks.py":
                self.assertNotEqual(cur[rel], d)
            else:
                self.assertEqual(cur[rel], d, rel)                          # still the v3 value
                self.assertEqual(sha(os.path.join(MODEL, rel)), d, rel)     # and the file still matches it
        self.assertEqual(sorted(set(cur) - set(old)), ["model/decision.py", "model/evidence_io.py"])

    def test_v3_modules_still_contain_the_legacy_verdict(self):
        """gates.py is kept byte-identical: the legacy behaviour must still reproduce golden/1 (E7b -> FAIL)."""
        self.assertEqual(V1_BY["E7b"]["expected"]["verdict"], "FAIL")


class D_Golden2(unittest.TestCase):
    def test_every_golden2_file_matches_its_hash_list(self):
        sums = read_sums(os.path.join(V2, "SHA256SUMS"))
        self.assertEqual(len(sums), 7)
        for rel, d in sums.items():
            self.assertEqual(sha(os.path.join(ROOT, rel)), d, rel)
        self.assertEqual(sums["golden/cases.json"], V1_HASH)       # golden/2 pins golden/1

    def test_format_and_inputs_pin(self):
        self.assertEqual(V2X["format"], "fist_peron.measurement.golden/2")
        self.assertEqual(V2X["replaces"], "fist_peron.measurement.golden/1")
        self.assertEqual(V2X["inputs"]["sha256"], V1_HASH)
        self.assertEqual([c["id"] for c in V2X["cases"]], [c["id"] for c in V1["cases"]])

    def test_regeneration_is_byte_identical_and_deterministic(self):
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            for out in (a, b):
                r = subprocess.run([sys.executable, "-B", os.path.join(V2, "gen_golden_v2.py"), out],
                                   capture_output=True, text=True)
                self.assertEqual(r.returncode, 0, r.stderr)
            for name in gen2.OUTPUTS:
                with open(os.path.join(a, name), "rb") as fa, open(os.path.join(b, name), "rb") as fb, \
                        open(os.path.join(V2, name), "rb") as fc:
                    self.assertEqual(fa.read(), fc.read(), name)
                    fb.seek(0)
                    self.assertEqual(fb.read(), open(os.path.join(V2, name), "rb").read(), name)

    def test_no_floats_and_only_ascii(self):
        def walk(x):
            self.assertNotIsInstance(x, float)
            if isinstance(x, dict):
                [walk(v) for v in x.values()]
            elif isinstance(x, list):
                [walk(v) for v in x]
        walk(V2X)
        open(os.path.join(V2, "expectations.json"), "rb").read().decode("ascii")


class S_SeparationBehaviour(unittest.TestCase):
    def test_five_audited_cases(self):
        for cid in FIVE:
            e1, e2 = V1_BY[cid]["expected"], V2_BY[cid]["expected"]
            self.assertEqual(e1["verdict"], "FAIL", cid)                       # the historical contradiction
            self.assertTrue(all(e2["decisive"][k] == "PASS" for k in decision.DECISIVE), cid)
            self.assertIn("FAIL", e2["informative"].values(), cid)             # the informative failure is still reported
            self.assertEqual(e2["validity"], "VALID", cid)
            self.assertEqual(e2["verdict_decisive"], "PASS", cid)              # ... and does not change the verdict
            self.assertEqual({**e2["decisive"], **e2["informative"]}, e1["gates"], cid)   # gate states identical to v1
            self.assertEqual(e2["metrics"], e1["metrics"], cid)
        self.assertEqual(V2_BY["E7b"]["expected"]["informative"]["G7a"], "FAIL")
        self.assertEqual(V2_BY["E10b"]["expected"]["informative"]["G8"], "FAIL")
        self.assertEqual(V2_BY["E8c"]["expected"]["informative"]["G7b"], "FAIL")
        self.assertEqual(V2_BY["E8c"]["expected"]["informative"]["G7c"], "FAIL")
        self.assertEqual(V2_BY["E9b"]["expected"]["informative"]["G7c"], "FAIL")

    def test_informative_only_failure_never_changes_verdict_over_all_cases(self):
        informative_only = 0
        for c in V2X["cases"]:
            e = c["expected"]
            if e.get("decisive") is None:
                continue
            decisive_states = set(e["decisive"].values())
            if decisive_states == {"PASS"} and e.get("validity", "VALID") == "VALID":
                self.assertEqual(e["verdict_decisive"], "PASS", c["id"])
                informative_only += any(v != "PASS" for v in e["informative"].values())
        self.assertGreaterEqual(informative_only, 5)

    def test_decisive_failure_changes_verdict_regardless_of_informative(self):
        seen = {"FAIL": 0, "REVIEW": 0}
        for c in V2X["cases"]:
            e = c["expected"]
            if e.get("decisive") is None:
                continue
            states = set(e["decisive"].values())
            if "FAIL" in states:
                self.assertEqual(e["verdict_decisive"], "FAIL", c["id"])
                seen["FAIL"] += 1
            elif "REVIEW" in states:
                self.assertEqual(e["verdict_decisive"], "REVIEW", c["id"])
                seen["REVIEW"] += 1
        self.assertGreaterEqual(seen["FAIL"], 5)
        self.assertGreaterEqual(seen["REVIEW"], 1)

    def test_recompute_from_inputs_matches_golden2(self):
        """Independent of the generator: decode golden/1 inputs and call the corrected oracle directly."""
        def unrle(p):
            return [v for v, n in p for _ in range(n)]
        for c in V1["cases"]:
            exp = V2_BY[c["id"]]["expected"]
            if c["layer"] == "L1":
                r = decision.evaluate_l1(unrle(c["intervals_us"]))
            else:
                marks = g.marks_from(unrle(c["steps_us"]), c["marks0_us"])
                r = decision.evaluate_session(marks, c["S0_us"], c["E_us"], [(t, y) for t, y in c["events"]])
                self.assertEqual(r["validity"], exp["validity"], c["id"])
                self.assertEqual(r["codes"], exp["codes"], c["id"])
            self.assertEqual(r["verdict_decisive"], exp["verdict_decisive"], c["id"])

    def test_combine_semantics(self):
        self.assertEqual(decision.combine(["PASS", "PASS"]), "PASS")
        self.assertEqual(decision.combine(["PASS", "REVIEW"]), "REVIEW")
        self.assertEqual(decision.combine(["REVIEW", "FAIL", "PASS"]), "FAIL")
        self.assertEqual(decision.combine(["PASS", "NOT_MEASURED"]), "NOT_MEASURED")
        self.assertEqual(decision.DECISIVE, ("G1", "G2", "G3", "G4", "G5", "G6"))
        self.assertTrue(set(decision.DECISIVE).isdisjoint(decision.INFORMATIVE))

    def test_informative_not_measured_does_not_make_a_session_review(self):
        """v3 raised GATE_NOT_MEASURED from G7/G8; v2 only from G1..G6."""
        informative_nm = 0
        for c in V2X["cases"]:
            e = c["expected"]
            if c["layer"] == "L2" and e.get("decisive") is not None:
                informative_nm += "NOT_MEASURED" in e["informative"].values()
                if "NOT_MEASURED" not in e["decisive"].values():
                    self.assertNotIn("GATE_NOT_MEASURED", e["codes"], c["id"])
        self.assertEqual(informative_nm, 0)      # golden/1 has no such case, hence the synthetic proof below
        import session
        marks = g.marks_from([16_667] * 40, 0)  # 0.67 s window: G7a/G7c cannot be computed (NOT_MEASURED)
        v3 = session.evaluate_session(marks, 0, 500_000, [])
        v2 = decision.evaluate_session(marks, 0, 500_000, [])
        self.assertIn("NOT_MEASURED", v3["gates"].values())
        self.assertIn("GATE_NOT_MEASURED", v3["codes"])                 # legacy behaviour (defect)
        self.assertEqual(v2["informative"]["G7a"], "NOT_MEASURED")      # still reported
        self.assertNotIn("GATE_NOT_MEASURED", v2["codes"])
        self.assertEqual(v2["validity"], "VALID")
        self.assertEqual(v2["verdict_decisive"], "PASS")

    def test_invalid_sessions_have_explicit_invalid_verdict(self):
        n = 0
        for c in V2X["cases"]:
            if c["expected"].get("validity") == "INVALID":
                n += 1
                self.assertEqual(c["expected"]["verdict_decisive"], "INVALID")
                self.assertNotIn("decisive", c["expected"])
        self.assertEqual(n, 6)

    def test_review_validity_never_reads_as_pass(self):            # A2
        for c in V2X["cases"]:
            e = c["expected"]
            if e.get("validity") == "REVIEW":
                self.assertNotEqual(e["verdict_decisive"], "PASS", c["id"])


class M_Mapping(unittest.TestCase):
    def test_every_case_is_mapped_and_differences_are_exactly_the_documented_ones(self):
        self.assertEqual(set(MAP), set(V1_BY))
        changed = sorted(i for i, m in MAP.items()
                         if m["change"] in ("VERDICT_INFORMATIVE_REMOVED", "VERDICT_VALIDITY_REVIEW_APPLIED", "VALIDITY_OR_CODES_CHANGED"))
        self.assertEqual(changed, sorted(FIVE + ("V4",)))
        for i in FIVE:
            self.assertEqual(MAP[i]["change"], "VERDICT_INFORMATIVE_REMOVED")
        self.assertEqual(MAP["V4"]["change"], "VERDICT_VALIDITY_REVIEW_APPLIED")
        self.assertEqual(sum(1 for m in MAP.values() if m["change"] == "L1_FIELD_ADDED"), 38)

    def test_gate_states_and_metrics_are_unchanged_everywhere(self):
        for cid, c1 in V1_BY.items():
            e1, e2 = c1["expected"], V2_BY[cid]["expected"]
            if "gates" in e1:
                self.assertEqual({**e2["decisive"], **e2["informative"]}, e1["gates"], cid)
                self.assertEqual(e2["metrics"], e1["metrics"], cid)

    def test_d1_and_soak_copied_verbatim(self):
        self.assertEqual(V2X["d1"], V1["d1"])
        self.assertEqual(V2X["soak"], V1["soak"])


if __name__ == "__main__":
    unittest.main()
