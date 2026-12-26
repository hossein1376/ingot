#!/usr/bin/env python3
"""Benchmark optimized ifollow with real appends, pipes and timers on macOS.

Requires Python 3.9+ and cargo build --locked --release --bin ingot.
Validate complete output per source, allowing arbitrary interleaving.
"""

import argparse
import os
import select
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median


ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
MIB = 1024 * 1024


def read_exact(pipe, size):
    data = bytearray()
    deadline = time.monotonic() + 15
    while len(data) < size:
        if not select.select([pipe], [], [], max(0, deadline - time.monotonic()))[0]:
            raise TimeoutError(f"received {len(data)} of {size} bytes")
        block = os.read(pipe.fileno(), min(65536, size - len(data)))
        if not block:
            raise RuntimeError(f"EOF after {len(data)} of {size} bytes")
        data.extend(block)
    return bytes(data)


def records(output, names):
    rows = {os.fsencode(name): [] for name in names}
    if output and not output.endswith(b"\n"):
        raise RuntimeError("incomplete output line")
    for line in output.split(b"\n")[:-1]:
        tag, value = line.split(b"\t", 1)
        rows[tag].append(value)
    return list(rows.values())


def run(exe, names, poll, idle, burst=None):
    folder = exe.parent
    paths = [folder / name for name in names]
    for path in paths:
        path.write_bytes(b"" if burst is None else b"ready\n")
    args = [exe, "--poll-ms", str(poll), "--idle-ms", str(idle), *names]
    start = time.monotonic()
    with subprocess.Popen(args, cwd=folder, stdout=subprocess.PIPE, bufsize=0) as child:
        try:
            if burst is not None:
                # Observe initial output from every source before appending.
                ready = read_exact(child.stdout, sum(len(n) + 7 for n in names))
                if records(ready, names) != [[b"ready"]] * len(names):
                    raise RuntimeError("incomplete startup")
                target = names[-1].encode() + b"\tprobe\n"
                before = time.monotonic()
                with paths[-1].open("ab") as writer:
                    writer.write(b"probe\n")
                if read_exact(child.stdout, len(target)) != target:
                    raise RuntimeError("wrong appended record")
                latency = time.monotonic() - before
                size = sum(len(data) + data.count(b"\n") * (len(n) + 1)
                           for n, data in zip(names, burst))
                before = time.monotonic()
                for path, data in zip(paths, burst):
                    with path.open("ab") as writer:
                        writer.write(data)
                output = read_exact(child.stdout, size)
                end = time.monotonic()
            if not select.select([child.stdout], [], [], idle / 1000 + 5)[0]:
                raise TimeoutError("no idle shutdown")
            if child.stdout.read(1):
                raise RuntimeError("extra data")
            _, status, usage = os.wait4(child.pid, 0)
            child.returncode = os.waitstatus_to_exitcode(status)
            stop = time.monotonic()
            if child.returncode:
                raise RuntimeError(f"exit {child.returncode}")
        finally:
            if child.returncode is None:
                child.kill()
    if burst is None:
        return (stop - start) * 1000, (usage.ru_utime + usage.ru_stime) * 1000
    if records(output, names) != [data.split(b"\n")[:-1] for data in burst]:
        raise RuntimeError("lost, duplicated or out-of-order output")
    return (latency * 1000, sum(map(len, burst)) / MIB / (end - before),
            (stop - end) * 1000, usage.ru_maxrss / MIB)


def measure(exe, count, args):
    names = [f"log{i:02d}" for i in range(count)]
    # Fixed total input. Each row is exactly 128 bytes including LF.
    burst = [
        b"".join(b"%02x%08x\t" % (i, j) + b"x" * 113 + b"\x00\xff\r\n"
                 for j in range(i, args.rows, count))
        for i in range(count)
    ]
    run(exe, names, args.poll_ms, args.idle_ms, burst)
    results = []
    for _ in range(args.rounds):
        quiet = run(exe, names, args.poll_ms, args.idle_ms)
        active = run(exe, names, args.poll_ms, args.idle_ms, burst)
        results.append(quiet + active)
    wall, cpu, latency, rate, shutdown, peak = map(median, zip(*results))
    print(f"{count:5d}      {wall:7.2f}  {cpu:7.2f}  {latency:7.2f}"
          f"  {rate:8.2f}  {shutdown:8.2f}  {peak:7.2f}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rows", type=int, default=32768)
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--poll-ms", type=int, default=5)
    parser.add_argument("--idle-ms", type=int, default=250)
    args = parser.parse_args()
    if not (16 <= args.rows <= 0xffffffff and args.rounds >= 1
            and 1 <= args.poll_ms < args.idle_ms <= 9223372036854):
        parser.error("need at least 16 rows, positive rounds and 0 < poll < idle in ms")
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp) / "ifollow"
        subprocess.run([INGOT, "build", ROOT / "examples/ifollow", "-o", exe],
                       cwd=ROOT, env={**os.environ, "INGOT_STD": str(ROOT / "std")}, check=True)
        print(f"{args.rows} rows, {args.poll_ms} ms poll, {args.idle_ms} ms idle, "
              f"median of {args.rounds} runs")
        print("files      idle ms   CPU ms probe ms     MiB/s   exit ms  RSS MiB")
        for count in (1, 4, 16):
            measure(exe, count, args)


if __name__ == "__main__":
    main()
