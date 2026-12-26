#!/usr/bin/env python3
"""Compare iwc's scalar scan, explicit partitions and map_reduce on arm64 macOS."""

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
MIB = 1 << 20
PATTERNS = {
    "text": b"The quick brown fox jumps over the lazy dog.\r\n\tA second line ends here.\n",
    "word": b"x",
    "space": b" \t\n\r\v\f" * 7 + b"a",
    "binary": bytes(range(256)),
}
# Sizes in MiB, widths in KiB. Include tails in every case.
CASES = [
    ("text", 1, 64),
    ("text", 16, 64),
    ("word", 16, 64),
    ("space", 16, 64),
    ("binary", 128, 64),
    ("text", 256, 64),
    ("text", 16, 4),
    ("text", 16, 256),
]


def generate(path, pattern, size):
    # Derive expected counts from Python's ASCII byte split on the
    # repeating unit. Only a boundary inside a word removes a start.
    copies, tail = divmod(size, len(pattern))
    suffix = pattern[:tail]
    lines = copies * pattern.count(b"\n") + suffix.count(b"\n")
    words = copies * len(pattern.split()) + len(suffix.split())
    if pattern[:1].split() and pattern[-1:].split():
        words -= max(0, copies - 1 + bool(suffix))
    per_block = MIB // len(pattern)
    block = pattern * per_block
    with path.open("wb") as f:
        full, remaining = divmod(copies, per_block)
        for _ in range(full):
            f.write(block)
        f.write(pattern * remaining)
        f.write(suffix)
    return f"{lines} {words} {size}\n".encode()


def run(exe, path, expected, chunk, mode, workers):
    args = [str(exe), "--mode", mode, "--chunk", str(chunk), "--timing"]
    if workers:
        args.extend(["--workers", str(workers)])
    args.append(str(path))
    output = exe.parent / "counts"
    log = exe.parent / "timing"
    with output.open("wb") as dst, log.open("wb") as err:
        actions = [(os.POSIX_SPAWN_DUP2, dst.fileno(), 1), (os.POSIX_SPAWN_DUP2, err.fileno(), 2)]
        start = time.perf_counter()
        pid = os.posix_spawn(args[0], args, os.environ, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        wall = time.perf_counter() - start
    code = os.waitstatus_to_exitcode(status)
    timing = re.fullmatch(rb"count_ns=(\d+)\n", log.read_bytes())
    if code or not timing or int(timing[1]) == 0:
        raise SystemExit(f"{args} exited {code}: {log.read_bytes()[:500]!r}")
    if output.read_bytes() != expected:
        raise SystemExit(f"{args}: got {output.read_bytes()!r}, expected {expected!r}")
    # Darwin reports ru_maxrss in bytes. CPU time includes all helpers.
    return int(timing[1]) / 1e9, wall, usage.ru_utime + usage.ru_stime, usage.ru_maxrss / MIB


def measure(exe, case, modes, rounds):
    kind, mib, kib = case
    path = exe.parent / "input"
    size = mib * MIB - 13
    expected = generate(path, PATTERNS[kind], size)
    print(f"\n{kind}, {size} bytes, {kib} KiB chunks", flush=True)
    samples = {mode: [] for mode in modes}
    for i in range(rounds + 1):
        offset = i % len(modes)
        for mode in modes[offset:] + modes[:offset]:
            stats = run(exe, path, expected, kib * 1024, *mode)
            if i:
                samples[mode].append(stats)
    results = {k: list(map(median, zip(*v))) for k, v in samples.items()}
    baseline = results["scalar", 0]
    print("mode             count ms    GiB/s   vs scalar     wall ms    wall x    CPU ms   peak MiB")
    for (mode, workers), (count, wall, cpu, rss) in results.items():
        label = f"{mode}/{workers}" if workers else mode
        print(f"{label:16} {count*1000:8.2f} {size/2**30/count:8.2f} {baseline[0]/count:10.2f}x "
              f"{wall*1000:11.2f} {baseline[1]/wall:8.2f}x {cpu*1000:9.2f} {rss:10.2f}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=3, help="measurements per input and mode")
    parser.add_argument("--quick", action="store_true", help="only the first input")
    args = parser.parse_args()
    if args.rounds < 1 or not INGOT.is_file():
        parser.error("build target/release/ingot first and use a positive round count")
    available = min(64, os.cpu_count() or 1)
    modes = [("scalar", 0)]
    for n in sorted({1, 2, 4, 8, available}):
        modes.extend([("partitioned", n), ("chunked", n)])
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp).resolve() / "iwc"
        subprocess.run(
            [INGOT, "build", ROOT / "examples/iwc", "-o", exe],
            env={**os.environ, "INGOT_STD": str(ROOT / "std")},
            check=True,
        )
        print(f"Median of {args.rounds} runs after one warm-up. Logical CPUs: {os.cpu_count()}.")
        for case in (CASES[:1] if args.quick else CASES):
            measure(exe, case, modes, args.rounds)


if __name__ == "__main__":
    main()
