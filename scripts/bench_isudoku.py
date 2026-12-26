#!/usr/bin/env python3
"""Check isudoku against an independent exact-cover solver and time native runs."""

import argparse
import os
import random
import subprocess
import tempfile
import time
from collections import Counter
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
APP = ROOT / "crates/driver/tests/data/isudoku_scalar"
DIGITS = "123456789"

# Costly searches from generated boards. Remove clues in shuffled order
# while preserving uniqueness, then remove another clue for ambiguous cases.
HARD = [
    ".7.........5.6.3.9.6.3..1.5.26.........9....7...81.9...8...24.........927..4.3...",
    "......5365.32.97....4.........9...17.89.3..........4..1..7.............36....218.",
    "2....897....95.......4...8......57.4..73..8..9......1...1.7....3.2..95...4.2....8",
    "...1.5.9....9....3.26........46......72...45.....9...7..1..9..8.......352...51...",
    "......5365.32.97....4.........9...17.89.3..........4..1..7.............3.....218.",
    ".62.5.9..94....3....5.......9.86............7..6.1.5...2.....78..9.7.6..48.......",
    ".62.5.9...4...63....5.......9.86............7..6.1.5...2.....78..9.7.6..48.......",
    "2....897....95.......4...8......57.4..73..8..9......1...1.7....3....95...4.2....8",
]


def constraints(cell, digit):
    row, col = divmod(cell, 9)
    box = 3 * (row // 3) + col // 3
    return cell, 81 + 9 * row + digit, 162 + 9 * col + digit, 243 + 9 * box + digit


# Algorithm X. Each candidate covers four of the 324 constraints. The
# Ingot implementation instead maintains a board and three sets of masks.
CHOICES = [constraints(*divmod(i, 9)) for i in range(729)]
COLUMNS = [sum(1 << i for i, keys in enumerate(CHOICES) if k in keys) for k in range(324)]
CONFLICTS = [COLUMNS[a] | COLUMNS[b] | COLUMNS[c] | COLUMNS[d] for a, b, c, d in CHOICES]


def reference(puzzle):
    if len(puzzle) != 81 or any(c not in DIGITS + "0." for c in puzzle):
        return "invalid"
    available = (1 << 729) - 1
    required = set(range(324))
    selected = []
    for cell, c in enumerate(puzzle):
        if c in DIGITS:
            i = cell * 9 + int(c) - 1
            if not (available >> i) & 1:
                return "invalid"
            available &= ~CONFLICTS[i]
            required.difference_update(CHOICES[i])
            selected.append(i)
    answers = []

    def search(rows, columns):
        if not columns:
            grid = [""] * 81
            for choice in selected:
                grid[choice // 9] = DIGITS[choice % 9]
            answers.append("".join(grid))
            return
        key = min(columns, key=lambda k: (rows & COLUMNS[k]).bit_count())
        candidates = rows & COLUMNS[key]
        while candidates and len(answers) < 2:
            bit = candidates & -candidates
            i = bit.bit_length() - 1
            selected.append(i)
            search(rows & ~CONFLICTS[i], columns.difference(CHOICES[i]))
            selected.pop()
            candidates ^= bit

    search(available, required)
    if not answers:
        return "unsolvable"
    return "multiple" if len(answers) > 1 else f"unique {answers[0]}"


def grid(rng):
    def order():
        return [3 * a + b for a in rng.sample(range(3), 3) for b in rng.sample(range(3), 3)]
    rows, cols = order(), order()
    digits = rng.sample(DIGITS, 9)
    return "".join(digits[(r * 3 + r // 3 + c) % 9] for r in rows for c in cols)


def cases():
    rng = random.Random(3728)
    yield from HARD
    yield ""
    yield "12345678." + "." * 9 + "." * 8 + "9" + "." * 54
    yield "11" + "." * 79
    yield "0" * 81
    yield "." * 81
    yield "." * 80
    yield "." * 82
    yield "." * 80 + "x"
    for clues in [81, 80, 50, 36, 28, 22]:
        for _ in range(12):
            solved = grid(rng)
            keep = set(rng.sample(range(81), clues))
            puzzle = "".join(c if i in keep else rng.choice("0.") for i, c in enumerate(solved))
            yield puzzle
            # A changed clue can introduce a direct conflict, rule out
            # every solution, or leave a different valid puzzle.
            pos = rng.choice(sorted(keep))
            yield puzzle[:pos] + rng.choice(DIGITS.replace(solved[pos], "")) + puzzle[pos + 1:]


def build(directory, fast=False):
    exe = directory / ("fast" if fast else "opt")
    subprocess.run([INGOT, "build", *(["--fast"] if fast else []), APP, "-o", exe],
                   check=True, env={**os.environ, "INGOT_STD": str(ROOT / "std")})
    return exe


def verify(output, expected):
    lines = output.decode("ascii").splitlines()
    if len(lines) != len(expected):
        raise ValueError(f"expected {len(expected)} reports, got {len(lines)}")
    nodes = 0
    for i, (line, want) in enumerate(zip(lines, expected)):
        label, _, count = line.rpartition(" ")
        if label != want or not count.isdigit() or (int(count) == 0) != (want == "invalid"):
            raise ValueError(f"record {i+1}: got {line!r}, expected {want!r} and a node count")
        nodes += int(count)
    return nodes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=5)
    args = parser.parse_args()
    if args.rounds < 1 or not INGOT.is_file():
        parser.error("build the release compiler and select a positive round count")
    sample = list(cases())
    answers = [reference(s) for s in sample]
    print("Exact-cover reference", dict(Counter(a.split()[0] for a in answers)))
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp).resolve()
        src = work / "input"
        src.write_text("\n".join(sample), encoding="ascii")
        canonical = None
        for fast in [True, False]:
            exe = build(work, fast)
            walls = []
            for i in range(1 + (0 if fast else args.rounds)):
                with src.open("rb") as inp:
                    start = time.perf_counter()
                    run = subprocess.run([exe], stdin=inp, capture_output=True,
                                         check=True, timeout=30)
                    elapsed = time.perf_counter() - start
                nodes = verify(run.stdout, answers)
                if canonical is None:
                    canonical = run.stdout
                if run.stdout != canonical or run.stderr:
                    raise ValueError(f"inconsistent output: {run.stderr!r}")
                if i:
                    walls.append(elapsed * 1000)
        print(f"{len(sample)} records, {nodes} nodes, median {median(walls):.2f} ms")


if __name__ == "__main__":
    main()
