import copy
import json
import tempfile
import unittest
from pathlib import Path

from verify_relationships import bind_submissions, native_records, sha256, verify


class RelationshipTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.src = Path(self.tmp.name) / "main.py"
        self.dst = Path(self.tmp.name) / "shapes.py"
        self.line = "def use_0(s: Shape): return s.area() + s.area()"
        self.src.write_text(self.line + "\n", encoding="utf-8")
        self.dst.write_text("class Shape:\n    width = 2\n    height = 3\n"
                            "    def mix(self, n): return n\n"
                            "    def area(self): return self.width * self.height\n", encoding="utf-8")
        self.event = dict(run="run", ticket=1, line=0, column=self.line.index("area("),
                          revision=7, current_revision=7, lease=12, stamp=23,
                          target_revision=3, current_target_revision=3,
                          target_text=self.dst.read_text(encoding="utf-8"),
                          uri=self.src.as_uri(), target_uri=self.dst.as_uri(), source=self.line,
                          outcome=0, seen=1, skipped=0)
        self.event["reply"] = json.dumps(dict(uri=self.dst.as_uri(), range=dict(
            start=dict(line=4, character=8), end=dict(line=4, character=12))))
        self.inventory = dict(run="run", kind="py", source=str(self.src), target=str(self.dst),
                              source_sha256=sha256(self.src), target_sha256=sha256(self.dst),
                              attempts={"1": {k: self.event[k] for k in
                                        ("run", "line", "column", "revision", "lease", "stamp", "target_revision")}})

    def test_valid(self):
        good, bad = verify([self.event], self.inventory)
        self.assertEqual(len(good), 1)
        self.assertEqual(bad, [])

    def test_mutations(self):
        mutations = dict(run="other", ticket=2, line=1, column=4, revision=6,
                         current_revision=8, lease=0, stamp=0, uri=self.dst.as_uri(),
                         target_uri=self.src.as_uri(), source="def use_0(): pass",
                         outcome=1, seen=2, skipped=1, reply="{}", target_text="changed",
                         current_target_revision=4)
        for key, value in mutations.items():
            with self.subTest(key=key):
                event = dict(self.event, **{key: value})
                good, bad = verify([event], self.inventory)
                self.assertFalse(good)
                self.assertTrue(bad)

    def test_target_and_range(self):
        for change in ("uri", "line", "column"):
            with self.subTest(change=change):
                event = copy.deepcopy(self.event)
                loc = json.loads(event["reply"])
                if change == "uri":
                    loc["uri"] = self.src.as_uri()
                elif change == "line":
                    loc["range"]["start"]["line"] = 3
                else:
                    loc["range"]["end"]["character"] = 13
                event["reply"] = json.dumps(loc)
                self.assertFalse(verify([event], self.inventory)[0])

    def test_boolean_receipt_numbers_rejected(self):
        for key, value in (("outcome", False), ("seen", True), ("skipped", False),
                           ("current_revision", True), ("current_target_revision", True)):
            with self.subTest(key=key):
                self.assertFalse(verify([dict(self.event, **{key: value})], self.inventory)[0])

    def test_uncompleted_outcomes_still_require_identity(self):
        for outcome, reason in ((9, "stale outcome"), (14, "deferred outcome")):
            event = dict(self.event, outcome=outcome, lease=0, stamp=0)
            for key in ("reply", "seen", "skipped"):
                del event[key]
            self.assertEqual(verify([event], self.inventory)[1], [(1, reason)])
            event["uri"] = self.dst.as_uri()
            self.assertEqual(verify([event], self.inventory)[1], [(1, "wrong document")])

    def test_missing_duplicate_and_fixture_drift(self):
        self.assertTrue(verify([], self.inventory)[1])
        good, bad = verify([self.event, self.event], self.inventory)
        self.assertEqual(len(good), 1)
        self.assertTrue(bad)
        self.src.write_text("changed", encoding="utf-8")
        with self.assertRaises(ValueError):
            verify([self.event], self.inventory)

    def test_submission_inventory(self):
        entry = {k: self.event[k] for k in ("run", "ticket", "line", "column", "revision",
                                          "lease", "stamp", "target_revision", "target_text",
                                          "uri", "target_uri")}
        entry.update(submission=10, disposition="accepted", method="textDocument/definition",
                     params=json.dumps({"textDocument": {"uri": self.src.as_uri()},
                                        "position": {"line": 0, "character": self.event["column"]}}))
        coalesced = dict(entry, submission=11, disposition="coalesced")
        rejected = dict(entry, submission=12, disposition="rejected", ticket=0)
        metadata = {k: v for k, v in self.inventory.items() if k != "attempts"}
        bound = bind_submissions(metadata, [entry, coalesced, rejected])
        self.assertEqual(len(bound["attempts"]), 1)
        self.assertEqual(len(bound["dispositions"]), 3)
        for records in ([entry, entry], [entry, dict(coalesced, submission=13)],
                        [dict(entry, target_text="stale")], [dict(entry, disposition="coalesced")]):
            with self.subTest(records=records), self.assertRaises(ValueError):
                bind_submissions(metadata, records)
        lines = ["qual_relationship_submit " + json.dumps(entry),
                 "qual_relationship " + json.dumps(self.event)]
        self.assertEqual(native_records(lines), ([entry], [self.event]))


if __name__ == "__main__":
    unittest.main()
