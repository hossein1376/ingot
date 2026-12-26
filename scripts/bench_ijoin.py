#!/usr/bin/env python3
"""Measure optimized ijoin on macOS after cargo build --locked --release --bin ingot.

Python 3.9+. Time startup, named lookup, stdin and stdout on cached regular
files (no fsync). Check all bytes against a Python join outside each timer.
Take peak RSS from a warm-up and counters from a separate instrumented build.
"""

import argparse
import os
import random
import re
import shutil
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
CLI = ROOT / "examples/ijoin"
MIB = 1024 * 1024


def cluster():
    # Framed FNV-1a as in std.hash. All 128 keys start in slot 255
    # of the final 256-slot table, wrapping through slot zero.
    keys = []
    n = 0
    while len(keys) < 128:
        key = f"{n:016x}".encode()
        h = 0xcbf29ce484222325
        for byte in len(key).to_bytes(8, "little") + key:
            h = ((h ^ byte) * 0x100000001b3) & 0xffffffffffffffff
        if h & 255 == 255:
            keys.append(key)
        n += 1
    return keys


def fixtures(rows):
    def keys(n):
        # Distinct, spread across the u64 range.
        return [f"{i * 0x9e3779b97f4a7c15 & 0xffffffffffffffff:016x}".encode()
                for i in range(n)]

    def case(label, table, count=rows, *, low=False, skew=False, left=False):
        rng = random.Random(42)
        lookup = b"".join(key + b"\t%08x\n" % i for i, key in enumerate(table))
        queries = []
        for i in range(count):
            key = rng.choice(table)
            if skew and i % 10:
                key = table[0]
            if (i % 20 == 0) != low:
                key = b"!" + key[1:]
            queries.append(key + b"\t%08x\t\x00\xff\r" % i)
        # Unterminated final row, with binary bytes and another tab in each value.
        return label, lookup, b"\n".join(queries), left

    small = keys(max(1, rows // 8))
    yield case("unique-high", small)
    yield case("unique-low", small, low=True)
    yield case("unique-low", small, low=True, left=True)
    yield case("duplicates", small * 4)
    yield case("long-keys", [b"x" * 1024 + k for k in small], max(1, rows // 8))
    yield case("large-index", keys(rows * 2))
    yield case("skew", small, skew=True)
    # Hold table size, key length, match rate and output size constant.
    yield case("cluster-control", keys(128))
    yield case("cluster", cluster())


def reference(lookup, data, left):
    groups = {}
    for row in lookup.removesuffix(b"\n").split(b"\n"):
        key, value = row.split(b"\t", 1)
        groups.setdefault(key, []).append(value)
    output = bytearray()
    for row in data.removesuffix(b"\n").split(b"\n"):
        key, _ = row.split(b"\t", 1)
        for value in groups.get(key, (b"",) if left else ()):
            output.extend(row + b"\t" + value + b"\n")
    return output


def counter_std(directory):
    std = directory / "std"
    shutil.copytree(ROOT / "std", std, ignore=shutil.ignore_patterns("target"))

    def patch(file, anchor, replacement, extra=""):
        path = std / file
        source = path.read_text()
        if source.count(anchor) != 1:
            raise SystemExit(f"update instrumentation for {path.name}")
        path.write_text(extra + source.replace(anchor, replacement))

    exit_fn = "pub(pkg) fn os_exit(status: i32) -> never {"
    counters = """static probes: Atomic[i64] = Atomic[i64].init(0);
static allocations: Atomic[i64] = Atomic[i64].init(0);
pub(pkg) fn count_probe() { _ = probes.add(1, .relaxed); }
pub(pkg) fn count_alloc() { _ = allocations.add(1, .relaxed); }
"""
    patch(
        "sys/posix.ingot", exit_fn,
        counters + exit_fn + '\n@debug("probes={} allocations={}\\n", '
        'probes.load(.relaxed), allocations.load(.relaxed));',
        "import std.sync.Atomic;\n",
    )
    # Count every slot inspected, including vacancies and rehash placement.
    visit = "let index = slots[slot];"
    patch("map.ingot", visit, "count_probe();\n" + visit, "import std.sys.posix.count_probe;\n")
    place = "while slots[slot] >= 0 {"
    patch("map.ingot", place, "count_probe();\n" + place + "\ncount_probe();")
    # Nonzero Heap.alloc requests only. An in-place resize does not count.
    alloc = "if align <= 16 {"
    patch("mem.ingot", alloc, "count_alloc();\n" + alloc, "import std.sys.posix.count_alloc;\n")
    return std


def build(exe, std):
    subprocess.run(
        [INGOT, "build", CLI, "-o", exe],
        cwd=ROOT,
        env={**os.environ, "INGOT_STD": str(std)},
        check=True,
    )
    return exe


def run(exe, left, expected, instrumented=False):
    directory = exe.parent
    args = [str(exe)]
    if left:
        args.append("--left")
    args.append(str(directory / "lookup"))
    out = directory / "output"
    log = directory / "stderr"
    with (directory / "input").open("rb") as src, out.open("xb") as dst, log.open("wb") as err:
        actions = [
            (os.POSIX_SPAWN_DUP2, f.fileno(), fd)
            for fd, f in enumerate((src, dst, err))
        ]
        start = time.perf_counter()
        pid = os.posix_spawn(args[0], args, os.environ, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        elapsed = time.perf_counter() - start
    code = os.waitstatus_to_exitcode(status)
    stderr = log.read_bytes()
    if code or (stderr and not instrumented):
        raise SystemExit(f"{exe} exited {code}: {stderr!r}")
    if out.read_bytes() != expected:
        raise SystemExit(f"{exe} output differs from Python join")
    out.unlink()
    # Darwin reports peak resident size in bytes.
    return elapsed, usage.ru_maxrss / 1024, stderr


def measure(exe, probe, rounds, label, lookup, data, left):
    (exe.parent / "lookup").write_bytes(lookup)
    (exe.parent / "input").write_bytes(data)
    expected = reference(lookup, data, left)
    _, _, log = run(probe, left, expected, instrumented=True)
    counts = re.fullmatch(rb"probes=(\d+) allocations=(\d+)\n", log)
    if not counts or not int(counts[1]) or not int(counts[2]):
        raise SystemExit(f"unexpected counter output: {log!r}")
    peak = run(exe, left, expected)[1]
    times = [run(exe, left, expected)[0] for _ in range(rounds)]
    mid = median(times)
    size = len(lookup) + len(data)
    print(f"{label}{' --left' if left else ''}: {len(lookup)} + {len(data)} -> "
          f"{len(expected)} bytes, {int(counts[1])} probes, {int(counts[2])} allocations")
    print(f"  {mid * 1000:.2f} ms, {size / MIB / mid:.1f} MiB/s, "
          f"range {min(times) * 1000:.2f}–{max(times) * 1000:.2f} ms, "
          f"peak RSS {peak:.0f} KiB")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=5, help="timed runs per fixture")
    parser.add_argument("--rows", type=int, default=65536, help="input rows (1/8 for long keys)")
    args = parser.parse_args()
    if args.rounds < 1 or args.rows < 1:
        parser.error("use positive rounds and rows")
    if not INGOT.is_file():
        parser.error("build the release compiler first")
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp).resolve()
        exe = build(directory / "ijoin", ROOT / "std")
        probe = build(directory / "instrumented", counter_std(directory))
        print(f"{args.rows} rows, {args.rounds} rounds, median wall time and lookup + input rate")
        for fixture in fixtures(args.rows):
            measure(exe, probe, args.rounds, *fixture)


if __name__ == "__main__":
    main()
