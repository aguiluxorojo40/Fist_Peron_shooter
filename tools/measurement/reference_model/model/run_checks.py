#!/usr/bin/env python3
"""Runs every check of the spec-v3 reference model. Exit code 0 only if ALL checks pass.
Usage:  python3 run_checks.py OUTDIR [--overwrite]
OUTDIR is mandatory (no default): the committed results/ folder is historical evidence and is never
written implicitly. Existing output files are refused unless --overwrite is given.
"""
import hashlib
import json
import math
import os
import platform
import random
import struct
import sys
from bisect import bisect_left
from fractions import Fraction

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import evidence_io  # noqa: E402
import c7          # noqa: E402
import cases       # noqa: E402
import gates as g  # noqa: E402
import session     # noqa: E402

OUT, OVERWRITE = evidence_io.parse_args(sys.argv, "run_checks.py OUTDIR [--overwrite]")
evidence_io.refuse_existing([os.path.join(OUT, n) for n in
                             ("cases_table.md", "c7_table.md", "c7_sim_table.md", "results.json")], OVERWRITE)
os.makedirs(OUT, exist_ok=True)
FAILS, CHECKS = [], [0]


def check(name, cond, detail=""):
    CHECKS[0] += 1
    if not cond:
        FAILS.append((name, detail))
        print("  [FAIL] %s %s" % (name, detail))
    elif ":" not in name or name.startswith("C7"):
        print("  [ok] %s" % name)
    return cond


def fnum(x):
    if x is None:
        return "-"
    if isinstance(x, Fraction):
        return str(x.numerator) if x.denominator == 1 else "%.5f" % float(x)
    return str(x)


# =============================================================================== 1. catalogue
def run_catalogue():
    print("\n== 1. SYNTHETIC CASE CATALOGUE (expectations written by hand, results from code) ==")
    rows, results = [], {}
    for c in cases.catalogue():
        if c["layer"] == "L1":
            r = g.evaluate(c["dts"])
            m, gs = r["metrics"], r["gates"]
            validity, codes, boundary = "-", [], None
        else:
            s = c["session"]
            r = session.evaluate_session(s["marks"], s["S0"], s["E"], s["events"])
            check(c["id"] + ":validity", r["validity"] == c["validity"], "got %s %s" % (r["validity"], r["codes"]))
            if c["code"]:
                check(c["id"] + ":code", any(x.startswith(c["code"]) for x in r["codes"]), str(r["codes"]))
            validity, codes, boundary = r["validity"], r["codes"], r["boundary"]
            m, gs = r["metrics"], r["gates"]
        if gs is not None and c["expect"] is not None:
            exp = {k: "PASS" for k in g.GATES}
            exp.update(c["expect"])
            for k in g.GATES:
                check("%s:%s" % (c["id"], k), gs[k] == exp[k], "expected %s got %s" % (exp[k], gs[k]))
            for k, v in c["metrics"].items():
                got = m[k]
                check("%s:metric %s" % (c["id"], k), got == v, "expected %s got %s" % (v, got))
        if c.get("boundary") and boundary:
            for k, v in c["boundary"].items():
                check("%s:boundary %s" % (c["id"], k), boundary[k] == v, "got %s" % boundary[k])
        results[c["id"]] = dict(layer=c["layer"], validity=validity, codes=codes,
                                gates=gs, metrics={k: fnum(v) for k, v in (m or {}).items()})
        if gs is None:
            rows.append("| %s | %s | %s | %s | - | - | - | - | - | - |" % (c["id"], c["layer"], validity, ";".join(codes)))
        else:
            nonpass = ", ".join("%s=%s" % (k, v) for k, v in gs.items() if v != "PASS") or "all PASS"
            rows.append("| %s | %s | %s | %s | %s | %s | %s | %s/%s | %s | %s | %s |" % (
                c["id"], c["layer"], validity, m["n"], m["T"], m["P95"], m["P99"], m["c50"], m["c100"],
                m["run"], "%s / %s" % (fnum(m["w1"]), fnum(m["w5"])), nonpass))
    hdr = ("| ID | layer | validity | n | T (us) | P95 | P99 | c50/c100 | run | min phi 1s / 5s | non-PASS gates |\n"
           "|---|---|---|---|---|---|---|---|---|---|---|\n")
    evidence_io.write_text(os.path.join(OUT, "cases_table.md"), hdr + "\n".join(rows) + "\n", OVERWRITE)
    print("  %d cases evaluated" % len(results))
    print(hdr + "\n".join(rows))
    return results


# =============================================================================== 2. G8 isolability
def run_g8_bound():
    print("\n== 2. G8 implied-by-G2..G5 bound ==")
    per_frame = (Fraction(5, 1000) * (100_000 - g.BUDGET_US) + Fraction(5, 1000) * (50_000 - g.BUDGET_US)
                 + Fraction(40, 1000) * (41_700 - g.BUDGET_US))
    thr = per_frame / Fraction(g.G8_PCT, 100)
    print("  max excess per frame given G2-G5 pass = %s us ; G8 cannot fail alone if mean dt >= %s us (%.4f fps)"
          % (per_frame, thr, 1e6 / float(thr)))
    check("G8 bound per frame", per_frame == Fraction(1403, 2))
    check("G8 mean threshold", thr == Fraction(1403, 2) / Fraction(3, 100))

    def mk(b):
        base = [b] * 1900
        sp = [100_000] * 10 + [50_000] * 10 + [41_700] * 80
        return spread_list(base, sp)
    for b, ex in ((22_068, {"G8": "FAIL"}), (22_069, {})):
        r = g.evaluate(mk(b))
        exp = {k: "PASS" for k in g.GATES}; exp.update(ex)
        check("G8x(b=%d)" % b, r["gates"] == exp, str(r["gates"]))
        print("  b=%d  T=%d  100E=%d  3T=%d  gates non-PASS=%s" % (
            b, r["metrics"]["T"], 100 * r["metrics"]["E"], 3 * r["metrics"]["T"],
            {k: v for k, v in r["gates"].items() if v != "PASS"}))


def spread_list(base, sp):
    # deterministic, avoids adjacent specials
    n, m = len(base), len(sp)
    order = sorted(sp, reverse=True)
    out, at = [], [(i + 1) * n // (m + 1) for i in range(m)]
    si = 0
    for j, b in enumerate(base):
        while si < m and at[si] == j:
            out.append(order[si]); si += 1
        out.append(b)
    return out


# =============================================================================== 3. properties
def run_properties():
    print("\n== 3. PROPERTY TESTS (seeded) ==")
    rnd = random.Random(20260101)
    # P1 D1 exactness / scale invariance / equivalence with Fraction
    for _ in range(20000):
        n = rnd.randint(1, 160_000); T = rnd.randint(1, 700_000_000)
        a = n * 1_000_000 >= 30 * T
        b = Fraction(n * 1_000_000, T) >= 30
        k = rnd.randint(1, 50)
        c = (k * n) * 1_000_000 >= 30 * (k * T)
        if not (a == b == c):
            check("P1 D1 equivalence", False, (n, T)); break
    else:
        check("P1 D1 equivalence+scale invariance (20000 random pairs)", True)
    check("P1 int64 range", 160_000 * 10**6 < 2**63 and 30 * 700_000_000 < 2**63)
    # P2 percentile vs brute force definition
    ok = True
    for _ in range(3000):
        n = rnd.randint(1, 400)
        v = sorted(rnd.randint(1, 60_000) for _ in range(n))
        for p in (50, 95, 99):
            want = next(x for i, x in enumerate(v) if Fraction(sum(1 for y in v if y <= x), n) >= Fraction(p, 100))
            ok &= (g.percentile(v, p) == want)
    check("P2 nearest-rank == smallest x with CDF(x) >= p (9000 checks)", ok)
    check("P2 ranks", g.rank(95, 2000) == 1900 and g.rank(99, 2000) == 1980 and g.rank(95, 3600) == 3420
          and g.rank(95, 601) == 571 and g.rank(99, 2000) == 1980)
    # P3 sliding minimum is the true minimum
    ok = True
    for _ in range(150):
        n = rnd.randint(8, 60)
        dts = [rnd.choice([8_000, 16_667, 33_000, 50_000, 120_000, 400_000]) + rnd.randint(0, 999) for _ in range(n)]
        marks = g.marks_from(dts)
        L = rnd.choice([200_000, 500_000, 1_000_000])
        mn, arg = g.sliding_min(marks, L)
        if mn is None:
            continue
        hi = marks[-1] - L
        probe = [marks[0] + (hi - marks[0]) * i // 400 for i in range(401)]
        probe += [m for m in marks if marks[0] <= m <= hi] + [m - L for m in marks if marks[0] <= m - L <= hi]
        best = min(g.F_at(marks, a + L) - g.F_at(marks, a) for a in probe)
        ok &= (best >= mn) and (g.F_at(marks, arg + L) - g.F_at(marks, arg) == mn)
    check("P3 sliding window min equals exact minimum (150 random series)", ok)
    # P4 boundary policy A: completeness, T>=D, monotonic vs old policy
    ok_c = ok_T = ok_mono = True
    for _ in range(400):
        dts = []
        for _ in range(rnd.randint(300, 600)):
            dts.append(rnd.choice([16_000, 20_000, 33_000, 40_000]) + rnd.randint(0, 999))
        for _ in range(rnd.randint(0, 4)):
            dts[rnd.randrange(len(dts))] = rnd.choice([150_000, 300_000, 500_000, 900_000])
        marks = g.marks_from(dts)
        D = 3_000_000
        S0 = rnd.randint(marks[0] + 1_000_000, marks[-1] - D - 1_000_000)
        E = S0 + D
        A, ia = session.select(marks, S0, E, "A")
        I_, ii = session.select(marks, S0, E, "IN")
        if A is None or I_ is None:
            continue
        # completeness: every interval overlapping (S0,E) is in A, none outside
        ov = [marks[i] - marks[i - 1] for i in range(1, len(marks)) if marks[i - 1] < E and marks[i] > S0]
        ok_c &= (ov == A)
        ok_T &= (sum(A) >= D) and (sum(A) - D < A[0] + A[-1]) and (sum(I_) <= D)
        ra, rb = g.evaluate(A)["metrics"], g.evaluate(I_)["metrics"]
        ok_mono &= (ra["c100"] >= rb["c100"] and ra["c50"] >= rb["c50"] and ra["run"] >= rb["run"]
                    and ra["E"] >= rb["E"])
        if ra["w1"] is not None and rb["w1"] is not None:
            ok_mono &= ra["w1"] <= rb["w1"]
        if ra["w5"] is not None and rb["w5"] is not None:
            ok_mono &= ra["w5"] <= rb["w5"]
    check("P4a policy A selects exactly the intervals overlapping (S0,E)", ok_c)
    check("P4b T_A >= D, T_A - D < dt_entry + dt_exit, T_old <= D", ok_T)
    check("P4c counts/run/E/min-window under A are never better than under old policy", ok_mono)
    # P5 G3 FAIL => G4 FAIL for every n (the structural reason G3 FAIL cannot be isolated)
    ok = True
    for n in range(1, 40_001):
        forced = n - g.rank(99, n) + 1          # frames that must exceed 50_000 if P99 > 50_000
        ok &= forced * 1000 > g.G4_PER_MILLE * n
    check("P5 for n=1..40000: P99>50000 forces c50*1000 > 5n (G3 FAIL implies G4 FAIL)", ok)
    # P6 telescoping and exclusion consistency
    marks = g.marks_from([rnd.randint(5_000, 90_000) for _ in range(500)])
    dts = [b - a for a, b in zip(marks, marks[1:])]
    check("P6 sum(dts) == s_n - s_0", sum(dts) == marks[-1] - marks[0])
    # P7 old policy can never produce T > D (so a 120_000_001 us L2 series is impossible without policy A)
    ok = True
    for _ in range(300):
        dts = [rnd.randint(20_000, 40_000) for _ in range(3000)]
        marks = g.marks_from(dts)
        S0 = rnd.randint(1_000_000, 5_000_000); E = S0 + 20_000_000
        I_, _ = session.select(marks, S0, E, "IN")
        ok &= I_ is not None and sum(I_) <= E - S0
    check("P7 policy 'IN' always yields T <= D", ok)


# =============================================================================== 4. regressions
def run_regressions():
    print("\n== 4. REGRESSION TESTS FOR ERRORS FOUND IN EARLIER REVIEWS ==")
    n, T = 3600, 120_004_000
    check("R1 round(fps,2) would pass 29.99867 fps; exact criterion fails", round(n / (T / 1e6), 2) >= 30
          and not (n * 1_000_000 >= 30 * T))
    f32 = struct.unpack("f", struct.pack("f", 1000.0 / 30.0))[0]
    check("R2 float32 33.3333 ms > 33.3 (old P0-1 false positive); integer 33_333 <= 34_330",
          f32 > 33.3 and 33_333 <= g.BUDGET_US, repr(f32))
    r = g.evaluate([GOOD := 20_000] * 1980 + [50_000] * 20)
    check("R3 50_000 us is not > 50_000 (no hidden tolerance either way)", r["metrics"]["c50"] == 0)
    r = g.evaluate([20_000] * 1980 + [50_001] * 20)
    check("R3b 50_001 us counts", r["metrics"]["c50"] == 20)
    ev = cases.catalogue()
    e2b = next(c for c in ev if c["id"] == "E2b")
    s = sorted(e2b["dts"])
    check("R4 E2b: element at rank 1900 is 34331 (recomputed)", s[g.rank(95, 2000) - 1] == 34_331
          and s[1898] == 34_330 and s[1900] == 40_000)
    # R5: every isolating case fails exactly the gates it was built for (done in section 1); here: no case
    # silently combines two violations unless declared
    # R6 hitches at the boundary survive policy A and vanish under the old/clip policies
    byid = {c["id"]: c for c in ev}
    for cid in ("B1", "B1b", "B2", "B3", "B6"):
        s = byid[cid]["session"]
        a = session.evaluate_session(s["marks"], s["S0"], s["E"], [], "A")
        old = session.evaluate_session(s["marks"], s["S0"], s["E"], [], "IN")
        check("R6 %s: policy A sees the hitch (G5 FAIL)" % cid, a["gates"]["G5"] == "FAIL")
        check("R6 %s: OLD strict-inside policy hides it (G5 PASS) -> bug reproduced" % cid,
              old["gates"]["G5"] == "PASS")
    for cid in ("B1b", "B2", "B6"):
        s = byid[cid]["session"]
        cl = session.evaluate_session(s["marks"], s["S0"], s["E"], [], "CLIP")
        check("R6 %s: CLIP policy also hides it" % cid, cl["gates"]["G5"] == "PASS")
    # R7: C7 contradiction in the previous table
    fc = c7.FireController(600); fc.update(0)
    fc.k = 2                    # next = 200_000
    check("R7 next=200000, now=199999 -> cannot fire", fc.update(199_999) == "WAIT" and fc.slot() == 200_000)
    # R8: E1c needs policy A
    check("R8 E1c L2 exists only with policy A (entry overhang)", byid["E1c-L2"]["session"] is not None)


# =============================================================================== 5. C7
def snap(fc):
    s = fc.state()
    return "anchor=%s,k=%s,next=%s" % (s["anchor"], s["k"], s["next"])


def c7_table():
    print("\n== 5. C7 TEMPORAL TABLE (rpm=600 -> I=100000 us; clock injected) ==")
    rows = []

    def P0():
        fc = c7.FireController(600); fc.update(0); return fc

    def add(i, label, fc, act, arg):
        before = snap(fc)
        nxt = fc.slot()
        if act == "update":
            dec = fc.update(arg)
            late = "" if nxt is None or dec in ("FIRE_FIRST", "PAUSED") else str(arg - nxt)
        elif act == "pause":
            fc.pause(arg); dec = "PAUSE(remaining=%d)" % fc.remaining; late = ""
        elif act == "resume":
            fc.resume(arg); dec = "RESUME"; late = ""
        else:
            fc.set_rpm(arg[0], arg[1]); dec = "SET_RPM(%d)" % arg[1]; late = ""
        rows.append("| %s | %s | %s | %s %s | %s | %s | %s | %s |" % (
            i, label, before, act, arg, late, dec, snap(fc), fc.slot()))
        return dec

    fc = c7.FireController(600)
    assert add("1", "first shot, immediate", fc, "update", 0) == "FIRE_FIRST"
    fc = P0(); assert add("2", "1 us early", fc, "update", 99_999) == "WAIT"
    fc = P0(); assert add("3", "exactly on slot", fc, "update", 100_000).startswith("FIRE_KEEP(late=0)")
    fc = P0(); d = add("4", "late = I-1", fc, "update", 199_999); assert d == "FIRE_KEEP(late=99899)" or d.startswith("FIRE_KEEP")
    fc = P0(); d = add("5", "late = I", fc, "update", 200_000); assert d.startswith("FIRE_REANCHOR")
    fc = P0(); d = add("6", "late = I+1", fc, "update", 200_001); assert d.startswith("FIRE_REANCHOR")
    fc = P0(); d = add("7", "late = 3I", fc, "update", 400_000); assert d.startswith("FIRE_REANCHOR")
    fc = P0()
    for i, (lab, t) in enumerate((("consecutive late #1", 150_000), ("consecutive late #2", 280_000),
                                  ("consecutive late #3", 390_000), ("consecutive late #4 (>=I)", 510_000))):
        add("8.%d" % (i + 1), lab, fc, "update", t)
    fc = P0()
    add("9.1", "pause before cooldown ends", fc, "pause", 40_000)
    add("9.2", "update while paused", fc, "update", 3_000_000)
    add("9.3", "resume 5 s later", fc, "resume", 5_040_000)
    add("9.4", "update at resume", fc, "update", 5_040_000)
    add("9.5", "1 us before cooldown ends", fc, "update", 5_099_999)
    add("9.6", "cooldown ends", fc, "update", 5_100_000)
    fc = P0()
    add("10.1", "pause with cooldown already over", fc, "pause", 130_000)
    add("10.2", "resume", fc, "resume", 500_000)
    add("10.3", "first update after resume", fc, "update", 500_000)
    fc = P0()
    add("11.1", "rpm 600->1200 (remaining 30000, new I=50000)", fc, "rpm", (70_000, 1200))
    add("11.2", "slot reached", fc, "update", 100_000)
    add("11.3", "next shot one new-I later", fc, "update", 150_000)
    fc = P0()
    add("12.1", "rpm 600->300 (remaining 30000 kept, new I=200000)", fc, "rpm", (70_000, 300))
    add("12.2", "slot reached", fc, "update", 100_000)
    add("12.3", "next slot is 200000 later", fc, "update", 299_999)
    add("12.4", "", fc, "update", 300_000)
    fc = c7.FireController(300); fc.update(0)
    add("13.1", "rpm 300->1200 with 190000 remaining (capped to new I=50000)", fc, "rpm", (10_000, 1200))
    add("13.2", "slot reached", fc, "update", 60_000)
    fc = c7.FireController(600)
    add("14.1", "first shot at a non-zero instant", fc, "update", 12_345)
    add("14.2", "", fc, "update", 50_000)
    add("14.3", "", fc, "update", 112_345)
    hdr = ("| # | case | previous state | action | late (now-next) | decision | new state | next shot slot |\n"
           "|---|---|---|---|---|---|---|---|\n")
    text = hdr + "\n".join(rows) + "\n"
    evidence_io.write_text(os.path.join(OUT, "c7_table.md"), text, OVERWRITE)
    print(text)
    # explicit post-conditions (hand-derived)
    def run(rpm, seq):
        fc = c7.FireController(rpm); out = []
        for a, t in seq:
            if a == "u": out.append((t, fc.update(t)))
            elif a == "p": fc.pause(t)
            elif a == "r": fc.resume(t)
        return fc, out
    fc, o = run(600, [("u", 0), ("p", 40_000), ("r", 5_040_000), ("u", 5_040_000), ("u", 5_099_999), ("u", 5_100_000)])
    check("C7 pause keeps remaining 60000: no fire before 5_100_000, fire at 5_100_000, next 5_200_000",
          o[1][1] == "WAIT" and o[2][1] == "WAIT" and o[3][1].startswith("FIRE") and fc.slot() == 5_200_000)
    fc, o = run(600, [("u", 0), ("u", 200_000)])
    check("C7 late==I re-anchors (next=300000)", o[1][1].startswith("FIRE_REANCHOR") and fc.slot() == 300_000)
    fc, o = run(600, [("u", 0), ("u", 199_999)])
    check("C7 late=I-1 keeps schedule (next=200000)", o[1][1].startswith("FIRE_KEEP") and fc.slot() == 200_000)


def c7_properties():
    print("\n== 6. C7 PROPERTIES ==")
    rnd = random.Random(777)
    ok_early = ok_reanchor = ok_window = ok_pause = True
    for trial in range(300):
        rpm = rnd.choice([60, 120, 300, 420, 600, 900, 1200])
        I = Fraction(c7.MIN_US, rpm)
        t, times = 0, []
        for _ in range(rnd.randint(200, 800)):
            t += rnd.choice([6_944, 8_333, 16_667, 33_333, 50_000]) + (rnd.choice([0, 0, 0, 400_000]) if rnd.random() < .05 else 0)
            times.append(t)
        fc = c7.FireController(rpm); shots = []
        for t in times:
            pre = fc.state(); a0, k0 = fc.anchor, fc.k
            nxt = fc.slot()
            d = fc.update(t)
            if d.startswith("FIRE"):
                shots.append(t)
                if a0 is not None:
                    ok_early &= (t >= a0 + k0 * I) and (t >= nxt)       # never before the ideal instant
                    late = t - nxt
                    if late * rpm >= c7.MIN_US:
                        ok_reanchor &= (fc.slot() == t + c7.ceil_div(c7.MIN_US, rpm))
                    else:
                        ok_reanchor &= (fc.slot() == nxt + (c7.ceil_div((k0 + 1) * c7.MIN_US, rpm) - c7.ceil_div(k0 * c7.MIN_US, rpm)))
            else:
                ok_early &= (a0 is None or t < nxt)
        # shots in any window x: <= floor(x/I)+2  (never 3 inside less than I) -- checked for several x
        for x in (int(I), int(2 * I), int(5 * I)):
            for i, ti in enumerate(shots):
                j = bisect_left(shots, ti + x)
                ok_window &= (j - i) <= math.floor(Fraction(x) / I) + 2
    check("C7-P1 never fires before its ideal slot (300 random runs)", ok_early)
    check("C7-P2 after late>=I next = now+I (no compensatory chain); after late<I schedule advances by exactly one slot", ok_reanchor)
    check("C7-P3 at most floor(x/I)+2 shots in any window x (so never a burst of 3 within I)", ok_window)
    # pause never consumes cooldown / never adds
    for trial in range(300):
        rpm = rnd.choice([120, 420, 600, 1200])
        fc = c7.FireController(rpm); fc.update(0)
        tp = rnd.randint(0, 3 * c7.ceil_div(c7.MIN_US, rpm))
        rem = max(fc.slot() - tp, 0)
        fc.pause(tp)
        tr = tp + rnd.randint(1, 10**9)
        fc.resume(tr)
        ok_pause &= (fc.slot() == tr + rem)
        ok_pause &= (fc.update(tr + rem - 1) == "WAIT" if rem > 0 else True)
        ok_pause &= fc.update(tr + rem).startswith("FIRE")
    check("C7-P4 pause preserves the remaining cooldown exactly (300 random)", ok_pause)
    # no cumulative drift, 1 hour
    for fps in (20, 30, 60, 120, 144):
        rpm = 420
        times = c7.update_times(fps, 3_600_000_000)
        shots = c7.new_rule_shots(rpm, times)
        nominal = Fraction(3_600_000_000 * rpm, c7.MIN_US)       # 25200
        check("C7-P5 1 h @%d fps: %d shots vs nominal %s" % (fps, len(shots), nominal), abs(len(shots) - nominal) <= 1)


def c7_simulation():
    print("\n== 7. C7 10 s SIMULATION, 420 RPM (I = 142857.142857 us) ==")
    rpm = 420; I = Fraction(c7.MIN_US, rpm)
    lines = ["| FPS | shots NEW | interval min/mean/max (us) | max dev vs ideal (us) | mean dev 1st/2nd half (us) | shots OLD (rpm eq.) | first 10 NEW shots: update:time_us |",
             "|---|---|---|---|---|---|---|"]
    stats = {}
    for fps in (20, 30, 60, 120, 144):
        times = c7.update_times(fps, 10_000_000)
        shots = c7.new_rule_shots(rpm, times)
        old = c7.old_rule_updates(rpm, times)
        gaps = [b - a for a, b in zip(shots, shots[1:])]
        devs = [Fraction(t) - j * I for j, t in enumerate(shots)]
        period = max(b - a for a, b in zip(times, times[1:]))
        check("C7-S %dfps: 70 shots" % fps, len(shots) == 70)
        check("C7-S %dfps: 0 <= dev <= frame period" % fps, all(0 <= d <= period + 1 for d in devs))
        h1 = sum(devs[:35]) / 35; h2 = sum(devs[35:]) / 35
        check("C7-S %dfps: no drift (half means within one frame)" % fps, abs(h1 - h2) <= period)
        check("C7-S %dfps: one shot per update" % fps, len(set(shots)) == len(shots))
        idx = {t: i for i, t in enumerate(times)}
        first10 = ", ".join("%d:%d" % (idx[t], t) for t in shots[:10])
        lines.append("| %d | %d | %d / %.1f / %d | %.1f | %.1f / %.1f | %d (%.1f) | %s |" % (
            fps, len(shots), min(gaps), sum(gaps) / len(gaps), max(gaps), float(max(devs)), float(h1), float(h2),
            len(old), len(old) * 6.0, first10))
        stats[fps] = (len(shots), len(old))
    check("C7-S old rule misses the nominal count at 30 fps (60 shots) -> regression detector", stats[30][1] == 60 and stats[30][0] == 70)
    text = "\n".join(lines) + "\n"
    evidence_io.write_text(os.path.join(OUT, "c7_sim_table.md"), text, OVERWRITE)
    print(text)
    # stall of 500 ms at 30 fps
    times = [t for t in c7.update_times(30, 4_000_000) if not (2_000_000 < t < 2_500_000)]
    new = c7.new_rule_shots(rpm, times)

    class Catch(c7.FireController):          # rejected variant: always keep the schedule (burst after stall)
        def update(self, now, held=True):
            if self.anchor is None:
                self.anchor, self.k = now, 1; return "FIRE_FIRST"
            if now < self.slot():
                return "WAIT"
            self.k += 1; return "FIRE_KEEP"
    fc = Catch(rpm); var = [t for t in times if fc.update(t).startswith("FIRE")]
    after = lambda sh: [t for t in sh if 2_400_000 <= t <= 3_200_000]
    gn = [b - a for a, b in zip(after(new), after(new)[1:])]
    gv = [b - a for a, b in zip(after(var), after(var)[1:])]
    print("  stall 2.0-2.5 s: NEW shots after stall %s  min gap %d" % (after(new), min(gn)))
    print("  stall 2.0-2.5 s: REJECTED catch-up variant %s  min gap %d" % (after(var), min(gv)))
    check("C7-S stall: NEW min gap >= 133333 (no burst)", min(gn) >= 133_333)
    check("C7-S stall: the catch-up variant does burst (min gap 33333) -> detector works", min(gv) == 33_333)


# =============================================================================== main
def main():
    print("Python", platform.python_version(), platform.platform())
    results = run_catalogue()
    run_g8_bound()
    run_properties()
    run_regressions()
    c7_table()
    c7_properties()
    c7_simulation()
    summary = dict(python=platform.python_version(), checks=CHECKS[0], failures=len(FAILS),
                   fail_detail=[list(f) for f in FAILS], cases=results)
    evidence_io.write_text(os.path.join(OUT, "results.json"), json.dumps(summary, indent=1, default=str), OVERWRITE)
    print("\n== SUMMARY: %d checks, %d failures ==" % (CHECKS[0], len(FAILS)))
    for f in FAILS:
        print("  FAIL:", f)
    sys.exit(1 if FAILS else 0)


if __name__ == "__main__":
    main()
