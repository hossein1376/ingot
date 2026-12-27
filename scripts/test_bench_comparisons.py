"""Small checks for baseline fixtures and selection, without optional toolchains."""

import io
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

import bench_baseline as bench
import bench_jsonparse as parsing


class Comparisons(unittest.TestCase):
    def test_tree_summary_checks_decoded_strings_and_respects_array_order(self):
        raw = rb'{"z":[true,1,null],"a":"\u96ea\u0000","\ud83d\ude03":-3}'
        expected = b"7\t10\t14415033232310852600\n"
        self.assertEqual(parsing.summary(raw), expected)
        reordered = '{"😃":-3,"a":"雪\\u0000","z":[true,1,null]}'.encode()
        self.assertEqual(parsing.summary(reordered), expected)
        for new in [b"[null,1,true]", b"[true,2,null]"]:
            self.assertNotEqual(
                parsing.summary(raw.replace(b"[true,1,null]", new)), expected
            )
        self.assertNotEqual(parsing.summary(raw.replace(b"96ea", b"96eb")), expected)

    def test_json_snapshot_includes_both_package_and_locked_reference(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bench.snapshot(root, programs=("jsonparse",))
            for source in [
                "packages/json/main.ingot",
                "benchmarks/jsonparse/Cargo.lock",
            ]:
                self.assertEqual(
                    (root / source).read_bytes(), (bench.ROOT / source).read_bytes()
                )
            self.assertFalse((root / "examples/jsonfmt").exists())
            self.assertNotIn("jsonparse", bench.PROGRAMS)
            self.assertNotIn("isort", bench.PROGRAMS)

    def test_sort_preserves_raw_rows_and_runs_sequentially(self):
        rows = [b"\xff", b"\x00", b"\r", b"", b"\xff"]
        commands = []

        def run(cmd, env, src, dest):
            commands.append(cmd)
            self.assertEqual(src.read_bytes(), b"\xff\n\x00\n\r\n\n\xff\n")
            dest.write_bytes(b"\n\x00\n\r\n\xff\n\xff\n")
            return 1, 10

        outputs = {k: k for k in ("ingot", "fast", "previous", "cpp", "rust", "go")}
        fake = patch.multiple(
            bench, sort_fixtures=lambda _: [("raw", rows)], sample_app=run
        )
        with tempfile.TemporaryDirectory() as tmp, redirect_stdout(io.StringIO()), fake:
            bench.runtime(Path(tmp), "isort", outputs, 1, {})
        expected = [
            ["ingot", "--mode", "intro"],
            ["previous", "--mode", "intro"],
            ["cpp"],
            ["rust"],
            ["go"],
        ]
        self.assertEqual(commands, expected * 2)  # warm-up and measured round


if __name__ == "__main__":
    unittest.main()
