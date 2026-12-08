"""Reference implementation of the frozen v1 schema rules (stdlib only).

* validate(doc, schema)       minimal JSON-Schema subset checker (the subset the two schemas use)
* canonical_json(obj)         the only serialization allowed for hashed JSON (R19)
* build_manifest(files, sid)  reference manifest builder (R38)
* manifest_rules(manifest)    rules a JSON Schema cannot express
* verify_listing(manifest, listing)  tamper detection (missing / altered / unexpected / unreadable)
Requirements: R17, R19, R36, R38. Later reused by the offline validator (T7) and mirrored in GDScript (T6).
"""
import hashlib
import json
import re

SELF_NAME = "manifest.json"
REQUIRED_FILES = ("session.json", "frames.i64le")


# ---------------------------------------------------------------- minimal validator
def _type_ok(v, t):
    if t == "object":
        return isinstance(v, dict)
    if t == "array":
        return isinstance(v, list)
    if t == "string":
        return isinstance(v, str)
    if t == "boolean":
        return isinstance(v, bool)
    if t == "integer":
        return isinstance(v, int) and not isinstance(v, bool)
    if t == "number":
        return isinstance(v, (int, float)) and not isinstance(v, bool)
    raise ValueError("unsupported type " + t)


def validate(doc, schema, root=None, path="$"):
    """Returns a list of error strings (empty = valid)."""
    root = root or schema
    errs = []
    if "$ref" in schema:
        ref = schema["$ref"]
        assert ref.startswith("#/"), ref
        node = root
        for part in ref[2:].split("/"):
            node = node[part]
        return validate(doc, node, root, path)
    if "const" in schema and doc != schema["const"]:
        errs.append("%s: expected const %r" % (path, schema["const"]))
    if "enum" in schema and doc not in schema["enum"]:
        errs.append("%s: %r not in enum" % (path, doc))
    if "type" in schema and not _type_ok(doc, schema["type"]):
        return errs + ["%s: expected %s" % (path, schema["type"])]
    if "oneOf" in schema:
        ok = [i for i, s in enumerate(schema["oneOf"]) if not validate(doc, s, root, path)]
        if len(ok) != 1:
            errs.append("%s: matches %d of %d oneOf alternatives" % (path, len(ok), len(schema["oneOf"])))
    if isinstance(doc, str) and "pattern" in schema and not re.search(schema["pattern"], doc):
        errs.append("%s: %r does not match %s" % (path, doc, schema["pattern"]))
    if isinstance(doc, int) and not isinstance(doc, bool):
        if "minimum" in schema and doc < schema["minimum"]:
            errs.append("%s: %d < minimum %d" % (path, doc, schema["minimum"]))
        if "maximum" in schema and doc > schema["maximum"]:
            errs.append("%s: %d > maximum %d" % (path, doc, schema["maximum"]))
    if isinstance(doc, list):
        if "minItems" in schema and len(doc) < schema["minItems"]:
            errs.append("%s: fewer than %d items" % (path, schema["minItems"]))
        if "maxItems" in schema and len(doc) > schema["maxItems"]:
            errs.append("%s: more than %d items" % (path, schema["maxItems"]))
        if "items" in schema:
            for i, v in enumerate(doc):
                errs += validate(v, schema["items"], root, "%s[%d]" % (path, i))
    if isinstance(doc, dict):
        for k in schema.get("required", []):
            if k not in doc:
                errs.append("%s: missing required '%s'" % (path, k))
        props = schema.get("properties", {})
        if schema.get("additionalProperties") is False:
            for k in doc:
                if k not in props:
                    errs.append("%s: unexpected property '%s'" % (path, k))
        for k, sub in props.items():
            if k in doc:
                errs += validate(doc[k], sub, root, "%s.%s" % (path, k))
    return errs


# ---------------------------------------------------------------- canonical JSON
def _reject_floats(x):
    if isinstance(x, float):
        raise ValueError("floats are forbidden in hashed JSON")
    if isinstance(x, dict):
        for k, v in x.items():
            if not isinstance(k, str):
                raise ValueError("non-string key")
            _reject_floats(v)
    elif isinstance(x, list):
        for v in x:
            _reject_floats(v)


def canonical_json(obj):
    """Sorted keys, no whitespace, ASCII-escaped, integers only. Returns bytes (no trailing newline)."""
    _reject_floats(obj)
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=True, allow_nan=False).encode("ascii")


# ---------------------------------------------------------------- manifest (R38)
_PATH_RE = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}(/[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}){0,3}$")


def valid_rel_path(p):
    return isinstance(p, str) and bool(_PATH_RE.match(p)) and ".." not in p.split("/") and not p.startswith("/")


def sha256_hex(data):
    return hashlib.sha256(data).hexdigest()


def build_manifest(files, session_id):
    """files: {relative_path: bytes}. The manifest never lists itself."""
    entries = []
    for p in sorted(files, key=lambda s: s.encode("utf-8")):
        entries.append({"path": p, "size": len(files[p]), "sha256": sha256_hex(files[p])})
    return {"schema": {"name": "fist_peron.measurement.manifest", "version": 1}, "session_id": session_id,
            "hash_algorithm": "sha256", "files": entries}


def manifest_rules(m):
    """Rules beyond the JSON Schema. Returns a list of error codes."""
    codes = []
    paths = [f["path"] for f in m["files"]]
    for p in paths:
        if not valid_rel_path(p):
            codes.append("MANIFEST_BAD_PATH:" + p)
    if SELF_NAME in paths:
        codes.append("MANIFEST_LISTS_ITSELF")
    if len(set(paths)) != len(paths):
        codes.append("MANIFEST_DUPLICATE_PATH")
    if paths != sorted(paths, key=lambda s: s.encode("utf-8")):
        codes.append("MANIFEST_NOT_SORTED")
    for need in REQUIRED_FILES:
        if need not in paths:
            codes.append("MANIFEST_MISSING_REQUIRED:" + need)
    return codes


def verify_listing(m, listing):
    """listing: {path: bytes or None}; None = present but unreadable. Includes manifest.json itself if present.
    Returns error codes; an empty list means the archive matches the manifest exactly."""
    codes = []
    declared = {f["path"]: f for f in m["files"]}
    for p, f in declared.items():
        if p not in listing:
            codes.append("MISSING:" + p)
        elif listing[p] is None:
            codes.append("UNREADABLE:" + p)
        else:
            if len(listing[p]) != f["size"]:
                codes.append("SIZE_MISMATCH:" + p)
            if sha256_hex(listing[p]) != f["sha256"]:
                codes.append("ALTERED:" + p)
    for p in listing:
        if p != SELF_NAME and p not in declared:
            codes.append("UNEXPECTED:" + p)
        if not valid_rel_path(p):
            codes.append("BAD_ARCHIVE_PATH:" + p)
    return codes
