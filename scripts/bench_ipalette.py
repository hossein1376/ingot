#!/usr/bin/env python3
"""Build ipalette and compare named and captured palette conversion. Python 3.9+."""

import argparse
import json
import random
import re
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
COLORS = (
    "000000,800000,008000,808000,000080,800080,008080,c0c0c0,"
    "808080,ff0000,00ff00,ffff00,0000ff,ff00ff,00ffff,ffffff"
)
PALETTE = [bytes.fromhex(color) for color in COLORS.split(",")]
SIZES = [(64, 64), (257, 257), (1920, 1080), (4097, 2160)]


def check_routes():
    report = subprocess.check_output(
        [INGOT, "cost", "--json", "examples/ipalette"], cwd=ROOT
    )
    rows = [json.loads(line) for line in report.splitlines()]
    for name in ("ipalette.quantize_mode", "ipalette.apply"):
        routes = [r["route"] for r in rows if r.get("fn") == name and "route" in r]
        if routes != ["pool-eligible"]:
            raise SystemExit(f"expected one worker-eligible dispatch in {name}, got {routes}")


def dimensions(value):
    if not re.fullmatch(r"[1-9]\d*x[1-9]\d*", value):
        raise argparse.ArgumentTypeError("expected WIDTHxHEIGHT with positive dimensions")
    return tuple(map(int, value.split("x")))


def verify_samples(reference, header, pixels):
    if len(reference) != len(header) + len(pixels) or not reference.startswith(header):
        raise SystemExit("invalid P6 output")
    count = len(pixels) // 3
    for i in {0, count - 1, *range(0, count, max(1, count // 64))}:
        pixel = pixels[3 * i:3 * i + 3]

        def distance(color):
            return sum((x - y) ** 2 for x, y in zip(pixel, color))

        pos = len(header) + 3 * i
        if reference[pos:pos + 3] != min(PALETTE, key=distance):
            raise SystemExit(f"scalar result disagrees with reference at pixel {i}")


def run(exe, source, output, mode, workers, chunk):
    args = [exe, "--timing"]
    if mode == "captured":
        args.extend(["--palette", COLORS])
    if workers:
        args.extend(["--mode", "parallel", "--chunk", str(chunk), "--workers", str(workers)])
    else:
        args.extend(["--mode", "scalar"])
    with source.open("rb") as src, output.open("wb") as dst:
        start = time.perf_counter_ns()
        result = subprocess.run(args, stdin=src, stdout=dst, stderr=subprocess.PIPE)
        elapsed = time.perf_counter_ns() - start
    stamp = re.fullmatch(rb"quantize_ns=(\d+)\n", result.stderr)
    if result.returncode or not stamp:
        raise SystemExit(f"{args} exited {result.returncode}: {result.stderr[:500]!r}")
    return int(stamp[1]), elapsed


def measure(exe, size, workers, chunk, rounds):
    width, height = size
    print(f"\n{width}x{height}   chunk={chunk}   rounds={rounds}", flush=True)
    header = f"P6\n{width} {height}\n255\n".encode()
    source, output = exe.parent / "input.ppm", exe.parent / "output.ppm"
    pixels = random.Random(3287).randbytes(3 * width * height)
    source.write_bytes(header + pixels)
    # Specify the same colors explicitly to exercise the closure with identical output.
    cases = [(mode, n) for mode in ("named", "captured") for n in [0, *workers]]
    samples = {case: [] for case in cases}
    reference = None
    for r in range(rounds + 1):
        # Warm each mode once. Reverse order to balance warm-cache effects.
        for mode, n in (cases if r % 2 == 0 else reversed(cases)):
            timing = run(exe, source, output, mode, n, chunk)
            if reference is None:
                reference = output.read_bytes()
                verify_samples(reference, header, pixels)
            elif output.read_bytes() != reference:
                raise SystemExit(f"{mode} workers={n} differs from scalar output")
            if r:
                samples[mode, n].append(timing)
    print("palette    workers   quantize ms   wall ms    MPix/s   wall speedup")
    for (mode, n), values in samples.items():
        kernel, wall = map(median, zip(*values))
        scalar = median(t[1] for t in samples[mode, 0])
        rate = width * height * 1000 / wall
        print(f"{mode:9} {n or 'scalar':>8} {kernel/1e6:13.3f} {wall/1e6:9.3f} "
              f"{rate:9.2f} {scalar/wall:12.2f}x", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--size", type=dimensions, action="append", help="WIDTHxHEIGHT, repeatable")
    parser.add_argument("--workers", type=int, nargs="+", default=[1, 2, 4, 8])
    parser.add_argument("--chunk", type=int, default=1024, help="pixels per chunk")
    args = parser.parse_args()
    if args.rounds < 1 or not 1 <= args.chunk < 2**63:
        parser.error("use positive rounds and a positive i64 chunk size")
    if len(set(args.workers)) != len(args.workers) or any(n < 1 or n > 64 for n in args.workers):
        parser.error("use distinct worker counts between 1 and 64")
    with tempfile.TemporaryDirectory() as temp:
        exe = Path(temp) / "ipalette"
        subprocess.run([INGOT, "build", "examples/ipalette", "-o", exe], cwd=ROOT, check=True)
        check_routes()
        for size in args.size or SIZES:
            measure(exe, size, args.workers, args.chunk, args.rounds)


if __name__ == "__main__":
    main()
