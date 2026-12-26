#!/usr/bin/env python3
"""Measure nbody on arm64 macOS and check every final body against scalar."""

import argparse
import math
import os
import re
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
CASES = [(256, 256), (1024, 64), (4096, 8), (8192, 4)]


def validate(data, count):
    rows = data.splitlines()
    if len(rows) != count + 1 or rows[0] != b"x\ty\tvx\tvy\tmass":
        raise SystemExit("invalid TSV framing")
    for row in rows[1:]:
        fields = list(map(float, row.split(b"\t")))
        if len(fields) != 5 or not all(map(math.isfinite, fields)) or fields[-1] <= 0:
            raise SystemExit(f"invalid body {row!r}")


def run(exe, count, steps, workers, reference):
    mode = "par" if workers else "scalar"
    args = [str(exe), "--bodies", str(count), "--steps", str(steps), "--mode", mode, "--timing"]
    if workers:
        args.extend(["--workers", str(workers)])
    output = exe.parent / "bodies.tsv"
    log = exe.parent / "timing"
    with output.open("wb") as dst, log.open("wb") as err:
        actions = [(os.POSIX_SPAWN_DUP2, dst.fileno(), 1), (os.POSIX_SPAWN_DUP2, err.fileno(), 2)]
        start = time.perf_counter()
        pid = os.posix_spawn(args[0], args, os.environ, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        wall = time.perf_counter() - start
    code = os.waitstatus_to_exitcode(status)
    timing = re.fullmatch(rb"simulate_ns=(\d+)\n", log.read_bytes())
    if code or not timing or int(timing[1]) == 0:
        raise SystemExit(f"{args} exited {code}: {log.read_bytes()[:500]!r}")
    data = output.read_bytes()
    if reference is None:
        validate(data, count)
    elif data != reference:
        raise SystemExit(f"{args} differs from scalar output")
    # Darwin reports ru_maxrss in bytes. CPU time includes all helpers.
    return data, (int(timing[1]) / 1e9, wall, usage.ru_utime + usage.ru_stime, usage.ru_maxrss / 2**20)


def measure(exe, count, steps, modes, rounds):
    print(f"\n{count} bodies, {steps} steps", flush=True)
    samples = {n: [] for n in modes}
    reference = None
    for n in modes:
        data, _ = run(exe, count, steps, n, reference)
        if reference is None:
            reference = data
    for i in range(rounds):
        offset = i % len(modes)
        for n in modes[offset:] + modes[:offset]:
            _, stats = run(exe, count, steps, n, reference)
            samples[n].append(stats)

    stats = {n: list(map(median, zip(*values))) for n, values in samples.items()}
    print("mode      simulate ms   Gpairs/s  vs scalar    vs par/1    wall ms     CPU ms   peak MiB")
    for workers, (sim, wall, cpu, rss) in stats.items():
        label = f"par/{workers}" if workers else "scalar"
        pairs = count * count * steps / sim / 1e9
        print(f"{label:8} {sim*1000:12.2f} {pairs:10.3f} {stats[0][0]/sim:9.2f}x "
              f"{stats[1][0]/sim:10.2f}x {wall*1000:10.2f} {cpu*1000:10.2f} {rss:10.2f}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=3, help="measurements per input and mode")
    parser.add_argument("--quick", action="store_true", help="one small, uneven input")
    args = parser.parse_args()
    if args.rounds < 1 or not INGOT.is_file():
        parser.error("build target/release/ingot first and use a positive round count")
    available = min(64, os.cpu_count() or 1)
    modes = [0] + sorted({1, 2, 4, 8, available})
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp).resolve() / "nbody"
        subprocess.run(
            [INGOT, "build", ROOT / "examples/nbody", "-o", exe],
            env={**os.environ, "INGOT_STD": str(ROOT / "std")},
            check=True,
        )
        print(f"Median of {args.rounds} runs after one warm-up. Logical CPUs: {os.cpu_count()}.")
        for count, steps in ([(257, 3)] if args.quick else CASES):
            measure(exe, count, steps, modes, args.rounds)


if __name__ == "__main__":
    main()
