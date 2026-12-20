"""Compare a fresh guarded read with ReadAt on a small, fixed set of inputs."""

import argparse
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from import_graphs import ROOT, translate_pair, unique

MODULES = "ReadAt Elision Bytes Storage Slices Witness Examples ExportSyntax ExportExec ExportPair"
HEADER = """From Stdlib Require Import List ZArith String.
Require Import ReadAt Storage Slices Witness Examples ExportSyntax ExportExec ExportPair.
Import ListNotations.
Open Scope string_scope.
Open Scope nat_scope.
"""
CHECKS = """
Example edit_ok :
  validate_pair trial_before trial_after trial_before_claim trial_after_claim = true.
Proof. vm_compute. reflexivity. Qed.

Definition indices := [(-1)%Z; 0%Z; 1%Z; 2%Z].
Definition probe_graph g :=
  map (execute_graph g old_heap alice (Slice base_ptr 2%Z)) indices.
Definition expected :=
  map (fun i => Completed (ReadAt.run [24%Z; 42%Z] i ReadAt.read_at)) indices.
Eval vm_compute in ("ReadAt", expected).
Eval vm_compute in ("before", probe_graph trial_before).
Eval vm_compute in ("after", probe_graph trial_after).
Example sample_agrees :
  probe_graph trial_before = expected /\\ probe_graph trial_after = expected.
Proof. vm_compute. split; reflexivity. Qed.
"""


def compare(source, function):
    exported = subprocess.run(
        ["cargo", "run", "--locked", "-q", "-p", "ingot-driver", "--example",
         "core_export", "--", str(source), function],
        cwd=ROOT.parents[1], stdout=subprocess.PIPE, check=True)
    pair = json.loads(exported.stdout, object_pairs_hook=unique)
    data = translate_pair(pair, source.stem, source=source)
    print(f"T01 {pair[0]['evidence']['decision']}. Testing [24, 42] at -1, 0, 1, 2.",
          flush=True)
    with tempfile.TemporaryDirectory(prefix="ingot-read-") as work:
        for module in MODULES.split():
            shutil.copyfile(ROOT / f"{module}.v", Path(work) / f"{module}.v")
            # Suppress the library modules' Print Assumptions output. Keep diagnostics.
            subprocess.run(["rocq", "compile", "-q", f"{module}.v"], cwd=work,
                           stdout=subprocess.DEVNULL, check=True)
        (Path(work) / "Trial.v").write_text(HEADER + data + CHECKS, encoding="utf8")
        subprocess.run(["rocq", "compile", "-q", "Trial.v"], cwd=work, check=True)
    print("Both graphs match ReadAt on all four samples.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("function")
    args = parser.parse_args()
    try:
        compare(args.source.resolve(), args.function)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"try_read: {error}")
