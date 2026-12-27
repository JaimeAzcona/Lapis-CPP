import unittest

from attribute_isolation import analyze, analyze_wire, percentile95


class AttributionTests(unittest.TestCase):
    def row(self):
        row = [""] * 47
        row[1], row[4], row[5], row[6], row[7] = "candidate", "py", "stream", "diagnostics", "4"
        row[15], row[20], row[21], row[22], row[23] = "stream", "3", "200", "120", "180"
        row[33:39] = ["1", "2", "7", "8", "9", "10"]
        return row

    def test_stream_fields_are_not_request_lifetimes(self):
        result = analyze([self.row()])
        self.assertEqual(result["observations"][0]["category"], "post-change write before diagnostic")
        frame = next(p for p in result["phases_ms"] if p["phase"] == "write to complete frame")
        self.assertEqual(frame["p95"], 5)

    def test_missing_and_unordered_stages(self):
        row = self.row()
        row[33] = ""
        self.assertIn("missing stages", str(analyze([row])["observations"]))
        row[33], row[34] = "4", "2"
        self.assertIn("unordered stages", str(analyze([row])["observations"]))

    def test_nearest_rank(self):
        self.assertEqual(percentile95(list(range(1, 21))), 19)

    def test_wire_identity_and_missing_events(self):
        row = dict(connection=1, ambiguous=0, graph_queued=10, graph_written=20, graph_first=50,
                   graph_last=60, graph_delivered=80, editor_queued=30,
                   editor_written=40, editor_first=70, editor_last=75)
        result = analyze_wire([row, dict(row, ambiguous=1)])
        self.assertEqual(result["counts"]["graph outstanding when editor queued"], 1)
        self.assertEqual(result["counts"]["ambiguous"], 1)
        self.assertEqual(result["phases_ms"]["editor queue"]["p95"], .001)


if __name__ == "__main__":
    unittest.main()
