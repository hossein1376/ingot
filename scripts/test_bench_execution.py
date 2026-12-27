"""Executor controls that do not require the optional native toolchains."""

import hashlib
import io
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

import bench_execution as bench


class Execution(unittest.TestCase):
    def test_uniform_views_and_one_lane_tail(self):
        self.assertEqual(bench.LIMIT, 256)
        for view, (w, h, digest) in bench.CASES.items():
            self.assertEqual(w * h % 4, 1)
            if view != "full":
                shade = {"interior": 0, "exterior": 255}[view]
                pgm = f"P5\n{w} {h}\n255\n".encode() + bytes([shade]) * (w * h)
                self.assertEqual(hashlib.sha256(pgm).hexdigest(), digest)

    def test_rotate_both_modes_and_leading_languages(self):
        languages = ["ingot", "cpp", "rust", "go"]
        modes = list(bench.MODES)
        for turn in range(12):
            pairs = list(bench.order(languages, turn))
            self.assertEqual(pairs[0][0], modes[turn % len(modes)])
            self.assertCountEqual(pairs, [(m, k) for m in modes for k in languages])
            for i, mode in enumerate(modes):
                names = [k for m, k in pairs if m == mode]
                self.assertEqual(names[0], languages[(turn + i) % len(languages)])

    def test_worker_counts_verification_and_aligned_samples(self):
        calls = {}
        tiny = b"P5\n1 1\n255\n\0"
        digest = hashlib.sha256(tiny).hexdigest()
        report = {"runtime_ms": {}, "peak_rss_bytes": {}, "cpu_ms": {}}
        binaries = {"ingot": "ingot", "go": "go", "base": "base"}

        def run(cmd, env, src, dest):
            if cmd[0] == "go":
                self.assertEqual(cmd[1:5], ["1", "1", "256", "tiny"])
                executor, n = cmd[5:]
            else:
                flags = dict(zip(cmd[1::2], cmd[2::2]))
                executor, n = flags["--executor"], flags.get("--workers", "1")
                self.assertEqual("--workers" in flags, executor == "par")
            self.assertEqual(env["GOMAXPROCS"], n)
            key = (cmd[0], executor, n)
            i = calls.get(key, 0)
            calls[key] = i + 1
            dest.write_bytes(tiny)
            return i, 100 * i, 10 * i

        with (
            tempfile.TemporaryDirectory() as t,
            patch.object(bench, "CASES", {"tiny": (1, 1, digest)}),
            patch.object(bench, "sample_usage", side_effect=run),
            redirect_stdout(io.StringIO()),
        ):
            bench.compare(Path(t), "tiny", binaries, 2, {}, report)
            for mode in bench.MODES:
                for lang in binaries:
                    key = "tiny/" + mode
                    self.assertEqual(report["runtime_ms"][key][lang], [1, 2])
                    self.assertEqual(report["peak_rss_bytes"][key][lang], [100, 200])
                    self.assertEqual(report["cpu_ms"][key][lang], [10, 20])
            tiny += b"extra"
            with self.assertRaisesRegex(SystemExit, "expected"):
                bench.compare(Path(t), "tiny", binaries, 1, {}, report)


if __name__ == "__main__":
    unittest.main()
