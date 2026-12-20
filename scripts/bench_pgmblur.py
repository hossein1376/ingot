#!/usr/bin/env python3
"""Compare scalar loops, exec.seq and exec.simd in one optimized pgmblur CLI.

Run after cargo build --locked --release --bin ingot. Requires Python 3.9+.
The clock covers process launch through exit, including all image reads and
writes to cached regular files. File setup and byte comparisons are untimed.
"""

import argparse
import random
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
MODES = ("scalar", "seq", "simd")
# The middle pair differs by one column, which requires a masked tail.
SIZES = ((1920, 1080), (4096, 2160), (4097, 2160), (8191, 4096))
CHUNK = 1024 * 1024


def dimensions(value):
    try:
        width, height = map(int, value.split("x"))
    except ValueError:
        raise argparse.ArgumentTypeError("expected WIDTHxHEIGHT") from None
    if min(width, height) < 1 or width >= 2**31 or width * height >= 2**63:
        raise argparse.ArgumentTypeError("dimensions outside the pgmblur range")
    return width, height


def generate(path, width, height):
    header = f"P5\n{width} {height}\n255\n".encode()
    rng = random.Random(42)
    with path.open("wb") as image:
        image.write(header)
        remaining = width * height
        while remaining:
            size = min(remaining, CHUNK)
            image.write(rng.randbytes(size))
            remaining -= size
    return header


def measure(exe, mode, source, output):
    with source.open("rb") as stdin, output.open("wb") as stdout:
        start = time.perf_counter()
        result = subprocess.run(
            [exe, f"--{mode}"], stdin=stdin, stdout=stdout, stderr=subprocess.PIPE
        )
        elapsed = time.perf_counter() - start
    if result.returncode or result.stderr:
        raise SystemExit(f"{mode} exited {result.returncode}: {result.stderr!r}")
    return elapsed


def verify(expected, output, mode):
    with expected.open("rb") as reference, output.open("rb") as actual:
        while True:
            chunk = reference.read(CHUNK)
            if actual.read(CHUNK) != chunk:
                raise SystemExit(f"{mode} output differs from the scalar warm-up")
            if not chunk:
                return


def compare(exe, width, height, rounds):
    source = exe.parent / "input.pgm"
    expected = exe.parent / "reference.pgm"
    output = exe.parent / "output.pgm"
    header = generate(source, width, height)
    measure(exe, "scalar", source, expected)
    with expected.open("rb") as reference:
        if (
            expected.stat().st_size != source.stat().st_size
            or reference.read(len(header)) != header
        ):
            raise SystemExit("unexpected scalar output length or P5 header")
    for mode in ("seq", "simd"):
        measure(exe, mode, source, output)
        verify(expected, output, mode)

    # Each mode gets every position once per three rounds. Reverse the
    # rotations every other group to cover all six orders.
    times = {mode: [] for mode in MODES}
    for r in range(rounds):
        i = r % 3
        order = MODES[i:] + MODES[:i]
        if (r // 3) % 2:
            order = order[::-1]
        for mode in order:
            elapsed = measure(exe, mode, source, output)
            verify(expected, output, mode)
            times[mode].append(elapsed)

    print(f"{width}x{height} ({source.stat().st_size} bytes), all outputs identical")
    for mode, runs in times.items():
        mid = median(runs)
        print(
            f"  {mode:6} median {mid * 1000:.2f} ms, "
            f"{width * height / mid / 1e6:.1f} MPix/s, "
            f"range {min(runs) * 1000:.2f}–{max(runs) * 1000:.2f} ms"
        )
    for first, second in (("scalar", "seq"), ("scalar", "simd"), ("seq", "simd")):
        ratios = [a / b for a, b in zip(times[first], times[second])]
        print(
            f"  paired {first}/{second} median {median(ratios):.2f}x, "
            f"range {min(ratios):.2f}–{max(ratios):.2f}x"
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--size", type=dimensions, action="append", metavar="WIDTHxHEIGHT",
        help="repeat for multiple inputs (default 1920x1080, 4096x2160, 4097x2160, 8191x4096)",
    )
    parser.add_argument("--rounds", type=int, default=6, help="timed rounds per size")
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("use at least one round")
    if not INGOT.is_file():
        parser.error("build the compiler with cargo build --locked --release --bin ingot")
    print(f"{args.rounds} rounds per input, {INGOT} build", flush=True)
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp) / "pgmblur"
        subprocess.run(
            [INGOT, "build", "examples/pgmblur", "-o", exe], cwd=ROOT, check=True
        )
        for width, height in args.size or SIZES:
            compare(exe, width, height, args.rounds)


if __name__ == "__main__":
    main()
