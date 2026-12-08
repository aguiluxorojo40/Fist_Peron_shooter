"""Layer L2: session -> STEADY interval set -> L1 statistics. Boundary policy A.

Policy A (adopted): STEADY = [S0, E], E = S0 + D (integer us on the monotonic clock).
  fs = last mark <= S0 ; le = first mark >= E
  S  = all intervals between marks[fs] and marks[le]   (every interval that overlaps (S0,E))
  n  = |S| ; T = sum(S) = marks[le] - marks[fs]  (telescoping, so T >= D)
Policies 'IN' (old: strictly inside) and 'CLIP' (clip to [S0,E]) exist ONLY to prove
that they hide boundary hitches; they are never used for a verdict.
"""
from bisect import bisect_left, bisect_right

import gates

INVALIDATING = {"PAUSE", "RESUME", "FOCUS_LOST", "FOCUS_GAINED", "PROFILE_CHANGE", "APP_BACKGROUND"}
ENTRY_GUARD_US = 2_000_000
SUSPECT_LONG_US = 5_000_000


def select(marks, S0, E, policy="A"):
    """Returns (dts, info) or (None, reason)."""
    if policy == "A":
        fs = bisect_right(marks, S0) - 1
        le = bisect_left(marks, E)
        if fs < 0:
            return None, "NO_ENTRY_MARK"
        if le >= len(marks):
            return None, "NO_EXIT_MARK"
        dts = [marks[i] - marks[i - 1] for i in range(fs + 1, le + 1)]
        return dts, dict(fs=fs, le=le, start=marks[fs], end=marks[le])
    if policy == "IN":
        a = bisect_left(marks, S0)
        b = bisect_right(marks, E) - 1
        if a >= len(marks) or b <= a:
            return None, "EMPTY"
        return [marks[i] - marks[i - 1] for i in range(a + 1, b + 1)], dict(start=marks[a], end=marks[b])
    if policy == "CLIP":
        out = []
        for i in range(1, len(marks)):
            lo, hi = max(marks[i - 1], S0), min(marks[i], E)
            if hi > lo:
                out.append(hi - lo)
        return (out or None), dict(start=S0, end=E)
    raise ValueError(policy)


def evaluate_session(marks, S0, E, events=(), policy="A"):
    """Return dict(validity, codes, gates, metrics, boundary, verdict)."""
    inv, rev = [], []
    if any(not isinstance(x, int) for x in marks):
        inv.append("INVALID_TYPE")
    elif any(b <= a for a, b in zip(marks, marks[1:])):
        inv.append("INVALID_NONPOS")
    if E <= S0:
        inv.append("INVALID_WINDOW")
    if inv:
        return dict(validity="INVALID", codes=inv, gates=None, metrics=None, boundary=None, verdict=None)
    dts, info = select(marks, S0, E, policy)
    if dts is None:
        return dict(validity="INVALID", codes=["INVALID_DURATION:" + str(info)], gates=None,
                    metrics=None, boundary=None, verdict=None)
    start, end = info["start"], info["end"]
    T = end - start
    if policy == "A" and T < E - S0:          # impossible if marks are consistent
        inv.append("INVALID_INCONSISTENT")
    for (t, typ) in events:
        if typ in INVALIDATING:
            if start < t <= end:
                inv.append("INVALID_EVENT:%s@%d" % (typ, t))
            elif start - ENTRY_GUARD_US <= t <= start:
                rev.append("EVENT_NEAR_ENTRY:%s@%d" % (typ, t))
    if inv:
        return dict(validity="INVALID", codes=inv, gates=None, metrics=None, boundary=None, verdict=None)
    res = gates.evaluate(dts)
    if max(dts) >= SUSPECT_LONG_US:
        rev.append("SUSPECT_LONG")
    g = res["gates"]
    if any(v == "REVIEW" for v in g.values()):
        rev.append("GATE_REVIEW")
    if any(v == "NOT_MEASURED" for v in g.values()):
        rev.append("GATE_NOT_MEASURED")
    boundary = dict(entry_dt=dts[0], exit_dt=dts[-1], entry_overhang=S0 - start, exit_overhang=end - E)
    return dict(validity="REVIEW" if rev else "VALID", codes=rev, gates=g, metrics=res["metrics"],
                boundary=boundary, verdict=gates.verdict(g))
