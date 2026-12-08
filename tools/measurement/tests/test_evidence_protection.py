"""Generators must not overwrite evidence by default. Requirements: R29, R22.
Behaviour validated: missing output path -> exit 2 and nothing written; existing output -> exit 3 and bytes untouched;
explicit --overwrite replaces; committed evidence hashes are unchanged after all of it."""
import hashlib
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
RUN_CHECKS = os.path.join(ROOT, "reference_model", "model", "run_checks.py")
GEN1 = os.path.join(ROOT, "golden", "gen_golden.py")
GEN2 = os.path.join(ROOT, "golden", "v2", "gen_golden_v2.py")
sys.path.insert(0, os.path.join(ROOT, "reference_model", "model"))
import evidence_io  # noqa: E402


def run(*args):
    return subprocess.run([sys.executable, "-B", *args], capture_output=True, text=True, cwd=tempfile.gettempdir())


def sha(p):
    with open(p, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


class NoDefaultWrites(unittest.TestCase):
    def test_no_argument_is_refused(self):
        for script in (RUN_CHECKS, GEN1, GEN2):
            r = run(script)
            self.assertEqual(r.returncode, 2, script)
            self.assertIn("explicit output location is required", r.stderr)

    def test_committed_evidence_is_untouched_by_refused_runs(self):
        watched = [os.path.join(ROOT, "golden", "cases.json"), os.path.join(ROOT, "golden", "v2", "expectations.json"),
                   os.path.join(ROOT, "reference_model", "results", "results.json")]
        before = [sha(p) for p in watched]
        run(RUN_CHECKS); run(GEN1); run(GEN2)
        run(GEN1, os.path.join(ROOT, "golden", "cases.json"))                 # explicit but existing -> refused
        run(GEN2, os.path.join(ROOT, "golden", "v2"))
        run(RUN_CHECKS, os.path.join(ROOT, "reference_model", "results"))
        self.assertEqual([sha(p) for p in watched], before)


class NoSilentOverwrite(unittest.TestCase):
    def test_gen_golden_v1_existing_target_refused_then_replaced_only_with_flag(self):
        with tempfile.TemporaryDirectory() as d:
            target = os.path.join(d, "g.json")
            open(target, "w").write("SENTINEL")
            r = run(GEN1, target)
            self.assertEqual(r.returncode, 3)
            self.assertEqual(open(target).read(), "SENTINEL")
            r = run(GEN1, target, "--overwrite")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(sha(target), "8785c02a42272910391a4208fd3b3642cc91cd49a2cdaee50464b39f5e3b9032")

    def test_gen_golden_v2_refuses_when_any_output_exists(self):
        with tempfile.TemporaryDirectory() as d:
            open(os.path.join(d, "DIFF.md"), "w").write("SENTINEL")
            r = run(GEN2, d)
            self.assertEqual(r.returncode, 3)
            self.assertEqual(os.listdir(d), ["DIFF.md"])                       # preflight: nothing else was written
            self.assertEqual(run(GEN2, d, "--overwrite").returncode, 0)

    def test_run_checks_refuses_before_doing_any_work(self):
        with tempfile.TemporaryDirectory() as d:
            open(os.path.join(d, "results.json"), "w").write("SENTINEL")
            r = run(RUN_CHECKS, d)
            self.assertEqual(r.returncode, 3)
            self.assertEqual(open(os.path.join(d, "results.json")).read(), "SENTINEL")
            self.assertEqual(os.listdir(d), ["results.json"])

    def test_write_text_helper(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "x")
            evidence_io.write_text(p, "a\n")
            with self.assertRaises(FileExistsError):
                evidence_io.write_text(p, "b\n")
            self.assertEqual(open(p, newline="").read(), "a\n")
            evidence_io.write_text(p, "b\n", overwrite=True)
            self.assertEqual(open(p, newline="").read(), "b\n")


if __name__ == "__main__":
    unittest.main()
