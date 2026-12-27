import unittest

from attribute_isolation import analyze, percentile95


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


if __name__ == "__main__":
    unittest.main()
