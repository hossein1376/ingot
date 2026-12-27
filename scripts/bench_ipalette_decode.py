#!/usr/bin/env python3
"""Time indexed palette decoding and validate partial output after cancellation."""

import argparse
import json
import os
import subprocess
import tempfile
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
SOURCE = ROOT / "crates/driver/tests/data/ipalette_decode"
CASES = ("early", "late", "many", "valid")
STRATEGIES = ("scalar", "zip", "parallel")


def build(exe):
    subprocess.run([INGOT, "build", SOURCE, "-o", exe], cwd=ROOT, check=True)
    ir = exe.with_suffix(".ll").read_text()
    report = subprocess.check_output([INGOT, "cost", "--json", SOURCE], cwd=ROOT)
    rows = [json.loads(line) for line in report.splitlines()]
    routes = [r["route"] for r in rows if r.get("fn") == "ipalette.map_decode" and "route" in r]
    if routes != ["pool-eligible"] or ir.count("; try_each: pool-eligible") != 1:
        raise SystemExit(f"expected one pooled try_each site, got {routes}")


def measure(exe, args, workers):
    # One process reuses the pool, with a valid batch after competing failures.
    env = dict(os.environ, INGOT_KERNEL_WORKERS=str(workers))
    output = subprocess.check_output(
        [exe, str(args.pixels), str(args.rounds), str(args.chunk)], env=env, text=True
    )
    samples = {(i, j): [] for i in range(len(CASES)) for j in range(len(STRATEGIES))}
    for line in output.splitlines():
        case, strategy, ns, beyond, winner = map(int, line.split())
        samples[case, strategy].append((ns, beyond, winner))
    for (i, j), rows in samples.items():
        if len(rows) != args.rounds:
            raise SystemExit(f"missing samples for {CASES[i]} {STRATEGIES[j]}")
        times, beyond, winners = zip(*rows)
        ns = median(times)
        rate = f"{args.pixels * 1000 / ns:.2f}" if CASES[i] == "valid" and ns else "-"
        elapsed = f"{ns / 1000:.1f}" if ns else "<1"
        span = "-" if CASES[i] == "valid" else f"{min(winners)}..{max(winners)}"
        print(f"{workers:7} {CASES[i]:6} {STRATEGIES[j]:9} {elapsed:>10} {rate:>10} "
              f"{median(beyond):9g} {max(beyond):10}   {span}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pixels", type=int, default=1920 * 1080)
    parser.add_argument("--chunk", type=int, default=1024)
    parser.add_argument("--rounds", type=int, default=9)
    parser.add_argument("--workers", type=int, nargs="+", default=[1, 2, 4, 8])
    args = parser.parse_args()
    if not 2048 <= args.pixels <= 100_000_000 or not 1 <= args.chunk < 2**63:
        parser.error("use 2048..100000000 pixels and a positive i64 chunk size")
    if not 1 <= args.rounds <= 1000 or not all(1 <= n <= 64 for n in args.workers):
        parser.error("use 1..1000 rounds and 1..64 workers")
    with tempfile.TemporaryDirectory() as temp:
        exe = Path(temp) / "decode"
        build(exe)
        print(f"{args.pixels} pixels   chunk={args.chunk}   rounds={args.rounds}")
        print("workers case   strategy     call us     MPix/s    beyond        max   error positions")
        for n in args.workers:
            measure(exe, args, n)


if __name__ == "__main__":
    main()
