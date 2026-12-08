"""C7 fire-rate controller (spec v3), injected clock, integer microseconds.

I = 60_000_000 / rpm us (rational). Slot k time = anchor + ceil(k * 60e6 / rpm)  (integer ceil:
a shot can never be earlier than its ideal instant). late = now - slot. late < I  <=>  late*rpm < 60e6.
"""
from fractions import Fraction

MIN_US = 60_000_000


def ceil_div(a, b):
    return -((-a) // b)


class FireController:
    def __init__(self, rpm):
        self.rpm = rpm
        self.anchor = None
        self.k = 0
        self.paused = False
        self.remaining = 0

    # -- state helpers
    def I(self):
        return Fraction(MIN_US, self.rpm)

    def slot(self, k=None):
        k = self.k if k is None else k
        return None if self.anchor is None else self.anchor + ceil_div(k * MIN_US, self.rpm)

    def state(self):
        return dict(anchor=self.anchor, k=self.k, rpm=self.rpm, next=self.slot(), paused=self.paused)

    # -- events
    def update(self, now, held=True):
        """One call per game update. At most one shot. Returns decision string."""
        if self.paused:
            return "PAUSED"
        if not held:
            return "NOT_HELD"
        if self.anchor is None:
            self.anchor, self.k = now, 1
            return "FIRE_FIRST"
        nxt = self.slot()
        if now < nxt:
            return "WAIT"
        late = now - nxt
        if late * self.rpm < MIN_US:        # late < I : keep the schedule
            self.k += 1
            return "FIRE_KEEP(late=%d)" % late
        self.anchor, self.k = now, 1        # late >= I : re-anchor, lost slots are not recovered
        return "FIRE_REANCHOR(late=%d)" % late

    def pause(self, now):
        if self.paused:
            return
        self.remaining = max(self.slot() - now, 0) if self.anchor is not None else 0
        self.paused = True

    def resume(self, now):
        if not self.paused:
            return
        self.paused = False
        if self.anchor is not None:
            self.anchor = now + self.remaining - ceil_div(self.k * MIN_US, self.rpm)

    def set_rpm(self, now, rpm):
        """Decision A12-b (proposal): keep the remaining cooldown but never longer than the new interval."""
        if self.anchor is not None:
            rem = max(self.slot() - now, 0)
            new_I = ceil_div(MIN_US, rpm)
            rem = min(rem, new_I)
            self.rpm, self.k = rpm, 1
            self.anchor = now + rem - new_I
        else:
            self.rpm = rpm


def old_rule_updates(rpm, times):
    """Rule currently in hitscan_weapon.gd: next = now + int(60e6/rpm); one shot per update."""
    interval = int(MIN_US / rpm)
    nxt, shots = 0, []
    for t in times:
        if t >= nxt:
            shots.append(t)
            nxt = t + interval
    return shots


def update_times(fps, duration_us):
    out, i = [], 0
    while True:
        t = (i * 1_000_000) // fps
        if t >= duration_us:
            return out
        out.append(t)
        i += 1


def new_rule_shots(rpm, times):
    fc = FireController(rpm)
    return [t for t in times if fc.update(t).startswith("FIRE")]
