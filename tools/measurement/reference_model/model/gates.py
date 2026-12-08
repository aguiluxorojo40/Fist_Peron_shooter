"""Exact reference model of the FPS gates G1-G8 (spec v3).

Python >= 3.8, standard library only. All gate comparisons use integers
(microseconds) or exact fractions.Fraction. No float is used in any verdict.

Layer L1 = statistics over a list of interval durations `dts` (the already
selected STEADY set). Layer L2 (session.py) selects that set from marks.
"""
from bisect import bisect_right
from fractions import Fraction

# ---- nominal constants (decision A1: proposals, see SPEC) -------------------
BUDGET_US = 34_330          # G2 threshold, G6 run threshold, G8 excess origin
G3_PASS_US = 41_700         # P99 <= this -> PASS
G3_FAIL_US = 50_000         # P99 > this -> FAIL (between: REVIEW)
G4_LIM_US = 50_000          # count of dt strictly greater
G4_PER_MILLE = 5            # c50 * 1000 <= 5 * n
G5_LIM_US = 100_000         # count of dt strictly greater must be 0
G6_PASS_RUN, G6_REVIEW_RUN = 3, 5
W1_US, W5_US = 1_000_000, 5_000_000
G7A_MIN, G7B_MIN, G7B_PCT, G7C_MIN = 24, 28, 95, 140
G8_PCT = 3
FPS_MIN = 30

GATES = ("G1", "G2", "G3", "G4", "G5", "G6", "G7a", "G7b", "G7c", "G8")


def rank(p, n):
    """nearest-rank position (1-based) = ceil(p*n/100), integers only."""
    return (p * n + 99) // 100


def percentile(sorted_vals, p):
    return sorted_vals[rank(p, len(sorted_vals)) - 1]


def marks_from(dts, s0=0):
    m = [s0]
    for d in dts:
        m.append(m[-1] + d)
    return m


def F_at(marks, t):
    """Cumulative frame count, piecewise linear between marks (exact)."""
    n = len(marks) - 1
    if t >= marks[-1]:
        return Fraction(n)
    j = bisect_right(marks, t)           # marks[j-1] <= t < marks[j]
    return (j - 1) + Fraction(t - marks[j - 1], marks[j] - marks[j - 1])


def sliding_min(marks, L):
    """Exact minimum of phi_L(a)=F(a+L)-F(a) over a in [m0, mn-L].
    F is piecewise linear, so phi is piecewise linear in a with breakpoints
    in {m_j} U {m_j - L}; the minimum is at a breakpoint or an endpoint."""
    m0, mn = marks[0], marks[-1]
    if mn - m0 < L:
        return None, None
    hi = mn - L
    cands = {m0, hi}
    for m in marks:
        if m0 <= m <= hi:
            cands.add(m)
        if m0 <= m - L <= hi:
            cands.add(m - L)
    best, arg = None, None
    for a in sorted(cands):
        v = F_at(marks, a + L) - F_at(marks, a)
        if best is None or v < best:
            best, arg = v, a
    return best, arg


def tumbling(marks, L):
    """Fixed windows a_k = m0 + k*L, k = 0..floor(T/L)-1 (partial tail dropped)."""
    T = marks[-1] - marks[0]
    W = T // L
    vals = [F_at(marks, marks[0] + (k + 1) * L) - F_at(marks, marks[0] + k * L)
            for k in range(W)]
    return vals, T - W * L


def max_run_over(dts, thr):
    best = cur = 0
    for d in dts:
        cur = cur + 1 if d > thr else 0
        best = max(best, cur)
    return best


def evaluate(dts):
    """Layer L1. dts: list of positive ints (us). Returns metrics + gate states."""
    n = len(dts)
    assert n > 0 and all(isinstance(d, int) and d > 0 for d in dts), "dts must be positive ints"
    T = sum(dts)
    s = sorted(dts)
    P50, P95, P99 = percentile(s, 50), percentile(s, 95), percentile(s, 99)
    c50 = sum(1 for d in dts if d > G4_LIM_US)
    c100 = sum(1 for d in dts if d > G5_LIM_US)
    run = max_run_over(dts, BUDGET_US)
    E = sum(d - BUDGET_US for d in dts if d > BUDGET_US)
    marks = marks_from(dts)
    w1, _ = sliding_min(marks, W1_US)
    w5, _ = sliding_min(marks, W5_US)
    tum, tail = tumbling(marks, W1_US)
    ok = sum(1 for v in tum if v >= G7B_MIN)

    g = {}
    g["G1"] = "PASS" if n * 1_000_000 >= FPS_MIN * T else "FAIL"
    g["G2"] = "PASS" if P95 <= BUDGET_US else "FAIL"
    g["G3"] = "PASS" if P99 <= G3_PASS_US else ("REVIEW" if P99 <= G3_FAIL_US else "FAIL")
    g["G4"] = "PASS" if c50 * 1000 <= G4_PER_MILLE * n else "FAIL"
    g["G5"] = "PASS" if c100 == 0 else "FAIL"
    g["G6"] = "PASS" if run <= G6_PASS_RUN else ("REVIEW" if run <= G6_REVIEW_RUN else "FAIL")
    g["G7a"] = "NOT_MEASURED" if w1 is None else ("PASS" if w1 >= G7A_MIN else "FAIL")
    g["G7b"] = "NOT_MEASURED" if not tum else ("PASS" if ok * 100 >= G7B_PCT * len(tum) else "FAIL")
    g["G7c"] = "NOT_MEASURED" if w5 is None else ("PASS" if w5 >= G7C_MIN else "FAIL")
    g["G8"] = "PASS" if 100 * E <= G8_PCT * T else "FAIL"
    m = dict(n=n, T=T, P50=P50, P95=P95, P99=P99, c50=c50, c100=c100, run=run, E=E,
             w1=w1, w5=w5, W=len(tum), ok=ok, bad=len(tum) - ok, tail_us=tail,
             g1_lhs=n * 1_000_000, g1_rhs=FPS_MIN * T,
             g1_slack_x30=n * 1_000_000 - FPS_MIN * T)
    return dict(metrics=m, gates=g)


def verdict(gates):
    vals = list(gates.values())
    if "FAIL" in vals:
        return "FAIL"
    if "REVIEW" in vals:
        return "REVIEW"
    if "NOT_MEASURED" in vals:
        return "NOT_MEASURED"
    return "PASS"


def soak_s1(dts, win_us=120_000_000):
    """Soak drift criterion S1 (proposal A5): 100*F(last win) >= 95*F(first win)."""
    marks = marks_from(dts)
    if marks[-1] - marks[0] < 2 * win_us:
        return None
    f_first = F_at(marks, marks[0] + win_us) - F_at(marks, marks[0])
    f_last = F_at(marks, marks[-1]) - F_at(marks, marks[-1] - win_us)
    return dict(f_first=f_first, f_last=f_last, ok=(100 * f_last >= 95 * f_first))
