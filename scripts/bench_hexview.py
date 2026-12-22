#!/usr/bin/env python3
"""Compare three hexview modes on macOS with one optimized executable.

Requires Python 3.9+ and cargo build --locked --release --bin ingot.
Time launch through exit with cached regular files as stdin and stdout.
File setup, reference generation and exact checks are outside the timer.
Report peak RSS from an untimed warm-up, and stdout write attempts from
an independent, instrumented copy built only for counting.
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
MODES = ("direct", "buffered", "specialized")
PRINTABLE = bytes(b if 32 <= b <= 126 else 46 for b in range(256))
MIB = 1024 * 1024


def build(exe, std):
    subprocess.run(
        [INGOT, "build", "examples/hexview", "-o", exe],
        cwd=ROOT,
        env={**os.environ, "INGOT_STD": str(std)},
        check=True,
    )


def build_counter(directory):
    # Like the driver's scripted I/O tests, patch a temporary std copy.
    # Count attempts at write(2), including retries, on stdout only.
    std = directory / "std"
    shutil.copytree(ROOT / "std", std, ignore=shutil.ignore_patterns("target"))
    path = std / "sys/macos.ingot"
    src = path.read_text()
    write = "let n = write(fd, buf, len);"
    exit_fn = "pub(pkg) fn os_exit(status: i32) -> never {"
    if src.count(write) != 1 or src.count(exit_fn) != 1:
        raise SystemExit("update benchmark instrumentation for std.sys.macos")
    src = src.replace(write, "if fd == 1 { _ = writes.add(1, .relaxed); }\n" + write)
    src = src.replace(exit_fn, exit_fn + '\n@debug("writes={}\\n", writes.load(.relaxed));')
    path.write_text(
        "import std.sync.Atomic;\n" + src
        + "\nstatic writes: Atomic[i64] = Atomic[i64].init(0);\n"
    )
    exe = directory / "counter"
    build(exe, std)
    return exe


def generate(source, reference, size, width):
    data = random.Random(42).randbytes(size)
    source.write_bytes(data)
    with reference.open("wb") as out:
        for offset in range(0, size, width):
            row = data[offset:offset + width]
            prefix = f"{offset:08x}  {row.hex().ljust(width * 2)}  |".encode()
            out.write(prefix + row.translate(PRINTABLE) + b"|\n")


def run(exe, mode, width, source, reference):
    output = exe.parent / "output"
    log = exe.parent / "stderr"
    args = [str(exe), f"--{mode}", "-w", str(width)]
    with source.open("rb") as src, output.open("wb") as dst, log.open("wb") as err:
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
    if code or (exe.name != "counter" and stderr):
        raise SystemExit(f"{mode} exited {code}: {stderr!r}")
    with reference.open("rb") as expected, output.open("rb") as actual:
        while True:
            block = expected.read(MIB)
            if actual.read(MIB) != block:
                raise SystemExit(f"{mode} output differs from Python reference")
            if not block:
                break
    # Darwin reports the child's peak resident size in bytes.
    return elapsed, usage.ru_maxrss / 1024, stderr


def compare(exe, counter, size, width, rounds):
    source, reference = exe.parent / "input", exe.parent / "reference"
    generate(source, reference, size, width)
    writes = {}
    for mode in MODES:
        _, _, log = run(counter, mode, width, source, reference)
        count = re.fullmatch(rb"writes=([1-9][0-9]*)\n", log)
        if not count:
            raise SystemExit(f"invalid {mode} write count: {log!r}")
        writes[mode] = int(count[1])

    peak = {m: run(exe, m, width, source, reference)[1] for m in MODES}
    times = {m: [] for m in MODES}
    # Rotate through every position, then reverse for six distinct orders.
    for r in range(rounds):
        i = r % 3
        order = MODES[i:] + MODES[:i]
        if (r // 3) % 2:
            order = order[::-1]
        for mode in order:
            times[mode].append(run(exe, mode, width, source, reference)[0])

    print(f"{size} input bytes, {reference.stat().st_size} output bytes, all verified")
    for mode, values in times.items():
        mid = median(values)
        print(
            f"  {mode:11} median {mid * 1000:.2f} ms, {size / MIB / mid:.2f} MiB/s, "
            f"range {min(values) * 1000:.2f}–{max(values) * 1000:.2f} ms, "
            f"{writes[mode]} writes, peak RSS {peak[mode]:.0f} KiB"
        )
    for a, b in (("direct", "buffered"), ("buffered", "specialized")):
        ratio = median(x / y for x, y in zip(times[a], times[b]))
        print(f"  paired median {a}/{b} {ratio:.2f}x")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--kib", type=int, action="append",
        help="KiB before a 13-byte tail, repeatable (default 64 and 2048)",
    )
    parser.add_argument("--width", type=int, default=16, help="row width (default 16)")
    parser.add_argument("--rounds", type=int, default=6, help="timed rounds per size")
    args = parser.parse_args()
    sizes = args.kib or [64, 2048]
    if min(sizes) < 1 or args.rounds < 1 or not 1 <= args.width <= 256:
        parser.error("use a positive size and round count, width 1..256")
    if not INGOT.is_file():
        parser.error("build the compiler with cargo build --locked --release --bin ingot")
    print(f"{args.rounds} timed rounds, width {args.width}, input throughput", flush=True)
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp) / "hexview"
        build(exe, ROOT / "std")
        counter = build_counter(exe.parent)
        for kib in sizes:
            compare(exe, counter, kib * 1024 + 13, args.width, args.rounds)


if __name__ == "__main__":
    main()
