#!/usr/bin/env python3
"""Compare three bytehist strategies in the same optimized single-thread CLI.

Run after cargo build --locked --release --bin ingot. Requires Python 3.9+.
Time process launch through exit, including input and output on cached regular
files. Exclude file setup, data generation, and exact output checks.
"""

import argparse
import random
import subprocess
import tempfile
import time
from collections import Counter
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
MODES = ("scalar", "partitioned", "chunked")
MIB = 1024 * 1024


def blocks(extended=False):
    broad = random.Random(42).randbytes(MIB)
    yield "broad", broad
    skewed = bytearray(MIB)
    skewed[::128] = broad[::128]
    yield "skewed", skewed
    if extended:
        # Vary the hot byte, its frequency and its position within a group.
        yield "constant", b"\xff" * MIB
        yield "alternating", b"\x19\xc3" * (MIB // 2)
        yield "four bins", bytes(x & 3 for x in broad)
        mask = random.Random(77).randbytes(MIB)
        yield "half hot", bytes(137 if x < 128 else y for x, y in zip(mask, broad))


def generate(source, block, mib):
    # The final 64 KiB buffer has one whole 8 KiB chunk and a single byte.
    tail = block[:8193]
    with source.open("wb") as out:
        for _ in range(mib):
            out.write(block)
        out.write(tail)
    counts = Counter(block)
    extra = Counter(tail)
    return b"".join(
        f"{i}\t{counts[i] * mib + extra[i]}\n".encode() for i in range(256)
    )


def measure(exe, mode, source, output, expected):
    with source.open("rb") as stdin, output.open("wb") as stdout:
        start = time.perf_counter()
        result = subprocess.run(
            [exe, f"--{mode}"], stdin=stdin, stdout=stdout, stderr=subprocess.PIPE
        )
        elapsed = time.perf_counter() - start
    if result.returncode or result.stderr:
        raise SystemExit(f"{mode} exited {result.returncode}: {result.stderr!r}")
    if output.read_bytes() != expected:
        raise SystemExit(f"{mode} output differs from the Python reference")
    return elapsed


def compare(exe, name, block, mib, rounds):
    source = exe.parent / "input"
    output = exe.parent / "output"
    expected = generate(source, block, mib)
    size = source.stat().st_size
    for mode in MODES:
        measure(exe, mode, source, output, expected)

    # Rotate through each position, reversing every other group for six orders.
    times = {mode: [] for mode in MODES}
    for r in range(rounds):
        i = r % 3
        order = MODES[i:] + MODES[:i]
        if (r // 3) % 2:
            order = order[::-1]
        for mode in order:
            times[mode].append(measure(exe, mode, source, output, expected))

    print(f"{name} ({size} bytes), all outputs match the reference")
    for mode, runs in times.items():
        mid = median(runs)
        print(
            f"  {mode:11} median {mid * 1000:.2f} ms, {size / MIB / mid:.1f} MiB/s, "
            f"range {min(runs) * 1000:.2f}–{max(runs) * 1000:.2f} ms"
        )
    for mode in ("partitioned", "chunked"):
        ratios = [a / b for a, b in zip(times["scalar"], times[mode])]
        print(
            f"  paired scalar/{mode} median {median(ratios):.2f}x, "
            f"range {min(ratios):.2f}–{max(ratios):.2f}x"
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--mib", type=int, action="append",
        help="MiB before the 8193-byte tail, repeat for multiple sizes (default 1 and 128)",
    )
    parser.add_argument("--rounds", type=int, default=6, help="timed rounds per input")
    args = parser.parse_args()
    sizes = args.mib or [1, 128]
    if min(sizes) < 1 or args.rounds < 1:
        parser.error("use at least 1 MiB and 1 round")
    if not INGOT.is_file():
        parser.error("build the compiler with cargo build --locked --release --bin ingot")
    print(f"{args.rounds} rounds per input, {INGOT} build", flush=True)
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp) / "bytehist"
        subprocess.run(
            [INGOT, "build", "examples/bytehist", "-o", exe], cwd=ROOT, check=True
        )
        for mib in sizes:
            for name, block in blocks():
                compare(exe, name, block, mib, args.rounds)


if __name__ == "__main__":
    main()
