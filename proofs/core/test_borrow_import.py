"""Exercise rejection and the separation of body data from claims."""

import copy
import json
import unittest

from import_borrow import HERE, V2, generate, translate
from import_graphs import fingerprint, unique


class BorrowImportTests(unittest.TestCase):
    def setUp(self):
        self.raw = (HERE / "pop_live.json").read_text(encoding="utf8")
        self.g = json.loads(self.raw)

    def test_deterministic(self):
        self.assertEqual(generate(), generate())
        self.assertEqual(generate(HERE), generate(HERE))
        self.assertNotEqual(generate(), generate(HERE))

    def test_duplicate(self):
        with self.assertRaisesRegex(ValueError, "duplicate"):
            json.loads(
                self.raw.replace("{", '{"phase":9,', 1), object_pairs_hook=unique
            )

    def test_invalid_data(self):
        for path, value, error in [
            (["schema"], "ingot.borrow.v2", "wrong format"),
            (["phase"], 9.0, "wrong format"),
            (
                ["interface", "callees", "std.list.impl.items", "from"],
                False,
                "invalid reference",
            ),
            (["body", "blocks", 8, 6, 0], 7, "ambiguous site"),
            (["body", "blocks", 8, 6, 1, 2, 2], 1, "Boolean"),
            (["body", "blocks", 8, 6, 1, 2, 3], ["field", 0], "unsupported rvalue"),
            (
                ["body", "blocks", 8, 8, 1, 1],
                "std.list.impl.clear",
                "unsupported operation",
            ),
            (["body", "blocks", 8, 8, 1, 2], ["move", 20], "invalid reference"),
            (["body", "blocks", 8, 8, 1, 4], 10, "invalid reference"),
            (["body", "blocks", 2, 8, 1, 1, 1], "-01", "bad decimal"),
            (["source_map", "sha256"], "", "stale source"),
            (["evidence", "diagnostics", 0, "related", 1, 0], "borrow", "diagnostic"),
            (["evidence", "loans", 0, "path"], ["index"], "unsupported path"),
            (["evidence", "points", 8, 8, 5, 1, 3], 3, "invalid reference"),
            (["evidence", "points", 8, 8], [], "arity"),
        ]:
            with self.subTest(path=path):
                g = copy.deepcopy(self.g)
                parent = g
                for k in path[:-1]:
                    parent = parent[k]
                parent[path[-1]] = value
                g["evidence"]["sha256"] = fingerprint(g)
                with self.assertRaisesRegex(ValueError, error):
                    translate(g, "pop_live")

    def test_push_wire(self):
        raw = (V2 / "push_between.json").read_text(encoding="utf8")
        for path, value, error in [
            (["schema"], "ingot.borrow.v1", "wrong format"),
            (["interface", "function"], "push_before.append", "wrong function"),
            (["interface", "callees", "std.list.impl.push", "from"], 0, "contract"),
            (["interface", "callees", "std.list.impl.push", "item"], "u8", "contract"),
            (["interface", "callees", "std.list.impl.push", "error"], "i64", "contract"),
            (["source_map", "sha256"], "", "stale source"),
            (["body", "blocks", 5, 3, 1, 2, 0, 0], "00", "bad decimal"),
            (["body", "blocks", 5, 3, 1, 2, 0, 0], "256", "out of range"),
            (["body", "blocks", 5, 3, 1, 3], 9, "invalid reference"),
            (["body", "blocks", 6, 0, 1, 3], "err", "wrong variant"),
            (["body", "blocks", 6, 2, 1, 2, 1, 2], True, "invalid reference"),
            (["evidence", "points", 6, 2, 5, 0, 2], [["payload", 2]], "invalid reference"),
            (["evidence", "points", 6, 3, 1, 7, 0], ["payload", 10, 2], "invalid reference"),
        ]:
            with self.subTest(path=path):
                g = json.loads(raw)
                parent = g
                for k in path[:-1]:
                    parent = parent[k]
                parent[path[-1]] = value
                g["evidence"]["sha256"] = fingerprint(g)
                with self.assertRaisesRegex(ValueError, error):
                    translate(g, "push_between", v2=True)
        g = json.loads(raw)
        g["body"]["blocks"][4][10][1][3] = ["copy", 3]
        with self.assertRaisesRegex(ValueError, "stale fingerprint"):
            translate(g, "push_between", v2=True)

    def test_stale(self):
        self.g["body"]["blocks"][8][6][1][2][2] = False
        with self.assertRaisesRegex(ValueError, "stale fingerprint"):
            translate(self.g, "pop_live")

    def test_claims_cannot_change_program(self):
        original = translate(self.g, "pop_live")
        self.g["evidence"]["points"][8][8][5][1][3] = None
        edited = translate(self.g, "pop_live")
        self.assertNotEqual(original, edited)
        self.assertEqual(
            original.split("Definition pop_live_claims")[0],
            edited.split("Definition pop_live_claims")[0],
        )


if __name__ == "__main__":
    unittest.main()
