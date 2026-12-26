#!/usr/bin/env python3
"""Compare optimized itee with /usr/bin/tee on macOS, including process startup.

Run after cargo build --locked --release --bin ingot. Python 3.9+.
Time cached regular-file input, stdout, and creation of new output files.
Exclude preparation, validation and cleanup. No fsync. Measure peak RSS on
a warm-up and write calls in separate instrumented itee builds.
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
CLI = ROOT / "examples/itee"
TEE = Path("/usr/bin/tee")
MIB = 1024 * 1024
DEFAULT_KIB = 256


def counter_std(directory):
    # As in the driver I/O tests, patch an isolated copy at the syscall.
    # Count stdout and all named outputs, including any retries.
    std = directory / "std"
    shutil.copytree(ROOT / "std", std, ignore=shutil.ignore_patterns("target"))
    path = std / "sys/posix.ingot"
    source = path.read_text()
    write = "let n = write(fd, buf, len);"
    exit_fn = "pub(pkg) fn os_exit(status: i32) -> never {"
    if source.count(write) != 1 or source.count(exit_fn) != 1:
        raise SystemExit("update write instrumentation for std.sys.posix")
    source = source.replace(write, "if fd != 2 { _ = writes.add(1, .relaxed); }\n" + write)
    source = source.replace(exit_fn, exit_fn + '\n@debug("writes={}\\n", writes.load(.relaxed));')
    path.write_text(
        "import std.sync.Atomic;\n" + source
        + "\nstatic writes: Atomic[i64] = Atomic[i64].init(0);\n"
    )
    return std


def variant(directory, kib):
    # Vary one constant, leaving the executable's interface and logic intact.
    source = (CLI / "main.ingot").read_text()
    block = f"const block: i64 = {DEFAULT_KIB * 1024};"
    if source.count(block) != 1:
        raise SystemExit("check the CLI block size before comparing variants")
    if kib == DEFAULT_KIB:
        return CLI
    package = directory / f"cli{kib}"
    package.mkdir()
    dep = os.path.relpath(ROOT / "packages/itee", package)
    manifest = (CLI / "ingot.toml").read_text().replace("../../packages/itee", dep)
    (package / "ingot.toml").write_text(manifest)
    (package / "main.ingot").write_text(source.replace(block, f"const block: i64 = {kib * 1024};"))
    return package


def build(package, exe, std):
    subprocess.run(
        [INGOT, "build", package, "-o", exe],
        cwd=ROOT,
        env={**os.environ, "INGOT_STD": str(std)},
        check=True,
    )
    return exe


def run(exe, source, data, files, probe=False):
    # Every run starts with fresh stdout and absent file operands.
    stdout = source.parent / "stdout"
    stderr = source.parent / "stderr"
    args = [str(exe), *map(str, files)]
    with source.open("rb") as src, stdout.open("xb") as dst, stderr.open("wb") as err:
        actions = [
            (os.POSIX_SPAWN_DUP2, f.fileno(), fd)
            for fd, f in enumerate((src, dst, err))
        ]
        start = time.perf_counter()
        pid = os.posix_spawn(args[0], args, os.environ, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        elapsed = time.perf_counter() - start

    code = os.waitstatus_to_exitcode(status)
    log = stderr.read_bytes()
    if code or (log and not probe):
        raise SystemExit(f"{exe} exited {code}: {log!r}")
    for path in (stdout, *files):
        if not path.is_file() or path.read_bytes() != data:
            raise SystemExit(f"{exe} output {path} differs from input")
        path.unlink()
    # Darwin reports the child's peak resident size in bytes.
    return elapsed, usage.ru_maxrss / 1024, log


def compare(commands, probes, source, data, count, rounds):
    files = [source.parent / f"out{i}" for i in range(count)]
    writes = {"system tee": "n/a"}
    for name, probe in probes.items():
        _, _, log = run(probe, source, data, files, probe=True)
        calls = re.fullmatch(rb"writes=([1-9][0-9]*)\n", log)
        if not calls:
            raise SystemExit(f"unexpected {name} counter output: {log!r}")
        writes[name] = int(calls[1])

    peak = {n: run(cmd, source, data, files)[1] for n, cmd in commands.items()}
    names = list(commands)
    times = {name: [] for name in names}
    # In four rounds each occupies every position and follows every other once.
    for r in range(rounds):
        for i in (0, 1, 3, 2):
            name = names[(i + r) % 4]
            times[name].append(run(commands[name], source, data, files)[0])

    print(f"stdout + {count} files, all outputs verified")
    for name, samples in times.items():
        mid = median(samples)
        print(
            f"  {name:12} {mid * 1000:.2f} ms, {len(data) / MIB / mid:.1f} MiB/s, "
            f"range {min(samples) * 1000:.2f}–{max(samples) * 1000:.2f} ms, "
            f"{writes[name]} writes, peak RSS {peak[name]:.0f} KiB"
        )
    default = f"itee {DEFAULT_KIB} KiB"
    paired = zip(times["system tee"], times[default])
    print(f"  paired median system/{default} {median(a / b for a, b in paired):.2f}x")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=8, help="timed rounds per fan-out")
    parser.add_argument("--mib", type=int, default=4, help="MiB before the 13-byte tail")
    args = parser.parse_args()
    if args.rounds < 1 or args.mib < 1:
        parser.error("use positive rounds and MiB")
    if not INGOT.is_file() or not TEE.is_file():
        parser.error("requires the release compiler and /usr/bin/tee")
    with tempfile.TemporaryDirectory() as tmp:
        # The package loader resolves symlinks (including /var on Darwin)
        # before walking the variant manifests' relative dependency paths.
        directory = Path(tmp).resolve()
        std = counter_std(directory)
        commands = {"system tee": TEE}
        probes = {}
        for kib in (4, 64, 256):
            package = variant(directory, kib)
            name = f"itee {kib} KiB"
            commands[name] = build(package, directory / f"itee{kib}", ROOT / "std")
            probes[name] = build(package, directory / f"count{kib}", std)
        source = directory / "input"
        data = random.Random(42).randbytes(args.mib * MIB + 13)
        source.write_bytes(data)
        print(f"{len(data)} input bytes, {args.rounds} rounds, median wall time and input rate")
        for count in (0, 1, 4, 16):
            compare(commands, probes, source, data, count, args.rounds)


if __name__ == "__main__":
    main()
