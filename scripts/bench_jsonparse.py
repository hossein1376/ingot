"""DOM fixtures, independent answer and offline reference builds for --parsing."""

import json
import os
import random
import shlex
import subprocess
from pathlib import Path


def fixtures(n=32768):
    # Include raw UTF-8, nested arrays and objects and signed integer tokens.
    events = [
        {
            "id": i,
            "tag": f"雪-{i % 127}",
            "ok": i % 3 != 0,
            "data": [None, {"x": 17 * i, "y": -i}, [i % 17, i % 5]],
        }
        for i in range(n)
    ]
    yield "events", json.dumps(events, ensure_ascii=False).encode()
    # Go's encoding/json decodes into float64. Keep all integers exact.
    rng = random.Random(42)
    numbers = [rng.randrange(-(1 << 52), 1 << 52) for _ in range(8 * n)]
    yield "integers", json.dumps(numbers, separators=(",", ":")).encode()
    # ASCII wire form with quotes, control characters, and surrogate pairs.
    strings = [f'row {i}: "雪"\n\t\\\0😃' * 3 for i in range(n)]
    yield "strings", json.dumps(strings, ensure_ascii=True).encode()


def summary(data):
    """Count values and decoded UTF-8 bytes (including keys), and hash the tree."""
    nodes = size = 0
    mask = (1 << 64) - 1

    def mix(h, n):
        return ((h ^ n) * 1099511628211) & mask

    def text(s):
        nonlocal size
        encoded = s.encode()
        size += len(encoded)
        h = 5
        for b in encoded:
            h = mix(h, b)
        return h

    def visit(v):
        nonlocal nodes
        nodes += 1
        if v is None:
            return 1
        if isinstance(v, bool):
            return 3 if v else 2
        if isinstance(v, int) and abs(v) < 1 << 53:
            return mix(4, v)
        if isinstance(v, str):
            return text(v)
        if isinstance(v, list):
            h = 6
            for item in v:
                h = mix(h, visit(item))
            return h
        if isinstance(v, dict):
            # Member order varies across maps, unlike array order.
            return (7 + sum(mix(text(k), visit(val)) for k, val in v.items())) & mask
        raise ValueError(f"unsupported JSON fixture value: {v!r}")

    digest = visit(json.loads(data))
    return f"{nodes}\t{size}\t{digest}\n".encode()


def reject_invalid(outputs, env):
    # Outside the timed path. A successful parser must reach the end of input.
    for exe in outputs.values():
        for data in (b'{"x":[1,]}', b'{"x":1} []'):
            p = subprocess.run(
                [exe], check=False, env=env, input=data, capture_output=True
            )
            if p.returncode != 1 or p.stdout:
                raise SystemExit(f"{exe} did not reject {data!r} with status 1")


def simdjson(versions):
    def pkg(*args):
        return subprocess.check_output(
            ["pkg-config", *args, "simdjson"], text=True
        ).strip()

    try:
        versions["simdjson"] = pkg("--modversion")
        libdir = Path(pkg("--variable=libdir"))
        flags = shlex.split(pkg("--cflags"))
        for name in ("libsimdjson_static.a", "libsimdjson.a"):
            archive = libdir / name
            if archive.is_file():
                versions["simdjson_link"] = "static"
                return flags + [str(archive)]
        versions["simdjson_link"] = "dynamic"
        return flags + shlex.split(pkg("--libs"))
    except (FileNotFoundError, subprocess.CalledProcessError):
        raise SystemExit("--parsing needs pkg-config and simdjson (or --ingot-only)")


def serde_json(t, rust, versions):
    # Prebuild locked dependencies for the same CPU/opt-level as timed rustc.
    # Cargo's artifact paths differ across releases, so ask Cargo for them.
    flags = rust[2:]  # skip rustc and --edition; Cargo sets editions per crate
    cmd = [
        "cargo",
        "build",
        "--release",
        "--offline",
        "--locked",
        "--quiet",
        "--message-format=json-render-diagnostics",
    ]
    env = {
        **os.environ,
        "RUSTC": str(rust[0]),
        "CARGO_ENCODED_RUSTFLAGS": "\x1f".join(flags),
        "CARGO_TARGET_DIR": str(t / "cargo"),
    }
    try:
        versions["cargo"] = subprocess.check_output(
            ["cargo", "--version"], text=True
        ).strip()
        output = subprocess.check_output(
            cmd, cwd=t / "source/benchmarks/jsonparse", env=env, text=True
        )
    except (FileNotFoundError, subprocess.CalledProcessError):
        raise SystemExit(
            "--parsing needs cached Rust dependencies. Prepare them with "
            "cargo fetch --locked --manifest-path benchmarks/jsonparse/Cargo.toml"
        )
    dirs = set()
    parser = None
    for line in output.splitlines():
        record = json.loads(line)
        if record["reason"] != "compiler-artifact":
            continue
        for path in map(Path, record["filenames"]):
            if path.suffix == ".rlib":
                dirs.add(path.parent)
                if record["target"]["name"] == "serde_json":
                    parser = path
                    versions["serde_json"] = record["package_id"].split("@")[-1]
    if not parser:
        raise SystemExit("Cargo did not produce a serde_json rlib")
    args = [f"-Ldependency={path}" for path in sorted(dirs)]
    return [*args, "--extern", f"serde_json={parser}"], cmd, flags
