#!/usr/bin/env python3
"""Time the same optimized PCM CLI with the scalar and current SIMD analyzers.

Run after cargo build --locked --release --bin ingot. Requires Python 3.9+
and the scalar revision in the local Git history.
"""

import argparse
import random
import struct
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
SCALAR = "2d97b4c61f03e9ebd66e1642437afc63f4b61bf3"
MIB = 1024 * 1024


def build(directory, revision=None):
    # Give each build its own tree and the CLI's original relative dependency.
    for package in ("examples/pcmstat", "packages/pcmstat"):
        (directory / package).mkdir(parents=True)
        for name in ("ingot.toml", "main.ingot"):
            path = f"{package}/{name}"
            if revision and package == "packages/pcmstat":
                data = subprocess.check_output(
                    ["git", "show", f"{revision}:{path}"], cwd=ROOT
                )
            else:
                data = (ROOT / path).read_bytes()
            (directory / path).write_bytes(data)
    exe = directory / "pcmstat"
    subprocess.run(
        [INGOT, "build", directory / "examples/pcmstat", "-o", exe],
        cwd=ROOT,
        check=True,
    )
    return exe


def measure(exe, source):
    with source.open("rb") as stdin:
        start = time.perf_counter()
        result = subprocess.run([exe], stdin=stdin, capture_output=True)
        elapsed = time.perf_counter() - start
    if result.returncode or result.stderr:
        raise SystemExit(f"{exe} exited {result.returncode}: {result.stderr!r}")
    return elapsed, result.stdout


def compare(exes, source, pairs):
    # Warm both executables and the same regular file before timing the pairs.
    size = source.stat().st_size
    _, expected = measure(exes[0], source)
    if not expected.startswith(f"samples={size // 2} ".encode()):
        raise SystemExit(f"unexpected output: {expected!r}")
    if measure(exes[1], source)[1] != expected:
        raise SystemExit("warm-up outputs differ")
    print(f"{source.name} ({size} bytes): {expected.decode().strip()}")
    times = [[], []]
    for pair in range(pairs):
        for i in ((0, 1) if pair % 2 == 0 else (1, 0)):
            elapsed, output = measure(exes[i], source)
            if output != expected:
                raise SystemExit(f"{exes[i]} output changed: {output!r}")
            times[i].append(elapsed)
    for label, runs in zip(("scalar", "SIMD"), times):
        mid = median(runs)
        print(
            f"  {label:6} median {mid * 1000:.2f} ms, {size / MIB / mid:.1f} MiB/s, "
            f"range {min(runs) * 1000:.2f}–{max(runs) * 1000:.2f} ms"
        )
    ratios = [a / b for a, b in zip(*times)]
    print(
        f"  paired scalar/SIMD median {median(ratios):.2f}x, "
        f"range {min(ratios):.2f}–{max(ratios):.2f}x"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mib", type=int, default=128, help="MiB before the five-sample tail")
    parser.add_argument("--pairs", type=int, default=8, help="timed pairs per input")
    args = parser.parse_args()
    if args.mib < 1 or args.pairs < 2:
        parser.error("use at least 1 MiB and 2 pairs")
    if not INGOT.is_file():
        parser.error("build the compiler with cargo build --locked --release --bin ingot")
    print(f"scalar {SCALAR[:7]} vs SIMD worktree, {args.pairs} pairs, {INGOT} build", flush=True)
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        exes = [build(root / "scalar", SCALAR), build(root / "simd")]
        # Repeat a deterministic 1 MiB block. Five extra samples require a
        # partial final vector even for the all-zero stream.
        mixed = struct.pack("<hh", -32768, 32767) + random.Random(42).randbytes(MIB - 4)
        for name, block in (("mixed", mixed), ("silence", bytes(MIB))):
            source = root / name
            with source.open("wb") as out:
                for _ in range(args.mib):
                    out.write(block)
                out.write(block[:10])
            compare(exes, source, args.pairs)


if __name__ == "__main__":
    main()
