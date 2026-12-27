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
from pathlib import Path

from bench_baseline import ROOT, measure, sample_usage, snapshot_sources

APP = Path("benchmarks/dependencies")
SOURCES = [
    Path("std"),
    APP,
    Path("examples/jsonfmt"),
    Path("examples/jsonlcheck"),
    Path("packages/json"),
    Path("packages/jsonlcheck"),
]
EDITS = {
    "unchanged": None,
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

VARIANTS = ("whole", "cold", "incremental")


def artifacts(directory):
    return {
        path.relative_to(directory): hashlib.sha256(path.read_bytes()).digest()
        for path in directory.rglob("*")
        if path.is_file()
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
    phases = row["timings_ns"]
    if phases["total"] <= 0 or sum(phases.values()) != 2 * phases["total"]:
        raise SystemExit(f"inconsistent phase totals: {phases}")
    sample = {"wall_ms": wall / 1e6, "llvm_ms": phases["llvm"] / 1e6}
    if "--incremental" in cmd:
        sample.update(row["objects"])
        if session is None and (sample["reused"] or not sample["compiled"]):
            raise SystemExit(f"unexpected cold objects: {sample}")
    return sample


def verify(app, case, root, env):
    # Check the effects of edits in both branches outside the build timer.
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


def benchmark_case(t, cmd, env, mode, case, rounds):
    app = t / "source" / APP
    outputs = {k: t / mode / case / k / "app" for k in VARIANTS}
    edit = EDITS[case]
    file = (t / "source" / edit[0] if edit else app) / "main.ingot"
    original = file.read_text()
    if edit and original.count(edit[1]) != 1:
        raise SystemExit(f"update the {case} edit for the current sources")
    changed = original.replace(*edit[1:]) if edit else original
    phases = {key: [] for key in VARIANTS}
    counts = []
    reference = {}
    commands = {
        k: [*cmd, *([] if k == "whole" else ["--incremental"]), "-o", exe, app]
        for k, exe in outputs.items()
    }
    with subprocess.Popen(
        commands["incremental"], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE
    ) as session:

        def run(name, i):
            edited = bool(i % 2 and edit)
            if edit:
                file.write_text(changed if edited else original)
            exe = outputs[name]
            sample = compile_one(
                commands[name], env, session if name == "incremental" else None
            )
            verify(exe, case if edited else "unchanged", t, env)
            files = artifacts(exe.parent)
            if files != reference.setdefault((name, edited), files):
                raise SystemExit(f"unstable artifacts for {mode}/{case}/{name}")
            if i:
                phases[name].append(sample["llvm_ms"])
                if name == "incremental":
                    counts.append([sample["compiled"], sample["reused"]])

            return sample["wall_ms"]

        wall = measure(f"{mode}/{case}", list(VARIANTS), rounds, run)
        session.stdin.close()
        if session.wait():
            raise SystemExit("build session failed")

    file.write_text(original)
    for edited in (False, True) if edit else (False,):
        if reference["cold", edited] != reference["incremental", edited]:
            raise SystemExit(f"incremental and cold artifacts differ for {mode}/{case}")
        if (
            reference["whole", edited][Path("app.ll")]
            != reference["incremental", edited][Path("app.ll")]
        ):
            raise SystemExit(f"different input IR for {mode}/{case}")
    if edit:
        if (
            reference["whole", True][Path("app.ll")]
            == reference["whole", False][Path("app.ll")]
        ):
            raise SystemExit(f"{case} did not change the IR")
    elif any(misses or not hits for misses, hits in counts):
        raise SystemExit("identical rebuild did not reuse all objects")
    return {"wall_ms": wall, "llvm_ms": phases, "compiled_reused": counts}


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
    parser.add_argument(
        "--rounds", type=int, default=6, help="builds per case after the first"
    )
    parser.add_argument("--runtime-rounds", type=int, default=12)
    parser.add_argument("--output", type=Path)
    opts = parser.parse_args()
    if opts.rounds < 1 or opts.runtime_rounds < 1:
        parser.error("rounds must be positive")
    ingot = opts.ingot.resolve(strict=True)
    report = {
        "host": platform.platform(),
        "compiler": hashlib.sha256(ingot.read_bytes()).hexdigest(),
        "builds": {},
        "execution": {},
    }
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
            for case in EDITS:
                report["builds"][f"{mode}/{case}"] = benchmark_case(
                    t, cmd, env, mode, case, opts.rounds
                )
            report["execution"][mode] = runtime(t, env, mode, opts.runtime_rounds)
    if opts.output:
        opts.output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
