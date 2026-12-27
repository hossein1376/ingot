"""Focused checks for application timing, peak memory and correctness gates."""

import hashlib
import io
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import bench_baseline as bench
import bench_incremental as incremental


class BuildMeasurements(unittest.TestCase):
    def test_llvm_breakdown_is_nested_and_optional_for_baselines(self):
        phases = {
            "load": 1,
            "ownership": 2,
            "ir": 3,
            "toolchain": 4,
            "llvm": 5,
            "link": 6,
            "debug": 7,
            "other": 8,
            "total": 36,
        }
        earlier = incremental.timings({"timings_ns": phases})
        self.assertEqual(earlier["front"], 3)
        self.assertEqual(earlier["front.ownership"], 2)
        row = {"timings_ns": phases, "llvm_ns": {"compile": 4, "assembly": 1}}
        self.assertEqual(
            incremental.timings(row),
            {**earlier, "llvm.compile": 4, "llvm.assembly": 1},
        )
        for assembly in (2, -1):
            row["llvm_ns"]["assembly"] = assembly
            with self.assertRaisesRegex(SystemExit, "LLVM timings"):
                incremental.timings(row)
        phases["total"] += 1
        with self.assertRaisesRegex(SystemExit, "phase totals"):
            incremental.timings(row)


class AppMeasurements(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def test_child_status_and_diagnostics(self):
        src = self.root / "input"
        out = self.root / "output"
        src.write_bytes(b"\xff\x00\r\n")

        def run(code):
            return bench.sample_app([sys.executable, "-c", code], os.environ, src, out)

        elapsed, peak = run(
            "import sys; sys.stdout.buffer.write(sys.stdin.buffer.read())"
        )
        self.assertEqual(out.read_bytes(), src.read_bytes())
        self.assertGreater(elapsed, 0)
        self.assertGreater(peak, 0)
        with self.assertRaisesRegex(SystemExit, "returned 3"):
            run("raise SystemExit(3)")
        with self.assertRaisesRegex(SystemExit, "unexpected warning"):
            run("import sys; print('unexpected warning', file=sys.stderr)")

    def test_cpu_includes_user_and_system_time_of_the_same_child(self):
        src = self.root / "input"
        src.touch()
        usage = SimpleNamespace(ru_maxrss=12, ru_utime=0.25, ru_stime=0.125)
        with (
            patch.object(os, "posix_spawn", return_value=42),
            patch.object(os, "wait4", return_value=(42, 0, usage)) as wait,
        ):
            _, _, cpu = bench.sample_usage(["app"], {}, src, self.root / "out")
        wait.assert_called_once_with(42, 0)
        self.assertEqual(cpu, 375)

    def test_memory_and_time_use_the_same_verified_runs(self):
        label = "test/copy"
        peaks = {}
        inputs = {}
        # The first sample is the discarded warm-up.
        samples = iter([(7, 900), (2, 100), (3, 200)])

        def copy(cmd, env, src, dest):
            dest.write_bytes(src.read_bytes())
            return next(samples)

        def run(expected):
            case = (label, b"sample", expected)
            with (
                patch.object(bench, "cases", return_value=[case]),
                redirect_stdout(io.StringIO()),
            ):
                return bench.runtime(
                    self.root,
                    "test",
                    {"ingot": "copy"},
                    2,
                    {},
                    peak_rss=peaks,
                    inputs=inputs,
                )

        with patch.object(bench, "sample_app", side_effect=copy):
            times = run(b"sample")
            self.assertEqual(times, {label: {"ingot": [2, 3]}})
            self.assertEqual(peaks, {label: {"ingot": [100, 200]}})
            self.assertEqual(
                inputs[label],
                {"bytes": 6, "sha256": hashlib.sha256(b"sample").hexdigest()},
            )
            samples = iter([(1, 50)])
            with self.assertRaisesRegex(SystemExit, "wrong output"):
                run(b"different")
            self.assertEqual(peaks[label]["ingot"], [100, 200])


if __name__ == "__main__":
    unittest.main()
