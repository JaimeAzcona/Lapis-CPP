import json
import tempfile
import unittest
from pathlib import Path

from verify_gate_artifacts import _cadence, _validate, verify_gate_artifacts


class GateTests(unittest.TestCase):
    def test_recovery_requires_all_checks(self):
        session = ("[PASS] live timer copied named and untitled edits\n"
                   "[PASS] second instance skipped the live session\n"
                   "[PASS] IDE restored both Unicode buffers into a new session without a disk change\n"
                   "[PASS] normal exit discarded edits and removed only the session data\n")
        isolation = "".join(f"PASS {name} 2 checks, 1 ms\n"
                            for name in ("retry", "teardown", "cycles", "snapshot"))
        raw = {"session": session.encode(), "isolation": isolation.encode()}
        _validate("recovery", raw, "candidate", "prep")
        for line in session.splitlines(True):
            with self.subTest(line=line), self.assertRaises(ValueError):
                _validate("recovery", dict(raw, session=session.replace(line, "").encode()), "candidate", "prep")
        with self.assertRaises(ValueError):
            _validate("recovery", dict(raw, isolation=(isolation + "FAIL retry\n").encode()), "candidate", "prep")

    def test_cadence_boundaries(self):
        _cadence([{"qpc": "0"}, {"qpc": "20"}], 1000)
        for stamps in ((0,), (0, 21), (20, 20), (20, 19)):
            with self.subTest(stamps=stamps), self.assertRaises(ValueError):
                _cadence([{"qpc": str(n)} for n in stamps], 1000)

    def test_typing_needs_all_rounds_and_limits(self):
        meta = dict(candidate="c", preparation_manifest_sha256="p", ime="off",
                    rounds=5, keys_per_round=120)
        header = "Round,Mode,Ms,Qpc\n"
        rows = "".join(f"{n},{mode},1,{i}\n" for n in range(1, 6)
                       for mode in ("no-tab", "mid-build", "settled") for i in range(120))
        raw = {"run": json.dumps(meta).encode(), "keys": (header + rows).encode()}
        _validate("typing", raw, "c", "p")
        for bad in (rows.replace("1,mid-build,1,", "1,mid-build,9,"),
                    rows.splitlines(True)[1:]):
            text = bad if isinstance(bad, str) else "".join(bad)
            with self.assertRaises(ValueError):
                _validate("typing", dict(raw, keys=(header + text).encode()), "c", "p")
        with self.assertRaises(ValueError):
            _validate("typing", raw, "other", "p")

    def test_unbound_or_missing_preparation_rejected(self):
        with tempfile.TemporaryDirectory() as root:
            manifest = {"native_preparation": {"directory": ".", "manifest_sha256": "0" * 64,
                                                "steps_sha256": "0" * 64}}
            self.assertTrue(verify_gate_artifacts(Path(root), manifest))


if __name__ == "__main__":
    unittest.main()
