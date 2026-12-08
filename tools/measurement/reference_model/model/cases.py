"""Synthetic case catalogue (spec v3). Every case lists the EXACT interval series and the
expectation derived analytically (not copied from a previous run). run_checks.py compares
the model output with these expectations and aborts on any mismatch."""

import gates as g

GOOD = 20_000                     # 50 fps, 50 frames per exact second
TRI = [33_333, 33_333, 33_334]    # exactly 100_000 us per triple -> 30 fps


def spread(base, specials):
    """Insert specials evenly into base (never adjacent while len(specials) < len(base))."""
    n, m = len(base), len(specials)
    assert n >= m + 1
    at = [(i + 1) * n // (m + 1) for i in range(m)]
    out, si = [], 0
    for j, b in enumerate(base):
        while si < m and at[si] == j:
            out.append(specials[si]); si += 1
        out.append(b)
    assert si == m
    return out


def alt(big, small):
    out = []
    for i, b in enumerate(big):
        out.append(b)
        if i < len(small):
            out.append(small[i])
    return out


def sec_good():
    return [GOOD] * 50


# exact 1-second blocks (each sums to exactly 1_000_000 us; every "big" frame > 34_330 and the
# small ones are exactly 34_330, so no run longer than 1 for G6)
def sec24():   # 24 frames
    return alt([49_003] * 8 + [49_004] * 4, [34_330] * 12)


def sec23():   # 23 frames
    return alt([51_864] * 10 + [51_865] * 2, [34_330] * 11)


def sec27():   # 27 frames
    return alt([39_550] * 4 + [39_551] * 10, [34_330] * 13)


def sec28():   # 28 frames
    return alt([37_098] * 6 + [37_099] * 8, [34_330] * 14)


for _f, _n in ((sec24, 24), (sec23, 23), (sec27, 27), (sec28, 28)):
    _s = _f()
    assert len(_s) == _n and sum(_s) == 1_000_000, (_f.__name__, len(_s), sum(_s))


def seconds(plan):
    """plan: dict second_index -> block function; all others are good seconds. 120 s total."""
    out = []
    for i in range(120):
        out += plan[i]() if i in plan else sec_good()
    return out


def L2_aligned(steady, pre=None, post=None, D=120_000_000, events=()):
    pre = pre if pre is not None else [GOOD] * 500
    post = post if post is not None else [GOOD] * 10
    marks = g.marks_from(pre + steady + post)
    S0 = marks[len(pre)]
    return dict(marks=marks, S0=S0, E=S0 + D, events=list(events))


def C(id, layer, desc, expect, metrics=None, **kw):
    return dict(id=id, layer=layer, desc=desc, expect=expect, metrics=metrics or {}, **kw)


def L1(id, desc, dts, expect, metrics=None):
    return C(id, "L1", desc, expect, metrics, dts=dts)


def L2(id, desc, sess, expect, metrics=None, validity="VALID", code=None, boundary=None):
    return C(id, "L2", desc, expect, metrics, session=sess, validity=validity, code=code, boundary=boundary)


def catalogue():
    cs = []
    # ---------------- G1: exact mean criterion -----------------------------------------
    cs.append(L1("N1", "locked 30 fps 120 s: n=3600,T=120_000_000 (equality)", TRI * 1200, {},
                 dict(n=3600, T=120_000_000, P95=33_334, P99=33_334, g1_slack_x30=0)))
    cs.append(L1("N2", "locked 30 fps 600 s", TRI * 6000, {}, dict(n=18_000, T=600_000_000)))
    cs.append(L1("N3", "6000 x 20_000 (50 fps)", [GOOD] * 6000, {}, dict(n=6000, T=120_000_000, P95=GOOD)))
    cs.append(L1("N4", "slow minority: 5400x30000,300x36000,300x40000 (10% > budget)",
                 ([30_000] * 18 + [36_000, 40_000]) * 300, {"G2": "FAIL"},
                 dict(n=6000, T=184_800_000, P95=36_000, P99=40_000, run=2)))
    e1b = TRI * 1199 + [33_333, 66_667]
    cs.append(L1("E1b", "one frame fewer (n=3599, T=120_000_000)", e1b, {"G1": "FAIL"},
                 dict(n=3599, T=120_000_000, g1_slack_x30=-1_000_000)))
    e1c = TRI * 1199 + [33_333, 33_334, 33_334]
    cs.append(L1("E1c", "T=120_000_001 (+1 us), n=3600  [L1 form]", e1c, {"G1": "FAIL"},
                 dict(n=3600, T=120_000_001, g1_slack_x30=-30)))
    e1d = TRI * 1199 + [33_333, 33_333, 33_333]
    cs.append(L1("E1d", "T=119_999_999 (-1 us), n=3600", e1d, {}, dict(n=3600, T=119_999_999, g1_slack_x30=30)))
    e1h = TRI * 1199 + [33_333, 33_333, 33_334 + 4_000]
    cs.append(L1("E1h", "29.99867 fps: n=3600, T=120_004_000 (round(fps,2) would PASS)", e1h, {"G1": "FAIL"},
                 dict(n=3600, T=120_004_000)))
    cs.append(L1("E1f", "600 s, 17_999 intervals", TRI * 5999 + [33_333, 66_667], {"G1": "FAIL"},
                 dict(n=17_999, T=600_000_000)))
    cs.append(L1("E1g", "600 s, 18_000 intervals, T=600_000_001", TRI * 5999 + [33_333, 33_334, 33_334],
                 {"G1": "FAIL"}, dict(n=18_000, T=600_000_001)))
    # ---------------- G2: P95 rank boundary ---------------------------------------------
    b_a = [GOOD] * 1000 + [34_330] * 900
    cs.append(L1("E2a", "1000x20000+900x34330+100x40000: rank 1900 -> 34330 (100 over budget)",
                 spread(b_a, [40_000] * 100), {}, dict(n=2000, T=54_897_000, P95=34_330, P99=40_000, run=1)))
    b_b = [GOOD] * 1000 + [34_330] * 899 + [34_331]
    cs.append(L1("E2b", "1000x20000+899x34330+1x34331+100x40000: rank 1900 -> 34331 (101 over budget)",
                 spread(b_b, [40_000] * 100), {"G2": "FAIL"},
                 dict(n=2000, T=54_897_001, P95=34_331, P99=40_000)))
    cs.append(L1("E2f", "1899x20000 + 101x40000: rank 1900 is a 40000 frame",
                 spread([GOOD] * 1899, [40_000] * 101), {"G2": "FAIL"}, dict(n=2000, P95=40_000)))
    cs.append(L1("E2g", "1901x20000 + 99x40000: rank 1900 is a 20000 frame",
                 spread([GOOD] * 1901, [40_000] * 99), {}, dict(n=2000, P95=GOOD, P99=40_000)))
    # ---------------- G3 / G4 / G5 --------------------------------------------------------
    for X, ex in ((41_700, {}), (41_701, {"G3": "REVIEW"}), (50_000, {"G3": "REVIEW"}),
                  (50_001, {"G3": "FAIL", "G4": "FAIL"})):
        cs.append(L1("E3(%d)" % X, "1979x20000 + 21x%d : P99 rank 1980 is the first big frame" % X,
                     spread([GOOD] * 1979, [X] * 21), ex, dict(n=2000, P99=X)))
    cs.append(L1("E3e", "1980x20000 + 20x50001: P99 stays 20000, G4 trips alone",
                 spread([GOOD] * 1980, [50_001] * 20), {"G4": "FAIL"}, dict(n=2000, P99=GOOD, c50=20)))
    cs.append(L1("E4a", "1990x20000 + 10x50001: c50*1000 = 5*n (equality)",
                 spread([GOOD] * 1990, [50_001] * 10), {}, dict(n=2000, c50=10)))
    cs.append(L1("E4b", "1989x20000 + 11x50001", spread([GOOD] * 1989, [50_001] * 11), {"G4": "FAIL"},
                 dict(n=2000, c50=11)))
    cs.append(L1("E4c", "1980x20000 + 20x50000: 50000 is not > 50000",
                 spread([GOOD] * 1980, [50_000] * 20), {}, dict(n=2000, c50=0, P99=GOOD)))
    cs.append(L1("E5a", "1999x20000 + 1x100000 (not > 100000)", spread([GOOD] * 1999, [100_000]), {},
                 dict(n=2000, c50=1, c100=0)))
    cs.append(L1("E5b", "1999x20000 + 1x100001", spread([GOOD] * 1999, [100_001]), {"G5": "FAIL"},
                 dict(n=2000, c100=1)))
    # ---------------- G6 runs ---------------------------------------------------------------
    for r, st in ((3, {}), (4, {"G6": "REVIEW"}), (5, {"G6": "REVIEW"}), (6, {"G6": "FAIL"})):
        cs.append(L1("E6(r=%d)" % r, "(200x20000, %dx34331)x10" % r, ([GOOD] * 200 + [34_331] * r) * 10, st,
                     dict(n=2000 + 10 * r, run=r)))
    cs.append(L1("E6e", "100 consecutive 34330 (not > budget): run 0", [GOOD] * 200 + [34_330] * 100 + [GOOD] * 200, {},
                 dict(n=500, run=0, P95=34_330)))
    # ---------------- hitches ----------------------------------------------------------------
    cs.append(L1("H1", "5999x20000 + 100000", [GOOD] * 3000 + [100_000] + [GOOD] * 2999, {},
                 dict(n=6000, T=120_080_000, c100=0)))
    cs.append(L1("H2", "5999x20000 + 100001", [GOOD] * 3000 + [100_001] + [GOOD] * 2999, {"G5": "FAIL"},
                 dict(n=6000, T=120_080_001, c100=1)))
    cs.append(L1("H3", "+540000: window phi = 1+(1e6-540000)/20000 = 24 (equality)",
                 [GOOD] * 3000 + [540_000] + [GOOD] * 2999, {"G5": "FAIL"}, dict(n=6000, T=120_520_000, w1=24)))
    cs.append(L1("H4", "+540001: phi = 23.99995", [GOOD] * 3000 + [540_001] + [GOOD] * 2999,
                 {"G5": "FAIL", "G7a": "FAIL"}, dict(n=6000, T=120_520_001)))
    # ---------------- simultaneous violations --------------------------------------------------
    cs.append(L1("F1", "(16667,50000)x1000 alternation", [16_667, 50_000] * 1000,
                 {"G1": "FAIL", "G2": "FAIL", "G3": "REVIEW", "G8": "FAIL"},
                 dict(n=2000, T=66_667_000, P95=50_000, P99=50_000, c50=0, run=1, g1_slack_x30=-10_000)))
    cs.append(L1("F1b", "(16667,50001)x1000", [16_667, 50_001] * 1000,
                 {"G1": "FAIL", "G2": "FAIL", "G3": "FAIL", "G4": "FAIL", "G8": "FAIL"}, dict(c50=1000)))
    cs.append(L1("F2", "3000x40000 total degradation", [40_000] * 3000,
                 {"G1": "FAIL", "G2": "FAIL", "G6": "FAIL", "G7b": "FAIL", "G7c": "FAIL", "G8": "FAIL"},
                 dict(n=3000, T=120_000_000, run=3000, w1=25, w5=125)))
    cs.append(L1("J2", "(20000,46000)x1500", [GOOD, 46_000] * 1500,
                 {"G2": "FAIL", "G3": "REVIEW", "G8": "FAIL"}, dict(n=3000, T=99_000_000, P95=46_000)))
    cs.append(L1("I1", "4500x20000 then 833x36000 (sustained slow stretch)", [GOOD] * 4500 + [36_000] * 833,
                 {"G2": "FAIL", "G6": "FAIL", "G7b": "FAIL", "G7c": "FAIL"},
                 dict(n=5333, T=119_988_000, run=833, P95=36_000)))
    # ---------------- G7 (L2, aligned: S0 and E are marks, T = 120_000_000 exactly) --------------------
    cs.append(L2("E7a", "119 good s + one 24-frame second: min sliding phi = 24 (equality)",
                 L2_aligned(seconds({30: sec24})), {}, dict(n=5974, T=120_000_000, w1=24, bad=1, W=120, c50=0)))
    cs.append(L2("E7b", "same with a 23-frame second", L2_aligned(seconds({30: sec23})), {"G7a": "FAIL"},
                 dict(n=5973, T=120_000_000, w1=23, bad=1, c50=12)))
    p6 = {i: sec27 for i in (1, 4, 7, 10, 13, 16)}
    cs.append(L2("E8a", "6 spaced 27-frame seconds: ok*100 = 11400 = 95*W (equality)", L2_aligned(seconds(p6)), {},
                 dict(n=5862, T=120_000_000, ok=114, bad=6, W=120, w1=27)))
    p7 = dict(p6); p7[19] = sec27
    cs.append(L2("E8b", "7 spaced 27-frame seconds", L2_aligned(seconds(p7)), {"G7b": "FAIL"},
                 dict(n=5839, ok=113, bad=7, w5=Fraction_(204))))
    cs.append(L2("E8c", "7 CONTIGUOUS 27-frame seconds (not isolated: G7b and G7c)",
                 L2_aligned(seconds({i: sec27 for i in range(1, 8)})), {"G7b": "FAIL", "G7c": "FAIL"},
                 dict(n=5839, bad=7, w5=135)))
    cs.append(L2("E9a", "5 contiguous 28-frame seconds: min 5 s window = 140 (equality)",
                 L2_aligned(seconds({i: sec28 for i in range(10, 15)})), {},
                 dict(n=5890, w5=140, bad=0, w1=28)))
    pl = {i: sec28 for i in range(10, 14)}; pl[14] = sec27
    cs.append(L2("E9b", "4x28 + 1x27 contiguous: window = 139", L2_aligned(seconds(pl)), {"G7c": "FAIL"},
                 dict(n=5889, w5=139, bad=1, w1=27)))
    # ---------------- G8 (L2 aligned, 120 s) --------------------------------------------------------------
    cs.append(L2("E10a", "19847x5000 + 500x41530: 100*E = 3*T (equality)",
                 L2_aligned(spread([5_000] * 19_847, [41_530] * 500)), {},
                 dict(n=20_347, T=120_000_000, E=3_600_000, P99=41_530, P95=5_000, run=1)))
    cs.append(L2("E10b", "19838x5000 + 1x3470 + 501x41530: 100*E > 3*T",
                 L2_aligned(spread([5_000] * 19_838 + [3_470], [41_530] * 501)), {"G8": "FAIL"},
                 dict(n=20_340, T=120_000_000, E=3_607_200)))
    return cs + boundary_cases() + validity_cases() + [
        L2("N1-L2", "30 fps aligned, S0 and E marks: T=D exactly -> equality PASS",
           L2_aligned(TRI * 1200), {}, dict(n=3600, T=120_000_000)),
        L2("E1c-L2", "T=120_000_001 with entry overhang of 1 us (needs policy A)", dict(
            marks=g.marks_from([19_999] + [GOOD] * 499 + TRI * 1199 + [33_333, 33_334, 33_334] + [GOOD] * 10),
            S0=10_000_000, E=130_000_000, events=[]),
           {"G1": "FAIL"}, dict(n=3600, T=120_000_001), boundary=dict(entry_overhang=1, exit_overhang=0)),
    ]


def Fraction_(x):
    from fractions import Fraction
    return Fraction(x)


# ----------------------------------------------------------------------------------------------------------
def boundary_marks(pre, steady, post):
    return g.marks_from(pre + steady + post)


def boundary_cases():
    S0, E = 10_000_000, 130_000_000
    cs = []

    def sess(intervals):
        return dict(marks=g.marks_from(intervals), S0=S0, E=E, events=[])

    base = [GOOD] * 6500 + [GOOD] * 10                              # marks on the 20000 grid
    cs.append(L2("B0", "no hitch (control)", sess(base), {}, dict(n=6000, T=120_000_000)))
    # hitch straddling S0 centrally
    b1 = [GOOD] * 488 + [500_000] + [GOOD] * 5987 + [GOOD] * 10
    cs.append(L2("B1", "500 ms hitch straddles S0 (240 ms before, 260 ms after)", sess(b1), {"G5": "FAIL"},
                 dict(n=5988, T=120_240_000, c100=1), boundary=dict(entry_overhang=240_000)))
    # hitch with only 40 ms inside STEADY at the entry
    b1b = [GOOD] * 477 + [500_000] + [GOOD] * 5998 + [GOOD] * 10
    cs.append(L2("B1b", "500 ms hitch, only 40 ms after S0", sess(b1b), {"G5": "FAIL"},
                 dict(n=5999, T=120_460_000, c100=1), boundary=dict(entry_overhang=460_000)))
    # hitch with only 40 ms before E
    b2 = [GOOD] * 500 + [GOOD] * 5998 + [500_000] + [GOOD] * 10
    cs.append(L2("B2", "500 ms hitch starts 40 ms before E", sess(b2), {"G5": "FAIL"},
                 dict(n=5999, T=120_460_000, c100=1), boundary=dict(exit_overhang=460_000)))
    b3 = [GOOD] * 477 + [500_000] + [GOOD] * 5996 + [500_000] + [GOOD] * 10
    cs.append(L2("B3", "500 ms hitch at entry AND at exit", sess(b3), {"G5": "FAIL"},
                 dict(n=5998, T=120_920_000, c100=2)))
    b4 = [GOOD] * 475 + [500_000] + [GOOD] * 6000 + [GOOD] * 10    # hitch ends exactly at S0 -> outside
    cs.append(L2("B4", "hitch ends exactly at S0: entirely outside STEADY, not counted", sess(b4), {},
                 dict(n=6000, T=120_000_000, c100=0)))
    b5 = [GOOD] * 500 + [GOOD] * 6000 + [500_000] + [GOOD] * 10    # hitch starts exactly at E -> outside
    cs.append(L2("B5", "hitch starts exactly at E: entirely outside STEADY, not counted", sess(b5), {},
                 dict(n=6000, T=120_000_000, c100=0)))
    b6 = [GOOD] * 500 + [GOOD] * 5999 + [19_999] + [500_000] + [GOOD] * 10     # mark at E-1, hitch crosses E by 499_999
    cs.append(L2("B6", "mark at E-1 then 500 ms hitch: overlaps STEADY by 1 us, counted whole", sess(b6),
                 {"G5": "FAIL"}, dict(c100=1), boundary=dict(exit_overhang=499_999)))
    return cs


def validity_cases():
    cs = []
    st = [GOOD] * 6000

    def ev(events, steady=None, **kw):
        s = L2_aligned(steady if steady is not None else st)
        s["events"] = events
        return s
    base = L2_aligned(st)
    S0, E = base["S0"], base["E"]
    cs.append(L2("V3", "PAUSE inside STEADY", ev([(S0 + 5_000_000, "PAUSE")]), None, validity="INVALID",
                 code="INVALID_EVENT"))
    cs.append(L2("V4", "FOCUS_LOST exactly at entry mark (outside the set, inside guard)", ev([(S0, "FOCUS_LOST")]), {},
                 dict(n=6000), validity="REVIEW", code="EVENT_NEAR_ENTRY"))
    cs.append(L2("V4b", "FOCUS_LOST 2 s + 1 us before entry: outside guard", ev([(S0 - 2_000_001, "FOCUS_LOST")]), {},
                 dict(n=6000), validity="VALID"))
    cs.append(L2("V5", "PROFILE_CHANGE exactly at E (belongs to last interval)", ev([(E, "PROFILE_CHANGE")]), None,
                 validity="INVALID", code="INVALID_EVENT"))
    cs.append(L2("V6", "PAUSE at E+1 (after the set)", ev([(E + 1, "PAUSE")]), {}, dict(n=6000), validity="VALID"))
    cs.append(L2("V7", "non-invalidating note inside", ev([(S0 + 1_000_000, "NOTE")]), {}, dict(n=6000), validity="VALID"))
    bad = list(base["marks"]); bad[100] = bad[99]
    cs.append(L2("V1", "dt = 0", dict(marks=bad, S0=S0, E=E, events=[]), None, validity="INVALID", code="INVALID_NONPOS"))
    bad2 = list(base["marks"]); bad2[100] = bad2[99] - 5
    cs.append(L2("V2", "dt < 0", dict(marks=bad2, S0=S0, E=E, events=[]), None, validity="INVALID", code="INVALID_NONPOS"))
    cs.append(L2("V9", "capture ends before E (no exit mark)", dict(marks=base["marks"][:6500], S0=S0, E=E, events=[]),
                 None, validity="INVALID", code="INVALID_DURATION:NO_EXIT_MARK"))
    cs.append(L2("V10", "no mark at or before S0", dict(marks=base["marks"][501:], S0=S0, E=E, events=[]),
                 None, validity="INVALID", code="INVALID_DURATION:NO_ENTRY_MARK"))
    cs.append(L2("V11", "last mark exactly E (complete)", dict(marks=base["marks"][:6501], S0=S0, E=E, events=[]), {},
                 dict(n=6000, T=120_000_000), validity="VALID"))
    cs.append(L2("V12", "1.5 s interval, no event: kept (real hitch), VALID",
                 L2_aligned([GOOD] * 5925 + [1_500_000]), {"G5": "FAIL", "G7a": "FAIL"},
                 dict(n=5926, T=120_000_000, c100=1), validity="VALID"))
    cs.append(L2("V13", "5.0 s interval, no event: REVIEW SUSPECT_LONG",
                 L2_aligned([GOOD] * 5750 + [5_000_000]), {"G5": "FAIL", "G7a": "FAIL", "G7c": "FAIL", "G8": "FAIL"},
                 dict(n=5751, T=120_000_000), validity="REVIEW", code="SUSPECT_LONG"))
    return cs
