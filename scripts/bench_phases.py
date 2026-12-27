#!/usr/bin/env python3
"""Compare plain and timed compiler invocations on the native baseline programs."""

import argparse
import hashlib
import json
import os
import platform
import subprocess
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path
from statistics import median

from bench_baseline import PROGRAMS, ROOT, measure, snapshot


def profile(label, compilers, rounds, invoke):
    phases = {}
    counts = None

    def run(name, i):
        nonlocal counts
        wall, summary = invoke(name, i)
        timed = name == "timed"
        if not summary.get("ok") or ("timings_ns" in summary) != timed:
            raise SystemExit(f"unexpected {label} summary: {summary}")
        if timed:
            bodies = summary.get("std_bodies")
            if not i:
                counts = bodies
            elif counts != bodies:
                raise SystemExit(
                    f"standard-library work changed across runs of {label}"
                )
            row = summary["timings_ns"]
            if not all(type(n) is int and n >= 0 for n in row.values()) or (
                row["total"] <= 0
                or sum(v for k, v in row.items() if k != "total") != row["total"]
            ):
                raise SystemExit(f"inconsistent phase totals: {row}")
            if i:
                for key, ns in row.items():
                    phases.setdefault(key, []).append(ns)
        return wall / 1e6

    wall = measure(label, list(compilers), rounds, run)
    totals = {k: median(v) / 1e6 for k, v in phases.items()}
    biggest = sorted(
        (k for k in totals if k != "total" and totals[k]),
        key=totals.get,
        reverse=True,
    )
    print(" " * 4 + " ".join(f"{k} {totals[k]:.2f}" for k in biggest[:5]))
    result = {"wall_ms": wall, "timings_ns": phases}
    if counts is not None:
        result["std_bodies"] = counts
        print("    std bodies " + " ".join(f"{k} {v}" for k, v in counts.items()))
    return result


def cli(root, program, mode, compilers, rounds, env):
    source = root / "source"
    path = (
        source / "benchmarks/empty/main.ingot"
        if program == "empty"
        else source / "examples" / program
    )
    dest = root / program / mode

    def invoke(name, i):
        cmd = [compilers[name], "check" if mode == "check" else "build", "--json"]
        if name == "timed":
            cmd.append("--timings")
        if mode == "fast":
            cmd.append("--fast")
        out = dest / str(i) / name
        if mode != "check":
            out.mkdir(parents=True)
            cmd.extend(["-o", out / "app"])
        start = time.perf_counter_ns()
        p = subprocess.run([*cmd, path], env=env, capture_output=True, check=False)
        wall = time.perf_counter_ns() - start
        if p.returncode or p.stderr:
            raise SystemExit(f"{cmd} failed: {p.stdout!r} {p.stderr!r}")
        return wall, json.loads(p.stdout)

    result = profile(f"{program}/{mode}", compilers, rounds, invoke)
    if mode != "check":
        # Compare identical output names, including debug bundles on macOS.
        def artifacts(folder):
            return {
                p.relative_to(folder): hashlib.sha256(p.read_bytes()).digest()
                for p in folder.rglob("*")
                if p.is_file()
            }

        for i in range(rounds + 1):
            folder = dest / str(i)
            plain = artifacts(folder / "plain")
            if Path("app") not in plain or plain != artifacts(folder / "timed"):
                raise SystemExit(f"timing changed output in {folder}")
    return result


def editor(root, compilers, rounds, env):
    package = root / "source/examples/linefreq"
    file = package / "main.ingot"
    text = file.read_text()
    changed = text.replace("return report(env, 5,", "return report(env, 6,", 1)
    if changed == text:
        raise SystemExit("update the linefreq body edit for the current source")

    def request(server, command, **args):
        data = json.dumps({"id": 1, "command": command, "args": args}) + "\n"
        start = time.perf_counter_ns()
        server.stdin.write(data.encode())
        server.stdin.flush()
        line = server.stdout.readline()
        wall = time.perf_counter_ns() - start
        row = json.loads(line)
        if row.get("command") != command or row.get("exit") != 0:
            raise SystemExit(f"unexpected serve response: {row}")
        return wall, row

    with ExitStack() as stack:
        servers = {
            name: stack.enter_context(
                subprocess.Popen(
                    [exe, "serve"],
                    env=env,
                    stdin=subprocess.PIPE,
                    stdout=subprocess.PIPE,
                )
            )
            for name, exe in compilers.items()
        }

        def invoke(name, i):
            # Apply one actual edit before every measured request. The overlay
            # acknowledgement and initial check are outside the samples.
            server = servers[name]
            request(server, "overlay", file=str(file), text=changed if i % 2 else text)
            options = {"timings": True} if name == "timed" else {}
            return request(server, "check", path=str(package), **options)

        result = profile("linefreq/serve-edit", compilers, rounds, invoke)
        for server in servers.values():
            request(server, "shutdown")
            if server.wait():
                raise SystemExit("serve exited unsuccessfully")
        return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ingot", type=Path, default=ROOT / "target/release/ingot")
    parser.add_argument(
        "--compare-ingot",
        type=Path,
        help="also time an earlier compiler without --timings",
    )
    parser.add_argument("--rounds", type=int, default=6)
    parser.add_argument("--output", type=Path, help="write the raw samples as JSON")
    opts = parser.parse_args()
    if opts.rounds < 1:
        parser.error("rounds must be positive")
    compilers = {"plain": opts.ingot.resolve(strict=True)}
    if opts.compare_ingot:
        compilers["before"] = opts.compare_ingot.resolve(strict=True)
    report = {
        "host": platform.platform(),
        "compilers": {
            k: hashlib.sha256(v.read_bytes()).hexdigest() for k, v in compilers.items()
        },
        "samples": {},
    }
    compilers["timed"] = compilers["plain"]
    print("Median ms after one warm-up. Wall time followed by the five largest phases.")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        report["sources"] = snapshot(root / "source")
        env = {**os.environ, "INGOT_STD": str(root / "source/std")}
        for program in PROGRAMS:
            for mode in ("check", "fast", "optimized"):
                report["samples"][f"{program}/{mode}"] = cli(
                    root, program, mode, compilers, opts.rounds, env
                )
        report["samples"]["linefreq/serve-edit"] = editor(
            root, compilers, opts.rounds, env
        )
    if opts.output:
        opts.output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
