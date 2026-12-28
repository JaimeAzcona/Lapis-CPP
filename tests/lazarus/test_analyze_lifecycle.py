import unittest

from analyze_lifecycle import analyze, block_summary, uri_key


def event(name, stamp, **fields):
    return dict(event=name, stamp=stamp, connection=1, **fields)


def start(complete=True):
    return event("trace_start", 1, complete=complete, frequency=1000)


def request(token, ident, written, first, kind="graph"):
    base = dict(request=token, id=ident, kind=kind)
    return [event("queued", written - 1, **base), event("written", written, **base),
            event("first", first, **base), event("last", first + 1, **base)]


def edit(version=2):
    return event("edit_written", 20, uri="file:///a", version=version)


def diagnostic(version=2):
    return event("diagnostic_arrived", 40, uri="file:///a", version=version)


def markers(token=1, arm="graph-on", warmup=False, scenario="stream", completed=True):
    base = dict(attempt=token, arm=arm, pair=token, warmup=warmup,
                scenario=scenario, uri="file:///a")
    return [event("attempt_begin", 15, **base), event("attempt_version", 21, version=2, **base),
            event("attempt_end", 45, completed=completed, **base)]


class LifecycleAnalysisTests(unittest.TestCase):
    def category(self, events):
        return analyze(events)["edit_attempts"][0]["category"]

    def test_overlapping_and_reused_ids_are_independent(self):
        events = [start(), *request(1, 5, 10, 30), *request(2, 5, 25, 35), edit(), diagnostic()]
        result = analyze(events)
        self.assertEqual(result["edit_attempts"][0]["category"], "both")
        self.assertEqual(result["counts"]["requests graph"], 2)
        self.assertEqual(result["phases_ms"]["graph / write to first byte"]["count"], 2)

    def test_completed_before_edit_is_not_pending(self):
        self.assertEqual(self.category([start(), *request(1, 1, 5, 12), edit(), diagnostic()]),
                         "no observed overlap")

    def test_post_edit_write_and_foreground_are_separate(self):
        events = [start(), *request(1, 1, 22, 30), *request(2, 2, 10, 30, "foreground"),
                  edit(), diagnostic()]
        self.assertEqual(self.category(events), "post-edit write")

    def test_missing_version_and_duplicate_diagnostics(self):
        for diagnostics in ([diagnostic(None)], [diagnostic(3)], [diagnostic(), diagnostic()]):
            self.assertEqual(self.category([start(), edit(), *diagnostics]), "unknown diagnostic")

    def test_missing_capture_or_wire_stage_is_unknown(self):
        self.assertEqual(self.category([start(False), edit(), diagnostic()]), "unknown overlap")
        self.assertEqual(self.category([start(), event("trace_gap", 12), edit(), diagnostic()]), "unknown overlap")
        self.assertEqual(self.category([start(), event("written", 10, id=1, request=1, kind="graph"),
                                        edit(), diagnostic()]), "unknown overlap")

    def test_identity_and_connection_are_required(self):
        other = dict(diagnostic(), connection=2)
        self.assertEqual(self.category([start(), edit(), other]), "unknown diagnostic")
        missing = event("written", 10, id=1, kind="graph")
        self.assertEqual(self.category([start(), missing, edit(), diagnostic()]), "unknown overlap")

    def test_duplicate_edits_and_equal_boundaries(self):
        result = analyze([start(), edit(), edit(), diagnostic()])
        self.assertEqual(result["counts"]["overlap / unknown diagnostic"], 2)
        self.assertEqual(self.category([start(), *request(1, 1, 20, 30), edit(), diagnostic()]),
                         "unknown overlap")

    def test_diagnostic_delivery_and_clock_conversion(self):
        result = analyze([start(), edit(), diagnostic(),
                          event("diagnostic_dispatched", 45, uri="file:///a", version=2),
                          event("diagnostic_visible", 50, uri="file:///a", version=2)])
        self.assertEqual(result["phases_ms"]["diagnostic / edit to arrival"]["p95"], 20)
        self.assertEqual(result["phases_ms"]["diagnostic / arrival to diagnostic_visible"]["p95"], 10)

    def test_explicit_unsent_requires_no_wire_evidence(self):
        queued = event("queued", 10, id=1, request=1, kind="graph")
        unsent = event("unsent", 15, id=1, request=1, kind="graph", reason="withdrawn")
        delivered = event("delivered", 16, id=1, request=1, kind="graph")
        result = analyze([start(), queued, unsent, delivered, edit(), diagnostic()])
        self.assertEqual(result["edit_attempts"][0]["category"], "no observed overlap")
        self.assertEqual(result["counts"]["explicit unsent graph"], 1)
        written = event("written", 25, id=1, request=1, kind="graph")
        result = analyze([start(), queued, unsent, delivered, written, edit(), diagnostic()])
        self.assertEqual(result["edit_attempts"][0]["category"], "unknown overlap")
        self.assertEqual(result["counts"]["contradictory unsent"], 1)

    def test_unordered_request_only_taints_intersecting_edits(self):
        broken = [event("queued", 9, id=1, request=1, kind="graph"),
                  event("written", 16, id=1, request=1, kind="graph"),
                  event("first", 14, id=1, request=1, kind="graph"),
                  event("last", 15, id=1, request=1, kind="graph")]
        self.assertEqual(self.category([start(), *broken, edit(), diagnostic()]), "no observed overlap")
        self.assertEqual(self.category([start(), *broken, dict(edit(), stamp=12), diagnostic()]),
                         "unknown overlap")
        self.assertEqual(self.category([start(), *broken, dict(edit(), stamp=2),
                                        dict(diagnostic(), stamp=8)]), "no observed overlap")
        foreground = [dict(e, kind="foreground") for e in broken]
        self.assertEqual(self.category([start(), *foreground, dict(edit(), stamp=12), diagnostic()]),
                         "no observed overlap")

    def test_unordered_request_not_timed(self):
        result = analyze([start(), *request(1, 1, 30, 10), edit(), diagnostic()])
        self.assertEqual(result["counts"]["unordered requests"], 1)
        self.assertNotIn("graph / write to first byte", result["phases_ms"])

    def test_markers_exclude_setup_and_warmup_from_natural_denominators(self):
        result = analyze([start(), *markers(), edit(), diagnostic(),
                          dict(edit(1), stamp=5), dict(diagnostic(1), stamp=8),
                          *markers(2, warmup=True, completed=False)])
        self.assertEqual(len(result["natural_attempts"]), 1)
        self.assertEqual(result["natural_attempts"][0]["category"], "no observed overlap")
        self.assertEqual(len(result["unscoped_edits"]), 1)
        self.assertEqual(result["marked_attempts"][1]["category"], "unknown attempt marker")

    def test_missing_or_failed_marker_is_an_unknown_attempt(self):
        for marks in (markers(completed=False), markers()[:2], markers() + [markers()[0]]):
            result = analyze([start(), *marks, edit(), diagnostic()])
            self.assertEqual(result["natural_attempts"][0]["category"], "unknown attempt marker")
            self.assertEqual(len(result["unscoped_edits"]), 1)

    def test_controls_and_stream_free_do_not_enter_graph_on_block(self):
        result = analyze([start(), *markers(arm="graph-off"), edit(), diagnostic()])
        with self.assertRaises(ValueError):
            block_summary([result])
        result = analyze([start(), *markers(scenario="stream-free"), edit(), diagnostic()])
        with self.assertRaises(ValueError):
            block_summary([result])

    def test_windows_uri_equivalence_is_narrow(self):
        self.assertEqual(uri_key("file:///C:/dir/a%20b.py"), uri_key("file:///c%3A/dir/a%20b.py"))
        self.assertEqual(uri_key("file:///C:/dir/%C3%A9.py"), uri_key("file:///c:/dir/é.py"))
        self.assertNotEqual(uri_key("file:///C:/Dir/a.py"), uri_key("file:///c:/dir/a.py"))
        for uri in ("file:///C:/a%2Fb", "file:///C:/a%5Cb", "file:///C:/a%00b",
                    "file:///C:/../a", "file:///C:/%2e/a", "file:///C:/bad%",
                    "file:///C:/bad%FF", "file:///C:/a?query", "file:///C:/a#fragment"):
            self.assertIsNone(uri_key(uri), uri)

    def test_windows_diagnostic_matches_edit(self):
        e = dict(edit(), uri="file:///C:/dir/a.py")
        d = dict(diagnostic(), uri="file:///c%3A/dir/a.py")
        self.assertEqual(self.category([start(), e, d]), "no observed overlap")

    def test_block_bounds_preserve_unknowns_and_dependence(self):
        clean = analyze([start(), *markers(), edit(), diagnostic()])
        unknown = analyze([start(False), *markers(), edit(), diagnostic()])
        bounds = block_summary([clean, unknown])
        self.assertEqual(bounds["mean_rate_bounds"], [0, .5])
        self.assertIsNone(bounds["zero_event_one_sided_95pct_upper"])
        self.assertAlmostEqual(block_summary([clean] * 30)["zero_event_one_sided_95pct_upper"],
                               1 - .05 ** (1 / 30))
        with self.assertRaises(ValueError):
            block_summary([analyze([start()])])

    def test_no_frequency_is_not_silently_assumed(self):
        with self.assertRaises(ValueError):
            analyze([event("edit_written", 20, uri="file:///a", version=2)])


if __name__ == "__main__":
    unittest.main()
