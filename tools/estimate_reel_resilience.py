"""Check scalar bytes and fit a single uninterrupted segment of a ProbeReel log.

The fitted decay time is an observation, not a verified game stat. Choose
boundaries from the fish trace, never from the expected wiki value.
"""

import argparse
import csv
import io
import math
from pathlib import Path
import statistics
import struct
import zipfile


def read_trace(path):
    if path.suffix.lower() == ".zip":
        with zipfile.ZipFile(path) as bundle:
            _, count, size = parse_rows(bundle.read("snapshots.txt").decode("utf-8-sig").splitlines())
            rows = csv.DictReader(io.StringIO(bundle.read("profile.csv").decode("utf-8-sig")))
            positions = [(float(row["ms"]), float(row["fish"])) for row in rows if row["fish"]]
        if len(positions) < 3:
            raise ValueError("No active reel")
        dt = [b[0] - a[0] for a, b in zip(positions, positions[1:])]
        if min(dt) <= 0:
            raise ValueError("Non-monotonic clock")
        quantiles = statistics.quantiles(dt, n=100, method="inclusive")
        print(f"valid={len(positions)} mean_ms={statistics.mean(dt):.4f} "
              f"p50_ms={quantiles[49]:.4f} p95_ms={quantiles[94]:.4f} "
              f"p99_ms={quantiles[98]:.4f} max_ms={max(dt):.4f}")
        # A position held for twenty polls must not get twenty votes in a fit.
        changes = [b for a, b in zip(positions, positions[1:]) if a[1] != b[1]]
        return changes, count, size
    return parse_rows(path.read_text(encoding="utf-8-sig").splitlines())


def parse_rows(lines):
    samples = []
    fields = {"UChar": "<B", "Int64": "<q", "Double": "<d", "Float": "<f"}
    records = size = 0
    for line in lines:
        if line.startswith("scalar "):
            _, stage, scope, key, kind, printed, raw = line.split(" ", 6)
            buf = bytes.fromhex(raw)
            value, = struct.unpack(fields[kind], buf)
            if not math.isclose(value, float(printed), rel_tol=1e-12, abs_tol=1e-16):
                raise ValueError(f"Incorrect bytes for {scope}.{key} at {stage}")
            records += 1
            size += len(buf)
        elif line.startswith("sample "):
            _, ms, x, *_ = line.split()
            samples.append((int(ms), float(x)))
    return samples, records, size


def fit(samples):
    """Fit x(t) = target + amplitude * exp(-t/tau) by least squares."""
    if len(samples) < 12 or samples[-1][0] - samples[0][0] < 500:
        raise ValueError("Insufficient samples")
    t = [(ms - samples[0][0]) / 1000 for ms, _ in samples]
    x = [v for _, v in samples]
    if max(x) - min(x) < 0.001:
        raise ValueError("Displacement too small")
    n = len(t)
    mean = sum(x) / n
    variance = sum((v - mean) ** 2 for v in x)

    def score(tau):
        z = [math.exp(-s / tau) for s in t]
        center = sum(z) / n
        denom = sum((u - center) ** 2 for u in z)
        slope = sum((u - center) * (v - mean) for u, v in zip(z, x)) / denom
        target = mean - center * slope
        err = sum((v - target - slope * u) ** 2 for u, v in zip(z, x))
        return err, target

    lo, hi = math.log(0.05), math.log(100)
    for _ in range(52):
        a, b = (2 * lo + hi) / 3, (lo + 2 * hi) / 3
        if score(math.exp(a))[0] < score(math.exp(b))[0]:
            hi = b
        else:
            lo = a
    tau = math.exp((lo + hi) / 2)
    err, target = score(tau)
    if not 0.051 < tau < 99 or not 0 <= target <= 1:
        raise ValueError("No identifiable decay on this segment")
    return tau, target, 1 - err / variance


def report(path, windows):
    samples, records, size = read_trace(path)
    print(f"{path.name}: samples={len(samples)} checked_scalars={records} bytes={size}")
    for start, stop in windows:
        subset = [(ms, x) for ms, x in samples if start <= ms <= stop]
        tau, target, r2 = fit(subset)
        gap = max(b[0] - a[0] for a, b in zip(subset, subset[1:]))
        print(f"  {start}..{stop} ms n={len(subset)} max_gap_ms={gap:.4f} "
              f"tau_s={tau:.4f} target={target:.5f} R2={r2:.6f}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path, nargs="?")
    parser.add_argument("--window", nargs=2, type=int, action="append", metavar=("START_MS", "END_MS"))
    args = parser.parse_args()
    if args.trace:
        report(args.trace, args.window or [])
    elif args.window:
        parser.error("Supply a trace for custom windows")
    else:
        fixtures = Path(__file__).resolve().parents[1] / "tests" / "fixtures"
        report(fixtures / "northstar-sea-bass.txt", [(3829, 7657)])
        report(fixtures / "cinder-bluefin-tuna.txt", [(9922, 32625), (32656, 44999)])
        report(fixtures / "cinder-boots.zip", [(2595, 30992), (31009, 45760)])
