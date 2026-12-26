#!/usr/bin/env python3
"""Measure the cost of a single task.canceled() poll per ipack block on macOS."""

import argparse
import os
import shutil
import subprocess
import tempfile
from pathlib import Path
from statistics import median

from bench_ipack import BLOCK, INGOT, MIB, ROOT, inputs, measure, verify


def variant(work, name, injection):
    copy = work / name
    for tree in ("examples/ipack", "packages/ipack"):
        shutil.copytree(ROOT / tree, copy / tree, ignore=shutil.ignore_patterns("target"))
    if injection:
        path = copy / "packages/ipack/main.ingot"
        code = path.read_text()
        site = "fn tokens(src: []u8, dst: []mut u8, table: []mut u32) -> i64 {\n"
        if code.count(site) != 1:
            raise RuntimeError("update the tokens() instrumentation for packages/ipack")
        path.write_text("import std.task;\n" + code.replace(site, site + injection + "\n"))
    exe = copy / "ipack"
    subprocess.run([INGOT, "build", copy / "examples/ipack", "-o", exe], check=True)
    ir = exe.with_suffix(".ll").read_text()
    # The untouched decoder is always eligible. The coordinator always
    # stays cooperative. A yield in tokens must still force local execution.
    compute = ir.count("; spawn: pool-eligible reason=compute polls_cancellation=false")
    polling = ir.count("; spawn: pool-eligible reason=polling polls_cancellation=true")
    if compute != (2 if name == "base" else 1) or polling != int(name == "poll"):
        raise ValueError(f"{name}: unexpected worker classification ({compute=} {polling=})")
    return exe


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mib", type=int, default=32)
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--workers", type=int, default=8)
    args = parser.parse_args()
    if min(args.mib, args.rounds) < 1 or not 2 <= args.workers <= 16:
        parser.error("use positive sizes and rounds and 2..16 workers")
    os.environ["INGOT_STD"] = str(ROOT / "std")
    os.environ["INGOT_IO_WORKERS"] = "4"
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp).resolve()
        variants = {
            "base": variant(work, "base", ""),
            "poll": variant(work, "poll", "    if task.canceled() { return 0; }"),
            "yield": variant(work, "yield", "    task.yield();"),
        }
        data = next(x for label, x in inputs(args.mib * MIB) if label == "mixed")
        src, out = work / "raw", work / "packed"
        src.write_bytes(data)
        order = [(name, workers) for workers in [1, args.workers] for name in variants]
        times = {key: [] for key in order}
        canonical = None
        for i in range(args.rounds + 1):
            start = i % len(order)
            for name, workers in order[start:] + order[:start]:
                command = [variants[name], "compress", "--mode", "pipeline",
                           "--workers", str(workers), "--jobs", "16", "--stats", src]
                wall, *_ = measure(command, out, 16, len(data) // BLOCK)
                encoded = out.read_bytes()
                if canonical is None:
                    verify(encoded, data)
                    canonical = encoded
                if encoded != canonical:
                    raise ValueError(f"{name}: noncanonical encoding")
                if i:
                    times[name, workers].append(wall)
        print(f"Mixed {args.mib} MiB, medians over {args.rounds} rounds after warm-up")
        for (name, count), rows in times.items():
            wall = median(rows)
            retention = median(times["base", count]) / wall
            print(f"{name:6} workers={count:2} {wall:8.2f} ms  "
                  f"{args.mib * 1000 / wall:8.2f} MiB/s  {retention:.1%} of base throughput")


if __name__ == "__main__":
    main()
