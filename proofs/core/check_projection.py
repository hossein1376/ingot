"""Compare Ingot's forwarding decisions with the executable Rocq grant table."""

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


PROPERTIES = "Copy Discard Send Sync Owned AtomicValue Int SInt UInt Float Num".split()
CORE = Path(__file__).resolve().parent


def decisions(ingot, work, given, suffix):
    lines = ["interface Source { type Value; }"]
    for i, needed in enumerate(PROPERTIES):
        bounds = f"S: Source, S.Value: {needed}" if suffix else f"S: {needed}"
        lines.append(f"fn need{i}[{bounds}](s: &S) {{}}")
    bounds = f"T: Source, T.Value: {given}" if suffix else f"T: {given}"
    lines.append(f"fn forward[{bounds}](t: &T) {{")
    calls = {}
    for i, needed in enumerate(PROPERTIES):
        lines.append(f"    need{i}(t);")
        calls[len(lines)] = needed
    source = work / "forward.ingot"
    source.write_text("\n".join(lines + ["}", ""]))
    result = subprocess.run(
        [ingot, "check", "--json", source], capture_output=True, text=True
    )
    if result.returncode not in (0, 1):
        raise RuntimeError(result.stderr or result.stdout)
    rejected = set()
    entries = list(map(json.loads, result.stdout.splitlines()))
    for entry in entries:
        if entry["type"] != "diagnostic":
            continue
        line = entry["span"]["start"]["line"]
        if entry["code"] != "E0801" or line not in calls or calls[line] in rejected:
            raise RuntimeError(f"unexpected diagnostic for T{suffix}: {given}: {entry}")
        rejected.add(calls[line])
    if (
        not entries
        or entries[-1]["type"] != "summary"
        or entries[-1]["errors"] != len(rejected)
        or bool(result.returncode) != bool(rejected)
    ):
        raise RuntimeError(result.stderr or result.stdout)
    return [str(need not in rejected).lower() for need in PROPERTIES]


def run(ingot, work):
    shutil.copy(CORE / "Projection.v", work)
    checks = ["Require Import Projection."]
    for suffix, label in [("", "parameter"), (".Value", "projection")]:
        for given in PROPERTIES:
            results = decisions(ingot, work, given, suffix)
            for need, answer in zip(PROPERTIES, results):
                checks.append(
                    f"Example {label}_{given}_{need} : "
                    f"grants {given} {need} = {answer}. Proof. reflexivity. Qed."
                )
    (work / "Forwarding.v").write_text("\n".join(checks) + "\n")
    for module in ("Projection", "Forwarding"):
        subprocess.run(["rocq", "compile", "-q", f"{module}.v"], cwd=work, check=True)
    print(f"Checked {len(checks) - 1} forwarding decisions against Projection.grants")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: python3 check_projection.py PATH_TO_INGOT")
    with tempfile.TemporaryDirectory() as tmp:
        run(Path(sys.argv[1]).resolve(), Path(tmp))
