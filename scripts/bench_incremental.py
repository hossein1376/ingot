#!/usr/bin/env python3
"""Measure native build sessions against fresh whole-program builds across edits."""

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

from bench_baseline import ROOT, measure, sample_usage, snapshot_sources

APP = Path("benchmarks/dependencies")
SMALL = Path("examples/linefreq")
SOURCES = [
    Path("std"),
    APP,
    SMALL,
    Path("packages/linefreq"),
    Path("examples/jsonfmt"),
    Path("examples/jsonlcheck"),
    Path("packages/json"),
    Path("packages/jsonlcheck"),
]
EDITS = {
    "unchanged": None,
    "comment": None,
    "root": (
        APP,
        "return jsonfmt.main(env);",
        "let status = jsonfmt.main(env);\n    if status == 1 { return 7; }\n    return status;",
    ),
    "branch": (Path("examples/jsonfmt"), "return 1;", "return 7;"),
    "middle": (Path("packages/jsonlcheck"), "result.total + 1;", "result.total + 2;"),
    "shared": (Path("packages/json"), "c <= '9';", "c <= '8';"),
    "layout": (Path("examples/jsonfmt"), "[8192]u8", "[4096]u8"),
}

SMALL_EDITS = {
    "unchanged": None,
    "comment": None,
    "root": (SMALL, "report(env, 4,", "report(env, 7,"),
    "layout": (SMALL, "[65536]u8", "[32768]u8"),
}


def artifacts(directory):
    return {
        path.relative_to(directory): hashlib.sha256(path.read_bytes()).digest()
        for path in directory.rglob("*")
        if path.is_file()
    }


def timings(row):
    phases = row["timings_ns"]
    if (
        not all(type(n) is int and n >= 0 for n in phases.values())
        or phases["total"] <= 0
        or sum(phases.values()) != 2 * phases["total"]
    ):
        raise SystemExit(f"inconsistent phase totals: {phases}")
    detail = row.get("llvm_ns", {})
    if "llvm_ns" in row and (
        not all(type(n) is int and n >= 0 for n in detail.values())
        or sum(detail.values()) != phases["llvm"]
    ):
        raise SystemExit(f"inconsistent LLVM timings: {row}")
    # The remaining phases cover input validation, checking and specialization.
    backend = ("ir", "toolchain", "llvm", "link", "debug", "other")
    front = phases["total"] - sum(phases[k] for k in backend)
    return {
        "front": front,
        "front.ownership": phases["ownership"],
        **{k: phases[k] for k in backend},
        **{f"llvm.{k}": v for k, v in detail.items()},
    }


def compile_one(cmd, env, session=None):
    start = time.perf_counter_ns()
    if session is None:
        request = b"build\n" if "--incremental" in cmd else None
        proc = subprocess.run(
            cmd, env=env, input=request, capture_output=True, check=False
        )
        if proc.returncode or proc.stderr:
            raise SystemExit(f"build failed: {proc.stdout!r} {proc.stderr!r}")
        line = proc.stdout
    else:
        session.stdin.write(b"build\n")
        session.stdin.flush()
        line = session.stdout.readline()
    wall = time.perf_counter_ns() - start
    row = json.loads(line)
    if row.get("type") != "summary" or not row.get("ok"):
        raise SystemExit(f"unexpected build response: {row}")
    sample = {"wall_ms": wall / 1e6, "timings": timings(row)}
    if "--incremental" in cmd:
        sample.update(row["objects"])
        if session is None and (sample["reused"] or not sample["compiled"]):
            raise SystemExit(f"unexpected cold objects: {sample}")
    return sample


def verify(app, case, root, env, small):
    # Check the effects of edits in both branches outside the build timer.
    if small:
        checks = [
            ([], b"x\ny\nx", (0, b"2\tx\n1\ty\n", b"")),
            (["?"], b"", (7 if case == "root" else 4, b"", b"usage: linefreq [-]\n")),
        ]
    else:
        syntax = b"jsonfmt: syntax error at byte 0\n"
        status = 7 if case in ("root", "branch") else 1
        total = 4 if case == "middle" else 2
        checks = [
            ([], b"?", (status, b"", syntax)),
            ([], b"9", (1, b"", syntax) if case == "shared" else (0, b"9\n", b"")),
            (["pair"], b"", (0, f"pair\t{total}\t0\n".encode(), b"")),
        ]
    for args, data, expected in checks:
        proc = subprocess.run(
            [app, *args],
            cwd=root,
            env=env,
            input=data,
            capture_output=True,
            check=False,
        )
        actual = proc.returncode, proc.stdout, proc.stderr
        if actual != expected:
            raise SystemExit(f"wrong {case} result from {app}: {actual!r}")


def benchmark_case(t, cmd, env, label, project, case, rounds, base):
    edit = (SMALL_EDITS if project == SMALL else EDITS)[case]
    variants = ["whole", "cold", "incremental"]
    if base:
        variants.append("base")
    outputs = {k: t / label / k / "app" for k in variants}
    app = t / "source" / project
    file = (t / "source" / edit[0] if edit else app) / "main.ingot"
    original = file.read_text()
    if edit and original.count(edit[1]) != 1:
        raise SystemExit(f"update the {case} edit for the current sources")
    changed = original.replace(*edit[1:]) if edit else original
    if case == "comment":
        # Force a source miss without moving any debug location.
        changed += "\n// End of file.\n"
    phases = {key: {} for key in variants}
    counts = []
    reference = {}
    commands = {
        k: [*cmd, *([] if k == "whole" else ["--incremental"]), "-o", exe, app]
        for k, exe in outputs.items()
    }
    if base:
        commands["base"][0] = base
    with ExitStack() as stack:
        sessions = {
            key: stack.enter_context(
                subprocess.Popen(
                    commands[key],
                    env=env,
                    stdin=subprocess.PIPE,
                    stdout=subprocess.PIPE,
                )
            )
            for key in variants
            if key in ("incremental", "base")
        }

        def run(name, i):
            edited = bool(i % 2 and changed != original)
            if changed != original:
                file.write_text(changed if edited else original)
            exe = outputs[name]
            sample = compile_one(commands[name], env, sessions.get(name))
            verify(exe, case if edited else "unchanged", t, env, project == SMALL)
            files = artifacts(exe.parent)
            if files != reference.setdefault((name, edited), files):
                raise SystemExit(f"unstable artifacts for {label}/{name}")
            if i:
                for key, ns in sample["timings"].items():
                    phases[name].setdefault(key, []).append(ns)
                if name == "incremental":
                    counts.append([sample["compiled"], sample["reused"]])

            return sample["wall_ms"]

        wall = measure(label, variants, rounds, run)
        for session in sessions.values():
            session.stdin.close()
            if session.wait():
                raise SystemExit("build session failed")

    file.write_text(original)
    for edited in (False, True) if changed != original else (False,):
        for key in sessions:
            if reference["cold", edited] != reference[key, edited]:
                raise SystemExit(f"{key} and cold artifacts differ for {label}")
        if (
            reference["whole", edited][Path("app.ll")]
            != reference["incremental", edited][Path("app.ll")]
        ):
            raise SystemExit(f"different input IR for {label}")
    if changed != original:
        ir = Path("app.ll")
        changed_ir = reference["whole", True][ir] != reference["whole", False][ir]
        if changed_ir != bool(edit):
            raise SystemExit(f"unexpected IR change for {label}")
    if not edit and any(misses or not hits for misses, hits in counts):
        raise SystemExit(f"{label} did not reuse all objects")
    return {"wall_ms": wall, "phases_ns": phases, "compiled_reused": counts}


def runtime(t, env, mode, rounds):
    # Run the original application through both routes. Compare the whole output.
    programs = {k: t / mode / "unchanged" / k / "app" for k in ("whole", "incremental")}
    record = b'{"id":712,"ok":true,"data":[null,5,"word"]}'
    count = 32768
    doc, lines, dest = t / "in.json", t / "in.jsonl", t / "stdout"
    data = b"[" + b",".join([record] * count) + b"]\n"
    doc.write_bytes(data)
    lines.write_bytes((record + b"\n") * count)

    def run_case(label, args, expected):
        def run(name, _):
            ms, _, _ = sample_usage([programs[name], *args], env, doc, dest)
            if dest.read_bytes() != expected:
                raise SystemExit(f"wrong runtime output for {name}/{label}")
            return ms

        return measure(f"{mode}/{label}", list(programs), rounds, run)

    return {
        "bytes": {k: exe.stat().st_size for k, exe in programs.items()},
        "format_ms": run_case("format", [], data),
        "scan_ms": run_case(
            "scan", ["--jobs", "1", lines], f"{lines}\t{count}\t0\n".encode()
        ),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ingot", type=Path, default=ROOT / "target/release/ingot")
    parser.add_argument("--compare-ingot", type=Path, help="earlier session compiler")
    parser.add_argument(
        "--rounds", type=int, default=6, help="builds per case after the first"
    )
    parser.add_argument("--runtime-rounds", type=int, default=12)
    parser.add_argument("--output", type=Path)
    opts = parser.parse_args()
    if opts.rounds < 1 or opts.runtime_rounds < 1:
        parser.error("rounds must be positive")
    ingot = opts.ingot.resolve(strict=True)
    base = opts.compare_ingot.resolve(strict=True) if opts.compare_ingot else None
    report = {
        "host": platform.platform(),
        "compiler": hashlib.sha256(ingot.read_bytes()).hexdigest(),
        "builds": {},
        "execution": {},
    }
    if base:
        report["base"] = hashlib.sha256(base.read_bytes()).hexdigest()
    print("Medians in ms. Edit rounds alternate applying and reverting each change.")
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp).resolve()
        report["sources"] = snapshot_sources(t / "source", SOURCES)
        (t / "pair").write_bytes(b"1\n2\n")
        env = {
            **os.environ,
            "INGOT_STD": str(t / "source/std"),
            "INGOT_CACHE": str(t / "cache"),
        }
        for mode in ("fast", "optimized"):
            cmd = [ingot, "build", "--json", "--timings"]
            if mode == "fast":
                cmd.append("--fast")
            for project, cases in ((APP, EDITS), (SMALL, SMALL_EDITS)):
                for case in cases:
                    label = (
                        f"{mode}/{case}"
                        if project == APP
                        else f"{mode}/linefreq/{case}"
                    )
                    report["builds"][label] = benchmark_case(
                        t, cmd, env, label, project, case, opts.rounds, base
                    )
            report["execution"][mode] = runtime(t, env, mode, opts.runtime_rounds)
    if opts.output:
        opts.output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
