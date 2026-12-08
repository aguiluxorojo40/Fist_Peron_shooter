"""Evidence-protection helpers shared by every generator (run_checks.py, gen_golden*.py).

Rule: a generator never writes to a default location and never replaces an existing file
unless the caller passes --overwrite explicitly. Historical evidence therefore cannot be
destroyed by a plain run. Standard library only.
"""
import os
import sys


def parse_args(argv, usage):
    """Return (target, overwrite). Exits with status 2 when the target is missing."""
    args = [a for a in argv[1:] if a != "--overwrite"]
    overwrite = "--overwrite" in argv[1:]
    if len(args) != 1 or args[0].startswith("-"):
        sys.stderr.write("usage: %s\nAn explicit output location is required; nothing is written by default.\n"
                         "Existing files are never replaced unless --overwrite is given.\n" % usage)
        sys.exit(2)
    return args[0], overwrite


def refuse_existing(paths, overwrite):
    """Fail BEFORE any work is done if one of the output paths exists."""
    if overwrite:
        return
    for p in paths:
        if os.path.exists(p):
            sys.stderr.write("refusing to overwrite existing evidence: %s\n(pass --overwrite to replace it explicitly)\n" % p)
            sys.exit(3)


def write_text(path, text, overwrite=False):
    """Write LF-only text; refuses to replace an existing file without overwrite=True."""
    if os.path.exists(path) and not overwrite:
        raise FileExistsError(path)
    with open(path, "w", newline="\n") as f:
        f.write(text)
