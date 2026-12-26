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


def measure(cmd, output):
    with output.open("wb") as sink:
        start = time.perf_counter()
        with subprocess.Popen(cmd, stdout=sink, stdin=subprocess.DEVNULL) as child:
            _, status, usage = os.wait4(child.pid, 0)
            elapsed = time.perf_counter() - start
            child.returncode = os.waitstatus_to_exitcode(status)
            if child.returncode:
                raise RuntimeError(f"exit {child.returncode} running {cmd}")
    return elapsed * 1000, (usage.ru_utime + usage.ru_stime) * 1000, usage.ru_maxrss / MIB


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mib", type=int, default=8)
    parser.add_argument("--rounds", type=int, default=3)
    args = parser.parse_args()
    if args.rounds < 1 or args.mib < 1 or not INGOT.is_file():
        parser.error("build target/release/ingot first and choose positive sizes and rounds")
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp).resolve()
        exe = work / "scalar"
        subprocess.run([INGOT, "build", ROOT / "crates/driver/tests/data/ipack_scalar", "-o", exe],
                       check=True, env={**os.environ, "INGOT_STD": str(ROOT / "std")})
        src, dest, restored = (work / file for file in ["source", "packed", "restored"])
        print(f"Medians of {args.rounds} rounds after one warm-up per case, {args.mib} MiB each")
        print("case       stored %   operation    wall ms     MiB/s    CPU ms  peak MiB")
        for name, data in inputs(args.mib * MIB):
            src.write_bytes(data)
            reference = None
            stats = {"compress": [], "decompress": []}
            for i in range(args.rounds + 1):
                enc = measure([exe, "c", src], dest)
                dec = measure([exe, "d", dest], restored)
                packed = dest.read_bytes()
                if reference is None:
                    verify(packed, data)
                    reference = packed
                if packed != reference or restored.read_bytes() != data:
                    raise ValueError(f"incorrect round trip for {name}")
                if i:
                    stats["compress"].append(enc)
                    stats["decompress"].append(dec)
            for action, rows in stats.items():
                wall, cpu, rss = map(median, zip(*rows))
                print(f"{name:10} {100 * len(reference) / len(data):8.3f}   {action:10} "
                      f"{wall:9.2f} {args.mib * 1000 / wall:9.2f} {cpu:9.2f} {rss:9.2f}", flush=True)


if __name__ == "__main__":
    main()
