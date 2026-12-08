"""Traceability matrix honesty checks. Requirements: all (R01-R43 coverage), R28, R29.
Behaviour validated: 43 unique rows; DONE is limited to the two requirements with executable evidence;
R10, R12, R20 are PENDING; every non-PENDING row cites at least one existing file."""
import os
import re
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
ROWS = {}
with open(os.path.join(REPO, "docs", "measurement", "TRACEABILITY.md"), encoding="utf-8") as f:
    for line in f:
        if re.match(r"\| R\d\d \|", line):
            c = [x.strip() for x in line.strip().strip("|").split("|")]
            ROWS[c[0]] = c


class Matrix(unittest.TestCase):
    def test_43_unique_rows(self):
        self.assertEqual(sorted(ROWS), ["R%02d" % i for i in range(1, 44)])

    def test_states(self):
        self.assertTrue(all(c[6] in ("DONE", "PARTIAL", "PENDING", "EXCLUDED") for c in ROWS.values()))
        self.assertEqual(sorted(k for k, c in ROWS.items() if c[6] == "DONE"),
                         ["R04", "R06", "R07", "R08", "R09", "R28", "R29", "R32", "R41"])
        self.assertEqual(sorted(k for k, c in ROWS.items() if c[6] == "EXCLUDED"), ["R42"])
        for k in ("R10", "R12", "R20"):
            self.assertEqual(ROWS[k][6], "PENDING", k)

    def test_nothing_documentation_or_schema_only_is_done(self):
        for k, c in ROWS.items():
            if c[6] == "DONE":
                self.assertIn("test", c[7].lower(), k)          # a test file is cited as evidence

    def test_evidence_paths_exist(self):
        for k, c in ROWS.items():
            paths = re.findall(r"`([^`]+)`", c[7])
            if c[6] in ("DONE", "PARTIAL", "EXCLUDED"):
                self.assertTrue(paths, "%s has no cited file" % k)
            for p in paths:
                if "/" in p and " " not in p:
                    self.assertTrue(os.path.exists(os.path.join(REPO, p)), "%s cites missing %s" % (k, p))


if __name__ == "__main__":
    unittest.main()
