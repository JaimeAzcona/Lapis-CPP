import copy
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from native_evidence import validate_native_components
from verify_native_delivery import STAGES


class NativeEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

    def put(self, name, value, jsonl=False):
        raw = ("\n".join(json.dumps(x) for x in value) + "\n" if jsonl
               else json.dumps(value)).encode()
        (self.root / name).write_bytes(raw)
        return {"file": name, "sha256": hashlib.sha256(raw).hexdigest()}

    def fixture(self):
        m = dict(candidate="a" * 40, contract_sha256="b" * 64,
                 blocks=[{"id": "b"}], runs={"b": {}}, native_plan={"b": {}},
                 native_evidence={"b": {}}, native_preparation={
                     "directory": ".", "manifest_sha256": "c" * 64, "steps_sha256": "d" * 64},
                 gates={}, gate_checks={}, semantic_fixtures={"b": {"kind": "py", "source_sha256": "s",
                     "target_sha256": "t", "opportunity_by_line": {}}},
                 opportunities={"b": {"op": [1, "x"]}})
        rows = []
        for arm, label in (("m7", "m7"), ("off", "graph-off"), ("on", "graph-on")):
            base = dict(run=arm, connection=1, attempt=1, scenario="incoming/completion", arm=label,
                        pair=4, warmup=False, uri="file:///C:/work/main.py", base_version=7)
            events = [dict(run=arm, event="trace_start", connection=1, stamp=1, complete=True, frequency=1000),
                      dict(run=arm, event="trace_end", connection=1, stamp=100)]
            events += [dict(base, event=event, stamp=stamp, version=7, completed=True)
                       for event, stamp in (("attempt_begin", 10), ("attempt_version", 11),
                                            ("attempt_input", 12), ("attempt_measure", 20), ("attempt_end", 50))]
            for event in events:
                if event.get("event") == "attempt_measure":
                    event["think_ms"] = 0
            stages = (("queued", "request_context", "dispatched", "delivered", "visible")
                      if arm == "m7" else ("queued", "request_context") + STAGES[1:])
            stamps = (13, 14, 19, 20, 21) if arm == "m7" else range(13, 22)
            events += [dict(run=arm, event=event, stamp=stamp, connection=1, request=2, id=3,
                            attempt=1, request_uri="file:///C:/work/main.py", request_version=7,
                            method="textDocument/completion", kind="foreground")
                       for event, stamp in zip(stages, stamps)]
            trace = self.put(arm + ".jsonl", events, True)
            receipt = dict(native_trace_sha256=trace["sha256"])
            item = {"trace": trace}
            if arm == "on":
                item["semantic"] = {"inventory": self.put("inventory", {
                    "run": arm, "kind": "py", "source_sha256": "s", "target_sha256": "t",
                    "source": "source.py", "target": "target.py"}),
                    "log": self.put("semantic-log", {})}
                self.put("source.py", "source")
                self.put("target.py", "target")
                for key in ("inventory", "log"):
                    receipt["semantic_" + key + "_sha256"] = item["semantic"][key]["sha256"]
            m["runs"]["b"][arm] = dict(self.put(arm + ".json", receipt), id=arm)
            m["native_evidence"]["b"][arm] = item
            m["native_plan"]["b"][arm] = [dict(scenario="incoming/completion", pair=4,
                warmup=False, operation="deep-completion", attempt=1)]
            rows.append(dict(block="b", arm=arm, operation="deep-completion", attempt=1,
                             run_id=arm, status="delivered", latency_ms=8,
                             wire_ms=None if arm == "m7" else 1, client_ms=None, contention="unknown",
                             native_scenario="incoming/completion", native_pair=4))
        rows.append(dict(kind="progress", block="b", confirmed=0, eligible=1))
        for gate in ("functional", "typing", "ui", "memory", "freshness", "recovery", "stress", "legacy"):
            result = dict(gate=gate, status="pass",
                candidate=m["candidate"], contract_sha256=m["contract_sha256"],
                preparation_manifest_sha256=m["native_preparation"]["manifest_sha256"])
            m["gate_checks"][gate] = ["check"]
            raw = self.put(gate + "-raw.json", {"observed": 1})
            artifact = self.put(gate + "-result.json", dict(result, checks=[
                {"id": "check", "passed": True, "artifact": raw}]))
            m["gates"][gate] = self.put(gate + ".json", dict(result, result_artifact=artifact))
        return m, rows

    def check(self, m, rows):
        with patch("native_evidence.verify_preparation", return_value=[]), \
             patch("native_evidence.verify_gate_artifacts", return_value=[]), \
             patch("native_evidence.native_records", return_value=([], [])), \
             patch("native_evidence.bind_submissions", return_value={"attempts": {}}), \
             patch("native_evidence.verify", return_value=([], [])):
            return validate_native_components(m, rows, self.root)

    def test_bound_components(self):
        m, rows = self.fixture()
        self.assertEqual(self.check(m, rows), [])

    def test_scoped_native_scenario_binding(self):
        m, rows = self.fixture()
        m["version"] = 2
        for row in rows:
            if row.get("kind") != "progress":
                row["scenario"] = "incoming"
        self.assertEqual(self.check(m, rows), [])
        rows[0]["scenario"] = "edit-incoming"
        self.assertTrue(self.check(m, rows))

    def test_semantic_path_escape_even_when_rehashed(self):
        m, rows = self.fixture()
        inventory = json.loads((self.root / "inventory").read_text())
        inventory["source"] = "../outside.py"
        item = self.put("inventory", inventory)
        m["native_evidence"]["b"]["on"]["semantic"]["inventory"] = item
        run = m["runs"]["b"]["on"]
        receipt = json.loads((self.root / run["file"]).read_text())
        receipt["semantic_inventory_sha256"] = item["sha256"]
        m["runs"]["b"]["on"] = dict(self.put(run["file"], receipt), id="on")
        self.assertIn("unsafe or missing semantic fixture", self.check(m, rows)[0])

    def test_preparation_failure_propagates(self):
        m, rows = self.fixture()
        with patch("native_evidence.verify_preparation", return_value=["bad artifact"]):
            self.assertIn("bad artifact", validate_native_components(m, rows, self.root)[0])

    def test_malformed_semantic_outcome_is_not_a_deferred_opportunity(self):
        m, rows = self.fixture()
        with patch("native_evidence.verify_preparation", return_value=[]), \
             patch("native_evidence.verify_gate_artifacts", return_value=[]), \
             patch("native_evidence.native_records", return_value=([], [])), \
             patch("native_evidence.bind_submissions", return_value={"attempts": {}}), \
             patch("native_evidence.verify", return_value=([], [(1, "wrong document")])):
            self.assertIn("invalid or missing semantic outcome",
                          validate_native_components(m, rows, self.root)[0])

    def test_gate_failure_propagates(self):
        m, rows = self.fixture()
        with patch("native_evidence.verify_preparation", return_value=[]), \
             patch("native_evidence.verify_gate_artifacts", return_value=["missing raw gate"]):
            self.assertIn("missing raw gate", validate_native_components(m, rows, self.root)[0])

    def test_missing_or_changed_evidence(self):
        m, rows = self.fixture()
        for change in ("row", "plan", "trace", "latency", "gate", "fixture", "path",
                       "wire", "client", "contention", "duplicate", "scenario", "pair", "gate-check"):
            with self.subTest(change=change):
                bad, data = copy.deepcopy(m), copy.deepcopy(rows)
                if change == "row": data.pop(0)
                if change == "plan": bad["native_plan"]["b"]["on"][0]["scenario"] = "other"
                if change == "trace": bad["native_evidence"]["b"]["on"]["trace"]["sha256"] = "0" * 64
                if change == "latency": data[0]["latency_ms"] = 999
                if change == "gate": bad["native_preparation"]["manifest_sha256"] = "0" * 64
                if change == "fixture": bad["semantic_fixtures"]["b"]["kind"] = "cpp"
                if change == "path":
                    bad["native_evidence"]["b"]["on"]["semantic"]["inventory"]["sha256"] = "0" * 64
                if change == "wire": data[0]["wire_ms"] = 0
                if change == "client": data[0]["client_ms"] = 0
                if change == "contention": data[0]["contention"] = "none"
                if change == "duplicate": data.append(copy.deepcopy(data[0]))
                if change == "scenario": bad["native_plan"]["b"]["on"][0]["scenario"] = "stream"
                if change == "pair": data[0]["native_pair"] = 5
                if change == "gate-check": bad["gate_checks"]["functional"] = ["missing"]
                self.assertTrue(self.check(bad, data))


if __name__ == "__main__":
    unittest.main()
