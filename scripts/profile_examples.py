#!/usr/bin/env python3
"""Compare optimized builds with and without --profile. Python 3.9+.

Run after cargo build --locked --release --bin ingot. Each sample covers
a fresh process, I/O and (if enabled) profile publication. Builds, static
costs, profile decoding and validation are outside the timed interval.
"""

import argparse
import json
import os
import subprocess
import tempfile
import time
from collections import Counter
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
ENV = {**os.environ, "INGOT_STD": str(ROOT / "std"), "INGOT_SCHED_WORKERS": "2",
       "INGOT_KERNEL_WORKERS": "4", "INGOT_TASK_WORKERS": "1"}


def check(ok, message):
    if not ok:
        raise SystemExit(message)


def report(command, path):
    raw = subprocess.check_output([INGOT, command, "--json", path], cwd=ROOT, env=ENV)
    rows = [json.loads(line) for line in raw.splitlines()]
    summary = rows.pop()
    check(summary["ok"] and summary["command"] == command, f"bad {command} summary")
    return rows


def totals(rows, cost, fn):
    # Match both endpoints, including file and byte offsets, for the chosen
    # source loop and every potential allocation / surviving check around it.
    def sites(records):
        return {
            ("loop" if r["kind"] == "loop_iteration" else r["kind"], json.dumps(r["span"], sort_keys=True))
            for r in records if r["fn"] == fn
            and (r["kind"] in ("loop", "loop_iteration", "alloc") or r["kind"].endswith("_check"))
        }

    expected = sites(cost)
    check(any(kind == "loop" for kind, _ in expected) and sites(rows) == expected,
          f"{fn}: cost and profile spans differ")
    hits = Counter()
    for row in rows:
        hits[row["kind"]] += row["count"]
        hits[row["fn"], row["kind"]] += row["count"]
    check(hits["kernel_submission"] == hits["kernel_shared"] + hits["kernel_caller"] + hits["kernel_busy"],
          f"{fn}: missing kernel outcome")
    return hits


def isort(run, _directory):
    n = 16384
    lines = [f"{i * 8051 % n:05d}\n".encode() for i in range(n)]
    data, expected = b"".join(lines), b"".join(sorted(lines))
    for workers in (1, 4):
        def verify(h, _, workers=workers):
            count = h["std.str.impl.cmp", "function"]
            shared = h["kernel_shared"]
            check(h["isort.impl.write", "loop_iteration"] == n and count > n, "wrong sort totals")
            check((shared > 0) == (workers > 1) and h["sort_direct"] == (workers == 1),
                  "wrong sort route")
            return f"{count} comparisons, {shared} shared batches, {h['sort_direct']} direct"

        run(f"parallel {workers}", ["--mode", "parallel", "--workers", str(workers)],
            data, expected, "isort.impl.write", verify)


def jsonlcheck(run, directory):
    paths = [f"{i}.jsonl" for i in range(4)]
    length = 128
    for name in paths:
        (directory / name).write_bytes(b'{"n":42,"tags":[true,"a",null]}\n' * length)
    expected = "".join(f"{name}\t{length}\t0\n" for name in paths).encode()

    def verify(h, _):
        calls = h["json.parse_value", "function"]
        check(calls == len(paths) * length and h["spawn_cooperative"] == len(paths)
              and h["jsonlcheck.scan", "loop_iteration"] == calls + len(paths), "wrong JSON totals")
        return f"{calls} values, {h['spawn_cooperative']} scheduler spawns"

    run("4 files", ["--jobs", "4", *paths], b"", expected, "jsonlcheck.scan", verify)


def linefreq(run, _directory):
    keys = [f"key-{i % 257:03d}".encode() for i in range(4096)]
    data = b"\n".join(keys)
    expected = b"".join(str(n).encode() + b"\t" + k + b"\n" for k, n in Counter(keys).items())

    def verify(h, _):
        # One segment per line, plus at most one split per read boundary.
        segments = h["linefreq.feed", "loop_iteration"]
        reads = h["linefreq.feed", "function"]
        check(len(keys) <= segments <= len(keys) + reads - 1
              and h["linefreq.impl.increment", "function"] == len(keys), "wrong linefreq totals")
        # Each input line performs a single key lookup. Index placement
        # on a miss uses the cached hash without calling probe_by again.
        digests = h["std.map.digest", "function"]
        probes = h["std.map.impl.probe_by", "function"]
        growth = h["std.map.reindex", "function"]
        check(digests == probes == len(keys) and 0 < growth <= len(set(keys)).bit_length(),
              f"unexpected map totals: {digests} digests, {probes} probes, {growth} rebuilds")
        # Only the direct Writer.submit path loops over downstream writes.
        # The 257 rows fit in one drain, including all format fragments.
        writes = h["std.io.impl.submit", "loop_iteration"]
        check(writes == 1, f"expected one buffered write, got {writes}")
        return (f"{len(keys)} increments, {digests} digests, {probes} probes, "
                f"{growth} rebuilds, {writes} downstream write")

    run("repeated", [], data, expected, "linefreq.feed", verify)


def ipalette(run, _directory):
    data = bytes([0, 1]) * 16384
    args = ["--decode", "256", "128", "--mode", "parallel", "--chunk", "256",
            "--palette", "000000,ffffff"]
    expected = b"P6\n256 128\n255\n" + b"\x00\x00\x00\xff\xff\xff" * 16384
    for workers, cancel in [(4, False), (1, True), (4, True)]:
        def verify(h, _, workers=workers, cancel=cancel):
            chunks = h["ipalette.decode_chunk", "function"]
            pixels = h["ipalette.decode_chunk", "loop_iteration"]
            check(h["kernel_submission"] == 1 and h["kernel_shared"] == (workers > 1),
                  "wrong decode route")
            # One bad byte at position zero. Other already admitted chunks
            # finish, so the exact parallel total is schedule dependent.
            if cancel:
                check(1 <= chunks <= 128 and pixels == 1 + 256 * (chunks - 1),
                      "invalid pixel visited beyond the failure")
                check(workers > 1 or chunks == 1, "serial cancellation admitted extra chunks")
            else:
                check(chunks == 128 and pixels == len(data), "incomplete decode")
            visits = "visit" if pixels == 1 else "visits"
            return f"{chunks}/128 chunks admitted, {pixels} pixel {visits}"

        bad = b"ipalette: invalid palette index 255 at pixel 0\n"
        run(f"{'cancel' if cancel else 'decode'} {workers}", [*args, "--workers", str(workers)],
            b"\xff" + data[1:] if cancel else data, b"" if cancel else expected,
            "ipalette.decode_chunk", verify, bad if cancel else b"")


def mandel(run, _directory):
    def verify(h, output):
        header = b"P5\n193 103\n255\n"
        pixels = output[len(header):]
        check(output.startswith(header) and len(pixels) == 193 * 103, "invalid PGM")
        # At limit 256 the renderer's gray conversion is exactly invertible.
        steps = 256 * len(pixels) - sum(pixels)
        check(h["mandel.escape", "function"] == h["mandel.escape", "loop_entry"] == len(pixels)
              and h["mandel.escape", "loop_iteration"] == steps, "wrong active lane count")
        return f"{len(pixels)} pixels, {steps} escape iterations"

    args = ["--width", "193", "--height", "103", "--iterations", "256", "--executor"]
    for mode in ("simd", "par"):
        run(mode, [*args, mode], b"", None, "mandel.escape", verify)


def measure(directory, app, rounds):
    source = ROOT / "examples" / app.__name__
    cost = report("cost", source)
    executables = [directory / "plain", directory / "profiled"]
    for exe, flags in zip(executables, [[], ["--profile"]]):
        subprocess.run([INGOT, "build", source, *flags, "-o", exe], cwd=ROOT,
                       check=True, env=ENV, stdout=subprocess.DEVNULL)
    profile = directory / "run.igprof"
    env = {**ENV, "INGOT_PROFILE": str(profile)}

    def run(label, args, data, expected, fn, verify, error=b""):
        samples = [[], []]
        findings = set()
        for i in range(rounds + 1):  # discard warm-up, alternate order
            for j in (i % 2, 1 - i % 2):
                profile.unlink(missing_ok=True)
                start = time.perf_counter_ns()
                result = subprocess.run([executables[j], *args], input=data, cwd=directory,
                                        capture_output=True, env=env)
                elapsed = (time.perf_counter_ns() - start) / 1e6
                if expected is None:
                    expected = result.stdout
                check(result.returncode == int(bool(error)) and result.stderr == error
                      and result.stdout == expected and profile.exists() == bool(j),
                      f"{app.__name__} {label}: unexpected output or status {result.returncode} {result.stderr!r}")
                if j:
                    h = totals(report("profile", profile), cost, fn)
                    detail = verify(h, result.stdout)
                    if i:
                        findings.add(f"{detail}, {h['heap_request']} heap requests")
                if i:
                    samples[j].append(elapsed)
        plain, instrumented = map(median, samples)
        print(f"{app.__name__:11} {label:11} {plain:8.2f} {instrumented:8.2f} "
              f"{instrumented / plain:6.2f}x  {' / '.join(sorted(findings))}", flush=True)

    app(run, directory)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=3)
    args = parser.parse_args()
    if args.rounds < 1 or not INGOT.is_file():
        parser.error("requires positive rounds and target/release/ingot")
    print(f"Rounds {args.rounds}, median wall ms including profile write, excluding decoder")
    print("application workload       plain  profile   ratio  counts")
    with tempfile.TemporaryDirectory() as tmp:
        for app in [isort, jsonlcheck, linefreq, ipalette, mandel]:
            measure(Path(tmp).resolve(), app, args.rounds)
