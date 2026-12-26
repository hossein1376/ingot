#!/usr/bin/env python3
"""Measure jsonlcheck throughput, resident memory and child stack use on macOS."""

import argparse
import os
import re
import shutil
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
CLI = ROOT / "examples/jsonlcheck"
MIB = 1024 * 1024


def workloads():
    # Repeat the same files across job counts. Include an early long file
    # and costly invalid records to check ordering and continued scanning.
    event = b'{"id":712,"ok":true,"data":[null,5,-0.25,"\\u96ea"]}\n'
    deep = b'{"v":' * 64 + b'1.5e-310' + b'}' * 64 + b'\n'
    bad = b'[' * 65 + b'0' + b']' * 65 + b'\n'
    yield "tiny", [event] * 256, 0
    yield "events", [event * 4096] * 16, 0
    yield "depth64", [deep * 128] * 16, 0
    yield "invalid", [(b' \n1e500\n' + event + bad) * 512] * 16, 3 * 512
    large = b'"' + b'x' * 32768 + b'"\n'
    yield "uneven", [large * 96, event, event * 128, event * 256] * 4, 0


def stack_std(directory):
    # Run this separately. Filling every writable page changes both RSS and timing.
    std = directory / "std"
    shutil.copytree(ROOT / "std", std, ignore=shutil.ignore_patterns("target"))
    path = std / "sys/rt.ingot"
    src = path.read_text()
    # Paint the writable stack after acquiring it, including on reuse.
    # Check the lowest changed byte before the cache overwrites its link.
    for anchor, code in [
        ("task.*.stack = stack;", """
            for i in 0..s.*.stack_size {
                @offset(stack, i).* = 165;
            }
"""),
        ("if worker.*.cached < cache_limit {", r"""
        var i: i64 = 0;
        while i < s.*.stack_size && @offset(stack, i).* == 165 {
            i += 1;
        }
        @debug("stack={}\n", s.*.stack_size - i);
"""),
    ]:
        if src.count(anchor) != 1:
            raise SystemExit("update stack instrumentation for sys/rt.ingot")
        src = src.replace(anchor, code + anchor)
    path.write_text(src)
    return std


def build(exe, std, fast=False):
    flags = ["--fast"] if fast else []
    subprocess.run(
        [INGOT, "build", *flags, CLI, "-o", exe],
        cwd=ROOT,
        env={**os.environ, "INGOT_STD": str(std)},
        check=True,
    )
    return exe


def run(exe, jobs, files, expected, diagnostics, probe=False):
    args = [str(exe), "--jobs", str(jobs), *files]
    output = exe.parent / "stdout"
    errors = exe.parent / "stderr"
    with output.open("wb") as out, errors.open("wb") as err:
        actions = [
            (os.POSIX_SPAWN_DUP2, out.fileno(), 1),
            (os.POSIX_SPAWN_DUP2, err.fileno(), 2),
        ]
        start = time.perf_counter()
        pid = os.posix_spawn(args[0], args, os.environ, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        wall = time.perf_counter() - start
    code = os.waitstatus_to_exitcode(status)
    log = errors.read_bytes()
    if code != (2 if diagnostics else 0):
        raise SystemExit(f"{exe} exited {code}: {log[:500]!r}")
    if probe:
        pattern = rb"(?m)^stack=(\d+)\n"
        marks = [int(x) for x in re.findall(pattern, log)]
        if len(marks) != len(files) or min(marks) <= 0:
            raise SystemExit("expected one stack measurement per file")
        log = re.sub(pattern, b"", log)
    if log != diagnostics or output.read_bytes() != expected:
        raise SystemExit(f"unexpected reports or diagnostics from {exe} with {jobs} jobs")
    if probe:
        return max(marks)
    # Darwin reports peak resident size in bytes.
    return wall, usage.ru_utime + usage.ru_stime, usage.ru_maxrss / MIB


def measure(exe, probes, rounds, label, inputs, invalid):
    files = []
    records = size = 0
    expected = bytearray()
    diagnostics = bytearray()
    for i, data in enumerate(inputs):
        path = exe.parent / f"input-{i}.jsonl"
        path.write_bytes(data)
        files.append(str(path))
        count = data.count(b"\n")
        records += count
        size += len(data)
        expected.extend(os.fsencode(path) + b"\t%d\t%d\n" % (count, invalid))
        if invalid:
            diagnostics.extend(
                b"jsonlcheck: " + os.fsencode(path) + b": line 1, byte 1: syntax error\n"
            )

    case = files, expected, diagnostics
    marks = [run(p, 4, *case, probe=True) for p in probes]
    print(f"{label}: {len(files)} files, {records} records, {size} bytes, "
          f"stack bytes fast {marks[0]}, optimized {marks[1]}")
    jobs = (1, 4, 16)
    samples = {n: [] for n in jobs}
    for n in jobs:
        run(exe, n, *case)
    for i in range(rounds):
        # Rotate the starting job count between rounds.
        k = i % len(jobs)
        for n in jobs[k:] + jobs[:k]:
            samples[n].append(run(exe, n, *case))
    base = median(s[0] for s in samples[1])
    for n in jobs:
        wall, cpu, rss = map(median, zip(*samples[n]))
        print(f"  jobs {n:2}: {wall * 1000:7.2f} ms ({wall / base - 1:+.1%}), "
              f"CPU {cpu * 1000:.2f} ms, {records / wall:,.0f} records/s, "
              f"{size / MIB / wall:.2f} MiB/s, peak RSS {rss:.2f} MiB")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=3, help="timed runs per case")
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("use a positive number of rounds")
    if not INGOT.is_file():
        parser.error("build the release compiler first")
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp).resolve()
        exe = build(directory / "jsonlcheck", ROOT / "std")
        std = stack_std(directory)
        probes = [build(directory / "probe-fast", std, True), build(directory / "probe", std)]
        print(f"Median of {args.rounds} rounds. Wall time change relative to --jobs 1.")
        for fixture in workloads():
            measure(exe, probes, args.rounds, *fixture)


if __name__ == "__main__":
    main()
