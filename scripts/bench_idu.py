#!/usr/bin/env python3
"""Measure an optimized idu process on cached flat, balanced and skewed trees."""

import argparse
import os
from pathlib import Path
import stat
from statistics import median
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def generate(root, files):
    root.mkdir()
    for i in range(files):
        directory = root
        if root.name == "balanced":
            directory = root / f"group{i % 16}" / f"leaf{i // 16 % 8}"
        elif root.name == "skewed":
            if i < files * 7 // 8:
                directory = root / "heavy" / "nested" / f"branch{i % 8}" / f"leaf{i // 8 % 14}"
            else:
                directory = root / f"light{i % 16}"
        directory.mkdir(parents=True, exist_ok=True)
        with (directory / f"file{i}").open("wb") as stream:
            stream.truncate((i * 37) % 513)
    # These must never turn into additional walks or blocking opens.
    (root / "cycle").symlink_to(".")
    (root / "dangling").symlink_to("missing")
    os.mkfifo(root / "fifo")
    (root / ".hidden").write_bytes(b"data")
    os.link(root / ".hidden", root / "alias")


def reference(root):
    size = files = dirs = skipped = 0
    todo = [root]
    while todo:
        dirs += 1
        with os.scandir(todo.pop()) as entries:
            for entry in entries:
                info = entry.stat(follow_symlinks=False)
                if stat.S_ISREG(info.st_mode):
                    size += info.st_size
                    files += 1
                elif stat.S_ISDIR(info.st_mode):
                    todo.append(entry.path)
                else:
                    skipped += 1
    return f"{size}\t{files}\t{dirs}\t{skipped}\t".encode() + os.fsencode(root) + b"\n"


def measure(exe, path, expected, jobs):
    args = [str(exe), "--jobs", str(jobs), "--counts", str(path)]
    env = dict(os.environ, INGOT_SCHED_WORKERS="1", INGOT_TASK_WORKERS="1")
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        actions = [(os.POSIX_SPAWN_DUP2, stream.fileno(), fd)
                   for fd, stream in ((1, out), (2, err))]
        start = time.perf_counter_ns()
        pid = os.posix_spawn(args[0], args, env, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        elapsed = (time.perf_counter_ns() - start) / 1e6
        out.seek(0)
        err.seek(0)
        stdout, stderr = out.read(), err.read()
    if status or stderr or stdout != expected:
        raise SystemExit(f"{args} status {status}, got {stdout!r}, expected {expected!r}, {stderr!r}")
    rss = usage.ru_maxrss / (1024 ** 2 if sys.platform == "darwin" else 1024)
    return elapsed, 1000 * (usage.ru_utime + usage.ru_stime), rss


def compare(exe, path, jobs, rounds):
    expected = reference(path)
    samples = {n: [] for n in jobs}
    for i in range(rounds + 1):
        for n in jobs if i % 2 == 0 else reversed(jobs):
            result = measure(exe, path, expected, n)
            if i:
                samples[n].append(result)
    print(f"{path.name:<10} jobs   wall ms   speedup    CPU ms   peak MiB")
    base = median(t[0] for t in samples[1])
    for n in jobs:
        wall, cpu, rss = map(median, zip(*samples[n]))
        print(f"{n:15} {wall:9.2f} {base / wall:8.2f}x {cpu:9.2f} {rss:10.2f}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--files", type=int, default=8192, help="generated files per tree")
    parser.add_argument("--rounds", type=int, default=5, help="timed rounds after warm-up")
    parser.add_argument("--jobs", nargs="+", type=int, default=[1, 2, 4, 8])
    args = parser.parse_args()
    if args.files < 1 or args.rounds < 1 or not all(1 <= n <= 16 for n in args.jobs):
        parser.error("use positive file and round counts and 1..16 jobs")
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp).resolve()
        exe = base / "idu"
        subprocess.run([ROOT / "target/release/ingot", "build", "examples/idu", "-o", exe],
                       cwd=ROOT, env=dict(os.environ, INGOT_STD=str(ROOT / "std")), check=True)
        print(f"{args.files} generated files per tree plus two hard links, median of {args.rounds}")
        for label in ("flat", "balanced", "skewed"):
            path = base / label
            generate(path, args.files)
            compare(exe, path, sorted(set([1, *args.jobs])), args.rounds)


if __name__ == "__main__":
    main()
