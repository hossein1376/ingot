#!/usr/bin/env python3
"""Build ipalette and compare P6 or indexed palette conversion. Python 3.9+."""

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
    for name, count in (("ipalette.quantize_mode", 1), ("ipalette.apply", 1),
                        ("ipalette.map_indices", 1), ("ipalette.map_dither", 2),
                        ("ipalette.map_decode", 1)):
        routes = [r["route"] for r in rows if r.get("fn") == name and "route" in r]
        if routes != ["pool-eligible"] * count:
            raise SystemExit(f"expected {count} eligible dispatches in {name}, got {routes}")
    kernels = {"ipalette.map_indices", "ipalette.index_pixels", "ipalette.closest_index",
               "ipalette.map_dither", "ipalette.dither_pixels",
               "ipalette.map_decode", "ipalette.decode_chunk"}
    for row in rows:
        if row.get("kind") == "alloc" and row.get("fn") in kernels:
            raise SystemExit(f"unexpected allocation in {row['fn']}")


def dimensions(value):
    if not re.fullmatch(r"[1-9]\d*x[1-9]\d*", value):
        raise argparse.ArgumentTypeError("expected WIDTHxHEIGHT with positive dimensions")
    return tuple(map(int, value.split("x")))


def verify_samples(reference, header, pixels, indices, width, dither):
    count = len(pixels) // 3
    if indices:
        if len(reference) != count or max(reference) >= len(PALETTE):
            raise SystemExit("invalid index output")
    elif len(reference) != len(header) + len(pixels) or not reference.startswith(header):
        raise SystemExit("invalid P6 output")
    samples = {0, count - 1, *range(0, count, max(1, count // 64))}
    samples.update(i for i in (width - 1, width, 65535, 65536) if i < count)
    for i in samples:
        pixel = pixels[3 * i:3 * i + 3]
        if dither:
            x, y = i % width, i // width
            bayer = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))
            delta = 8 * bayer[y % 4][x % 4] - 60
            pixel = [min(255, max(0, c + delta)) for c in pixel]

        def distance(color):
            return sum((x - y) ** 2 for x, y in zip(pixel, color))

        pos = len(header) + 3 * i
        best = min(range(len(PALETTE)), key=lambda n: distance(PALETTE[n]))
        actual = reference[i] if indices else reference[pos:pos + 3]
        if actual != (best if indices else PALETTE[best]):
            raise SystemExit(f"scalar result disagrees with reference at pixel {i}")


def run(exe, source, output, mode, strategy, workers, chunk, dither):
    args = [exe, "--timing", "--mode", strategy]
    if dither:
        args.append("--dither")
    if mode == "indices":
        args.append("--indices")
    if mode in ("captured", "indices"):
        args.extend(["--palette", COLORS])
    if strategy != "scalar":
        args.extend(["--chunk", str(chunk)])
    if workers:
        args.extend(["--workers", str(workers)])
    with source.open("rb") as src, output.open("wb") as dst:
        start = time.perf_counter_ns()
        result = subprocess.run(args, stdin=src, stdout=dst, stderr=subprocess.PIPE)
        elapsed = time.perf_counter_ns() - start
    stamp = re.fullmatch(rb"quantize_ns=(\d+)\n", result.stderr)
    if result.returncode or not stamp:
        raise SystemExit(f"{args} exited {result.returncode}: {result.stderr[:500]!r}")
    return int(stamp[1]), elapsed


def measure(exe, size, workers, chunk, rounds, indices, dither):
    width, height = size
    print(f"\n{width}x{height}   chunk={chunk}   rounds={rounds}   dither={dither}", flush=True)
    header = f"P6\n{width} {height}\n255\n".encode()
    source, output = exe.parent / "input.ppm", exe.parent / "output.ppm"
    pixels = random.Random(3287).randbytes(3 * width * height)
    source.write_bytes(header + pixels)
    # Use the same colors explicitly for all paired traversals.
    if indices:
        modes = ["indices"]
    elif dither:
        modes = ["captured"]
    else:
        modes = ["named", "captured"]
    strategies = [("scalar", None)]
    if indices or dither:
        strategies.append(("zip", None))
    for n in workers:
        if dither:
            strategies.append(("par-for", n))
        strategies.append(("parallel", n))
    cases = [(mode, strategy, n) for mode in modes for strategy, n in strategies]
    samples = {case: [] for case in cases}
    reference = None
    for r in range(rounds + 1):
        # Warm each mode once. Reverse order to balance warm-cache effects.
        for mode, strategy, n in (cases if r % 2 == 0 else reversed(cases)):
            timing = run(exe, source, output, mode, strategy, n, chunk, dither)
            if reference is None:
                reference = output.read_bytes()
                verify_samples(reference, header, pixels, indices, width, dither)
                if indices:
                    # Reconstruct each channel and compare all pixels with the P6 path.
                    run(exe, source, output, "captured", "scalar", None, chunk, dither)
                    rgb = output.read_bytes()
                    if not rgb.startswith(header):
                        raise SystemExit("invalid scalar P6 header")
                    for ch in range(3):
                        table = bytes(color[ch] for color in PALETTE).ljust(256, b"\0")
                        if rgb[len(header) + ch::3] != reference.translate(table):
                            raise SystemExit("palette lookup differs from scalar P6 output")
            elif output.read_bytes() != reference:
                raise SystemExit(f"{mode} {strategy} workers={n} differs from scalar output")
            if r:
                samples[mode, strategy, n].append(timing)
    print("case      strategy  workers   quantize ms   wall ms    MPix/s   wall speedup")
    for (mode, strategy, n), values in samples.items():
        kernel, wall = map(median, zip(*values))
        scalar = median(t[1] for t in samples[mode, "scalar", None])
        rate = width * height * 1000 / wall
        print(f"{mode:9} {strategy:8} {n or '-':>7} {kernel/1e6:13.3f} {wall/1e6:9.3f} "
              f"{rate:9.2f} {scalar/wall:12.2f}x", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--size", type=dimensions, action="append", help="WIDTHxHEIGHT, repeatable")
    parser.add_argument("--workers", type=int, nargs="+", default=[1, 2, 4, 8],
                        help="worker counts for parallel strategies")
    parser.add_argument("--chunk", type=int, default=1024, help="pixels per chunk")
    parser.add_argument("--indices", action="store_true",
                        help="compare scalar, sequential zip and parallel zip index output")
    parser.add_argument("--dither", action="store_true",
                        help="compare four ordered dithering strategies with P6 or index output")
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
            measure(exe, size, args.workers, args.chunk, args.rounds, args.indices, args.dither)


if __name__ == "__main__":
    main()
