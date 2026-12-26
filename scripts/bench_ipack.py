#!/usr/bin/env python3
"""Verify IPK1 with an independent decoder and time native ipack on macOS."""

import argparse
import os
import random
import struct
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
MIB = 1 << 20
BLOCK = 1 << 18
PAIR = struct.Struct("<II")


def decode_block(src, size):
    if len(src) == size:
        return src
    out = bytearray()
    at = 0
    while at < len(src):
        tag = src[at]
        at += 1
        if tag < 128:
            n = tag + 1
            out.extend(src[at:at + n])
            at += n
        else:
            n = tag - 128 + 4
            distance, = struct.unpack_from("<H", src, at)
            at += 2
            start = len(out) - distance
            if start < 0 or distance == 0:
                raise ValueError("invalid match")
            # Overlap repeats the available prefix, even at distance one.
            seed = out[start:start + n]
            out.extend((seed * ((n + distance - 1) // distance))[:n])
        if len(out) > size:
            raise ValueError("block overflow")
    if at != len(src) or len(out) != size:
        raise ValueError("inexact token or block length")
    return out


def verify(packed, plain):
    if packed[:4] != b"IPK1":
        raise ValueError("wrong magic")
    pos = 4
    offset = 0
    while True:
        size, stored = PAIR.unpack_from(packed, pos)
        pos += PAIR.size
        if size == stored == 0:
            if pos != len(packed) or offset != len(plain):
                raise ValueError("trailing data or incomplete payload")
            return
        if not 0 < stored <= size <= BLOCK or size != min(BLOCK, len(plain) - offset):
            raise ValueError("invalid encoded block size")
        body = packed[pos:pos + stored]
        if decode_block(body, size) != plain[offset:offset + size]:
            raise ValueError(f"incorrect payload at byte {offset}")
        pos += stored
        offset += size


def inputs(size):
    rng = random.Random(741)
    text = (b"build one portable program, check every block, return each buffer\n" * 4096)[:BLOCK]
    events = b"".join(
        f'{{"time":{i},"name":"event-{i % 51}","count":{i * 7}}}\n'.encode()
        for i in range(8000)
    )[:BLOCK]
    events = events.rsplit(b"\n", 1)[0].ljust(BLOCK - 1) + b"\n"
    binary = b"".join(struct.pack("<II", n, n // 32) for n in range(BLOCK // 8))
    for name, content in (("text", text), ("jsonl", events), ("binary", binary)):
        yield name, content * (size // len(content))
    yield "random", rng.randbytes(size)
    blocks = [text, events, binary]
    yield "mixed", b"".join(
        rng.randbytes(BLOCK) if n % 2 == 0 else blocks[n % 3]
        for n in range(size // BLOCK)
    )


def measure(cmd, output, jobs, blocks):
    # wait4 gives per-child CPU time and max RSS. Darwin reports bytes.
    with output.open("wb") as sink, tempfile.TemporaryFile() as log:
        start = time.perf_counter()
        with subprocess.Popen(cmd, stdout=sink, stderr=log, stdin=subprocess.DEVNULL) as child:
            _, status, usage = os.wait4(child.pid, 0)
            elapsed = time.perf_counter() - start
            child.returncode = os.waitstatus_to_exitcode(status)
        log.seek(0)
        message = log.read().decode()
    if child.returncode:
        raise RuntimeError(f"exit {child.returncode} running {cmd}\n{message}")
    live = reorder = 0
    if jobs:
        fields = dict(field.split("=") for field in message.split())
        live, reorder = int(fields["peak_live"]), int(fields["peak_reorder"])
        if not (int(fields["blocks"]) == blocks and live == min(jobs, blocks)
                and 0 <= reorder < live):
            raise ValueError(f"bad window counters {message!r}")
    elif message:
        raise ValueError(f"unexpected diagnostic {message!r}")
    cpu = usage.ru_utime + usage.ru_stime
    return elapsed * 1000, cpu * 1000, usage.ru_maxrss / MIB, live, reorder


def benchmark(exe, work, args, name, data):
    source, packed, dest = (work / file for file in ["source", "packed", "out"])
    source.write_bytes(data)
    blocks = len(data) // BLOCK
    # Always decode the same independently checked stream. Every encoder
    # must match it exactly, including the raw-record fallback.
    measure([exe, "compress", source], packed, 0, blocks)
    wire = packed.read_bytes()
    verify(wire, data)
    print(f"\n{name}  {len(wire)} stored bytes  {100 * len(wire) / len(data):.3f}%")
    print("operation   workers   wall ms     MiB/s   CPU ms   cores  peak MiB  live  held  speedup")
    configs = [0, *dict.fromkeys(args.workers)]
    for action, path, want in [("compress", source, wire), ("decompress", packed, data)]:
        results = {n: [] for n in configs}
        for i in range(args.rounds + 1):
            # Rotate the first timed configuration to limit order bias.
            start = i % len(configs)
            for n in configs[start:] + configs[:start]:
                cmd = [exe, action]
                if n:
                    cmd += ["--mode", "pipeline", "--workers", str(n),
                            "--jobs", str(args.jobs), "--stats"]
                row = measure([*cmd, path], dest, args.jobs if n else 0, blocks)
                if dest.read_bytes() != want:
                    raise ValueError(f"wrong output for {name} {action} workers={n}")
                if i:
                    results[n].append(row)
        baseline = median(row[0] for row in results[0])
        for n, rows in results.items():
            wall, cpu, rss, live, held = zip(*rows)
            cores = median(c / t for t, c in zip(wall, cpu))
            ms = median(wall)
            print(f"{action:10} {n or 'scalar':>8} {ms:9.2f} {args.mib * 1000 / ms:9.2f}"
                  f" {median(cpu):8.2f} {cores:7.2f} {max(rss):9.2f} {max(live):5}"
                  f" {max(held):5} {baseline / ms:7.2f}x", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mib", type=int, default=32)
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--jobs", type=int, default=16)
    parser.add_argument("--workers", type=int, nargs="+",
                        default=[1, 2, 4, 8, min(16, os.cpu_count() or 1)])
    parser.add_argument("--case", choices=["text", "jsonl", "binary", "random", "mixed"])
    args = parser.parse_args()
    if args.rounds < 1 or args.mib < 1 or not INGOT.is_file():
        parser.error("build target/release/ingot first and choose positive sizes and rounds")
    if not 1 <= args.jobs <= 64 or not all(1 <= n <= 16 for n in args.workers):
        parser.error("choose 1..64 jobs and 1..16 workers")
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp).resolve()
        exe = work / "ipack"
        subprocess.run([INGOT, "build", ROOT / "examples/ipack", "-o", exe],
                       check=True, env={**os.environ, "INGOT_STD": str(ROOT / "std")})
        ir = exe.with_suffix(".ll").read_text()
        if ir.count("; spawn: pool-eligible") != 2:
            raise ValueError("expected both block transforms to qualify for CPU workers")
        os.environ["INGOT_IO_WORKERS"] = "4"
        print(f"{args.rounds} rounds after one warm-up, {args.mib} MiB each, "
              f"{args.jobs} jobs, 4 I/O helpers. Workers=1 is cooperative.")
        print("Medians for wall time, CPU and cores. Maxima for RSS and window counters.")
        for name, data in inputs(args.mib * MIB):
            if not args.case or args.case == name:
                benchmark(exe, work, args, name, data)
                if args.case:
                    break


if __name__ == "__main__":
    main()
