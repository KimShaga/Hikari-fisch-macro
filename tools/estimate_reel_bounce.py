# SPDX-License-Identifier: AGPL-3.0-only
"""Estimate wall restitution from fast reversals in a local reel-debug.log.

    python tools/estimate_reel_bounce.py path/to/reel-debug.log

Speeds are in track widths per second. A near-wall reversal between logged
positions is a candidate contact. Slow reversals can be ordinary braking.
"""

import argparse
from bisect import bisect_right
from itertools import pairwise
from math import expm1
from typing import NamedTuple

if __package__:
    from .estimate_reel_physics import ordinary_rods
else:
    from estimate_reel_physics import ordinary_rods


class Drive(NamedTuple):
    delay: float
    base: float
    rise: float
    ramp: float
    drag: float


MODELS = {"fixed": Drive(0.050, 1.20, 0, 0.30, 0),
          "ramp": Drive(0.012, 0.15, 1.56, 0.34, 0.56)}


def basis(dt, drag):
    """Position responses to initial velocity, unit force and unit force slope."""
    if not drag:
        return dt, dt**2 / 2, dt**3 / 6
    b = -expm1(-drag * dt) / drag
    c = (dt - b) / drag
    return b, c, (dt**2 / 2 - c) / drag


def motion(times, events, model):
    """One free-motion solution, integrating each linear force segment exactly."""
    start = bisect_right(events, (min(times) - model.delay, 1)) - 1
    if start < 0:
        return {}
    # Insert ramp endpoints unless superseded by the next input.
    changes, stop = {}, max(times)
    for t, sign in events[start:]:
        t += model.delay
        if t > stop:
            break
        changes[t] = (sign * model.base, sign * model.rise / model.ramp)
    for t, end in pairwise((*changes, stop)):
        if t + model.ramp < end:
            base, slope = changes[t]
            changes[t + model.ramp] = (base + slope * model.ramp, 0)
    result = {}
    last = min(changes)
    x = v = force = slope = 0.0
    for t in sorted(times | changes.keys()):
        dt = t - last
        b, c, d = basis(dt, model.drag)
        x += v * b + force * c + slope * d
        v += (force - model.drag * v) * b + slope * c
        force, slope = changes.get(t, (force + slope * dt, slope))
        result[t] = x, v
        last = t
    return result


def fit(parts, events, grid, model, contact_ms):
    sol = motion(set(grid) | {t for part in parts for t, _ in part}, events, model)
    if not sol:
        return None

    def velocity(tc, points):
        # Anchor the trajectory at the wall at tc. The remaining unknown is
        # velocity at contact, which enters the displacement linearly.
        x0, v0 = sol[tc]
        pairs = [(basis(t - tc, model.drag)[0], z - sol[t][0] + x0) for t, z in points]
        dv = sum(b * y for b, y in pairs) / sum(b * b for b, _ in pairs)
        return sum((b * dv - y)**2 for b, y in pairs), v0 + dv

    before, after = [[velocity(t, part) for t in grid] for part in parts]
    # The wall may clamp the bar for a frame before motion resumes.
    best = min(((a + b, -vin, vout) for i, (a, vin) in enumerate(before)
                for b, vout in after[i:i + contact_ms + 1] if vin < 0 < vout), default=None)
    return best[1:] if best else None


def reversals(samples, side, window):
    z = [(p.x if side == 1 else 1 - p.x) - p.width / 2 for p in samples]
    for j in range(1, len(z) - 1):
        if not (-0.001 <= z[j] <= 0.02 and z[j - 1] > z[j] <= z[j + 1]):
            continue
        center = samples[j].t
        # Look beyond the nearest two frames, which can straddle impact.
        slopes = [(p.t - center, (d - z[j]) / abs(p.t - center))
                  for p, d in zip(samples, z) if 0.045 <= abs(p.t - center) <= 0.260]
        if not (any(dt < 0 and v > 0.40 for dt, v in slopes)
                and any(dt > 0 and v > 0.18 for dt, v in slopes)):
            continue
        lo = hi = j
        if z[j] > 1e-5:
            lo, hi = (j - 1, j) if z[j - 1] < z[j + 1] else (j, j + 1)
        left, right = samples[lo].t, samples[hi].t
        mid = (left + right) / 2
        points = [(p.t, d) for p, d in zip(samples, z) if abs(p.t - mid) <= window and d > 1e-5]
        parts = [[p for p in points if p[0] <= left], [p for p in points if p[0] >= right]]
        if min(map(len, parts)) < 2:
            continue
        pad = 22 if lo == hi else 12
        grid = [left + ms / 1000 for ms in range(-pad, int((right - left) * 1000) + pad + 1)]
        yield samples[j].line, lo == hi, parts, grid


def report(segments, window, contact_ms):
    impacts = []
    for samples in segments:
        transitions = [event for p in samples for event in p.events]
        if not transitions or any(t1 > t2 for (t1, _), (t2, _) in pairwise(transitions)):
            continue
        for side in (1, -1):
            events = [(t, s * side) for t, s in transitions]
            for line, seen, parts, grid in reversals(samples, side, window):
                fits = {key: fit(parts, events, grid, m, contact_ms) for key, m in MODELS.items()}
                if all(fits.values()):
                    impacts.append((line, "left" if side == 1 else "right", seen, fits))
    if not impacts:
        print("  No usable fast wall reversals")
        return
    for line, wall, seen, fits in sorted(impacts):
        values = [f"{key} in={a:.3f} out={b:.3f} e={b/a:.3f}" for key, (a, b) in fits.items()]
        print(f"  L{line} {wall} {'observed' if seen else 'inferred'}  " + "  ".join(values))
    for key in MODELS:
        pairs = [fits[key] for _, _, _, fits in impacts]
        e = sum(a * b for a, b in pairs) / sum(a * a for a, _ in pairs)
        print(f"  {key} pooled e={e:.3f} (n={len(pairs)})")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log")
    parser.add_argument("--window-ms", type=int, default=245, help="time on each side of impact")
    parser.add_argument("--contact-ms", type=int, default=22, help="max time clamped at the wall")
    args = parser.parse_args()
    if args.window_ms <= 0 or args.contact_ms < 0:
        parser.error("window must be positive and contact duration nonnegative")
    try:
        rods = ordinary_rods(args.log, gap_s=0.20)
    except OSError as exc:
        parser.error(str(exc))
    if not rods:
        parser.error("No ordinary reel samples with input events and normalized geometry")
    for rod, segments in rods.items():
        print(rod)
        report(segments, args.window_ms / 1000, args.contact_ms)
