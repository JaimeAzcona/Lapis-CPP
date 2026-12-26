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
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import report_isolation as gate

EXE = "C:\\Program Files\\clangd.exe"
NODE = "C:\\Program Files\\node.exe"
PLAN = {lane: (3, 40, 3) for lane in gate.LANES}
SERVED = "servers starts=1 sessions=1 exe=" + EXE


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
        return ["stream", "stream", 2, 5, 0, 7, clock + 2000, clock + 4000]
    else:
        full = gate.full(lane)
        items, files = {"closed-outline": (400, 1), "sized-incoming": (150, 10), "definition": (1, 1), "prepare": (1, 1),
                        "outgoing": (1, 1)}.get(target, (300, 1))
        if lane.endswith("product"):
            items, files = 1400, 18
        elif target.endswith("references"):
            items, files = (2601, 42) if full else (600, 1) if lane == "live-c-0" else (601, 2)
        elif target in ("incoming", "edit-incoming"):
            items, files = (1300, 41) if full else (300, 1)
        elif target in ("symbols", "commands") and lane == "live-py-0":
            items, files = 1300, 41
        size = items * 128
    # The reply takes 5 ms. A live server's first byte comes after 4 of them, the peer's at once.
    return ["ok", "preempted", size, items, files, clock, clock + (1 if lane == "peer" else 40000), clock + 50000]


def sides(attempt):
    """Under the graph or not. After four attempts the next four turn the order round."""
    first = (attempt % 2 == 0) != ((attempt - 1) % 8 >= 4)
    return [first, not first]


def server_of(lane):
    return "pyright" if "live-py" in lane else "clangd"


def position(lane, variant, n):
    first = "m7" if (n + (lane in ("live-cpp-0", "live-c-1", "live-cpp-1-product"))) % 2 else "candidate"
    return 1 if variant == first else 2


def synthetic(root, lane="peer", variant="candidate", n=1, scenarios="256k", serial=1, slow=None):
    """slow: {(scenario, command): ms} is added under the graph."""
    uid = f"{serial:032x}"
    base = root / f"{lane}-{variant}-r{n}-{uid}"
    meta = dict(run=uid, set=lane, variant=variant, round=n, attempts=40, seed=serial, scenarios=scenarios, position=position(lane, variant, n),
                status="complete", program=variant, bench=variant * 2, manifest="",
                servername=f"peer-{variant}" if lane == "peer" else server_of(lane), server="")
    selected = scenarios.split(",") if scenarios else [s for s in gate.scenarios_of(lane) if s not in gate.METHODS]
    lines, log = [], []
    for scenario in selected:
        tick = "400 over2=0 over8=0 longest=0.20" if variant == "candidate" else "0 over2=0 over8=0 longest=0.00"
        if lane != "peer" and scenario not in gate.STREAMS:
            log.append(f"answer {scenario} ms=4.000 least=3.900 most=4.200")
        log.append(f"slices {scenario} witness 400 over2=0 over8=0 longest=0.10 ticks {tick}")
        typing = scenario == "type"
        for target in gate.TYPE if typing else [scenario]:
            for attempt in range(1, gate.quota(target, 40) + 4):
                for op in ["type"] if typing else [c[1] for c in gate.cases(lane, [target])]:
                    for active in ([False] if variant == "m7" else sides(attempt)):
                        off = ("burst-off" if target.startswith("burst-") else
                               "edit-off" if target.startswith("edit-") else "off")
                        clock = 100000 * (len(lines) + 1)
                        a = response(lane, target, active, clock)
                        b = response(lane, target, active and target.endswith("two-roots"), clock)
                        for key in range(1, 6) if typing else [0]:
                            command = "type-first" if key == 1 else "type-next" if key else op
                            took = 10 + serial * .00001 + (slow or {}).get((target, op), 0) * active
                            fg = clock + 5000 + 10000 * (attempt % 4) + key if active or key else 0
                            phase = 0 if lane == "peer" else (0, 2, 5, 15)[(attempt - 1) % 4]
                            wait = 0
                            if op == "diagnostics":  # 4 ms in all, sent in each quarter of them
                                wait = took - 4
                                fg = clock + 5000 + 10000 * (attempt % 4) if active else 0
                            stages = [""] * 7
                            if variant == "candidate" and not key:
                                stages = [.1, .2, took - .1, took - .1, took - .1, took - .1, took - .1]
                            row = [uid, variant, n, len(lines)+1, target, target if active else off,
                                   command, attempt, key, phase, took, 1, 2,
                                   3 if op in ("rename", "diagnostics") else 0, int(active),
                                   *a[:6], fg, *a[6:], *b, 1, *stages, 2, 1, wait,
                                   -1 if active else "", 1 if active else 0, 3, 1,
                                   20 if active and target in gate.STREAMS else ""]
                            lines.append(",".join(map(str, row)))
    log.extend([SERVED.replace(EXE, NODE) if "live-py" in lane else SERVED, f"rows {len(lines)}", "DONE"])
    save(base, meta, lines, log)
    return base, meta, lines, log


def write_json(path, value):
    path.write_text(json.dumps(value), encoding="utf-8")


def digest(path):
    return sha256(path.read_bytes()).hexdigest().upper()


def save(base, meta, lines, log):
    for ext, content in (("csv", lines), ("log", log)):
        if content is None:
            continue
        raw = ("\n".join(content) + "\n").encode()
        base.with_suffix("." + ext).write_bytes(raw)
        meta[ext] = sha256(raw).hexdigest().upper()
    write_json(base.with_suffix(".json"), meta)


def dialog_run(root, lane, variant, n, slow, serial):
    uid = f"{serial:032x}"
    base = root / f"{lane}-{variant}-r{n}-{uid}"
    meta = dict(run=uid, set=lane, variant=variant, round=n, attempts=140, status="complete", program=variant,
                bench="", manifest="", server="", servername="clangd" if "live" in lane else f"peer-{variant}")
    lines = []
    for i in range(1, 144):
        took = 51 if 3 < i <= 3 + slow else 30 + i / 100 + serial / 100000
        lines.append(",".join(map(str, [uid, variant, n, i, "rename-dialog", "off", "rename", i, 0, 0,
                                        took + 9, 1, 2, took, 0, *([0] * 27), 0, "", 0, 1, 1, ""])))
    save(base, meta, lines, ["EXPERIMENT rename-dialog", f"rows {len(lines)}", "DONE"])
    return base


def memory_run(root, case, serial, graph=8, left=1, gap=6, sampler="outside", peak_store=None, outcome="7 use(s) of area", rejected=0,
               size=8, variant="candidate"):
    m, uid, on = 1048576, f"{serial:032x}", case.endswith("-graph")
    peak, after, stored = 240 + graph * on, 60 + left * on, 16 * m * on
    log = [f"memory case={case} before={40 * m} peak={peak * m} after={after * m} ws_before={50 * m} ws_peak={250 * m} "
           f"samples=100 gap_ms={gap:.3f} sampler={sampler} bytes={size * m} large_most=1 stored={stored} "
           f"stored_at_peak={stored if peak_store is None else peak_store * m} stored_peak={stored}",
           "stages received=1", f"load inbox_text={8 * m} inbox_cost={250 * m} frame={8 * m} skipped=0 rejected={rejected}",
           f"outcome {outcome}", f"process private_peak={peak * m} working_set_peak={250 * m}", "DONE"]
    meta = dict(run=uid, set=case, variant=variant, round=1, status="complete", program="candidate", bench="", manifest="",
                servername="peer-candidate", server="")
    save(root / f"{case}-candidate-r1-{uid}", meta, None, log)


def files_runs(root, change=None):
    """As measure-files.ps1 leaves them. change(name, receipt, result) may alter one."""
    root.mkdir(exist_ok=True)
    serial = 0

    def write(name, text):  # only what differs from the last time, the folder is large
        if not (root / name).exists() or (root / name).read_text() != text:
            (root / name).write_text(text)
    for kind in ("cpp", "py"):
        for scenario in gate.FILES:
            for i, condition in enumerate(gate.CONDITIONS):
                name = f"{kind}-{scenario}-{condition}-r1"
                serial += 1
                result = dict(kind=kind, scenario=scenario, condition=condition, round=1, status="complete", failures=0,
                              ticks=[] if condition.startswith("m7") else [.1] * 9, stalls=[9],
                              **{op: [30 + i / 10 + serial / 100000] * 100 for op in gate.FILE_OPS})
                receipt = dict(run=name, commit="abc", changed=False, m7Commit=gate.CONTROL, m7="f1", candidate="f2", runner="r",
                               program="f1" if condition.startswith("m7") else "f2", windows="w", processors=1, status="complete",
                               servers=dict(clangd="clangd version 1 (x)", node="v1", pyright="1"))
                if change:
                    change(name, receipt, result)
                write(f"{name}.json", json.dumps(result))
                write(f"{name}.writer.log", name)
                write(f"{name}.manifest.json", json.dumps(dict(
                    receipt, result=receipt.get("result") or digest(root / f"{name}.json"), writer=digest(root / f"{name}.writer.log"))))


STEPS = ("memory", "ticks", "runs", "dialogs", "files-report", "report")


def campaign(root, slow=None):
    """A complete folder as qualify-isolation.ps1 leaves it when the last step runs."""
    serial = 0
    for lane in gate.LANES:
        named = [s for s in gate.METHODS if s in gate.scenarios_of(lane)]
        for n in range(1, gate.ENOUGH[lane][0] + 1):
            for scenarios in ["", ",".join(named)] if named else [""]:
                for variant in gate.VARIANTS:
                    serial += 1
                    synthetic(root, lane, variant, n, scenarios, serial, slow if lane == "live-cpp-0" else None)
    for name in ("dialog", "memory", "steps", "bench", "logs", "aside"):
        (root / name).mkdir()
    for lane in gate.DIALOGS:
        for n in range(1, 11):
            for variant in gate.VARIANTS:
                serial += 1
                dialog_run(root / "dialog", lane, variant, n, 0, serial)
    for case in [*gate.MEMORY, *(c + "-graph" for c in gate.MEMORY), *gate.MEMORY_ALONE]:
        serial += 1
        memory_run(root / "memory", case, serial)
    base, meta, lines, log = synthetic(root / "steps", scenarios="", serial=serial + 1)
    meta["program"], meta["servername"] = "candidate-steps", "peer-candidate-steps"
    save(base, meta, lines, [*(f"EXPERIMENT {s} qpc_hz=1\nstep 1 2" for s in gate.PEER), *log])
    for name in ("m7", "off", "graph"):
        (root / f"trace-{name}.txt").write_text("didOpen\n" * 200)
        (root / f"trace-{name}.log").write_text("DONE\n")
    (root / "aside" / "left.csv").write_text("of a step that was cut off")
    benches = {}
    for name in ("m7", "candidate", "candidate-steps", "files-m7", "files-candidate"):
        (root / "bench" / f"{name}.exe").write_text(name)
        benches[name] = digest(root / "bench" / f"{name}.exe")
    def genuine(name, receipt, result):
        receipt.update(m7=benches["files-m7"], candidate=benches["files-candidate"])
        receipt["program"] = receipt["m7" if "-m7" in name else "candidate"]
    files_runs(root / "files", genuine)
    (root / "logs" / "60-files-report.log").write_text("| table |\nACCEPTED\n")
    trees = dict(source_tree="s", tests_tree="t", scripts_tree="c")
    program = lambda path, value: dict(path=path, version="1", hash=value)
    write_json(root / "plan.json", dict(
        others_most=10, lanes={lane: dict(rounds=r, attempts=a, first=r) for lane, (r, a) in gate.ENOUGH.items()},
        steps=[dict(name=name) for name in STEPS]))
    write_json(root / "manifest.json", dict(
        plan=digest(root / "plan.json"), commit="abc", **trees, m7_commit=gate.CONTROL, m7_tree="m", windows="Windows", processor="CPU", power="mains",
        fpc="3.2.2", python="3", hidden_desktop="h", benches=benches,
        servers=dict(clangd=program(EXE, "CC"), node=program(NODE, "NN"), pyright=program("p.js", "PP")),
        regressions=dict(result="ALL PASSED", trees=["s", "t", "c"])))
    sign(root)


def sign(root):
    """Receipts and steps for the files as they are now."""
    manifest = digest(root / "manifest.json")
    text = json.loads((root / "manifest.json").read_text())
    servers = {"clangd": "CC", "pyright": "PP", **{f"peer-{k}": v for k, v in text["benches"].items()}}
    for path in root.rglob("*.json"):
        meta = json.loads(path.read_text())
        if "servername" in meta:
            meta.update(manifest=manifest, bench=text["benches"][meta["program"]], server=servers[meta["servername"]])
            write_json(path, meta)
    where = {"memory": "memory", "steps": "ticks", "dialog": "dialogs", "files": "files-report", "logs": "files-report"}
    files = {name: {} for name in ("preparation", *STEPS)}
    for path in root.rglob("*"):
        name = path.relative_to(root).as_posix()
        if path.is_file() and name not in ("plan.json", "manifest.json", "steps.jsonl") and not name.startswith("aside/"):
            part = "preparation" if name.startswith(("trace-", "bench/")) else where.get(name.split("/")[0], "runs")
            files[part][name] = digest(path)
    records = []
    for i, name in enumerate(["preparation", *STEPS[:-1]]):
        records.append(dict(event="begin", step=i, name=name))
        records.append(dict(event="end", step=i, name=name, exit=0, valid=True, files=files[name], load_mean=i,
                            load_others=1.5, left_running=0, left_names="", others=[]))
    (root / "steps.jsonl").write_text("".join(json.dumps(r) + "\n" for r in records))


def printed(call, *arguments):
    result = StringIO()
    with redirect_stdout(result):
        value = call(*arguments)
    return value, result.getvalue()


class Whole(unittest.TestCase):
    """The whole campaign: only here the result can be 0 or 3."""

    @classmethod
    def setUpClass(cls):
        tmp = TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.root = Path(tmp.name)
        campaign(cls.root)

    def change(self, path, new):
        before = path.read_bytes()
        self.addCleanup(path.write_bytes, before)
        if new is None:
            path.unlink()
        else:
            path.write_text(new) if isinstance(new, str) else path.write_bytes(new)

    def change_json(self, name, *keys, value):
        path = self.root / name
        whole = json.loads(path.read_text())
        part = whole
        for key in keys[:-1]:
            part = part[key]
        part[keys[-1]] = value
        self.change(path, json.dumps(whole))

    def problems(self):
        return "\n".join(gate.read_origin(self.root, None)[3])

    def test_complete(self):
        code, text = printed(gate.report, self.root)
        self.assertEqual(code, 0, text[-3000:])
        self.assertIn("does not open the gate by itself", text)
        self.assertIn("Files changed by other programs", text)  # what is not covered
        self.assertIn("| live-cpp-0 | textDocument/documentSymbol | eligible | - |", text)
        self.assertNotIn("not eligible", text)
        self.assertNotIn("FAIL", text)

    def slow_method(self, extra, expected, words, where="live-cpp-0", case=("outline", "definition"), arm="on", change=None):
        """Another campaign, in which one command waits, normally for the graph."""
        def slowed(directory, name, *rest):
            lane, variant, n, stats, ticks = load(directory, name, *rest)
            if lane == where and (case, arm) in stats:
                sample = stats[case, arm]
                sample.latency = [v + extra for v in sample.latency]
                if change:
                    change(sample, n)
            return lane, variant, n, stats, ticks
        load = gate.load_run
        with mock.patch.object(gate, "load_run", slowed):
            code, text = printed(gate.report, self.root)
        self.assertEqual(code, expected, text[-3000:])
        for word in words:
            self.assertIn(word, text)
        return text

    def test_delayed_peer(self):
        """Shown by the handoff, asked for by the contract: over a limit it needs a ruling."""
        need = "RULING NEEDED peer delay40 hover: "
        text = self.slow_method(40, 4, [need + "over limit. p95 M7/off/on 10.0/10.0/50.0 ms, increase 40.0 where 20.0 is allowed",
                                        "shown only, never judged, needs a ruling: over limit", "Result 4"], "peer", ("delay40", "hover"))
        self.assertTrue(text.split("## Verdict")[1].strip().startswith(need))
        self.slow_method(0, 4, [need + "stall."], "peer", ("delay40", "hover"), change=lambda s, n: setattr(s, "worst", 900))

    def test_changed_files_belong_to_the_verdict(self):
        log = self.root / "logs" / "60-files-report.log"
        lines = (self.root / "steps.jsonl").read_text()
        for text in ("REFUSED cpp-save-r1: a message was lost\nREFUSED\n", "REFUSED one\nACCEPTED\n", "| table |\n", None):
            self.change(log, text)
            code, out = printed(gate.report, self.root)
            self.assertEqual(code, 1)
            self.assertIn("FAIL files/measure-files.ps1 did not accept the results", out)
            self.doCleanups()
        self.assertEqual((self.root / "steps.jsonl").read_text(), lines)
        slow = mock.patch.object(gate, "files", lambda *_: ([], ["cpp save hover: 30 ms slower"], []))
        near = mock.patch.object(gate, "files", lambda *_: ([], [], ["files cpp save hover: near"]))
        for patch, expected, words in ((slow, 1, "FAIL files: cpp save hover: 30 ms slower"), (near, 4, "RULING NEEDED files cpp save hover: near")):
            with patch:
                code, out = printed(gate.report, self.root)
            self.assertEqual(code, expected)
            self.assertIn(words, out.split("## Verdict")[1])

    def test_waits_in_warmups(self):
        words = "outline definition (2 wait(s) over 50 ms in warm-ups that no control had)"
        self.slow_method(0, 3, [words], change=lambda s, n: setattr(s, "cold", (0, 0, 2, 0)[n]))
        self.slow_method(0, 0, [], arm="off", change=lambda s, n: setattr(s, "cold", 1))

    def test_method_not_eligible(self):
        self.slow_method(60, 3, ["| live-cpp-0 | textDocument/documentSymbol | not eligible | outline definition (over limit) |",
                                 "| live-cpp-0 | workspace/symbol | eligible | - |",
                                 "| live-cpp-1 | textDocument/documentSymbol | eligible | - |",
                                 "**This does not open the gate.** The contract requires a review"])

    def without_overlap(self, expected, words, change=None, others=None, where="live-cpp-1", tries=12):
        """Hardly any attempt of one live lane met a request."""
        def fewer(directory, name, *rest):
            lane, variant, n, stats, ticks = load(directory, name, *rest)
            case = ("stream", "diagnostics"), "on"
            if lane == where and case in stats:
                sample = stats[case]
                sample.others, sample.latency = sample.latency[2:] * tries, sample.latency[:2]
                if change:
                    change(sample)
            if others and lane == "live-cpp-0" and (others, "on") in stats:
                stats[others, "on"].latency = [v + 60 for v in stats[others, "on"].latency]
            return lane, variant, n, stats, ticks
        load = gate.load_run
        with mock.patch.object(gate, "load_run", fewer):
            code, text = printed(gate.report, self.root)
        self.assertEqual(code, expected, text[-3000:])
        for word in words:
            self.assertIn(word, text)
        return text

    def test_ruling(self):
        """No evidence is no pass: a code of its own, and first in the verdict."""
        need = "RULING NEEDED live-cpp-1 stream diagnostics: no overlap, not evidence: a request came between in 6 of 1374 attempts"
        text = self.without_overlap(4, [need, "Result 4: no row failed", "open rulings: 1",
                                        "| live-cpp-1 | short requests at the pace of the product | ruling needed | stream diagnostics (no overlap",
                                        "in 960 of 960 counted attempts, but with the pauses of the test bench", "All of them passed."])
        verdict = text.split("## Verdict")[1].strip()
        self.assertTrue(verdict.startswith(need), verdict[:300])
        self.assertNotIn("live-cpp-0 stream diagnostics: no overlap", text)
        # What is slow, stalls or never comes still fails.
        for change, word in ((lambda s: s.others.__setitem__(slice(0, 60), [90.0] * 60), "over limit"),
                             (lambda s: setattr(s, "worst", 51), "stall"), (lambda s: setattr(s, "lost", 1), "lost diagnostics")):
            with self.subTest(word=word):
                self.without_overlap(3, [need, f"not eligible | stream diagnostics ({word})"], change)
        self.without_overlap(3, [need, "Result 3"], others=("outline", "definition"))
        self.without_overlap(4, ["RULING NEEDED live-py-0 stream diagnostics: no overlap, not evidence: a request came between in 6 of 348",
                                 "The product sends Pyright no request between"], where="live-py-0", tries=3)

    def test_near_the_limit(self):
        self.slow_method(17, 1, ["| live-cpp-0 | textDocument/documentSymbol | undecided | outline definition (undecided within 5 ms of the limit: over limit) |",
                                 "-Repeat live-cpp-0"])
        # The limit between M7 and graph off is near, but the graph fails clearly.
        text = self.slow_method(18, 1, ["-Repeat live-cpp-0"], arm="off")
        self.assertIn("textDocument/documentSymbol | undecided | outline definition (undecided within 5 ms of the limit: slower than M7", text)

    def test_steps(self):
        self.assertEqual(self.problems(), "")
        path = self.root / "steps.jsonl"
        lines = path.read_text().splitlines()

        def with_end(**changes):
            record = json.loads(lines[5]) | changes
            return "\n".join([*lines[:5], json.dumps(record), *lines[6:]])
        for text, words in ((with_end(exit=1), "step 2 ticks failed with exit code 1"),
                            (with_end(valid=False, why="the machine slept"), "step 2 ticks did not end"),
                            ("\n".join(lines[:5] + lines[6:]), "step 2 ticks did not end"),
                            ("\n".join(lines + lines[-1:]), "a step ended twice"),
                            ("\n".join(lines[:2] + lines[4:6] + lines[2:4] + lines[6:]), "out of order"),
                            (with_end(name="memory"), "is not that of the plan"),
                            (with_end(load_others=10.1), "other work took 10.1% of the machine during step 2 ticks, more than 10"),
                            (with_end(load_others=None), "steps.jsonl"),
                            (with_end(left_running=1, left_names="clangd 7"), "step 2 ticks left 1 process(es) running: clangd 7"),
                            (with_end(others=["fpc 8"]), "other work beside step 2 ticks: fpc 8"),
                            (None, "steps.jsonl")):
            with self.subTest(words=words):
                path.write_text("\n".join(lines))
                self.change(path, text)
                self.assertIn(words, self.problems())
        for code, words in ((4, ""), (3, ""), (2, "report failed with exit code 2")):  # an earlier report
            end = dict(event="end", step=6, name="report", exit=code, valid=True, files={}, load_others=50, left_running=0, others=[])
            path.write_text("\n".join([*lines, json.dumps(end)]))
            self.assertEqual(self.problems(), words and "step 6 " + words)
        path.write_text("\n".join(lines) + '\n{"event": "beg')  # power was lost
        self.assertEqual(self.problems(), "")
        path.write_text("\n".join(lines))
        run = next(self.root.glob("live-c-0-m7-r1-*.csv"))
        self.change(run, run.read_bytes() + b"1")
        self.assertIn("changed after its step", self.problems())
        run.unlink()
        self.assertIn(f"{run.name} is missing", self.problems())
        self.change(self.root / "trace-off.txt", "didOpen\n" * 199 + "didClose\n")
        self.assertIn("the editor's traffic differs", self.problems())
        extra = self.root / "dialog" / "more.csv"
        extra.write_text("")
        self.addCleanup(extra.unlink)
        self.assertIn("dialog/more.csv belongs to no step", self.problems())

    def test_manifest_and_plan(self):
        for keys, value, words in ((("m7_commit",), "abc", "not the finished M7"),
                                   (("regressions", "result"), "1 FAILED", "regressions: 1 FAILED"),
                                   (("regressions", "trees"), ["s", "x", "c"], "another state"),
                                   (("benches", "m7"), "00", "not the one of the manifest"),
                                   (("plan",), "00", "plan.json is not the plan of the manifest"),
                                   (("servers", "node", "version"), "", "no node"), (("windows",), "", "no windows")):
            with self.subTest(keys=keys):
                self.change_json("manifest.json", *keys, value=value)
                self.assertIn(words, self.problems())
                self.doCleanups()
        for lane, key, value in (("peer", "rounds", 3), ("live-py-0", "rounds", 11), ("live-c-1", "attempts", 39),
                                 ("live-c-0", "first", 2)):
            with self.subTest(lane=lane):
                self.change_json("plan.json", "lanes", lane, key, value=value)
                self.assertIn("plan.json is not the plan of the manifest", self.problems())
                self.change_json("manifest.json", "plan", value=digest(self.root / "plan.json"))
                self.assertIn(f"the plan has too little of {lane}", self.problems())
                self.doCleanups()
        self.change_json("plan.json", "others_most", value=11)
        self.change_json("manifest.json", "plan", value=digest(self.root / "plan.json"))
        self.assertIn("the plan allows too much other work", self.problems())
        self.doCleanups()
        self.change(self.root / "manifest.json", None)
        self.assertIn("manifest.json", self.problems())

    def test_extended_plan(self):
        """More rounds may be added to the plan that the manifest knows, nothing else."""
        first = self.root / "plan-first.json"
        first.write_bytes((self.root / "plan.json").read_bytes())
        self.addCleanup(first.unlink)
        origin = gate.read_manifest(self.root)
        more = json.loads(first.read_text())
        more["steps"].append(dict(name="report-2"))
        more["lanes"]["live-c-0"]["rounds"] = 10

        def read(*keys, value=None):
            text = json.loads(json.dumps(more))
            part = text
            for key in keys[:-1]:
                part = part[key]
            if keys:
                part[keys[-1]] = value
            self.change(self.root / "plan.json", json.dumps(text))
            return gate.read_plan(self.root, self.root / "plan.json", origin)
        self.assertEqual(read()["lanes"]["live-c-0"]["rounds"], 10)
        for keys, value in ((("lanes", "live-c-0", "first"), 10), (("lanes", "peer", "attempts"), 41), (("lanes", "peer", "rounds"), 9),
                            (("others_most",), 9), (("steps", 0, "name"), "other")):
            with self.subTest(keys=keys), self.assertRaisesRegex(ValueError, "changed, not extended"):
                read(*keys, value=value)
        first.write_text(json.dumps(more))
        with self.assertRaisesRegex(ValueError, "plan-first.json is not the plan"):
            read()

    def test_origin_of_a_run(self):
        origin = gate.read_manifest(self.root)
        path = next(self.root.glob("live-py-0-candidate-r1-*.json"))
        for key, value, words in (("bench", "00", "another program"), ("server", "00", "another server"),
                                  ("manifest", "00", "another manifest")):
            with self.subTest(key=key):
                gate.load_run(path, PLAN, set(), set(), origin)
                self.change_json(path.name, key, value=value)
                with self.assertRaisesRegex(ValueError, words):
                    gate.load_run(path, PLAN, set(), set(), origin)
                self.doCleanups()
        # Everything is genuine, but it does not belong to this run.
        for name, changes in (("live-py-0-m7-r1-*", dict(program="candidate", bench=origin["benches"]["candidate"])),
                              ("live-py-0-candidate-r1-*", dict(program="m7", bench=origin["benches"]["m7"])),
                              ("live-py-0-candidate-r1-*", dict(program="candidate-steps", bench=origin["benches"]["candidate-steps"])),
                              ("peer-candidate-r1-*", dict(servername="clangd", server="CC")),
                              ("live-py-0-candidate-r1-*", dict(servername="clangd", server="CC")),
                              ("peer-candidate-r1-*", dict(servername="peer-m7", server=origin["benches"]["m7"]))):
            run = next(self.root.glob(name + ".json"))
            with self.subTest(changes=changes):
                for key, value in changes.items():
                    self.change_json(run.name, key, value=value)
                with self.assertRaisesRegex(ValueError, "was made by"):
                    gate.load_run(run, PLAN, set(), set(), origin)
                self.doCleanups()
        steps = next((self.root / "steps").glob("*.json"))
        for key, value in dict(program="candidate", servername="peer-candidate", bench=origin["benches"]["candidate"],
                               server=origin["servers"]["peer-candidate"]).items():
            self.change_json("steps/" + steps.name, key, value=value)
        self.assertIn("was made by", "".join(gate.ticks(self.root / "steps", origin)[0]))
        origin["paths"]["pyright"] = "c:\\other\\node.exe"
        with self.assertRaisesRegex(ValueError, "another server was started"):
            gate.load_run(path, PLAN, set(), set(), origin)


class Evidence(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def report(self):
        """The findings about runs. Everything else is missing here."""
        code, text = printed(gate.report, self.root)
        self.assertEqual(code, 1)
        return "\n".join(line for line in text.splitlines() if line.startswith("FAIL"))

    def load(self, base):
        return gate.load_run(base.with_suffix(".json"), PLAN, set(), set())[3]

    def test_empty(self):
        text = self.report()
        for word in ("plan.json", "manifest.json", "steps.jsonl", "traces", "peer ('256k', 'hover') on missing rounds",
                     "live-py-0 ('commands', 'other-root') m7 missing rounds [1, 2, 3]", "steps/no runs",
                     "dialog-live-cpp-0 candidate missing rounds", "missing cases 32m-locations, "):
            self.assertIn(word, text)

    def test_missing_duplicate_failed(self):
        synthetic(self.root)
        synthetic(self.root, serial=2)
        self.assertIn("duplicate round", self.report())
        base, meta, lines, log = synthetic(self.root, n=2, serial=3)
        meta["status"] = "failed"
        save(base, meta, lines, log)
        self.assertIn("run failed", self.report())
        meta["status"] = "complete"
        for first, words in (("FAIL wrong result", "failed log"), ("EXPERIMENT rename", "experimental"),
                             (SERVED, "no count of server starts")):
            save(base, meta, lines, [first, *log])
            self.assertIn(words, self.report())
        for served, words in (("servers starts=2 sessions=1 exe=x", "2 server starts for 1 sessions"),
                              ("servers starts=0 sessions=0 exe=x", "0 server starts")):
            save(base, meta, lines, [served if s == SERVED else s for s in log])
            self.assertIn(words, self.report())
        base.with_suffix(".csv").write_bytes(b"")
        self.assertIn("digest mismatch", self.report())

    def test_replayed_round(self):
        _, _, first, _ = synthetic(self.root)
        base, meta, _, log = synthetic(self.root, n=2, serial=2)
        copied = [line.replace(f"{1:032x},candidate,1,", f"{2:032x},candidate,2,") for line in first]
        save(base, meta, copied, log)
        self.assertIn("replayed CSV", self.report())

    def refuse(self, base, meta, lines, log, at, changes):
        """One changed row must be found. at is its number, changes the columns."""
        for values, reason in changes:
            with self.subTest(values=values):
                changed = lines.copy()
                row = lines[at].split(",")
                for index, value in values.items():
                    row[index] = value
                changed[at] = ",".join(row)
                save(base, meta, changed, log)
                with self.assertRaisesRegex(ValueError, reason):
                    self.load(base)

    def test_invalid_or_insufficient(self):
        base, meta, lines, log = synthetic(self.root, "live-cpp-1", scenarios="references")
        self.load(base)
        row = lines[30].split(",")  # pressure, pair four
        self.refuse(base, meta, lines, log, 30, [
            ({10: "nan"}, "invalid sample"), ({12: "0"}, "unmeasured"), ({15: "error"}, "bad graph"),
            ({17: "1"}, "body size"), ({18: "997"}, "incomplete answer"), ({19: "7"}, "incomplete answer"),
            ({21: "0"}, "missing wire"), ({32: "0"}, "inconsistent pressure"), ({33: "inf"}, "invalid sample"),
            ({42: "3"}, "waiting time"), ({3: "1"}, "sequence"), ({7: "5"}, "duplicate or missing"),
            ({14: "0", 21: row[23]}, "insufficient overlap"),
            ({14: "0", 15: "cancelled", 18: "0", 19: "0"}, "insufficient overlap"),
            # The answer had already begun to arrive.
            ({21: row[22]}, "inconsistent pressure"), ({14: "0", 21: row[22]}, "insufficient overlap"),
            # Seconds instead of milliseconds.
            ({10: "0.01"}, "shown before the answer came"), ({34: ""}, "no times of the editor's request")])

    def test_two_clocks(self):
        base, meta, lines, log = synthetic(self.root)
        sent = int(lines[24].split(",")[21])
        # The peer answers the editor after the whole reply, here 20 ms later than 10 ms after the question.
        self.refuse(base, meta, lines, log, 24, [({23: str(sent + 200000)}, "times of two clocks disagree")])

    def test_waits(self):
        """Only a wait that ended before graph work began may be left out."""
        base, meta, lines, log = synthetic(self.root, "live-cpp-0", scenarios="outline")
        at = next(i for i, s in enumerate(lines) if ",rename,4,0," in s and s.split(",")[14] == "1")

        def longest(values, arm="on", row=at):
            changed = lines.copy()
            cells = lines[row].split(",")
            for index, value in values.items():
                cells[index] = value
            changed[row] = ",".join(cells)
            save(base, meta, changed, log)
            sample = self.load(base)[("outline", "rename"), arm]
            return sample.worst, sample.longest, sample.apart
        before = {11: "70", 40: "2", 45: "72", 44: "9"}  # 2 to 72 ms after the command
        self.assertEqual(longest({**before, 43: "72"}), (9, 70, 1))
        self.assertEqual(longest({**before, 43: "71", 44: "70"}), (70, 70, 0))
        self.assertEqual(longest({**before, 43: "72", 46: "0"}), (70, 70, 0))  # an earlier answer was under way
        self.assertEqual(longest({11: "70", 40: "2", 45: "72"}, "off", at - 1 if at % 2 else at + 1)[0], 70)
        self.refuse(base, meta, lines, log, at, [
            ({**before, 43: "71"}, "graph work is missing"), ({**before, 43: ""}, "no begin of the graph's work"),
            ({**before, 45: "71"}, "end of the longest wait"), ({**before, 46: "2"}, "end of the longest wait")])

    def test_retry_until_first_qualifying_quota(self):
        base, meta, lines, log = synthetic(self.root)
        pair = [line.split(",") for line in lines[24:26]]
        for i, row in enumerate(pair):
            row[3], row[7] = str(len(lines) + 1), "44"
            lines.append(",".join(row))
        log[-2] = f"rows {len(lines)}"
        save(base, meta, lines, log)
        self.assertIn("after qualifying quota", self.report())
        missed = lines[24].split(",")
        missed[14], missed[21], missed[10] = "0", missed[23], "77"
        lines[24] = ",".join(missed)
        save(base, meta, lines, log)
        sample = self.load(base)[("256k", "completion"), "on"]
        self.assertEqual((len(sample.latency), sample.skipped, sample.others), (40, 1, [77]))

    def test_quarters(self):
        """The bench goes on until each quarter of a server's work was hit often enough."""
        base, meta, lines, log = synthetic(self.root, "live-cpp-0", scenarios="outline")
        fewer = lines.copy()
        kept = 0
        for i, line in enumerate(lines):
            row = line.split(",")
            if row[6] == "hover" and row[14] == "1" and int(row[7]) > 3 and int(row[21]) - int(row[20]) > 30000:
                kept += 1
                if kept > 3:
                    row[21] = str(int(row[20]) + 5000)
                    fewer[i] = ",".join(row)
        again = [line.split(",") for line in fewer[36:46]]
        for row in again:
            row[3], row[7] = str(len(fewer) + 1), "44"
            fewer.append(",".join(row))
        hover = [row for row in again if row[6] == "hover"]
        save(base, meta, lines + [",".join(row) for row in hover], [*log[:-2], f"rows {len(lines) + len(hover)}", "DONE"])
        with self.assertRaises(ValueError):
            self.load(base)
        for row in hover:  # allowed, because the last quarter was hit three times only
            row[3] = str(len(lines) + 1 + hover.index(row))
        save(base, meta, fewer[:len(lines)] + [",".join(row) for row in hover], [*log[:-2], f"rows {len(lines) + len(hover)}", "DONE"])
        self.assertEqual(len(self.load(base)[("outline", "hover"), "on"].latency), 41)

    def test_commands_in_blocks(self):
        base, meta, lines, log = synthetic(self.root)
        grouped = sorted((line.split(",") for line in lines), key=lambda row: row[6])
        for i, row in enumerate(grouped, 1):
            row[3] = str(i)
        save(base, meta, [",".join(row) for row in grouped], log)
        self.assertIn("commands in blocks", self.report())

    def test_ticks_and_absent_slice(self):
        base, meta, lines, log = synthetic(self.root)
        save(base, meta, lines, [log[0].replace("over8=0 longest=0.20", "over8=1 longest=8.01"), *log[1:]])
        self.assertIn("invalid slice counts", self.report())
        # One slow tick fails the gate, but the run stays in the tables.
        save(base, meta, lines, [log[0].replace("over2=0 over8=0 longest=0.20", "over2=1 over8=1 longest=8.01"), *log[1:]])
        text = self.report()
        self.assertIn("peer round 1, 256k: 1 graph tick(s) exceeded 8 ms, longest 8.0", text)
        self.assertIn("peer ('256k', 'hover') on missing rounds [2, 3,", text)
        save(base, meta, lines, log[1:])
        self.assertIn("wrong slice", self.report())

    def test_diagnostics(self):
        base, meta, lines, log = synthetic(self.root, "live-py-0", scenarios="outline,stream,stream-free")
        stats = self.load(base)
        self.assertEqual(sorted(stats[("outline", "diagnostics"), "on"].phases), [0, 1, 2, 3])
        self.assertEqual(len(stats[("stream-free", "diagnostics"), "on"].latency), gate.FREE)
        self.assertEqual(stats[("stream", "diagnostics"), "on"].turns, [20] * 40)
        picks = [i for i, line in enumerate(lines) if ",diagnostics," in line and line.split(",")[14] == "1"
                 and int(line.split(",")[7]) > 3]
        at = {name: next(i for i in picks if lines[i].split(",")[4] == name) for name in ("outline", "stream", "stream-free")}
        changed = lines.copy()
        row = lines[at["stream"]].split(",")
        row[10], row[42] = "10000", "9000"  # kept, with its time
        changed[at["stream"]] = ",".join(row)
        save(base, meta, changed, log)
        sample = self.load(base)[("stream", "diagnostics"), "on"]
        self.assertEqual((sample.lost, len(sample.latency), max(sample.latency)), (1, 40, 10000))
        self.refuse(base, meta, lines, log, at["stream"], [
            ({10: "10001"}, "diagnostic timing"), ({42: "0"}, "waiting time"), ({19: "1"}, "bad stream"),
            ({20: "0"}, "bad stream"), ({17: "9"}, "bad stream"), ({17: "0"}, "bad stream"),
            ({23: "0"}, "bad stream"), ({23: str(int(lines[at["stream"]].split(",")[21]) + 20)}, "bad stream"),
            # The diagnostic came before any request, or one was started but not yet written.
            ({17: "0", 22: "0"}, "inconsistent pressure"), ({17: "0", 22: "0", 14: "0"}, "insufficient overlap"),
            ({22: "0"}, "inconsistent pressure"), ({22: "0", 14: "0"}, "insufficient overlap"),
            ({22: lines[at["stream"]].split(",")[23]}, "inconsistent pressure")])
        # The whole answer was there before the change, which was sent 4 ms before the end.
        row = lines[at["outline"]].split(",")
        changed = int(row[21]) - 40000
        before = {20: str(changed - 9000), 22: str(changed - 5000)}
        self.refuse(base, meta, lines, log, at["outline"], [
            ({**before, 23: str(changed)}, "inconsistent pressure"),
            ({**before, 23: str(changed), 14: "0"}, "insufficient overlap"),
            ({**before, 23: str(changed + 1), 14: "0"}, "inconsistent pressure")])
        self.refuse(base, meta, lines, log, at["outline"], [
            ({14: "0"}, "inconsistent pressure"), ({42: "11"}, "waiting time"), ({15: "unsent"}, "unsent request"),
            # A request that was withdrawn loads the server with nothing.
            ({15: "cancelled", 16: "stale", 18: "0", 19: "0"}, "inconsistent pressure"),
            ({47: "5"}, "unexpected turn"),
            ({14: "0", 15: "unsent", 16: "unsent", 43: "", 44: "0", **dict.fromkeys((17, 18, 19, 20, 22, 23), "0")},
             "insufficient overlap")])
        self.refuse(base, meta, lines, log, at["stream-free"], [({15: "ok"}, "bad stream")])

    def test_stream_of_clangd(self):
        """An attempt without a request in between never counts. The bench may give up only
        after all its tries."""
        def without(lane, hit, tries):
            base, meta, lines, log = synthetic(self.root, lane, scenarios="stream")
            pairs, made = [[s.split(",") for s in lines[i:i + 2]] for i in range(0, len(lines), 2)], []
            for n in range(1, tries + 4):
                first = sides(n)[0]
                for row in sorted((r.copy() for r in pairs[3]), key=lambda r: (r[5] == "stream") != first):
                    row[3], row[7] = str(len(made) + 1), str(n)
                    if row[5] == "stream" and n > hit + 3:
                        row[14], row[17], row[22] = "0", "0", "0"
                    made.append(",".join(row))
            save(base, meta, made, [*log[:-2], f"rows {len(made)}", "DONE"])
            return self.load(base)[("stream", "diagnostics"), "on"]
        sample = without("live-c-0", 7, 480)
        self.assertEqual((len(sample.latency), len(sample.others)), (7, 473))
        self.assertEqual(len(without("live-py-0", 0, 120).others), 120)
        for lane, hit, tries, words in (("live-c-0", 39, 479, "insufficient overlap"), ("live-py-0", 39, 119, "insufficient overlap"),
                                        ("live-py-0", 39, 121, "duplicate or missing"),
                                        ("live-c-0", 39, 481, "duplicate or missing"), ("live-c-0", 40, 41, "after qualifying quota")):
            with self.subTest(lane=lane, tries=tries), self.assertRaisesRegex(ValueError, words):
                without(lane, hit, tries)

    def test_halves(self):
        """Only the calibration before the first attempt decides, not the measured answers."""
        base, meta, lines, log = synthetic(self.root, "live-cpp-0", scenarios="outline")
        case = ("outline", "hover"), "on"
        self.assertEqual((self.load(base)[case].halves, len(self.load(base)[case].parts())), (False, 4))
        for text, halves in (("0.999", True), ("1.000", False)):
            save(base, meta, lines, [log[0].replace("ms=4.000", f"ms={text}"), *log[1:]])
            sample = self.load(base)[case]
            self.assertEqual((sample.halves, len(sample.parts())), (halves, 2 if halves else 4))
        fast = [line.split(",") for line in lines]
        for row in fast:  # answers under a millisecond, but the calibration said 4
            if row[14] == "1" and row[6] == "hover":
                row[22] = str(int(row[20]) + 9000)
                row[21] = str(int(row[20]) + 1000 + 2000 * (int(row[7]) % 4))
        save(base, meta, [",".join(row) for row in fast], log)
        self.assertFalse(self.load(base)[case].halves)
        for changed, words in ((log[1:], "no calibration of outline"), ([log[0], *log], "duplicate calibration")):
            save(base, meta, lines, changed)
            with self.assertRaisesRegex(ValueError, words):
                self.load(base)

    def test_balance(self):
        """Both sides are first equally often, and the programs follow the plan."""
        base, meta, lines, log = synthetic(self.root)
        for a, b in ((32, 33), (24, 25)):
            swapped = [line.split(",") for line in lines]
            swapped[a], swapped[b] = swapped[b], swapped[a]
            swapped[a][3], swapped[b][3] = swapped[b][3], swapped[a][3]
            save(base, meta, [",".join(row) for row in swapped], log)
            with self.subTest(row=a), self.assertRaisesRegex(ValueError, "order of the sides"):
                self.load(base)
        for lane, n, first in (("peer", 1, "m7"), ("peer", 2, "candidate"), ("live-cpp-1", 3, "m7"), ("live-py-0", 1, "m7"),
                               ("live-c-0", 2, "candidate"), ("live-cpp-0", 1, "candidate"), ("live-c-1", 2, "m7")):
            for variant in gate.VARIANTS:
                base, meta, lines, log = synthetic(self.root, lane, variant, n, "256k" if lane == "peer" else "outline")
                meta["position"] = 1 if variant == first else 2
                save(base, meta, lines, log)
                self.load(base)
                meta["position"] = 3 - meta["position"]
                save(base, meta, lines, log)
                with self.subTest(lane=lane, n=n), self.assertRaisesRegex(ValueError, "order of the programs"):
                    self.load(base)

    def test_edit_before(self):
        """The command itself changes the text, so only there the broker may drop the reply."""
        base, meta, lines, log = synthetic(self.root, "live-c-0", scenarios="commands")
        for op, fine in (("edit-now", True), ("other-root", False)):
            at = next(i for i, s in enumerate(lines) if f",{op},5," in s and s.split(",")[14] == "1")
            row = lines[at].split(",")
            row[16] = "stale"
            save(base, meta, [*lines[:at], ",".join(row), *lines[at + 1:]], log)
            if fine:
                self.load(base)
            else:
                with self.assertRaisesRegex(ValueError, "bad delivery"):
                    self.load(base)

    def test_warmups(self):
        base, meta, lines, log = synthetic(self.root, "live-py-0", scenarios="stream")
        row = lines[0].split(",")
        row[10], row[42] = "10000", "9000"
        save(base, meta, [",".join(row), *lines[1:]], log)
        stats = self.load(base)[("stream", "diagnostics"), "on" if row[5] == "stream" else "off"]
        self.assertEqual((stats.warmups, stats.warmest, stats.lost, len(stats.latency)), (3, 10000, 1, 40))
        at = next(i for i, s in enumerate(lines) if s.split(",")[5] == "stream")
        for ended, cold in (("72", 1), ("200", 0)):  # when the graph's work began
            row = lines[at].split(",")
            row[11], row[40], row[45] = "70", "2", "72"
            row[43], row[44] = ("71", "70") if cold else (ended, "0")
            save(base, meta, [*lines[:at], ",".join(row), *lines[at + 1:]], log)
            sample = self.load(base)[("stream", "diagnostics"), "on"]
            self.assertEqual((sample.cold, sample.worst < 50, len(sample.latency)), (cold, True, 40))

    def test_named_scenarios(self):
        base, meta, lines, log = synthetic(self.root, "live-c-0", scenarios="definition,commands")
        self.assertIn(("commands", "code-action"), {case for case, _ in self.load(base)})
        meta["scenarios"] = "definition,sized-incoming"  # that one needs an index
        save(base, meta, lines, log)
        self.assertIn("invalid scenario selection", self.report())

    def test_truncated_and_edited(self):
        base, meta, lines, log = synthetic(self.root)
        save(base, meta, lines[:-1], log)
        self.assertIn("failed log", self.report())
        save(base, meta, lines[:-8], [*log[:-2], f"rows {len(lines) - 8}", "DONE"])
        self.assertIn("missing or incomplete", self.report())
        save(base, meta, lines, log[:-1])
        self.assertIn("incomplete", self.report())
        save(base, meta, lines, log)
        path = base.with_suffix(".csv")
        path.write_bytes(path.read_bytes().replace(b",10.00001,", b",09.00001,", 1))
        self.assertIn("digest mismatch", self.report())
        base.with_suffix(".json").unlink()
        self.assertIn("orphan evidence", self.report())

    def test_dialogs(self):
        serial = 0
        for lane in gate.DIALOGS:
            for n in range(1, 11):
                for variant in gate.VARIANTS:
                    serial += 1
                    last = dialog_run(self.root, lane, variant, n, int(variant == "m7"), serial)
        (problems, failed), text = printed(gate.dialogs, self.root)
        self.assertEqual((problems, failed), ([], []))
        self.assertIn("| m7 | 10 | 1400 |", text)
        # The same openings under another round.
        old, new = (next(self.root.glob(f"dialog-peer-candidate-r{n}-*.json")) for n in (1, 2))
        a, b = (json.loads(p.read_text()) for p in (old, new))
        kept = new.with_suffix(".csv").read_text().splitlines()
        copied = old.with_suffix(".csv").read_text().replace(f"{a['run']},candidate,1,", f"{b['run']},candidate,2,").splitlines()
        save(new.with_suffix(""), b, copied, new.with_suffix(".log").read_text().splitlines())
        self.assertIn("replayed CSV", printed(gate.dialogs, self.root)[0][0][0])
        save(new.with_suffix(""), b, kept, new.with_suffix(".log").read_text().splitlines())
        last.with_suffix(".json").unlink()
        last.with_suffix(".csv").unlink()
        last.with_suffix(".log").unlink()
        self.assertIn("missing rounds [10]", printed(gate.dialogs, self.root)[0][0][0])
        dialog_run(self.root, lane, "candidate", 10, 1, serial)
        (problems, failed), text = printed(gate.dialogs, self.root)
        self.assertEqual((problems, len(failed)), ([], 1))
        self.assertIn("1 of 1400 openings over 50 ms, longest 51.0", failed[0])
        self.assertIn("-0.64 points", text)
        self.assertAlmostEqual(gate.chance(4, 1400, 10, 1400), 0.0896, places=3)

    def test_changed_files(self):
        folder = self.root / "files"
        (self.root / "logs").mkdir()
        (self.root / "logs" / "9-files-report.log").write_text("ACCEPTED\n")
        origin = dict(text=dict(commit="abc", m7_commit=gate.CONTROL, servers={n: dict(version="1") for n in ("clangd", "node", "pyright")}),
                      benches={"files-m7": "f1", "files-candidate": "f2"})

        def run(name=None, receipt=None, **result):
            def change(where, r, values):
                if name in ("all", where):
                    r.update(receipt or {})
                    values.update(result)
            files_runs(folder, change)
            return printed(gate.files, folder, origin)[0]
        self.assertEqual(run(), ([], [], []))
        slow = lambda value: [value] * 100
        for name, more, words in (
                ("cpp-save-candidate-r1", dict(receipt=dict(status="failed")), "not complete"),
                ("cpp-save-candidate-r1", dict(receipt=dict(changed=True)), "not in the commit"),
                ("cpp-save-candidate-r1", dict(receipt=dict(commit="x")), "another commit"),
                ("cpp-save-candidate-r1", dict(receipt=dict(program="f1")), "another program"),
                ("cpp-save-off-r1", dict(receipt=dict(program="f3", candidate="f3")), "not a program of the manifest"),
                ("cpp-save-m7-r1", dict(receipt=dict(result="00")), "json digest"),
                ("cpp-save-m7-r1", dict(receipt=dict(runner="z")), "another runner than"),
                ("cpp-save-m7-r1", dict(receipt=dict(servers=dict(clangd="clangd version 2", node="v1", pyright="1"))), "other servers"),
                ("py-burst-m7-r1", dict(scenario="save"), "result of another run"), ("py-burst-m7-r1", dict(failures=1), "without an answer"),
                ("py-burst-m7-r1", dict(hover=slow(30)[1:]), "fewer than 100"), ("py-burst-off-r1", dict(ticks=[]), "no graph ticks")):
            with self.subTest(name=name, more=more):
                problem = run(name, **more)[0][0]  # the first is enough
                self.assertIn(f"{name}: ", problem)
                self.assertIn(words, problem)
        fine = dict(clangd="clangd version 1 (x)", node="v1", pyright="1")  # all alike, but not of this campaign
        for changes, words in ((dict(commit="x"), "of another commit"), (dict(m7Commit="x"), "of another commit"),
                               *((dict(servers=fine | {key: "2"}), "with other servers") for key in fine)):
            problems = run("all", changes)[0]
            self.assertEqual((len(problems), problems[0]), (48, "cpp-quiet-m7-r1: " + words))
        for name, more, words in (
                ("cpp-save-candidate-r1", dict(hover=slow(51)), "cpp save hover: 20.9 ms slower at p95, at most 20.0"),
                ("cpp-save-candidate-r1", dict(typing=slow(32.2)), "cpp save typing: 2.2 ms"),  # M7 not told is the lowest
                ("cpp-quiet-m7-r1", dict(hover=slow(5)), "cpp quiet hover: 25.3"),
                ("cpp-build-off-r1", dict(hover=slow(5)), "cpp build hover: 25.3"),
                ("cpp-save-m7-told-r1", dict(hover=slow(5)), "cpp save hover: 25.3"),
                ("py-steady-candidate-r1", dict(ticks=[8.1]), "py steady candidate: a graph tick of 8.1 ms"),
                ("py-steady-off-r1", dict(stalls=[50.1]), "py steady off: a wait of 50.1 ms")):
            with self.subTest(name=name, more=more):
                problems, failed, rulings = run(name, **more)
                self.assertEqual((problems, rulings, len(failed)), ([], [], 1))
                self.assertIn(words, failed[0])
        self.assertEqual(run("cpp-save-m7-r1", hover=slow(5)), ([], [], []))  # not told, so it has less to do
        problems, failed, rulings = run("cpp-save-candidate-r1", hover=slow(47))
        self.assertEqual((problems, failed, len(rulings)), ([], [], 1))
        self.assertIn("files cpp save hover: 16.9 ms slower where 20.0 is allowed", rulings[0])
        run()
        (folder / "failed-1-cpp-save-m7-r1").mkdir()
        copied = json.loads((folder / "cpp-save-m7-r1.manifest.json").read_text())
        text = (folder / "cpp-save-off-r1.json").read_text().replace('"off"', '"m7"')
        (folder / "cpp-save-m7-r1.json").write_text(text)
        write_json(folder / "cpp-save-m7-r1.manifest.json", dict(copied, result=digest(folder / "cpp-save-m7-r1.json")))
        problems = "\n".join(printed(gate.files, folder, origin)[0][0])
        self.assertIn("a run was repeated", problems)
        self.assertIn("cpp-save-off-r1: the same times as another run", problems)

    def test_memory(self):
        names = [*gate.MEMORY, *(c + "-graph" for c in gate.MEMORY), *gate.MEMORY_ALONE]

        def run(name=None, **values):
            for path in list(self.root.iterdir()):
                path.unlink()
            for i, case in enumerate(names):
                memory_run(self.root, case, i + 1, **(values if case == name else {}))
            (problems, failed), text = printed(gate.memory, self.root)
            return problems, failed, text
        problems, failed, text = run()
        self.assertEqual((problems, failed), ([], []))
        self.assertIn("| 200.0 | 250.0 | 0.80 |", text)
        self.assertIn("| 8m-locations | 8.0 | 1.0 | kept |", text)
        self.assertIn("takes 24.5 MiB at the peak", run("32m-wide-graph", graph=24.5)[1][0])
        self.assertIn("leaves 25.0", run("most-wide-graph", left=25)[1][0])
        self.assertEqual(run("most-wide-graph", left=24, graph=24)[1], [])
        for name, more, words in (("8m-locations-graph", dict(peak_store=8), "16.0 MiB of graph replies stored and 8.0 at the peak, not 16"),
                                  ("8m-locations-graph", dict(peak_store=0), "and 0.0 at the peak"),
                                  ("8m-locations", dict(peak_store=8), "8.0 at the peak, not 0"),
                                  ("32m-wide-graph", dict(outcome="too large"), "32m-wide: the editor's reply ended differently"),
                                  ("32m-wide-graph", dict(rejected=1), "ended differently"), ("32m-wide-graph", dict(size=7), "ended differently"),
                                  ("65m-wide", dict(variant="m7"), "was made by")):
            with self.subTest(more=more):
                self.assertIn(words, run(name, **more)[0][0])
        self.assertIn("20.1 ms without a sample", run("65m-wide", gap=20.1)[1][0])
        self.assertIn("from within the measured process", run("65m-wide", sampler="inside")[0][0])
        next(self.root.glob("63m-locations-*.log")).unlink()
        self.assertIn("missing cases 63m-locations", "\n".join(printed(gate.memory, self.root)[0][0]))


class Rules(unittest.TestCase):
    """The rules on made up times."""

    def sample(self, value=10.0, n=120, **more):
        phases = {i: n // 4 for i in range(4)}
        return gate.Stats(latency=[value] * n, phases=gate.Counter(phases), spans=[5.0] * n, **more)

    def verdict(self, *groups, lane="live-py-0", case=("outline", "hover"), rounds=3):
        return gate.judge(lane, case, rounds, groups)[0]

    def test_limits(self):
        fine = self.sample()
        self.assertFalse(self.verdict(fine, fine, fine))
        self.assertEqual(self.verdict(fine, fine, self.sample(36)).label(), "over limit")
        near = self.verdict(fine, fine, self.sample(26))
        self.assertEqual((near.method, near.near, near.open("method"), near.open("shared")), ([], {gate.OVER}, True, False))
        above = self.verdict(fine, fine, self.sample(34))
        self.assertEqual((above.method, above.near, above.clear("method"), above.open("method")), (["over limit"], {gate.OVER}, [], True))
        many = self.sample(n=400)
        self.assertFalse(self.verdict(many, many, self.sample(29, 400), rounds=10))
        self.assertTrue(self.verdict(many, many, self.sample(29, 400), rounds=7).near)
        # A tenth of a slow command, but not of the wait before an edit is sent.
        self.assertFalse(self.verdict(self.sample(1000), self.sample(1000), self.sample(1090)))
        case = "outline", "diagnostics"
        self.assertEqual(self.verdict(self.sample(1000), self.sample(1000), self.sample(1090), case=case).label(), "over limit")
        # Slower than the lower control.
        self.assertIn("over limit", self.verdict(self.sample(40), fine, self.sample(40)).label())

    def test_shared(self):
        fine = self.sample()
        slower = self.verdict(fine, self.sample(40), self.sample(40))
        self.assertIn("slower than M7 without the graph", slower.shared)
        self.assertEqual(self.verdict(fine, self.sample(worst=51), fine).shared, ["wait over 50 ms without the graph"])
        self.assertEqual(self.verdict(fine, fine, self.sample(worst=51)).method, ["stall"])
        self.assertFalse(self.verdict(self.sample(longest=90), fine, self.sample(longest=90, apart=1)))

    def test_no_overlap(self):
        fine, none, half = self.sample(), self.sample(n=0, others=[10.0] * 500), self.sample(n=99, others=[10.0] * 500)
        case = "stream", "diagnostics"
        for sample in none, half:
            verdict = self.verdict(fine, fine, sample, lane="live-c-1", case=case)
            self.assertTrue(verdict.ruling and verdict and not verdict.weak + verdict.method + verdict.shared)
        self.assertFalse(self.verdict(fine, fine, self.sample(n=100), lane="live-c-1", case=case))
        self.assertTrue(self.verdict(fine, fine, none, case=case).ruling)  # Pyright
        # In any other row, and for the controls it is missing evidence.
        self.assertEqual(self.verdict(fine, fine, half, lane="live-c-1", case=("outline", "diagnostics")).weak, ["too few"])
        self.assertEqual(self.verdict(fine, self.sample(n=99), half, lane="live-c-1", case=case).weak, ["too few"])

    def test_shown_only(self):
        groups = [gate.combine([self.sample(n=5)] * 3)] * 3
        case = "stream-free", "diagnostics"
        verdict, numbers = gate.judge("live-py-0", case, 3, groups)
        self.assertIn("| shown only, never judged, at most 5 attempts in each round", printed(
            gate.print_row, "live-py-0", case, groups, verdict, numbers)[1])

    def test_all_tries_count(self):
        """A command that came after the answer is no overlap, but its time is judged."""
        fine = self.sample()
        self.assertEqual(self.verdict(fine, fine, self.sample(others=[90.0] * 10)).label(), "over limit with all tries")
        self.assertFalse(self.verdict(fine, fine, self.sample(others=[12.0] * 10)))
        near = self.verdict(fine, fine, self.sample(others=[28.0] * 10))
        self.assertEqual((near.method, near.near), ([], {gate.OVER_ALL}))
        for counted in 28, 32:  # just below and just over the limit
            both = self.verdict(fine, fine, self.sample(counted, others=[90.0] * 10))
            self.assertEqual((both.clear("method"), both.near, both.open("method")), ([gate.OVER_ALL], {gate.OVER}, False))

    def test_lost_diagnostics_fail(self):
        fine, lost = self.sample(), self.sample(lost=1)
        self.assertIn("lost diagnostics", self.verdict(fine, fine, lost, case=("stream", "diagnostics")).method)
        self.assertIn("lost diagnostics without the graph", self.verdict(fine, lost, fine, case=("stream", "diagnostics")).shared)
        self.assertFalse(self.verdict(fine, fine, lost, case=("stream-free", "diagnostics")))

    def test_quarters(self):
        fine, uneven = self.sample(), self.sample()
        uneven.phases = gate.Counter({0: 60, 1: 41, 2: 10, 3: 9})
        self.assertEqual(self.verdict(fine, fine, uneven).weak, ["fewer than 10 in part 4 of 4"])
        self.assertFalse(self.verdict(fine, fine, uneven, lane="peer", case=("8m", "hover")))
        uneven.halves = True  # the calibration found less than a millisecond
        self.assertFalse(self.verdict(fine, fine, uneven))
        self.assertEqual(self.verdict(fine, fine, self.sample(n=96)).weak, ["too few"])

    def test_repeat_only_what_was_open(self):
        """More rounds cannot make good what the first ones showed clearly."""
        groups = {}
        for lane in ("live-c-0",):
            for case in gate.cases(lane, ("outline",)):
                for arm in ("m7", "off", "on"):
                    for n in range(1, 11):
                        slow = arm == "on" and case[1] == "hover" and n < 3
                        groups[case, arm, n] = self.sample(60.0 if slow else 10.0, 40)
        arms = lambda case: [[groups[case, arm, n] for n in range(1, 11)] for arm in ("m7", "off", "on")]
        self.assertEqual(gate.decide("live-c-0", ("outline", "hover"), (10, 40, 3), arms(("outline", "hover")))[0].method,
                         ["over limit"])
        self.assertFalse(gate.decide("live-c-0", ("outline", "rename"), (10, 40, 3), arms(("outline", "rename")))[0])
        early = arms(("outline", "hover"))
        early[2] = [self.sample(60.0, 40)] * 3 + [self.sample(10.0, 400)] * 7  # diluted
        self.assertEqual(gate.decide("live-c-0", ("outline", "hover"), (10, 40, 3), early)[0].method,
                         ["over limit in the first 3 rounds"])

    def test_near_hides_nothing(self):
        """Each limit is judged for itself: a clear failure stays, a near one is repeated."""
        case, n = ("outline", "hover"), 400
        def after(m7, off, on, **more):
            arms = [[self.sample(v, 40) for _ in range(3)] + [self.sample(10.0, n) for _ in range(7)] for v in (m7, off, on)]
            for sample in arms[2][:3]:
                vars(sample).update(more)
            first = gate.judge("live-c-0", case, 3, [gate.combine(parts[:3]) for parts in arms])[0]
            return first, gate.decide("live-c-0", case, (10, 40, 3), arms)[0]
        # Graph off is near its limit, the graph clearly over it.
        first, last = after(10.0, 28.0, 80.0)
        self.assertEqual((first.clear("method"), first.near, first.open("shared"), first.open("method")), ([gate.OVER], {gate.SLOW}, True, False))
        self.assertEqual((last.method, last.shared), (["over limit in the first 3 rounds"], []))
        # The other way round: graph off fails, the graph is near.
        first, last = after(10.0, 80.0, 28.0)
        self.assertEqual((first.clear("shared"), first.near, first.open("method")), ([gate.SLOW], {gate.OVER}, True))
        self.assertEqual((last.method, last.shared), ([], [f"{gate.SLOW} in the first 3 rounds"]))
        # All tries, a stall and a lost diagnostic beside a limit that is near.
        first, last = after(10.0, 28.0, 10.0, others=[90.0] * 30)
        self.assertEqual((first.clear("method"), last.method), ([gate.OVER_ALL], ["over limit with all tries in the first 3 rounds"]))
        for more, word in ((dict(worst=51), "stall"), (dict(lost=1), "lost diagnostics")):
            self.assertEqual(after(10.0, 28.0, 28.0, **more)[1].method, [word])
        # What was near is decided by all rounds together.
        first, last = after(10.0, 10.0, 32.0)
        self.assertEqual((first.clear("method"), first.open("method"), bool(last)), ([], True, False))
        # A failure that was clear at first is not made undecided by later rounds near the limit.
        arms = [[self.sample(v, 40) for v in (10.0, 10.0, 10.0, 10.0)] for _ in range(2)] + [[self.sample(v, 40) for v in (60.0, 60.0, 60.0, 31.0)]]
        self.assertFalse(gate.decide("live-c-0", case, (4, 40, 3), arms)[0].open("method"))
        arms[2][3] = self.sample(31.0, 4000)
        verdict = gate.decide("live-c-0", case, (4, 40, 3), arms)[0]
        self.assertEqual((verdict.clear("method"), verdict.open("method")), (["over limit"], False))

    def test_warmups_need_a_match(self):
        """In the same round, and one control is enough."""
        def waits(m7, off, on):
            return gate.cold_waits([[self.sample(cold=c) for c in part] for part in (m7, off, on)])
        self.assertEqual([waits([0, 0], [0, 0], [0, 1]), waits([0, 1], [0, 0], [0, 1]), waits([1, 0], [0, 0], [0, 1]),
                          waits([0, 0], [1, 1], [1, 1]), waits([1, 1], [1, 1], [3, 1])], [1, 0, 1, 0, 2])

    def test_statistics(self):
        self.assertEqual(gate.p95(range(1, 101)), 95)
        self.assertEqual(gate.sign_test([(True, True), (False, False), (True, False), *[(False, True)] * 4]), (1, 4, 6 / 32))
        spread = gate.Stats(latency=[float(v) for v in range(120)])
        low, high = gate.increase_range(spread, spread, spread, "x")
        self.assertTrue(-20 < low < 0 < high < 20)
        self.assertEqual((low, high), gate.increase_range(spread, spread, spread, "x"))


if __name__ == "__main__":
    unittest.main()
