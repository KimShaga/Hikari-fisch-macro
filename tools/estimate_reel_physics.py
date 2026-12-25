# SPDX-License-Identifier: AGPL-3.0-only
"""Fit ordinary reel motion from a local log. Requires Python 3.10+ and NumPy.

    python tools/estimate_reel_physics.py path/to/reel-debug.log

Units are track widths and seconds. With sign +1 for down, -1 for up,
    acceleration = sign * (base + rise * min(age / ramp, 1)) - drag * velocity
Age restarts at each delayed *dispatched* transition. Delay includes measurement
timing. The log does not tell us exactly when the game accepted each command.
"""

import argparse
from bisect import bisect_left
import math
from pathlib import Path
from typing import NamedTuple


class Sample(NamedTuple):
    rod: str
    t: float
    x: float
    width: float
    events: list[tuple[float, int]]
    line: int


def load_segments(path: str | Path, gap_s: float = 0.240) -> list[list[Sample]]:
    """Read locally, splitting on gaps, invalid geometry, rod and clock changes."""
    segments = []
    previous = None
    with open(path, encoding="utf-8-sig", errors="replace") as log:
        for number, line in enumerate(log, 1):
            fields = dict(token.split("=", 1) for token in line.split() if "=" in token)
            try:
                rod = fields["rod"]
                t = float(fields["inputMs"]) / 1000
                x = float(fields["rectBarN"])
                if fields["geom"] != "ok" or not math.isfinite(t) or not 0 <= x <= 1:
                    raise ValueError
                try:
                    width = float(fields["barW"])
                except (KeyError, ValueError):
                    width = (float(fields["barR"]) - float(fields["barL"])) / float(fields["trackW"])
                if not 0 < width <= 1.001:
                    raise ValueError
                events = []
                for event in fields["inputEvents"].split(","):
                    if event == "-":
                        continue
                    at, edge = event.split(":")
                    when = float(at) / 1000
                    if not 0 <= when <= t:
                        raise ValueError
                    events.append((when, {"D": 1, "U": -1}[edge]))
            except (KeyError, ValueError, ZeroDivisionError):
                previous = None
                continue
            if previous is None or rod != previous.rod or not 0 < t - previous.t < gap_s:
                segments.append([])
            previous = Sample(rod, t, x, width, events, number)
            segments[-1].append(previous)
    return segments


def ordinary_rods(path: str | Path, gap_s: float = 0.240) -> dict[str, list[list[Sample]]]:
    """Mirror the special rod exclusions from shared/Memory.ahk."""
    special = ("noiseform", "stellarwave", "stellawave", "halibut", "pinion", "bellona",
               "waraxe", "tranquility", "dreambreaker", "lullaby", "requiem")
    rods = {}
    for segment in load_segments(path, gap_s):
        name = segment[0].rod
        if name not in ("", "—", "-") and not any(s in name.lower().replace("_", "") for s in special):
            rods.setdefault(name, []).append(segment)
    return rods


def nearest(times, target):
    i = min(bisect_left(times, target), len(times) - 1)
    return i - 1 if i and target - times[i - 1] <= times[i] - target else i


def windows(segments):
    """Use a triangular time kernel on both measured motion and input."""
    import numpy as np

    grid = np.arange(-108, 88) * 0.004  # includes 80 ms of input history
    for group, samples in enumerate(segments):
        t = np.array([p.t for p in samples])
        x = np.array([p.x for p in samples])
        events = [event for p in samples for event in p.events]
        moving = np.flatnonzero(abs(x - 0.5) > 0.00035)
        if not events or not len(moving):
            continue
        at, sign = np.array(events).T
        if np.any(np.diff(at) < 0):
            continue
        # Reject the frozen opening animation and contacts with the walls.
        clearance = np.minimum(x, 1 - x) - np.array([p.width for p in samples]) / 2
        area = np.r_[0, np.cumsum(np.diff(t) * (x[1:] + x[:-1]) / 2)]
        for j, center in enumerate(t):
            i, k = nearest(t, center - 0.25), nearest(t, center + 0.25)
            left, right = center - t[i], t[k] - center
            if max(abs(left - 0.25), abs(right - 0.25)) > 0.095:
                continue
            if t[i] - t[moving[0]] < 0.05 or t[i] < at[0] + 0.08 or clearance[i:k+1].min() < 0.015:
                continue
            # Differences of secants are triangular averages of the second
            # derivative, even on unequal intervals. Apply the same operation
            # to the integral of position for the matching average velocity.
            def diff2(y):
                return ((y[k] - y[j]) / right - (y[j] - y[i]) / left) * 2 / (left + right)

            weights = np.maximum(0, np.minimum(1 + grid / left, 1 - grid / right))
            idx = np.maximum(0, at.searchsorted(center + grid, side="right") - 1)
            age = np.maximum(0, center + grid - at[idx])
            yield group, diff2(x), diff2(area), weights / weights.sum(), sign[idx], age


def fit_rod(segments):
    import numpy as np

    data = list(windows(segments))
    if len(data) < 12:
        print(f"  {len(data)} usable windows, insufficient free motion")
        return
    group, accel, vel, weights, sign, age = map(np.array, zip(*data))
    groups = np.unique(group)
    print(f"  {len(data)} windows over {len(groups)} moving segments")

    # Lag is quantized in 4 ms steps. Cache projections for whole-segment folds.
    def project(signal, step):
        return np.sum(signal[:, :signal.shape[1] - step] * weights[:, step:], axis=1)

    models = {"fixed": [], "ramp": []}
    for step in range(21):
        direction = project(sign, step)
        models["fixed"].append((step * 4, 0, np.column_stack([direction, -vel])))
        for ms in range(240, 441, 20):
            ramp = project(sign * np.minimum(1, age * 1000 / ms), step)
            models["ramp"].append((step * 4, ms, np.column_stack([direction, ramp, -vel])))

    def best(candidates, train):
        winner = None
        for delay, duration, model in candidates:
            design, y = model[train], accel[train]
            weight = np.ones(len(y))
            # A few robust reweightings limit the impact of stale position reads.
            for _ in range(4):
                X, target = design * weight[:, None], y * weight
                beta, _, rank, _ = np.linalg.lstsq(X, target, rcond=None)
                # A short trace can make the fitted drag negative. Include
                # the undamped limit rather than assuming self-acceleration.
                if beta[-1] < 0:
                    beta[:-1] = np.linalg.lstsq(X[:, :-1], target, rcond=None)[0]
                    beta[-1] = 0
                error = abs(design @ beta - y)
                weight = np.sqrt(np.minimum(1, 0.08 / (error + 1e-8)))
            if rank < model.shape[1] or min(beta) < 0:
                continue
            if winner is None or error.mean() < winner[0]:
                winner = (error.mean(), delay, duration, beta, model @ beta)
        return winner

    for name, candidates in models.items():
        result = best(candidates, np.ones(len(data), dtype=bool))
        if result is None:
            print(f"  {name}: no identifiable nonnegative fit")
            continue
        mae, delay, duration, beta, _ = result
        errors = []
        if len(groups) > 1:
            for g in groups:
                fold = best(candidates, group != g)
                if fold is not None:
                    errors.extend(abs(fold[-1] - accel)[group == g])
        cv = f"{np.mean(errors):.5f}" if len(errors) == len(data) else "n/a"
        print(f"  {name}: lag={delay}ms ramp={duration}ms base={beta[0]:.4f} "
              f"peak={sum(beta[:-1]):.4f} drag={beta[-1]:.4f}/s "
              f"accel_MAE={mae:.5f} segment_holdout_MAE={cv}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    args = parser.parse_args()
    try:
        import numpy
    except ImportError:
        parser.error("NumPy is required for fitting")
    try:
        rods = ordinary_rods(args.log)
    except OSError as exc:
        parser.error(str(exc))
    if not rods:
        parser.error("No ordinary reel samples with input events and normalized geometry")
    for rod, segments in rods.items():
        print(f"{rod}: {sum(map(len, segments))} samples")
        fit_rod(segments)
