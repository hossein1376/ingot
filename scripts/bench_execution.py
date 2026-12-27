#!/usr/bin/env python3
"""Compare scalar, four-lane SIMD and parallel Mandelbrot executors.

Requires the release Ingot compiler and, unless --ingot-only, Clang 22,
stable Rust and Go 1.27.5 with hardware support for 128-bit simd.
Use --rounds 1 for a verified smoke run.
"""

import argparse
import hashlib
import json
import os
import platform
import tempfile
from pathlib import Path
from statistics import median

from bench_baseline import (
    IMAGE,
    ROOT,
    build,
    commands,
    sample_usage,
    snapshot_sources,
    toolchains,
)

# Hash the complete binary PGM, including header. At limit 256 each pixel
# encodes its exact iteration count as 256 - count, with no quantization.
CASES = {
    "full": (1001, 769, IMAGE),
    "interior": (
        513,
        385,
        "caba037acfd5a373113748f9ef3edeb6b54d55667fd490485b3bd6158a315424",
    ),
    "exterior": (
        1001,
        769,
        "6ad25fa6254034c28f4917bedc23171a220e8a9000dd958838ec59cf03564f81",
    ),
}
LIMIT = 256
MODES = {
    "scalar": ("scalar", 1),
    "simd": ("simd", 1),
    **{f"par-{n}": ("par", n) for n in (1, 2, 4, 8)},
}
PROGRAM = "mandel_exec"
SOURCES = [
    Path("std"),
    Path("benchmarks") / PROGRAM,
    Path("examples/mandel"),
    Path("packages/mandel"),
]


def command(exe, lang, view, mode):
    w, h, _ = CASES[view]
    executor, workers = MODES[mode]
    if lang in ("ingot", "base"):
        args = [
            "--width",
            str(w),
            "--height",
            str(h),
            "--iterations",
            str(LIMIT),
            "--view",
            view,
            "--executor",
            executor,
        ]
        if executor == "par":
            args.extend(["--workers", str(workers)])
    else:
        args = [str(w), str(h), str(LIMIT), view, executor, str(workers)]
    return [exe, *args]


def order(languages, turn):
    # Keep languages adjacent for each mode. Rotate *both* the first mode
    # and the language that leads a given mode, independently each round.
    modes = list(MODES)
    for offset in range(len(modes)):
        i = (turn + offset) % len(modes)
        first = (turn + i) % len(languages)
        for lang in languages[first:] + languages[:first]:
            yield modes[i], lang


def compare(t, view, outputs, rounds, env, report):
    languages = list(outputs)
    src, dest = t / "empty", t / "out.pgm"
    src.write_bytes(b"")
    expected = CASES[view][2]
    for turn in range(-1, rounds):  # verify and discard one warm-up per command
        for mode, lang in order(languages, turn):
            label = f"{view}/{mode}"
            cmd = command(outputs[lang], lang, view, mode)
            _, workers = MODES[mode]
            wall, rss, cpu = sample_usage(
                cmd, {**env, "GOMAXPROCS": str(workers)}, src, dest
            )
            actual = hashlib.sha256(dest.read_bytes()).hexdigest()
            if actual != expected:
                raise SystemExit(f"{label} {lang}: expected {expected}, got {actual}")
            if turn >= 0:
                for metric, value in [
                    ("runtime_ms", wall),
                    ("peak_rss_bytes", rss),
                    ("cpu_ms", cpu),
                ]:
                    report[metric].setdefault(label, {}).setdefault(lang, []).append(
                        value
                    )
    for mode in MODES:
        label = f"{view}/{mode}"
        times = report["runtime_ms"][label]
        print(
            f"{label:27}",
            *(f"{k} {median(times[k]):.2f}" for k in languages),
            flush=True,
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ingot", type=Path, default=ROOT / "target/release/ingot")
    parser.add_argument("--ingot-only", action="store_true")
    parser.add_argument(
        "--compare-ingot",
        type=Path,
        help="also run a baseline compiler on the same sources",
    )
    parser.add_argument("--rounds", type=int, default=12)
    parser.add_argument("--build-rounds", type=int, help="default: min(6, rounds)")
    parser.add_argument("--output", type=Path, help="save raw samples as JSON")
    opts = parser.parse_args()
    if opts.build_rounds is None:
        opts.build_rounds = min(6, opts.rounds)
    if min(opts.rounds, opts.build_rounds) < 1 or not opts.ingot.is_file():
        parser.error("use positive rounds and build the Ingot release compiler first")
    tools, versions = toolchains(
        opts.ingot.resolve(), opts.ingot_only, opts.compare_ingot
    )
    settings = {}
    if not opts.ingot_only:
        tools["cpp"].append("-pthread")
        settings = {"GOEXPERIMENT": "simd", "GODEBUG": "simd=128"}
        if platform.system() == "Darwin":
            settings["GOARM64"] = "v8.0"
        else:
            settings["GOAMD64"] = "v1"
    report = {
        "host": platform.platform(),
        "versions": versions,
        "commands": commands(tools),
        "go_env": settings,
        "cases": {
            name: {"width": w, "height": h, "iterations": LIMIT, "sha256": digest}
            for name, (w, h, digest) in CASES.items()
        },
        "modes": {
            name: {
                "executor": mode,
                "workers": n,
                "lanes": 1 if mode == "scalar" else 4,
            }
            for name, (mode, n) in MODES.items()
        },
        "runtime_ms": {},
        "peak_rss_bytes": {},
        "cpu_ms": {},
    }
    print(versions, settings, flush=True)
    print(
        "Median wall ms after one warm-up. Workers and GOMAXPROCS include the caller."
    )
    with tempfile.TemporaryDirectory() as tmp:
        t = Path(tmp).resolve()
        report["sources"] = snapshot_sources(t / "source", SOURCES)
        env = {
            **os.environ,
            **settings,
            "INGOT_STD": str(t / "source/std"),
            "GOCACHE": str(t / "gocache"),
            "GOWORK": "off",
            "GOFLAGS": "",
            "GOTOOLCHAIN": "local",
            "GOPROXY": "off",
        }
        times, binaries = build(
            t, PROGRAM, tools, opts.build_rounds, env, example="mandel"
        )
        report["build_ms"] = {PROGRAM: times}
        report["executable_bytes"] = {
            PROGRAM: {lang: exe.stat().st_size for lang, exe in binaries.items()}
        }
        optimized = {lang: binaries[lang] for lang in tools}
        for view in CASES:
            compare(t, view, optimized, opts.rounds, env, report)
    if opts.output:
        opts.output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
