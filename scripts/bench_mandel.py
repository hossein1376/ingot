#!/usr/bin/env python3
"""Compare native Mandelbrot executors on arm64 macOS. Requires Python 3.9+."""

import argparse
import os
import re
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
CASES = [
    ("exterior", 4096, 64),
    ("interior", 512, 256),
    ("full", 2048, 256),
    ("boundary", 1024, 256),
    ("full", 4096, 64),
    ("boundary", 512, 1024),
]


def run(exe, mode, workers, view, size, limit, reference):
    args = [
        str(exe), "--width", str(size), "--height", str(size),
        "--iterations", str(limit), "--view", view, "--executor", mode, "--timing",
    ]
    if workers:
        args.extend(["--workers", str(workers)])
    output = exe.parent / "out.pgm"
    log = exe.parent / "log"
    with output.open("wb") as dst, log.open("wb") as err:
        actions = [
            (os.POSIX_SPAWN_DUP2, dst.fileno(), 1),
            (os.POSIX_SPAWN_DUP2, err.fileno(), 2),
        ]
        start = time.perf_counter()
        pid = os.posix_spawn(args[0], args, os.environ, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        wall = time.perf_counter() - start

    code = os.waitstatus_to_exitcode(status)
    message = log.read_bytes()
    stamp = re.fullmatch(rb"render_ns=(\d+)\n", message)
    if code or not stamp:
        raise SystemExit(f"{args} exited {code}: {message[:500]!r}")
    render = int(stamp[1]) / 1e9
    data = output.read_bytes()
    if reference is None:
        header = f"P5\n{size} {size}\n255\n".encode()
        if not data.startswith(header) or len(data) != len(header) + size * size:
            raise SystemExit("invalid PGM framing")
        if view in ("exterior", "interior"):
            expected = 255 if view == "exterior" else 0
            if data.count(bytes([expected]), len(header)) != size * size:
                raise SystemExit(f"unexpected {view} pixels")
    elif data != reference:
        raise SystemExit(f"{args} differs from scalar output")
    # macOS ru_maxrss is measured in bytes.
    return data, (render, wall, usage.ru_utime + usage.ru_stime, usage.ru_maxrss / 2**20)


def measure(exe, modes, case, rounds):
    view, size, limit = case
    print(f"\n{view} {size}x{size} limit {limit}", flush=True)
    samples = {mode: [] for mode in modes}
    reference = None
    for mode in modes:
        data, _ = run(exe, *mode, *case, reference)
        if reference is None:
            reference = data
    for i in range(rounds):
        offset = i % len(modes)
        for mode in modes[offset:] + modes[:offset]:
            _, sample = run(exe, *mode, *case, reference)
            samples[mode].append(sample)
    stats = {m: list(map(median, zip(*rows))) for m, rows in samples.items()}
    simd = stats["simd", 0][0]
    scalar = stats["scalar", 0][0]
    print("executor   render ms   MPix/s    vs SIMD  vs scalar    wall ms     CPU ms   peak MiB")
    for (mode, workers), (render, wall, cpu, rss) in stats.items():
        label = f"{mode}/{workers}" if workers else mode
        print(f"{label:8} {render*1000:11.2f} {size*size/render/1e6:8.2f} "
              f"{simd/render:9.2f}x {scalar/render:9.2f}x {wall*1000:10.2f} "
              f"{cpu*1000:10.2f} {rss:10.2f}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=3, help="timed runs per mode and input")
    parser.add_argument("--quick", action="store_true", help="one small mixed workload")
    args = parser.parse_args()
    if args.rounds < 1 or not INGOT.is_file():
        parser.error("build target/release/ingot first and use a positive round count")
    available = min(64, os.cpu_count() or 1)
    counts = sorted({1, 2, 4, 8, available})
    modes = [(m, 0) for m in ("scalar", "seq", "simd")] + [("par", n) for n in counts]
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp).resolve() / "mandel"
        subprocess.run(
            [INGOT, "build", ROOT / "examples/mandel", "-o", exe],
            env={**os.environ, "INGOT_STD": str(ROOT / "std")},
            check=True,
        )
        print(f"Median of {args.rounds} runs after one warm-up. Logical CPUs: {os.cpu_count()}.")
        for case in ([("full", 513, 128)] if args.quick else CASES):
            measure(exe, modes, case, args.rounds)


if __name__ == "__main__":
    main()
