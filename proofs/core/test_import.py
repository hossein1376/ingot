"""Mutate actual rows. Refresh the digest unless testing stale evidence."""

import json
import unittest

from import_graphs import ROOT, fingerprint, translate, unique


class ImportTests(unittest.TestCase):
    def setUp(self):
        self.raw = (ROOT / "graphs/read_split.before.json").read_text()

    def test_rejections(self):
        for path, replacement, reason in [
            (["schema"], "ingot.read_at.v2", "unsupported schema"),
            (["interface", "function"], "..", "unsupported qualified name"),
            (["interface", "error", "tag"], "256", "literal out of range"),
            (["interface", "params", 0, 1], "i64", "unsupported parameters"),
            (["interface", "contract"], "Other", "unknown goal"),
            (["source_map", "function"], [3, 2], "invalid reference"),
            (["body", "entry"], -1, "invalid reference"),
            (["body", "blocks", 0, 1, 0], 0, "ambiguous site"),
            (["body", "blocks", 0, 0, 1], ["call", 0], "unsupported or misplaced"),
            (["body", "blocks", 0, 0, 1], ["start", 0, 1], "unsupported or misplaced"),
            (["body", "blocks", 0, 0, 1], ["start", True], "invalid reference"),
            (["body", "blocks", 0, 8, 1, 2], 7, "invalid reference"),
            (["body", "blocks", 3, 10, 1, 2, 0], ">", "unsupported rvalue"),
            (["body", "blocks", 6, 7, 1, 1], "T02", "unsupported or misplaced"),
            (["body", "blocks", 6, 9, 1, 2, 2], ["copy", 16], "invalid reference"),
            (["body", "blocks", 0, 5, 1, 2, 2], ["i64", "-0"], "bad decimal"),
            (["body", "blocks", 0, 5, 1, 2, 2], ["i64", "9223372036854775808"],
             "literal out of range"),
            (["source_map", "sha256"], "0", "stale source"),
        ]:
            with self.subTest(path=path, replacement=replacement):
                g = json.loads(self.raw)
                parent = g
                for k in path[:-1]:
                    parent = parent[k]
                parent[path[-1]] = replacement
                g["evidence"]["before_sha256"] = fingerprint(g)
                with self.assertRaisesRegex(ValueError, reason):
                    translate(g, "read_split", "before")

    def test_wire(self):
        for bad in [self.raw[:-3], self.raw.replace("{", '{"phase":"before",', 1)]:
            with self.assertRaises(ValueError):
                json.loads(bad, object_pairs_hook=unique)

    def test_stale_pair(self):
        for phase in ("before", "after"):
            g = json.loads((ROOT / f"graphs/read_split.{phase}.json").read_text())
            g["body"]["blocks"][3][-1][1][1] = ["bool", False]
            with self.assertRaisesRegex(ValueError, "stale fingerprint"):
                translate(g, "read_split", phase)

    def test_signed(self):
        for z in (-2**63, 2**63 - 1):
            g = json.loads(self.raw)
            g["body"]["blocks"][0][5][1][2][2] = ["i64", str(z)]
            g["evidence"]["before_sha256"] = fingerprint(g)
            self.assertIn(f"(Int ({z})%Z)", translate(g, "read_split", "before"))


if __name__ == "__main__":
    unittest.main()
