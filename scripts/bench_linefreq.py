#!/usr/bin/env python3
"""Compare two native linefreq executables on the same cached files."""

import argparse
import random
import subprocess
import tempfile
import time
from collections import Counter
from pathlib import Path
from statistics import median


def fixtures():
    rng = random.Random(42)
    keys = [rng.randbytes(16).replace(b"\n", b"\r") for _ in range(16384)]
    yield "64 frequent", keys[:64] * 4096
    yield "distinct", keys
    yield "mixed", [rng.choice(keys) for _ in range(131072)]
    yield "long distinct", [k + b"x" * 1008 for k in keys]


def measure(exe, source, expected):
    output = source.parent / "out"
    with source.open("rb") as src, output.open("xb") as dst:
        start = time.perf_counter()
        p = subprocess.run([exe], stdin=src, stdout=dst, stderr=subprocess.PIPE)
        ms = (time.perf_counter() - start) * 1000
    if p.returncode or p.stderr or output.read_bytes() != expected:
        raise SystemExit(f"{exe} failed or disagreed with Counter: {p.returncode} {p.stderr!r}")
    output.unlink()
    return ms


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--rounds", type=int, default=6)
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("rounds must be positive")
    commands = [args.before.resolve(), args.after.resolve()]
    with tempfile.TemporaryDirectory() as folder:
        source = Path(folder) / "in"
        for name, lines in fixtures():
            source.write_bytes(b"\n".join(lines) + b"\n")
            expected = b"".join(b"%d\t%s\n" % (n, k) for k, n in Counter(lines).items())
            for exe in commands:
                measure(exe, source, expected)
            times = [[], []]
            for i in range(args.rounds):
                for j in (i % 2, 1 - i % 2):
                    times[j].append(measure(commands[j], source, expected))
            print(f"{name}, {len(lines)} lines: {median(times[0]):.2f} -> {median(times[1]):.2f} ms")


if __name__ == "__main__":
    main()
