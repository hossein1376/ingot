#!/usr/bin/env python3
"""Time recursive scoped tasks after warm-up. Check results against a serial loop."""

import argparse
import os
import subprocess
import tempfile
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "crates/driver/tests/data/scheduler_tree.ingot"
INGOT = ROOT / "target/release/ingot"
# Leaf count, iterations per heavy leaf, timed batches, heavy leaf count.
# All other leaves execute just eight iterations.
JOBS = {
    "small": (64, 8, 256, 64),
    "large": (128, 500_000, 2, 128),
    "skewed": (257, 1_000_000, 2, 64),
}


def measure(exe, job, count):
    env = dict(os.environ, INGOT_SCHED_WORKERS=str(count),
               INGOT_TASK_WORKERS="1", INGOT_KERNEL_WORKERS="1")
    result = subprocess.run([exe, *map(str, job)], env=env, check=True,
                            stdout=subprocess.PIPE, text=True, timeout=60)
    checksum, ns = map(int, result.stdout.split())
    if ns <= 0:
        raise ValueError("clock did not advance")
    return checksum, ns


def compare(executables, counts, rounds):
    for label, job in JOBS.items():
        order = [(exe, n) for exe in executables for n in counts]
        times = {key: [] for key in order}
        reference = None
        for i in range(rounds):
            start = i % len(order)
            for exe, n in order[start:] + order[:start]:
                checksum, ns = measure(exe, job, n)
                if reference is None:
                    reference = checksum
                if checksum != reference:
                    raise SystemExit(f"{label} checksum mismatch for {exe} with {n} workers")
                times[exe, n].append(ns)
        tasks = (job[0] - 1) * job[2]
        print(f"{label} ({tasks} spawns, checksum {reference})")
        for exe in executables:
            base = median(times[exe, 1])
            for n in counts:
                ns = median(times[exe, n])
                print(f"  {exe.name:<20} workers={n:<2}  {ns / 1e6:8.2f} ms  "
                      f"{base / ns:5.2f}x")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--rounds", type=int, default=5)
    p.add_argument("--workers", type=int, nargs="+", default=[1, 2, 4, 8])
    p.add_argument("--baseline", type=Path, help="same fixture built with a previous compiler")
    args = p.parse_args()
    if args.rounds < 1 or not all(1 <= n <= 16 for n in args.workers):
        p.error("use at least one round and 1..16 workers")
    counts = sorted(set([1, *args.workers]))
    with tempfile.TemporaryDirectory() as folder:
        exe = Path(folder).resolve() / "tree"
        subprocess.run([INGOT, "build", SOURCE, "-o", exe], cwd=ROOT, check=True,
                       env=dict(os.environ, INGOT_STD=str(ROOT / "std")))
        binaries = [args.baseline.resolve(), exe] if args.baseline else [exe]
        compare(binaries, counts, args.rounds)


if __name__ == "__main__":
    main()
