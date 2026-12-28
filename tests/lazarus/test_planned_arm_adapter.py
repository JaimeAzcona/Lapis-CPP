import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from planned_arm_adapter import expand_arm, expand_schedule, read_bound, verify_bundle, verify_subrun


def entries(base):
    result = []
    for op in ("passive-diagnostics", "deep-completion", "deep-definition", "deep-rename", "deep-diagnostics"):
        method = op.removeprefix("deep-")
        names = ["stream"] if op == "passive-diagnostics" else [base + "/" + method, "edit-" + base + "/" + method]
        for name in names:
            for pair in range(1, 24 if op == "passive-diagnostics" else 6):
                row = dict(scenario=name, operation=op, pair=pair, warmup=pair <= 3)
                if pair > 3:
                    row["attempt"] = pair - 3
                result.append(row)
    return result


class AdapterTests(unittest.TestCase):
    def test_expansion_and_unsupported(self):
        steps = expand_arm("py", "on", entries("incoming"))
        self.assertEqual([s["args"]["Scenarios"] for s in steps],
                         ["stream", "incoming", "edit-incoming", "edit-incoming"])
        self.assertTrue(all(s["supported"] for s in steps))
        self.assertTrue(steps[-1]["args"]["EditedDiagnostics"])
        self.assertEqual([len(s["entries"]) for s in steps], [23, 20, 15, 5])
        cpp = expand_arm("cpp-indexed", "m7", entries("references"))
        self.assertFalse(cpp[-1]["supported"])
        with self.assertRaisesRegex(ValueError, "does not support"):
            verify_subrun(".", cpp[-1], {})

    def test_reject_incomplete_and_cross_lane(self):
        rows = entries("incoming")
        with self.assertRaises(ValueError):
            expand_arm("py", "on", rows[:-1])
        with self.assertRaises(ValueError):
            expand_arm("cpp-indexed", "on", rows)
        with self.assertRaises(ValueError):
            expand_arm("py", "on", rows + rows[:1])

    def test_bound_paths_and_hashes(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "raw"
            path.write_bytes(b"test")
            digest = hashlib.sha256(b"test").hexdigest()
            self.assertEqual(read_bound(tmp, "raw", digest.upper()), b"test")
            with self.assertRaises(ValueError):
                read_bound(tmp, "raw", "0" * 64)
            with self.assertRaises(ValueError):
                read_bound(tmp, "../raw", digest)

    def test_schedule_and_bundle_order(self):
        plan = dict(blocks=[dict(id="b", stratum="py")],
                    schedule=[dict(block="b", arm=a, id=a) for a in ("m7", "off", "on")],
                    native_plan={"b": {a: entries("incoming") for a in ("m7", "off", "on")}})
        steps = expand_schedule(plan)
        self.assertEqual(len(steps), 12)
        self.assertEqual([s["sequence"] for s in steps], list(range(1, 13)))
        with self.assertRaisesRegex(ValueError, "inventory"):
            verify_bundle(".", steps, [])
        plan["schedule"].pop()
        with self.assertRaisesRegex(ValueError, "incomplete"):
            expand_schedule(plan)

    def test_subrun_requires_launch_binding_and_complete_csv(self):
        step = expand_arm("py", "on", entries("incoming"))[0]
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            run = "a" * 32
            def save(name, raw):
                (root / name).write_bytes(raw)
                return hashlib.sha256(raw).hexdigest()
            csv_data = "".join(f"{run},candidate,1,1,stream,off,diagnostics,{p},0,0,10\\n"
                               for p in range(1, 24)).replace("\\n", "\n").encode()
            trace_hash = save("x.lifecycle.jsonl", b"{}\n")
            work_hash = save("x.lifecycle.jsonl.work.jsonl", b"{}\n")
            csv_hash = save("x.csv", csv_data)
            log_hash = save("x.log", b"DONE\n")
            receipt = dict(run=run, status="complete", set="live-py-0", variant="candidate",
                           arm="graph-on", scenarios="stream", edited_diagnostics=False, attempts=20,
                           csv=csv_hash, log=log_hash, lifecycle=trace_hash, client_work=work_hash)
            h = save("x.json", json.dumps(receipt).encode())
            ledger = dict(args=step["args"], environment=step["environment"],
                          receipt=dict(file="x.json", sha256=h))
            def delivered(events, expected, identity):
                return [dict(identity=k, milliseconds=10) for k in expected]
            def scopes(work, trace, expected, identity):
                return [dict(identity=k, complete_client_coverage=False) for k in expected]
            def contention(trace, expected, identity):
                return [dict(identity=k, complete=False) for k in expected]
            with patch("planned_arm_adapter.verify_delivery", side_effect=delivered), \
                 patch("planned_arm_adapter.measure_client_work", side_effect=scopes), \
                 patch("planned_arm_adapter.classify_contention", side_effect=contention):
                result = verify_subrun(root, step, ledger)
                self.assertEqual(len(result["observations"]), 23)
                self.assertFalse(result["qualification_ready"])
                with self.assertRaisesRegex(ValueError, "launch"):
                    verify_subrun(root, step, dict(ledger, environment={}))
                (root / "x.csv").write_bytes(csv_data[:-1])
                with self.assertRaisesRegex(ValueError, "hash"):
                    verify_subrun(root, step, ledger)


if __name__ == "__main__":
    unittest.main()
