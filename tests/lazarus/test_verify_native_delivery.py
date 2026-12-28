import copy
import unittest

from verify_native_delivery import STAGES, verify_delivery


class DeliveryTests(unittest.TestCase):
    def setUp(self):
        self.uri = "file:///C:/work/main.py"
        self.events = [
            dict(run="run", event="trace_start", connection=1, stamp=1, complete=True, frequency=1000),
            dict(run="run", event="trace_end", connection=1, stamp=100),
        ]
        base = dict(run="run", connection=1, attempt=1, scenario="incoming/completion", arm="graph-on",
                    pair=4, warmup=False, uri=self.uri, base_version=7)
        for event, stamp in (("attempt_begin", 10), ("attempt_version", 11),
                             ("attempt_input", 12), ("attempt_measure", 20), ("attempt_end", 50)):
            self.events.append(dict(base, event=event, stamp=stamp, version=7, completed=True, think_ms=0))
        stages = ("queued", "request_context") + STAGES[1:]
        for i, event in enumerate(stages):
            self.events.append(dict(run="run", event=event, stamp=13+i, connection=1, request=2, id=3,
                                    attempt=1, request_uri=self.uri, request_version=7,
                                    method="textDocument/completion", kind="foreground"))
        self.expected = {("incoming/completion", "graph-on", 4, False): "completion"}

    def test_valid(self):
        result = verify_delivery(self.events, self.expected, "run")
        self.assertEqual(result[0]["milliseconds"], 8)

    def test_missing_or_mismatched(self):
        for index in range(len(self.events)):
            with self.subTest(index=index), self.assertRaises(ValueError):
                verify_delivery(self.events[:index] + self.events[index+1:], self.expected, "run")
        for key, value in (("id", 4), ("request", 4), ("method", "other"), ("kind", "graph")):
            events = copy.deepcopy(self.events)
            events[-1][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                verify_delivery(events, self.expected, "run")

    def test_diagnostic(self):
        events = self.events[:7]
        for event, stamp in (("edit_written", 14), ("diagnostic_arrived", 20),
                             ("diagnostic_dispatched", 21), ("diagnostic_accepted", 22),
                             ("diagnostic_visible", 23)):
            events.append(dict(run="run", event=event, stamp=stamp, connection=1, uri=self.uri, version=8))
        for event in events:
            if event.get("event") in ("attempt_version", "attempt_end"):
                event["version"] = 8
            if event.get("event") == "attempt_measure":
                event["stamp"] = 24
        expected = {("incoming/completion", "graph-on", 4, False): "diagnostics"}
        self.assertEqual(verify_delivery(events, expected, "run")[0]["milliseconds"], 12)
        events[-1]["version"] = 7
        with self.assertRaises(ValueError):
            verify_delivery(events, expected, "run")


if __name__ == "__main__":
    unittest.main()
