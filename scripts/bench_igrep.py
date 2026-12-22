#!/usr/bin/env python3
"""Compare recursive igrep with the same files supplied as explicit operands.

Requires Python 3.9+ and cargo build --locked --release --bin ingot.
One optimized executable reads cached files and prints counts. Time process
launch through exit, including argument passing and output capture. Exclude
tree generation, command preparation, and reference checks.
"""

import argparse
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
MIB = 1024 * 1024
PATTERN = "level=warn"


def generate(directory, name, count, size):
    # Fixed-width 128-byte log lines. Every eighth file has no matches.
    # Keep each path short enough for all explicit operands in one command.
    needle = PATTERN.encode()
    files = []
    expected = bytearray()
    for i in range(count):
        path = Path(name, f"group{i % 8}", f"set{i // 8 % 2}", f"log{i:04}")
        files.append(path)
    files.sort()
    for i, path in enumerate(files):
        block = bytearray()
        for line in range(32):
            level = "warn" if i % 8 and line == i % 32 else "info"
            text = f"file={i:04} level={level} event={line:02} completed".encode()
            block.extend(text.ljust(127) + b"\n")
        data = block * (size // len(block))
        target = directory / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        hits = sum(needle in line for line in data.split(b"\n"))
        expected.extend(f"{path}:{hits}\n".encode())
    return [str(p) for p in files], expected


def measure(directory, command, expected):
    start = time.perf_counter()
    result = subprocess.run(command, cwd=directory, capture_output=True)
    elapsed = time.perf_counter() - start
    if result.returncode or result.stderr:
        raise SystemExit(f"igrep exited {result.returncode}: {result.stderr!r}")
    if result.stdout != expected:
        raise SystemExit("igrep paths or counts differ from the Python reference")
    return elapsed


def compare(exe, rounds, name, count, size):
    files, expected = generate(exe.parent, name, count, size)
    commands = {
        "explicit": [str(exe), "-c", PATTERN, *files],
        "recursive": [str(exe), "-r", "-c", PATTERN, name],
    }
    samples = {mode: [] for mode in commands}
    order = list(commands)
    for r in range(rounds + 1):
        for mode in order:
            elapsed = measure(exe.parent, commands[mode], expected)
            if r:  # Warm both modes before the first timed pair.
                samples[mode].append(elapsed)
        order.reverse()

    mib = count * size / MIB
    print(f"{count} files × {size // 1024} KiB, {rounds} pairs, all outputs verified")
    for mode, values in samples.items():
        mid = median(values)
        print(
            f"  {mode:9} median {mid * 1000:.2f} ms, {mib / mid:.1f} MiB/s, "
            f"range {min(values) * 1000:.2f}–{max(values) * 1000:.2f} ms"
        )
    ratios = [r / e for r, e in zip(samples["recursive"], samples["explicit"])]
    print(f"  median paired time ratio (recursive/explicit) {median(ratios):.3f}x")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=6, help="timed pairs per tree")
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("use at least one round")
    if not INGOT.is_file():
        parser.error("build the compiler with cargo build --locked --release --bin ingot")
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp) / "igrep"
        subprocess.run([INGOT, "build", "examples/igrep", "-o", exe], cwd=ROOT, check=True)
        compare(exe, args.rounds, "small", 2048, 4096)
        compare(exe, args.rounds, "large", 16, 4 * MIB)


if __name__ == "__main__":
    main()
