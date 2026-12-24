# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline only. All replies, times, run receipts and logs below are synthetic."""
from contextlib import redirect_stdout
from hashlib import sha256
from io import StringIO
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import report_isolation as gate


def response(lane, target, active, clock):
    if not active:
        return ["off", "off"] + [0] * 6
    if lane == "peer":
        size = (16 if target.startswith("16") else 8 if target.startswith("8")
                else 0.25 if target in ("256k", "delay40") else 2)
        files = 0 if target in ("2m-nested-two-roots", "2m-utf8", "8m-string") else 97
        items = 1 if target == "8m-string" else 1200
        size = int(size * 1048576)
    elif target in gate.STREAMS:
        return ["stream", "stream", 2, 5, 0, 7, 0, 0]
    elif target in gate.METHODS:
        items, files = {"closed-outline": (400, 1), "sized-incoming": (150, 10)}.get(target, (1, 1))
        return ["ok", "preempted", items * 128, items, files, clock, clock + 1, clock + 100]
    else:
        full = gate.full(lane)
        if lane.endswith("product"):
            items, files = 1400, 18
        elif target.endswith("references"):
            items, files = (2601, 42) if full else (600, 1) if lane == "live-c-0" else (601, 2)
        elif target.endswith("incoming"):
            items, files = (1300, 41) if full else (300, 1)
        elif target == "symbols" and lane == "live-py-0":
            items, files = 1300, 41
        else:
            items, files = 300, 1
        size = items * 128
    return ["ok", "preempted", size, items, files, clock, clock + 1, clock + 100]


def synthetic(root, lane="peer", variant="candidate", n=1, scenarios="256k", serial=1):
    uid = f"{serial:032x}"
    base = root / f"{lane}-{variant}-r{n}-{uid}"
    meta = dict(run=uid, set=lane, variant=variant, round=n, attempts=40,
                seed=serial, scenarios=scenarios, status="complete")
    selected = scenarios.split(",") if scenarios else gate.scenarios_of(lane)
    lines, log = [], []
    for scenario in selected:
        tick = "400 over2=0 over8=0 longest=0.20" if variant == "candidate" else "0 over2=0 over8=0 longest=0.00"
        log.append(f"slices {scenario} witness 400 over2=0 over8=0 longest=0.10 ticks {tick}")
        typing = scenario == "type"
        for target in gate.TYPE if typing else [scenario]:
            for attempt in range(1, 44):
                for op in ["type"] if typing else [c[1] for c in gate.cases(lane, [target])]:
                    for active in ([False] if variant == "m7" else [attempt % 2 == 0, attempt % 2 != 0]):
                        off = ("burst-off" if target.startswith("burst-") else
                               "edit-off" if target.startswith("edit-") else "off")
                        clock = 1000 * (len(lines) + 1)
                        a = response(lane, target, active, clock)
                        b = response(lane, target, active and target.endswith("two-roots"), clock)
                        for key in range(1, 6) if typing else [0]:
                            command = "type-first" if key == 1 else "type-next" if key else op
                            fg = clock + 10 + 25 * (attempt % 4) + key if active or key else 0
                            phase = 0 if lane == "peer" else (0, 2, 5, 15)[(attempt - 1) % 4]
                            wait = 0
                            if op == "diagnostics":  # 4 us in all, sent in each quarter of them
                                wait = 10 + serial * .00001 - .004
                                fg = clock + 5 + 10 * (attempt % 4) if active else 0
                            row = [uid, variant, n, len(lines)+1, target, target if active else off,
                                   command, attempt, key, phase, 10 + serial * .00001, 1, 2,
                                   3 if op in ("rename", "diagnostics") else 0, int(active),
                                   *a[:6], fg, *a[6:], *b, 1, *([""] * 7), -1, 1, wait]
                            lines.append(",".join(map(str, row)))
    log.extend([f"rows {len(lines)}", "DONE"])
    save(base, meta, lines, log)
    return base, meta, lines, log


def save(base, meta, lines, log):
    for ext, content in (("csv", lines), ("log", log)):
        raw = ("\n".join(content) + "\n").encode()
        base.with_suffix("." + ext).write_bytes(raw)
        meta[ext] = sha256(raw).hexdigest().upper()
    base.with_suffix(".json").write_text(json.dumps(meta), encoding="utf-8")


class Evidence(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def report(self, rounds=3):
        result = StringIO()
        with redirect_stdout(result):
            status = gate.report(self.root, rounds)
        return status, result.getvalue()

    def test_complete_and_near_threshold(self):
        serial = 0
        for n in range(1, 11):
            for lane in gate.LANES:
                for variant in gate.VARIANTS:
                    serial += 1
                    synthetic(self.root, lane, variant, n, "", serial)
            if n == 3:
                code, text = self.report()
                self.assertEqual(code, 1)
                self.assertIn("need 400+", text)
                self.assertNotIn("FAIL", text)
        code, text = self.report(10)
        self.assertEqual(code, 0, text[-2000:])

    def test_missing_duplicate_failed(self):
        self.assertIn("missing rounds", self.report()[1])
        synthetic(self.root)
        synthetic(self.root, serial=2)
        self.assertIn("duplicate round", self.report()[1])
        base, meta, lines, log = synthetic(self.root, n=2, serial=3)
        meta["status"] = "failed"
        save(base, meta, lines, log)
        self.assertIn("run failed", self.report()[1])
        meta["status"] = "complete"
        save(base, meta, lines, ["FAIL wrong result", *log])
        self.assertIn("failed log", self.report()[1])
        save(base, meta, lines, ["EXPERIMENT rename", *log])
        self.assertIn("experimental", self.report()[1])
        base.with_suffix(".csv").write_bytes(b"")
        self.assertIn("digest mismatch", self.report()[1])

    def test_replayed_round(self):
        _, _, first, _ = synthetic(self.root)
        base, meta, _, log = synthetic(self.root, n=2, serial=2)
        copied = [line.replace(f"{1:032x},candidate,1,", f"{2:032x},candidate,2,") for line in first]
        save(base, meta, copied, log)
        self.assertIn("replayed CSV", self.report()[1])

    def test_invalid_or_insufficient(self):
        base, meta, lines, log = synthetic(self.root, "live-cpp-1", scenarios="references")
        for index, change, reason in [
            (10, "nan", "invalid sample"), (12, "0", "unmeasured"), (15, "error", "bad graph"),
            (17, "1", "body size"), (18, "997", "incomplete answer"), (19, "7", "incomplete answer"),
            (21, "0", "missing wire"), (32, "0", "inconsistent pressure"), (33, "inf", "invalid sample"), (42, "3", "waiting time"),
            (3, "1", "sequence"), (7, "5", "duplicate or missing")
        ]:
            with self.subTest(index=index):
                changed = lines.copy()
                sample = lines[30].split(",")  # pressure, pair four
                sample[index] = change
                changed[30] = ",".join(sample)
                save(base, meta, changed, log)
                self.assertIn(reason, self.report()[1][:500])
        for cancelled in (False, True):
            changed = lines.copy()
            row = lines[30].split(",")
            row[14] = "0"
            if cancelled:
                row[15:20] = ["cancelled", "preempted", "50", "0", "0"]
            else:
                row[21] = row[23]
            changed[30] = ",".join(row)
            save(base, meta, changed, log)
            self.assertIn("insufficient overlap", self.report()[1][:500])

    def test_retry_until_first_qualifying_quota(self):
        base, meta, lines, log = synthetic(self.root)
        pair = [line.split(",") for line in lines[24:26]]
        for i, row in enumerate(pair):
            row[3], row[7] = str(len(lines) + 1), "44"
            lines.append(",".join(row))
        log[-2] = f"rows {len(lines)}"
        save(base, meta, lines, log)
        self.assertIn("after qualifying quota", self.report()[1])
        missed = lines[24].split(",")
        missed[14], missed[21] = "0", missed[23]
        lines[24] = ",".join(missed)
        save(base, meta, lines, log)
        _, _, _, stats = gate.load_run(base.with_suffix(".json"), 3, set(), set())
        sample = stats[("256k", "completion"), "on"]
        self.assertEqual((len(sample.latency), sample.skipped), (40, 1))

    def test_commands_in_blocks(self):
        base, meta, lines, log = synthetic(self.root)
        grouped = sorted((line.split(",") for line in lines), key=lambda row: row[6])
        for i, row in enumerate(grouped, 1):
            row[3] = str(i)
        save(base, meta, [",".join(row) for row in grouped], log)
        self.assertIn("commands in blocks", self.report()[1])

    def test_ticks_and_absent_slice(self):
        base, meta, lines, log = synthetic(self.root)
        save(base, meta, lines, [log[0].replace("0.20", "8.01"), *log[1:]])
        self.assertIn("exceeded 8 ms", self.report()[1])
        save(base, meta, lines, log[1:])
        self.assertIn("wrong slice", self.report()[1])


    def test_missing_quarter_and_tries(self):
        for n in (1, 2, 3):
            for serial, variant in enumerate(gate.VARIANTS):
                base, meta, lines, log = synthetic(self.root, "live-cpp-0", variant, n, "outline", 2 * n + serial)
                if variant == "candidate":
                    for i, line in enumerate(lines):
                        row = line.split(",")
                        if row[14] == "1":  # nothing after three quarters of the answer
                            row[21] = str(min(int(row[21]), int(row[20]) + 60))
                            lines[i] = ",".join(row)
                    save(base, meta, lines, log)
        text = self.report()[1]
        row = next(line for line in text.splitlines() if "| outline | hover |" in line)
        self.assertIn("nothing in quarter 4", row)
        self.assertIn("| 1.0 |", row)

    def test_diagnostics(self):
        base, meta, lines, log = synthetic(self.root, "live-py-0", scenarios="outline,stream,stream-free")
        load = lambda: gate.load_run(base.with_suffix(".json"), 3, set(), set())[3]
        stats = load()
        self.assertEqual(sorted(stats[("outline", "diagnostics"), "on"].phases), [0, 1, 2, 3])
        picks = [i for i, line in enumerate(lines) if ",diagnostics," in line and line.split(",")[14] == "1"
                 and int(line.split(",")[7]) > 3]
        at = {name: next(i for i in picks if lines[i].split(",")[4] == name) for name in ("outline", "stream", "stream-free")}

        def change(name, values):
            changed = lines.copy()
            row = lines[at[name]].split(",")
            for index, value in values.items():
                row[index] = value
            changed[at[name]] = ",".join(row)
            save(base, meta, changed, log)

        change("stream", {10: "10000"})  # kept, with its time
        sample = load()[("stream", "diagnostics"), "on"]
        self.assertEqual((sample.lost, len(sample.latency), max(sample.latency)), (1, 40, 10000))
        for name, values, reason in [
            ("stream", {10: "10001"}, "diagnostic timing"), ("stream", {42: "0"}, "diagnostic timing"),
            ("stream", {19: "1"}, "bad stream"), ("stream", {20: "0"}, "bad stream"),
            ("outline", {14: "0"}, "inconsistent pressure"), ("outline", {42: "11"}, "waiting time"),
            ("stream-free", {15: "ok"}, "bad stream"),
            ("outline", {15: "unsent"}, "unsent request"),
            ("outline", {14: "0", 15: "unsent", 16: "unsent", **dict.fromkeys((17, 18, 19, 20, 22, 23), "0")},
             "insufficient overlap")]:
            with self.subTest(name=name, values=values):
                change(name, values)
                self.assertIn(reason, self.report()[1])

    def test_lost_diagnostics_fail(self):
        lost = gate.Stats(latency=[10.0] * 119 + [10000.0], lost=1)
        fine = gate.Stats(latency=[10.0] * 120)
        for scenario, word in (("stream", "lost diagnostics"), ("stream-free", "diagnostic (none within")):
            result = StringIO()
            with redirect_stdout(result):
                self.assertEqual(gate.judge("live-py-0", (scenario, "diagnostics"), 3, (fine, fine, lost)), scenario == "stream")
            self.assertIn(word, result.getvalue())

    def test_named_methods(self):
        names = "definition,sized-incoming"
        base, meta, lines, log = synthetic(self.root, "live-c-1", scenarios=names)
        self.assertIn("invalid scenario selection", self.report()[1])
        result = StringIO()
        with redirect_stdout(result):
            self.assertEqual(gate.report(self.root, 3, tuple(names.split(","))), 1)
        text = result.getvalue()
        self.assertNotIn("json:", text)
        self.assertIn("live-cpp-1 ('sized-incoming', 'hover') m7 missing rounds [1, 2, 3]", text)
        self.assertNotIn("live-cpp-0 ('sized-incoming'", text)
        self.assertIn("live-c-1 ('definition', 'hover') on missing rounds [2, 3]", text)

    def test_truncated_and_edited(self):
        base, meta, lines, log = synthetic(self.root)
        save(base, meta, lines[:-1], log)
        self.assertIn("failed log", self.report()[1])
        save(base, meta, lines[:-8], [*log[:-2], f"rows {len(lines) - 8}", "DONE"])
        self.assertIn("missing or incomplete", self.report()[1])
        save(base, meta, lines, log[:-1])
        self.assertIn("incomplete", self.report()[1])
        save(base, meta, lines, log)
        path = base.with_suffix(".csv")
        path.write_bytes(path.read_bytes().replace(b",10.00001,", b",09.00001,", 1))
        self.assertIn("digest mismatch", self.report()[1])
        base.with_suffix(".json").unlink()
        self.assertIn("orphan evidence", self.report()[1])

    def dialog_run(self, variant, n, slow, serial):
        uid = f"{serial:032x}"
        base = self.root / f"dialog-peer-{variant}-r{n}-{uid}"
        meta = dict(run=uid, set="dialog-peer", variant=variant, round=n, attempts=100, status="complete")
        lines = []
        for i in range(1, 104):
            took = 51 if 3 < i <= 3 + slow else 30 + i / 100
            lines.append(",".join(map(str, [uid, variant, n, i, "rename-dialog", "off", "rename", i, 0, 0,
                                            took + 9, 1, 2, took, 0, *([0] * 27), 0])))
        save(base, meta, lines, ["EXPERIMENT rename-dialog", f"rows {len(lines)}", "DONE"])
        return base

    def test_dialogs(self):
        for n in (1, 2, 3):
            self.dialog_run("m7", n, 1, 2 * n)
            last = self.dialog_run("candidate", n, 4, 2 * n + 1)
        result = StringIO()
        with redirect_stdout(result):
            self.assertEqual(gate.dialogs(self.root, 3), 0)
        text = result.getvalue()
        self.assertIn("| candidate | 3 | 300 |", text)
        self.assertIn("| 12 | 12 | 4 4 4 |", text)
        self.assertIn("+3.00 points", text)
        self.assertAlmostEqual(gate.chance(4, 1400, 10, 1400), 0.0896, places=3)
        last.with_suffix(".json").unlink()
        with redirect_stdout(StringIO()):
            self.assertEqual(gate.dialogs(self.root, 3), 1)

    def test_memory(self):
        m = 1048576
        text = (f"memory case=8m-locations before={40 * m} peak={240 * m} after={60 * m} ws_before={50 * m} ws_peak={250 * m} "
                f"samples=100 gap_ms=6.000 large_most=1 stored=0 stored_at_peak=0 stored_peak=0\nstages received=1\n"
                f"load inbox_text={8 * m} inbox_cost={250 * m} frame={8 * m} skipped=0 rejected=0\noutcome 7 use(s) of area\n"
                f"process private_peak={240 * m} working_set_peak={250 * m}\nDONE\n")
        path = self.root / "8m-locations-r1.log"
        path.write_text(text)
        result = StringIO()
        with redirect_stdout(result):
            self.assertEqual(gate.memory(self.root, 3), 0)
        self.assertIn("| 200.0 | 250.0 | 0.80 |", result.getvalue())
        path.write_text(text.replace("gap_ms=6.000", "gap_ms=26.000"))
        with redirect_stdout(StringIO()):
            self.assertEqual(gate.memory(self.root, 3), 1)


if __name__ == "__main__":
    unittest.main()
