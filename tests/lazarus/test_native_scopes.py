import copy
import unittest
from unittest.mock import patch

from verify_client_work import measure_client_work
from verify_native_contention import classify_contention


DELIVERIES = [{"connection": 1, "attempt": 1, "identity": ("s", "graph-on", 1, False),
               "milliseconds": 100.0}]
EVENTS = [{"connection": 1, "event": "trace_start", "frequency": 1000, "stamp": 0},
          {"connection": 1, "event": "attempt_input", "attempt": 1, "stamp": 100},
          {"connection": 1, "event": "attempt_measure", "attempt": 1, "stamp": 200},
          {"connection": 1, "event": "trace_end", "stamp": 300}]
WORK = [{"event": "work_start", "run": "r", "frequency": 1000, "thread": 7,
         "complete_client_coverage": False},
        {"event": "work_interval", "run": "r", "thread": 7, "first": 90, "last": 120,
         "kinds": 1, "foreign": False},
        {"event": "work_interval", "run": "r", "thread": 7, "first": 130, "last": 150,
         "kinds": 3, "foreign": True},
        {"event": "work_end", "run": "r", "count": 2, "dropped": False}]


class ScopeTests(unittest.TestCase):
    @patch("verify_client_work.verify_delivery", return_value=DELIVERIES)
    def test_disjoint_clipped_and_unknown(self, _):
        result = measure_client_work(WORK, EVENTS, {}, "r")[0]
        self.assertEqual((result["client_scope_ms"], result["foreign_scope_ms"],
                          result["unobserved_ms"]), (20, 20, 60))
        self.assertFalse(result["complete_client_coverage"])

    @patch("verify_client_work.verify_delivery", return_value=DELIVERIES)
    def test_invalid_evidence(self, _):
        empty = [dict(WORK[0]), dict(WORK[-1], count=0)]
        with self.assertRaises(ValueError):
            measure_client_work(empty, EVENTS, {}, "r")
        for index, field, value in [(0, "run", "other"), (0, "frequency", 1),
                                    (0, "complete_client_coverage", True),
                                    (1, "kinds", True), (1, "thread", 8),
                                    (2, "first", 119), (2, "foreign", 1),
                                    (3, "dropped", True), (3, "count", True)]:
            with self.subTest(field=field, value=value):
                work = copy.deepcopy(WORK)
                work[index][field] = value
                with self.assertRaises(ValueError):
                    measure_client_work(work, EVENTS, {}, "r")


def wire(request, stamps):
    return [{"connection": 1, "event": name, "kind": "graph", "request": request,
             "id": request, "stamp": stamp} for name, stamp in stamps]


class ContentionTests(unittest.TestCase):
    @patch("verify_native_contention.verify_delivery", return_value=DELIVERIES)
    def test_both_and_missing(self, _):
        events = EVENTS + wire(2, [("queued", 20), ("written", 30), ("first", 90), ("last", 110)])
        events += wire(3, [("queued", 120), ("written", 130), ("first", 140), ("last", 150)])
        events += wire(4, [("queued", 50), ("written", 60)])
        result = classify_contention(events, {}, "r")[0]
        self.assertEqual(result["category"], "both")
        self.assertEqual(result["preexisting"], [(2, 2)])
        self.assertEqual(result["post_input"], [(3, 3)])
        self.assertFalse(result["complete"])
        self.assertEqual(result["execution_contention"], "unknown")

    @patch("verify_native_contention.verify_delivery", return_value=DELIVERIES)
    def test_no_implicit_idle(self, _):
        events = EVENTS + wire(2, [("queued", 20), ("written", 30), ("first", 90)])
        self.assertEqual(classify_contention(events, {}, "r")[0]["category"], "unknown")


if __name__ == "__main__":
    unittest.main()
