#!/usr/bin/env python3
"""Measure compiler phases on the native baseline, example packages or dependency edits."""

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

from bench_baseline import PROGRAMS, ROOT, measure, snapshot, snapshot_sources

TIMED = {"timed", "before_timed"}


def profile(label, compilers, rounds, invoke):
    phases = {name: {} for name in compilers if name in TIMED}
    counts = {}
    first_wall = {}

    def run(name, i):
        wall, summary = invoke(name, i)
        if not i:
            first_wall[name] = wall / 1e6
        timed = name in TIMED
        if not summary.get("ok") or ("timings_ns" in summary) != timed:
            raise SystemExit(f"unexpected {label} summary: {summary}")
        if timed:
            bodies = summary.get("std_bodies")
            if not i:
                counts[name] = bodies
            elif counts[name] != bodies:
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
                    phases[name].setdefault(key, []).append(ns)
        return wall / 1e6

    wall = measure(label, list(compilers), rounds, run)
    result = {
        "first_wall_ms": first_wall,
        "wall_ms": wall,
        "timings_ns": phases["timed"],
    }
    if "before_timed" in phases:
        result["before_timings_ns"] = phases["before_timed"]
    for name, samples in phases.items():
        totals = {k: median(v) / 1e6 for k, v in samples.items()}
        biggest = sorted(
            (k for k in totals if k != "total" and totals[k]),
            key=totals.get,
            reverse=True,
        )
        prefix = f"{name} " if len(phases) > 1 else ""
        print("    " + prefix + " ".join(f"{k} {totals[k]:.2f}" for k in biggest[:5]))
    bodies = counts["timed"]
    if bodies is not None:
        result["std_bodies"] = bodies
        print("    std bodies " + " ".join(f"{k} {v}" for k, v in bodies.items()))
    return result


def cli(root, program, mode, compilers, rounds, env):
    source = root / "source"
    if program == "empty":
        path = source / "benchmarks/empty/main.ingot"
    elif program == "dependencies":
        path = source / "benchmarks/dependencies"
    elif program == "std":
        path = source / "std"
    else:
        path = source / "examples" / program
    dest = root / program / mode

    def invoke(name, i):
        cmd = [compilers[name], "check" if mode == "check" else "build", "--json"]
        if name in TIMED:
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
    if mode != "check" and program == "dependencies":
        verify_dependencies(dest, compilers, rounds, env)
    elif mode != "check":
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


def editor(label, package, file, edit, compilers, rounds, env):
    text = file.read_text()
    changed = text
    if edit:
        old, new = edit
        if text.count(old) != 1 or old == new:
            raise SystemExit(f"update the {label} edit for the current source")
        changed = text.replace(old, new)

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
            # The overlay acknowledgement and initial check are outside the samples.
            server = servers[name]
            request(server, "overlay", file=str(file), text=changed if i % 2 else text)
            options = {"timings": True} if name in TIMED else {}
            return request(server, "check", path=str(package), **options)

        result = profile(label, compilers, rounds, invoke)
        for server in servers.values():
            request(server, "shutdown")
            if server.wait():
                raise SystemExit("serve exited unsuccessfully")
        return result


def verify_dependencies(dest, compilers, rounds, env):
    # Exercise both routes through the shared library outside the timer.
    data = dest / "input.jsonl"
    data.write_bytes(b"1\n2\n")
    for i in range(rounds + 1):
        for name in compilers:
            app = dest / str(i) / name / "app"
            for args, expected in [
                ([], b'[1,{"k":true}]\n'),
                ([data], f"{data}\t2\t0\n".encode()),
            ]:
                p = subprocess.run(
                    [app, *args],
                    check=False,
                    input=b'[1, {"k":true}]\n',
                    env=env,
                    capture_output=True,
                )
                if p.returncode or p.stdout != expected or p.stderr:
                    raise SystemExit(
                        f"wrong output from {app}: {p.stdout!r} {p.stderr!r}"
                    )


def dependency_edits(source, compilers, rounds, env):
    app = source / "benchmarks/dependencies"
    transitive = source / "examples/jsonlcheck"
    cases = [
        ("unchanged", app, app, None),
        ("root", app, app, ("env.args.len > 1", "env.args.len >= 2")),
        ("branch", app, source / "examples/jsonfmt", ("[8192]u8", "[4096]u8")),
        (
            "middle",
            app,
            source / "packages/jsonlcheck",
            ("result.total + 1;", "1 + result.total;"),
        ),
        ("shared", app, source / "packages/json", ("c <= '9';", "c < ':';")),
        (
            "declaration",
            app,
            app,
            ("pub fn main", "pub fn limit() -> i64 { return 1; }\n\npub fn main"),
        ),
        (
            "transitive",
            transitive,
            transitive,
            ("var jobs: i64 = 4;", "var jobs: i64 = 3;"),
        ),
    ]
    samples = {}
    for name, package, owner, edit in cases:
        label = f"dependencies/{name}"
        samples[label] = editor(
            label, package, owner / "main.ingot", edit, compilers, rounds, env
        )
    return samples


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ingot", type=Path, default=ROOT / "target/release/ingot")
    parser.add_argument(
        "--std",
        type=Path,
        default=ROOT / "std",
        help="snapshot this standard library instead of the checkout's std",
    )
    parser.add_argument(
        "--compare-ingot",
        type=Path,
        help="also time an earlier compiler (profiled with --check-examples or --dependencies)",
    )
    focus = parser.add_mutually_exclusive_group()
    focus.add_argument(
        "--check-examples",
        action="store_true",
        help="profile checks only, covering every example, std, empty and an editor edit",
    )
    focus.add_argument(
        "--dependencies",
        action="store_true",
        help="profile fresh builds and editor checks through shared and transitive dependencies",
    )
    parser.add_argument("--rounds", type=int, default=6)
    parser.add_argument("--build-rounds", type=int, help="override rounds for builds")
    parser.add_argument("--output", type=Path, help="write the raw samples as JSON")
    opts = parser.parse_args()
    if opts.rounds < 1 or (opts.build_rounds is not None and opts.build_rounds < 1):
        parser.error("rounds must be positive")
    if not (opts.std / "ingot.toml").is_file():
        parser.error("--std must name a standard library containing ingot.toml")
    current = opts.ingot.resolve(strict=True)
    timed_only = opts.check_examples or opts.dependencies
    compilers = {"timed" if timed_only else "plain": current}
    if opts.compare_ingot:
        key = "before_timed" if timed_only else "before"
        compilers[key] = opts.compare_ingot.resolve(strict=True)
    report = {
        "host": platform.platform(),
        "compilers": {
            k: hashlib.sha256(v.read_bytes()).hexdigest() for k, v in compilers.items()
        },
        "samples": {},
    }
    if not timed_only:
        compilers["timed"] = compilers["plain"]
    print("Median ms after one warm-up. Wall time followed by the five largest phases.")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        source = root / "source"
        if opts.dependencies:
            dirs = [
                "std",
                "benchmarks/dependencies",
                "examples/jsonfmt",
                "examples/jsonlcheck",
                "packages/json",
                "packages/jsonlcheck",
                "examples/linefreq",
                "packages/linefreq",
            ]
            report["sources"] = snapshot_sources(source, map(Path, dirs), opts.std)
            programs = ("dependencies",)
            modes = ("check", "fast", "optimized")
        elif opts.check_examples:
            dirs = [
                Path(p) for p in ("std", "benchmarks/empty", "examples", "packages")
            ]
            report["sources"] = snapshot_sources(source, dirs, opts.std)
            manifests = (source / "examples").glob("*/ingot.toml")
            examples = sorted(p.parent.name for p in manifests)
            programs = ("empty", *examples, "std")
            modes = ("check",)
        else:
            report["sources"] = snapshot(source, opts.std)
            programs = PROGRAMS
            modes = ("check", "fast", "optimized")
        env = {**os.environ, "INGOT_STD": str(source / "std")}
        if opts.dependencies:
            env["INGOT_CACHE"] = str(root / "cache")
        build_rounds = opts.build_rounds or opts.rounds
        for program in programs:
            for mode in modes:
                rounds = opts.rounds if mode == "check" else build_rounds
                report["samples"][f"{program}/{mode}"] = cli(
                    root, program, mode, compilers, rounds, env
                )
        if opts.dependencies:
            report["samples"].update(
                dependency_edits(source, compilers, opts.rounds, env)
            )
        package = source / "examples/linefreq"
        report["samples"]["linefreq/serve-edit"] = editor(
            "linefreq/serve-edit",
            package,
            package / "main.ingot",
            ("return report(env, 5,", "return report(env, 6,"),
            compilers,
            opts.rounds,
            env,
        )
    if opts.output:
        opts.output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
