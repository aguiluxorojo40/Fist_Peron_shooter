"""T6a: frozen v1 schemas, canonical JSON, manifest rules and tamper detection.
Requirements: R17, R18, R19, R20, R36, R38.   Standard library only."""
import glob
import hashlib
import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCHEMA_DIR = os.path.normpath(os.path.join(HERE, "..", "schema"))
sys.path.insert(0, SCHEMA_DIR)
import schema_check as sc   # noqa: E402


def load(name):
    return json.load(open(os.path.join(SCHEMA_DIR, name)))


SESSION = load("session.schema.json")
MANIFEST = load("manifest.schema.json")


class FrozenFiles(unittest.TestCase):
    def test_schema_hash_file(self):
        for line in open(os.path.join(SCHEMA_DIR, "schema.sha256")):
            digest, name = line.split()
            self.assertEqual(hashlib.sha256(open(os.path.join(SCHEMA_DIR, name), "rb").read()).hexdigest(), digest, name)

    def test_ids_and_versions(self):
        self.assertEqual(SESSION["$id"], "fist_peron.measurement.session/1")
        self.assertEqual(MANIFEST["$id"], "fist_peron.measurement.manifest/1")
        self.assertEqual(SESSION["properties"]["schema"]["properties"]["version"]["const"], 1)


class SessionExamples(unittest.TestCase):
    def test_valid_examples(self):
        for p in ("session_official.json", "session_pilot_segments.json"):
            doc = json.load(open(os.path.join(SCHEMA_DIR, "examples", p)))
            self.assertEqual(sc.validate(doc, SESSION), [], p)
            sc.canonical_json(doc)      # must be canonicalizable (no floats)

    def test_every_invalid_example_is_rejected(self):
        files = sorted(glob.glob(os.path.join(SCHEMA_DIR, "examples", "invalid", "*.json")))
        self.assertGreaterEqual(len(files), 11)
        for p in files:
            self.assertNotEqual(sc.validate(json.load(open(p)), SESSION), [], os.path.basename(p))

    def test_specific_rejection_reasons(self):
        def errs(name):
            return " ".join(sc.validate(json.load(open(os.path.join(SCHEMA_DIR, "examples", "invalid", name + ".json"))), SESSION))
        self.assertIn("expected integer", errs("float_in_timing"))                       # R19
        self.assertIn("oneOf", errs("unknown_as_number"))                                # R36: unknown is never a number
        self.assertIn("commit_sha", errs("short_commit"))                                # R15
        self.assertIn("gpu_time", errs("limitation_with_value"))                         # R18
        self.assertIn("oneOf", errs("off_segment_with_distribution"))   # R13: OFF cannot carry a distribution
        self.assertIn("oneOf", errs("minimal_segment_with_exact_percentile"))            # R13
        self.assertIn("tier", errs("informative_not_tier_p"))                            # R08/R09

    def test_official_example_declares_no_pilot_tools_and_all_limitations(self):
        doc = json.load(open(os.path.join(SCHEMA_DIR, "examples", "session_official.json")))
        self.assertFalse(doc["build"]["build_flags"]["pilot_tools"])
        self.assertEqual(sorted(doc["limitations"]), ["battery", "gpu_time", "presentation", "surfaceflinger", "temperature"])
        self.assertTrue(all(v["status"] == "NOT_MEASURED" for v in doc["limitations"].values()))


class Canonical(unittest.TestCase):
    def test_sorted_compact_ascii(self):
        self.assertEqual(sc.canonical_json({"b": 1, "a": [True, "x"], "c": {"z": 0, "y": -5}}),
                         b'{"a":[true,"x"],"b":1,"c":{"y":-5,"z":0}}')

    def test_floats_rejected(self):
        for bad in ({"a": 1.0}, {"a": [0.5]}, {"a": {"b": float("nan")}}):
            with self.assertRaises(ValueError):
                sc.canonical_json(bad)

    def test_key_order_does_not_change_bytes(self):
        a = {"x": 1, "y": {"p": 1, "q": 2}}
        b = {"y": {"q": 2, "p": 1}, "x": 1}
        self.assertEqual(sc.canonical_json(a), sc.canonical_json(b))


SID = "0123456789abcdef0123456789abcdef"


def archive():
    sess = json.load(open(os.path.join(SCHEMA_DIR, "examples", "session_official.json")))
    return {"session.json": sc.canonical_json(sess), "frames.i64le": bytes(range(64)) * 3}


class ManifestRules(unittest.TestCase):
    def test_built_manifest_is_valid_and_matches_archive(self):
        files = archive()
        m = sc.build_manifest(files, SID)
        self.assertEqual(sc.validate(m, MANIFEST), [])
        self.assertEqual(sc.manifest_rules(m), [])
        listing = dict(files); listing["manifest.json"] = sc.canonical_json(m)
        self.assertEqual(sc.verify_listing(m, listing), [])

    def test_manifest_does_not_hash_itself(self):
        m = sc.build_manifest(archive(), SID)
        self.assertNotIn("manifest.json", [f["path"] for f in m["files"]])
        m["files"].append({"path": "manifest.json", "size": 0, "sha256": "0" * 64})
        self.assertIn("MANIFEST_LISTS_ITSELF", sc.manifest_rules(m))

    def test_tamper_detection(self):
        files = archive(); m = sc.build_manifest(files, SID)
        t = dict(files); t["frames.i64le"] = t["frames.i64le"][:-1] + b"\x00"
        self.assertEqual(sorted(sc.verify_listing(m, t)), ["ALTERED:frames.i64le"])          # same size, different bytes
        t = dict(files); t["frames.i64le"] = t["frames.i64le"] + b"\x01"
        self.assertIn("SIZE_MISMATCH:frames.i64le", sc.verify_listing(m, t))
        t = dict(files); del t["session.json"]
        self.assertEqual(sc.verify_listing(m, t), ["MISSING:session.json"])
        t = dict(files); t["extra.txt"] = b"x"
        self.assertEqual(sc.verify_listing(m, t), ["UNEXPECTED:extra.txt"])
        t = dict(files); t["frames.i64le"] = None
        self.assertEqual(sc.verify_listing(m, t), ["UNREADABLE:frames.i64le"])               # never skipped

    def test_path_rules(self):
        good = ["session.json", "a/b.bin", "x_1/y-2.z"]
        bad = ["../a", "/abs", "a/../b", "a\\b", "a//b", ".hidden", "a/.hidden", "C:/x", "a b", "", "a/b/c/d/e/f"]
        for p in good:
            self.assertTrue(sc.valid_rel_path(p), p)
        for p in bad:
            self.assertFalse(sc.valid_rel_path(p), p)
        m = sc.build_manifest(archive(), SID)
        m["files"].append({"path": "../evil", "size": 0, "sha256": "0" * 64})
        self.assertNotEqual(sc.validate(m, MANIFEST), [])                                     # schema already rejects traversal

    def test_unsorted_duplicate_and_missing_required(self):
        m = sc.build_manifest(archive(), SID)
        m["files"].reverse()
        self.assertIn("MANIFEST_NOT_SORTED", sc.manifest_rules(m))
        m = sc.build_manifest(archive(), SID); m["files"].append(dict(m["files"][-1]))
        self.assertIn("MANIFEST_DUPLICATE_PATH", sc.manifest_rules(m))
        m = sc.build_manifest({"session.json": b"{}", "other.bin": b""}, SID)
        self.assertIn("MANIFEST_MISSING_REQUIRED:frames.i64le", sc.manifest_rules(m))

    def test_bytewise_sort_is_deterministic(self):
        files = {"session.json": b"a", "frames.i64le": b"b", "Z.bin": b"c", "a.bin": b"d"}
        paths = [f["path"] for f in sc.build_manifest(files, SID)["files"]]
        self.assertEqual(paths, ["Z.bin", "a.bin", "frames.i64le", "session.json"])
        self.assertEqual(sc.build_manifest(files, SID), sc.build_manifest(dict(reversed(list(files.items()))), SID))


if __name__ == "__main__":
    unittest.main()
