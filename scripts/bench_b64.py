#!/usr/bin/env python3
"""Compare scalar and pipeline b64 in one optimized CLI, verified against Python.

Requires Python 3.9+ and cargo build --locked --release --bin ingot.
Wall times include process startup and cached regular file I/O. Both
throughputs use the raw byte count, before Base64 expansion. Each round
pairs the two strategies on the same input and reverses the previous order.
"""

import argparse
import base64
import random
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
MIB = 1024 * 1024


def generate(raw, encoded, remaining):
    rng = random.Random(42)
    with raw.open("wb") as src, encoded.open("wb") as dst:
        while remaining:
            # Align nonfinal pieces to triples so padding appears only at EOF.
            data = rng.randbytes(min(3 * MIB, remaining))
            src.write(data)
            dst.write(base64.b64encode(data))
            remaining -= len(data)


def measure(command, source, reference, output):
    with source.open("rb") as stdin, output.open("wb") as stdout:
        start = time.perf_counter()
        run = subprocess.run(command, stdin=stdin, stdout=stdout, stderr=subprocess.PIPE)
        elapsed = time.perf_counter() - start
    if run.returncode or run.stderr:
        raise SystemExit(f"{command} exited {run.returncode}: {run.stderr!r}")
    with reference.open("rb") as expected, output.open("rb") as actual:
        while True:
            block = expected.read(MIB)
            if block != actual.read(MIB):
                raise SystemExit(f"{command} output differs from the reference")
            if not block:
                return elapsed


def benchmark(exe, mib, rounds):
    raw = exe.parent / "raw"
    encoded = exe.parent / "encoded"
    output = exe.parent / "output"
    generate(raw, encoded, mib * MIB)
    jobs = [
        ("encode", [exe], raw, encoded),
        ("decode", [exe, "--decode"], encoded, raw),
    ]
    strategies = [("scalar", []), ("pipeline", ["--pipeline"])]
    times = {name: {mode: [] for mode, _ in strategies} for name, *_ in jobs}
    for r in range(rounds + 1):
        for name, command, source, reference in jobs:
            for mode, flags in strategies:
                elapsed = measure(command + flags, source, reference, output)
                if r:  # Warm every direction and strategy once.
                    times[name][mode].append(elapsed)
        jobs.reverse()
        strategies.reverse()

    print(f"{mib} MiB raw, {rounds} timed rounds, all outputs verified")
    for name, modes in times.items():
        for mode, samples in modes.items():
            mid = median(samples)
            print(
                f"  {name} {mode} median {mid * 1000:.2f} ms, {mib / mid:.1f} MiB/s, "
                f"range {min(samples) * 1000:.2f}–{max(samples) * 1000:.2f} ms"
            )
        pairs = zip(modes["pipeline"], modes["scalar"])
        ratio = median(pipeline / scalar for pipeline, scalar in pairs)
        print(f"  {name} median paired time ratio (pipeline/scalar) {ratio:.3f}x")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--mib", type=int, action="append", help="raw MiB, repeatable (default 1 and 32)"
    )
    parser.add_argument("--rounds", type=int, default=6, help="timed rounds per size")
    args = parser.parse_args()
    sizes = args.mib or [1, 32]
    if min(sizes) < 1 or args.rounds < 1:
        parser.error("use at least 1 MiB and 1 round")
    if not INGOT.is_file():
        parser.error("build the compiler with cargo build --locked --release --bin ingot")
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp) / "b64"
        subprocess.run([INGOT, "build", "examples/b64", "-o", exe], cwd=ROOT, check=True)
        for mib in sizes:
            benchmark(exe, mib, args.rounds)


if __name__ == "__main__":
    main()
