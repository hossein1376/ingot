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
APP = ROOT / "examples/isudoku"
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


def output_for(puzzles):
    return "".join(reference(p) + "\n" for p in puzzles).encode("ascii")


def measure(exe, src, out, workers, expected):
    cmd = [exe, "--stats"]
    if workers:
        cmd += ["--mode", "parallel", "--workers", str(workers)]
    cmd.append(src)
    # wait4 reports CPU and peak RSS for just this invocation (bytes on Darwin).
    with out.open("wb") as sink, tempfile.TemporaryFile() as err:
        start = time.perf_counter()
        with subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=sink, stderr=err) as child:
            _, status, usage = os.wait4(child.pid, 0)
            wall = time.perf_counter() - start
            child.returncode = os.waitstatus_to_exitcode(status)
        err.seek(0)
        message = err.read().decode("ascii")
    if child.returncode or out.read_bytes() != expected:
        raise ValueError(f"wrong output or exit {child.returncode} for {cmd!r}: {message!r}")
    stats = {k: int(v) for k, v in (field.split("=") for field in message.split())}
    counts = Counter(line.split()[0].decode("ascii") for line in expected.splitlines())
    records = sum(counts.values())
    if (stats["records"] != records
            or any(stats[k] != counts[k] for k in ("unique", "multiple", "unsolvable", "invalid"))
            or stats["nodes"] < records - counts["invalid"]
            or any(n < 0 for n in stats.values())
            or not 0 <= stats["interrupted"] <= stats["started"] <= 16 * records
            or stats["interrupted_nodes"] > stats["nodes"]
            or stats["interrupted_nodes"] % 32
            or (not stats["interrupted"] and stats["interrupted_nodes"])
            or stats["stops"] > counts["multiple"]
            or (not stats["stops"] and (stats["drain_ns"] or stats["interrupted"]))
            or (not workers and (stats["started"] or stats["stops"]))):
        raise ValueError(f"bad counters {message!r}")
    return dict(ms=wall * 1000, cpu=(usage.ru_utime + usage.ru_stime) * 1000,
                rss=usage.ru_maxrss / (1024 * 1024), rate=records / wall,
                drain_us=stats["drain_ns"] / (max(1, stats["stops"]) * 1000), **stats)


def workloads(sample):
    # The cost of branching varies independently of solution count.
    rng = random.Random(582)
    easy = []
    for _ in range(32):
        row = grid(rng)
        easy.append("".join("." if i % 10 == 0 else c for i, c in enumerate(row)))
    return {
        "unique": HARD[:4],
        "multiple": HARD[4:],
        "open": ["." * 81] * 8,
        "forced": easy,
        "mixed": sample,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sample = list(cases())
    sets = workloads(sample)
    parser.add_argument("--case", choices=list(sets))
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--copies", type=int, default=16)
    parser.add_argument("--workers", type=int, nargs="+", default=[1, 2, 4, 8, 12])
    args = parser.parse_args()
    if min(args.rounds, args.copies) < 1 or any(n < 1 or n > 16 for n in args.workers):
        parser.error("use positive rounds and copies and worker counts in 1..16")
    if not INGOT.is_file():
        parser.error("build the release compiler first")
    answers = output_for(sample)
    data = "\n".join(sample).encode("ascii")
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp).resolve()
        src, out = work / "puzzles", work / "reports"
        for fast in [True, False]:
            exe = build(work, fast)
            for opts in ([], ["--mode", "parallel", "--workers", "4"]):
                result = subprocess.run([exe, *opts], input=data, capture_output=True,
                                        check=True, timeout=30)
                if result.stdout != answers or result.stderr:
                    raise ValueError(f"incorrect reports for {exe} {opts}: {result.stderr!r}")
        print(f"Verified {len(sample)} records against exact cover in both builds and modes")
        print(f"Medians of {args.rounds} rounds after warm-up, {args.copies} copies per set")
        print("case       mode        ms   puzzles/s  CPU ms   MiB    nodes  started  "
              "stops  interrupted  int.nodes  us/stop")
        for name, rows in sets.items():
            if args.case and name != args.case:
                continue
            expected = (answers if name == "mixed" else output_for(rows)) * args.copies
            src.write_bytes(("".join(p + "\n" for p in rows) * args.copies).encode("ascii"))
            order = list(dict.fromkeys([0, *args.workers]))
            results = {n: [] for n in order}
            # Complete searches have no scheduling-dependent cutoff.
            exhaustive = b"multiple\n" not in expected
            node_count = None
            for run in range(1 + args.rounds):
                start = run % len(order)
                for n in order[start:] + order[:start]:
                    stats = measure(exe, src, out, n, expected)
                    if node_count is None:
                        node_count = stats["nodes"]
                    if (exhaustive or not n) and stats["nodes"] != node_count:
                        raise ValueError(f"{name}: inconsistent visit count {stats['nodes']}")
                    if run:
                        results[n].append(stats)
            for n, entries in results.items():
                m = {key: median(row[key] for row in entries) for key in entries[0]}
                mode = str(n) if n else "scalar"
                print(f"{name:10} {mode:6} {m['ms']:8.2f} {m['rate']:10.0f} "
                      f"{m['cpu']:7.2f} {m['rss']:5.2f} {m['nodes']:8.0f} "
                      f"{m['started']:8.0f} {m['stops']:6.0f} {m['interrupted']:12.0f} "
                      f"{m['interrupted_nodes']:10.0f} {m['drain_us']:8.2f}", flush=True)


if __name__ == "__main__":
    main()
