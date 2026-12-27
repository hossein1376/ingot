#!/usr/bin/env python3
"""Compare optimized isort and /usr/bin/sort in the C locale on macOS.

Run after cargo build --locked --release --bin ingot. Python 3.9+.
Include process startup and cached regular-file I/O, without fsync.
Prepare files and verify every exit code and output outside timed regions.
Collect peak RSS on warm-up, and isort counters on a separate build.
Pass --baseline PATH to include a previously built isort executable.
Use --workers 1 2 4 8 instead to compare the three Ingot strategies,
including sort-only timings and a sweep over smaller random inputs.
"""

import argparse
import json
import os
import random
import re
import subprocess
import sys
import tempfile
import time
from itertools import permutations
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
CLI = ROOT / "examples/isort"
SORT = Path("/usr/bin/sort")
MIB = 1024 * 1024


def fixtures(count):
    rng = random.Random(42)
    keys = [rng.randbytes(8).hex().encode() for _ in range(count)]
    yield "random", keys
    yield "sorted", sorted(keys)
    yield "reverse", sorted(keys, reverse=True)
    yield "duplicates", [keys[rng.randrange(min(count, 64))] for _ in range(count)]
    # Same lengths, keys and comparison order. Only the position of the
    # first differing byte changes between these two fixtures.
    sample = keys[:max(1, count // 16)]
    yield "common suffix", [k + b"x" * 512 for k in sample]
    yield "common prefix", [b"x" * 512 + k for k in sample]
    # Keep other bytes intact, including CR, NUL and non-UTF-8 bytes.
    yield "binary", [
        rng.randbytes(rng.randrange(65)).replace(b"\n", b"\0") for _ in range(count)
    ]


def build(exe, *flags):
    subprocess.run(
        [INGOT, "build", CLI, *flags, "-o", exe],
        cwd=ROOT,
        env={**os.environ, "INGOT_STD": str(ROOT / "std")},
        check=True,
    )
    return exe


def counters(path):
    report = subprocess.check_output([INGOT, "profile", "--json", path], cwd=ROOT)
    rows = [json.loads(line) for line in report.splitlines()]
    # Complete Str comparisons and validated nonzero Heap requests.
    # In-place resizes reuse storage, so they are not heap requests.
    comparisons = sum(
        r["count"] for r in rows
        if r.get("fn") == "std.str.impl.cmp" and r["kind"] == "function"
    )
    allocations = sum(r["count"] for r in rows if r.get("kind") == "heap_request")
    return comparisons, allocations


def run(exe, source, expected, probe=False, args=(), profile=None):
    out = source.parent / "output"
    log = source.parent / "stderr"
    program = str(exe)
    env = {**os.environ, "LC_ALL": "C"}
    if profile is not None:
        profile.unlink(missing_ok=True)
        env["INGOT_PROFILE"] = str(profile)
    with source.open("rb") as src, out.open("xb") as dst, log.open("wb") as err:
        actions = [
            (os.POSIX_SPAWN_DUP2, f.fileno(), fd)
            for fd, f in enumerate((src, dst, err))
        ]
        start = time.perf_counter()
        pid = os.posix_spawn(program, [program, *args], env, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        elapsed = time.perf_counter() - start
    code = os.waitstatus_to_exitcode(status)
    stderr = log.read_bytes()
    if code or (stderr and not probe):
        raise SystemExit(f"{exe} exited {code}: {stderr!r}")
    if out.read_bytes() != expected:
        raise SystemExit(f"{exe} output differs from Python sorted(bytes)")
    out.unlink()
    # Darwin reports bytes, Linux reports KiB.
    rss = usage.ru_maxrss / 1024 if sys.platform == "darwin" else usage.ru_maxrss
    return elapsed, rss, stderr


def compare(label, rows, source, commands, probe, rounds):
    size = source.write_bytes(b"\n".join(rows) + b"\n")
    expected = b"\n".join(sorted(rows)) + b"\n"
    profile = probe.with_suffix(".igprof")
    run(probe, source, expected, profile=profile)
    comparisons, allocations = counters(profile)
    if not allocations or (len(rows) > 1 and not comparisons):
        raise SystemExit(f"missing profile counters for {label}")
    print(
        f"{label}: {len(rows)} lines, {size} bytes, "
        f"isort {comparisons} comparisons, {allocations} allocations"
    )
    peak = {name: run(exe, source, expected)[1] for name, exe in commands.items()}
    times = {name: [] for name in commands}
    # The default six rounds cover all orders with three executables
    # and alternate the two orders without a baseline.
    orders = list(permutations(commands))
    for i in range(rounds):
        for name in orders[i % len(orders)]:
            times[name].append(run(commands[name], source, expected)[0])
    for name, samples in times.items():
        mid = median(samples)
        print(
            f"  {name:8} {mid * 1000:.2f} ms, {size / MIB / mid:.1f} MiB/s, "
            f"range {min(samples) * 1000:.2f}–{max(samples) * 1000:.2f} ms, "
            f"peak RSS {peak[name]:.0f} KiB"
        )
    for name in commands:
        if name != "isort":
            paired = zip(times[name], times["isort"])
            print(f"  paired median {name}/isort {median(a / b for a, b in paired):.2f}x")


def parallel_fixtures(count):
    for name, rows in fixtures(count):
        yield name, rows
        if name == "random":
            # Use prefixes of one random sample for the crossover measurements.
            for n in (512, 2048, 8192, 16384, 32768, 65536, 131072):
                if n < count:
                    yield f"random {n}", rows[:n]
            # Leave small groups on both sides of the common key.
            yield "skewed", [r if i % 100 == 0 else b"8" * 16 for i, r in enumerate(rows)]


def compare_strategies(exe, source, args):
    # Verify compiler eligibility separately. A small or already ordered input
    # can bypass dispatch even at an eligible site.
    report = subprocess.check_output([INGOT, "cost", "--json", CLI], cwd=ROOT)
    rows = (json.loads(line) for line in report.splitlines())
    routes = [
        r["route"] for r in rows
        if r.get("fn") == "isort.impl.sort_parallel" and "route" in r
    ]
    ir = exe.with_suffix(".ll").read_text()
    if routes != ["pool-eligible"] or ir.count("; sort: pool-eligible") != 1:
        raise SystemExit("expected pool-eligible isort in both ingot cost and LLVM IR")

    modes = {"heap": ["--mode", "heap"], "intro": ["--mode", "intro"]}
    for n in args.workers:
        modes[f"par-{n}"] = ["--mode", "parallel", "--workers", str(n)]
    names = list(modes)
    print(f"{args.rounds} rounds, fresh processes, median sort and command times")
    print("case            rows     mode    sort us     CLI ms  peak KiB")
    for label, rows in parallel_fixtures(args.lines):
        source.write_bytes(b"\n".join(rows) + b"\n")
        expected = b"\n".join(sorted(rows)) + b"\n"
        sort_us = {k: [] for k in names}
        cli_ms = {k: [] for k in names}
        peak = dict.fromkeys(names, 0)
        # Rotate modes, discard the warm-up and keep timing output out of
        # end-to-end measurements. run verifies every byte in both passes.
        for i in range(args.rounds + 1):
            start = i % len(names)
            for k in names[start:] + names[:start]:
                flags = modes[k]
                wall, rss, _ = run(exe, source, expected, args=flags)
                _, _, log = run(exe, source, expected, probe=True, args=[*flags, "--timing"])
                result = re.fullmatch(rb"sort_ns=(\d+)\n", log)
                if not result:
                    raise SystemExit(f"unexpected {k} timing output: {log!r}")
                if i:
                    sort_us[k].append(int(result[1]) / 1000)
                    cli_ms[k].append(wall * 1000)
                    peak[k] = max(peak[k], rss)
        for k in names:
            print(f"{label:14} {len(rows):6} {k:8} {median(sort_us[k]):9.1f} "
                  f"{median(cli_ms[k]):10.3f} {peak[k]:9.0f}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=6, help="timed rounds per fixture")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--workers", type=int, nargs="+", help="compare parallel sorting at these counts")
    mode.add_argument("--baseline", type=Path, help="previously built isort executable")
    parser.add_argument("--lines", type=int, default=65536, help="rows (1/16 for long keys)")
    args = parser.parse_args()
    if args.rounds < 1 or args.lines < 1:
        parser.error("use positive rounds and lines")
    if args.workers and any(not 1 <= n <= 64 for n in args.workers):
        parser.error("use worker counts from 1 to 64")
    if not INGOT.is_file():
        parser.error("requires the release compiler")
    if not args.workers and not SORT.is_file():
        parser.error("requires /usr/bin/sort")
    if args.baseline and not (args.baseline.is_file() and os.access(args.baseline, os.X_OK)):
        parser.error("--baseline must name an executable")
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp).resolve()
        exe = build(directory / "isort")
        if args.workers:
            compare_strategies(exe, directory / "input", args)
            return
        probe = build(directory / "instrumented", "--profile")
        commands = {"sort": SORT, "isort": exe}
        if args.baseline:
            commands["baseline"] = args.baseline.resolve()
        print(f"LC_ALL=C, {args.rounds} rounds, median wall time and input rate")
        for label, rows in fixtures(args.lines):
            compare(label, rows, directory / "input", commands, probe, args.rounds)


if __name__ == "__main__":
    main()
