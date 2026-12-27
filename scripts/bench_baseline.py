#!/usr/bin/env python3
"""Time fresh application builds and verified single-threaded CLI runs.

Run from an Ingot checkout with the release compiler built. See benchmarks/README.md.
"""

import argparse
import hashlib
import json
import os
import platform
import shutil
import subprocess
import tempfile
import time
from collections import Counter
from pathlib import Path
from statistics import median

import bench_jsonparse
from bench_bytehist import blocks, generate
from bench_isort import fixtures as sort_fixtures
from bench_linefreq import fixtures

ROOT = Path(__file__).resolve().parents[1]
PROGRAMS = ("empty", "linefreq", "bytehist", "mandel")
DIMENSIONS = ("1001", "769", "256")
# P5 file for the full view. Scalar Ingot, C++, Rust and Go agree byte for byte.
IMAGE = "e3f16204b971230edae56979866fe51f82959570bd53fe6153e89cfaab06e658"


def toolchains(ingot, only, compare_ingot=None):
    tools = {"ingot": [ingot]}
    if compare_ingot:
        tools["base"] = [compare_ingot.resolve(strict=True)]
    versions = {
        name: hashlib.sha256(cmd[0].read_bytes()).hexdigest()
        for name, cmd in tools.items()
    }
    if only:
        return tools, versions
    mac = platform.system() == "Darwin"
    clang = os.environ.get(
        "CXX", "/opt/homebrew/opt/llvm@22/bin/clang++" if mac else "clang++-22"
    )
    rust = (
        Path(
            subprocess.check_output(["rustc", "--print", "sysroot"], text=True).strip()
        )
        / "bin/rustc"
    )
    versions["cpp"] = subprocess.check_output(
        [clang, "--version"], text=True
    ).splitlines()[0]
    versions["rust"] = subprocess.check_output([rust, "--version"], text=True).strip()
    versions["go"] = subprocess.check_output(["go", "version"], text=True).strip()
    tools["cpp"] = [
        clang,
        "-O2",
        "-std=c++17",
        "-ffp-contract=off",
        "-mcpu=apple-m4" if mac else "-march=x86-64",
    ]
    tools["rust"] = [
        rust,
        "--edition=2024",
        "-C",
        "opt-level=2",
        "-C",
        "target-cpu=" + ("apple-m4" if mac else "x86-64"),
    ]
    tools["go"] = ["go", "build", "-buildvcs=false"]
    return tools, versions


def commands(tools):
    return {
        k: [k if k in ("ingot", "base") else Path(v[0]).name, *v[1:]]
        for k, v in tools.items()
    }


def sample(cmd, env, **streams):
    start = time.perf_counter_ns()
    p = subprocess.run(cmd, env=env, stderr=subprocess.PIPE, check=False, **streams)
    ms = (time.perf_counter_ns() - start) / 1e6
    if p.returncode or p.stderr:
        raise SystemExit(f"{cmd} returned {p.returncode}: {p.stderr!r}")
    return ms


def sample_app(cmd, env, src, dest):
    ms, rss, _ = sample_usage(cmd, env, src, dest)
    return ms, rss


def sample_usage(cmd, env, src, dest):
    """Return wall ms, peak RSS in bytes and CPU ms across the child's threads."""
    # wait4 reports this child alone. RUSAGE_CHILDREN would keep the largest
    # high-water mark from earlier runs, including the compilers.
    args = [os.fspath(arg) for arg in cmd]
    with src.open("rb") as inp, dest.open("wb") as out, tempfile.TemporaryFile() as err:
        actions = [
            (os.POSIX_SPAWN_DUP2, stream.fileno(), fd)
            for fd, stream in enumerate((inp, out, err))
        ]
        start = time.perf_counter_ns()
        pid = os.posix_spawn(args[0], args, env, file_actions=actions)
        _, status, usage = os.wait4(pid, 0)
        ms = (time.perf_counter_ns() - start) / 1e6
        code = os.waitstatus_to_exitcode(status)
        err.seek(0)
        stderr = err.read(4096)
        if code or stderr:
            raise SystemExit(f"{cmd} returned {code}: {stderr!r}")
    # Darwin reports bytes and Linux reports KiB.
    rss = usage.ru_maxrss * (1 if platform.system() == "Darwin" else 1024)
    return ms, rss, (usage.ru_utime + usage.ru_stime) * 1000


def measure(label, names, rounds, run):
    # Discard one warm-up per command. Rotate positions within each round.
    for name in names:
        run(name, 0)
    times = {name: [] for name in names}
    for i in range(rounds):
        first = i % len(names)
        for name in names[first:] + names[:first]:
            times[name].append(run(name, i + 1))
    print(
        f"{label:27} " + " ".join(f"{k} {median(v):.2f}" for k, v in times.items()),
        flush=True,
    )
    return times


def build(t, program, tools, rounds, env, link_flags=None, *, example=None):
    source = t / "source/benchmarks" / program
    ingot_source = t / "source/examples" / (example or program)
    if program == "empty":
        ingot_source = source / "main.ingot"
    elif program == "jsonparse":
        ingot_source = source
    folders = t / program
    outputs = {}

    # A fresh source path forces Go to compile package main even with a
    # warm standard-library cache. All toolchains get fresh output paths.
    def run(mode, i):
        dest = folders / str(i) / mode
        dest.mkdir(parents=True)
        exe = dest / "app"
        compiler = tools["base"] if mode.startswith("base") else tools["ingot"]
        if mode.endswith("check"):
            cmd = [*compiler, "check", "--json", ingot_source]
        elif mode in ("ingot", "base", "fast", "base-fast"):
            cmd = [*compiler, "build", "--json"]
            if mode.endswith("fast"):
                cmd.append("--fast")
            cmd.extend([ingot_source, "-o", exe])
        else:
            suffix = {"cpp": "cpp", "rust": "rs", "go": "go"}[mode]
            src = Path(shutil.copy(source / ("main." + suffix), dest))
            cmd = [*tools[mode], "-o", exe, src]
            if link_flags:
                cmd.extend(link_flags.get(mode, []))
        ms = sample(cmd, env, stdout=subprocess.PIPE)
        if not mode.endswith("check"):
            if not exe.is_file():
                raise SystemExit(f"missing executable {exe}")
            outputs[mode] = exe
        return ms

    modes = ["check", "fast", *tools]
    if "base" in tools:
        modes.extend(["base-check", "base-fast"])
    times = measure("build/" + program, modes, rounds, run)
    return times, outputs


def cases(t, program, extended=False):
    src = t / "input"
    if program == "empty":
        yield "empty", b"", b""
    elif program == "linefreq":
        for name, lines in fixtures(extended):
            answer = b"".join(b"%d\t%s\n" % (v, k) for k, v in Counter(lines).items())
            yield "linefreq/" + name, b"\n".join(lines) + b"\n", answer
    elif program == "bytehist":
        for label, data in blocks(extended):
            yield "bytehist/" + label, None, generate(src, data, 64)
    elif program == "isort":
        for name, rows in sort_fixtures(131072):
            data = b"\n".join(rows) + b"\n"
            answer = b"\n".join(sorted(rows)) + b"\n"
            yield "isort/" + name, data, answer
    elif program == "jsonparse":
        for name, data in bench_jsonparse.fixtures():
            yield "jsonparse/" + name, data, bench_jsonparse.summary(data)
    else:
        yield "mandel/scalar", b"", None


def runtime(
    t, program, outputs, rounds, env, extended=False, *, peak_rss=None, inputs=None
):
    results = {}
    if program == "jsonparse":
        bench_jsonparse.reject_invalid(outputs, env)
    src = t / "input"
    dest = t / "out"
    for label, data, answer in cases(t, program, extended):
        if data is not None:
            src.write_bytes(data)
        if inputs is not None:
            # Record the actual input, including fixtures generated directly on disk.
            digest = hashlib.sha256()
            with src.open("rb") as f:
                for block in iter(lambda: f.read(1 << 20), b""):
                    digest.update(block)
            inputs[label] = {"bytes": src.stat().st_size, "sha256": digest.hexdigest()}

        def run(name, iteration, answer=answer, label=label):
            cmd = [outputs[name]]
            if program == "mandel":
                w, h, n = DIMENSIONS
                if name in ("ingot", "base", "previous"):
                    cmd.extend(
                        [
                            "--executor",
                            "scalar",
                            "--width",
                            w,
                            "--height",
                            h,
                            "--iterations",
                            n,
                        ]
                    )
                else:
                    cmd.extend(DIMENSIONS)
            elif program == "isort" and name in ("ingot", "base", "previous"):
                cmd.extend(["--mode", "intro"])
            ms, rss = sample_app(cmd, env, src, dest)
            actual = dest.read_bytes()
            ok = (
                hashlib.sha256(actual).hexdigest() == IMAGE
                if answer is None
                else actual == answer
            )
            if not ok:
                raise SystemExit(f"wrong output for {name} on {label}")
            if iteration and peak_rss is not None:
                peak_rss.setdefault(label, {}).setdefault(name, []).append(rss)
            return ms

        if program == "empty":
            for name in outputs:
                run(name, 0)
        else:
            results[label] = measure(
                label, [s for s in outputs if not s.endswith("fast")], rounds, run
            )
    return results


def snapshot(dest, std=ROOT / "std", programs=PROGRAMS):
    dirs = [Path("std")]
    for program in programs:
        dirs.append(Path("benchmarks") / program)
        if program == "jsonparse":
            dirs.append(Path("packages/json"))
        elif program != "empty":
            dirs.extend([Path("examples") / program, Path("packages") / program])
    return snapshot_sources(dest, dirs, std)


def snapshot_sources(dest, dirs, std=ROOT / "std"):
    # Use the same source bytes for every round, even in an active checkout.
    digest = hashlib.sha256()
    for folder in dirs:
        source = std if folder == Path("std") else ROOT / folder
        for path in sorted(source.rglob("*")):
            relative = folder / path.relative_to(source)
            if "target" in relative.parts:
                continue
            if path.name != "Cargo.lock" and path.suffix not in (
                ".toml",
                ".ingot",
                ".s",
                ".cpp",
                ".go",
                ".rs",
            ):
                continue
            data = path.read_bytes()
            (dest / relative).parent.mkdir(parents=True, exist_ok=True)
            (dest / relative).write_bytes(data)
            digest.update(relative.as_posix().encode())
            digest.update(hashlib.sha256(data).digest())
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ingot", type=Path, default=ROOT / "target/release/ingot")
    parser.add_argument("--ingot-only", action="store_true")
    focus = parser.add_mutually_exclusive_group()
    focus.add_argument(
        "--long-keys",
        dest="focus",
        action="store_const",
        const="linefreq",
        help="run only linefreq and include extra key shapes",
    )
    focus.add_argument(
        "--histograms",
        dest="focus",
        action="store_const",
        const="bytehist",
        help="run only bytehist and include extra input distributions",
    )
    focus.add_argument(
        "--sorting",
        dest="focus",
        action="store_const",
        const="isort",
        help="compare sequential line sorting (isort --mode intro)",
    )
    focus.add_argument(
        "--parsing",
        dest="focus",
        action="store_const",
        const="jsonparse",
        help="compare JSON DOM parsing (references require simdjson and cached serde_json)",
    )
    parser.add_argument(
        "--compare-ingot",
        type=Path,
        help="also run a baseline compiler on the same sources",
    )
    parser.add_argument(
        "--compare-apps",
        type=Path,
        help="also time previous optimized Ingot binaries named after the selected programs in DIR",
        metavar="DIR",
    )
    parser.add_argument("--build-rounds", type=int, default=6)
    parser.add_argument("--rounds", type=int, default=12)
    parser.add_argument("--output", type=Path, help="save timings and versions as JSON")
    opts = parser.parse_args()
    if min(opts.rounds, opts.build_rounds) < 1 or not opts.ingot.is_file():
        parser.error("use positive rounds and build the Ingot release compiler first")
    tools, versions = toolchains(
        opts.ingot.resolve(), opts.ingot_only, opts.compare_ingot
    )
    report = {
        "host": platform.platform(),
        "versions": versions,
        "commands": commands(tools),
        "build_ms": {},
        "runtime_ms": {},
        "inputs": {},
        "peak_rss_bytes": {},
        "executable_bytes": {},
    }
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp).resolve()
        programs = (opts.focus,) if opts.focus else PROGRAMS
        sources = programs if opts.focus in ("isort", "jsonparse") else PROGRAMS
        report["sources"] = snapshot(t / "source", programs=sources)
        link_flags = {}
        if opts.focus == "jsonparse" and not opts.ingot_only:
            link_flags["cpp"] = bench_jsonparse.simdjson(versions)
            rust, cargo, flags = bench_jsonparse.serde_json(t, tools["rust"], versions)
            link_flags["rust"] = rust
            report["commands"]["serde_json"] = cargo
            report["commands"]["serde_rustflags"] = flags
            for mode, args in link_flags.items():
                report["commands"][mode] += ["<source>"] + [
                    a.replace(str(t), "<tmp>") for a in args
                ]
        print(versions, flush=True)
        print(
            "Wall time in ms, median after one warm-up. Runtime uses optimized executables."
        )
        env = {
            **os.environ,
            "INGOT_STD": str(t / "source/std"),
            "GOCACHE": str(t / "gocache"),
            "GOWORK": "off",
            "GOFLAGS": "",
            "GOTOOLCHAIN": "local",
            "GOPROXY": "off",
        }
        bins = {}
        for program in programs:
            report["build_ms"][program], bins[program] = build(
                t, program, tools, opts.build_rounds, env, link_flags
            )
        if opts.compare_apps:
            previous = {}
            for program in programs:
                binary = opts.compare_apps / program
                if program != "empty" and binary.is_file():
                    bins[program]["previous"] = binary.resolve()
                    previous[program] = hashlib.sha256(binary.read_bytes()).hexdigest()
            if not previous:
                parser.error("no previous Ingot application binaries found in DIR")
            report["previous"] = previous
        for program in programs:
            report["executable_bytes"][program] = {
                name: path.stat().st_size for name, path in bins[program].items()
            }
            report["runtime_ms"].update(
                runtime(
                    t,
                    program,
                    bins[program],
                    opts.rounds,
                    {**env, "GOMAXPROCS": "1"},
                    extended=bool(opts.focus),
                    peak_rss=report["peak_rss_bytes"],
                    inputs=report["inputs"],
                )
            )
    if opts.output:
        opts.output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
