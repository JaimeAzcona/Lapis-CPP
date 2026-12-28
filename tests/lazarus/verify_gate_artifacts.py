"""Validate gate-specific raw evidence bound to preparation step zero.

The caller must authenticate the preparation hashes and candidate independently.
This verifier cannot authenticate a self-created preparation directory.
"""
import csv
import base64
import hashlib
import io
import json
import math
from pathlib import Path
import re


# These paths are relative to the preparation, never supplied by a gate receipt.
CHECKS = {
    "functional": {n: f"regressions/{n}.log" for n in
                   ("Isolation", "Core", "IDE", "editor", "documents", "transport", "methods")},
    "typing": {"keys": "gates/typing/keys.csv", "run": "gates/typing/run.json"},
    "ui": {"views": "regressions/test-ide-views.log", "cadence": "gates/ui/samples.csv"},
    "memory": {"run": "gates/memory/run.json", "summary": "gates/memory/summary.csv",
               "samples": "gates/memory/samples.csv"},
    "freshness": {"watch": "regressions/file-watch.log", "diagnostics": "regressions/test-diagnostics.log"},
    "recovery": {"session": "regressions/test-recovery.log", "isolation": "regressions/Isolation.log"},
    "stress": {"isolation": "regressions/Isolation.log", "transport": "regressions/transport.log"},
    "legacy": {"main": "gates/legacy/main/manifest.json", "files": "gates/legacy/files/manifest.json"},
}


def _hash(raw):
    return hashlib.sha256(raw).hexdigest()


def _csv(raw):
    return list(csv.DictReader(io.StringIO(raw.decode("utf-8-sig"))))


def _number(value):
    n = float(value)
    if not math.isfinite(n) or n < 0:
        raise ValueError("invalid measurement")
    return n


def _p95(values):
    if not values:
        raise ValueError("empty measurement")
    return sorted(values)[math.ceil(.95 * len(values)) - 1]


def _clean(text):
    if not text.strip() or re.search(r"^\s*(?:\[FAIL\]|FAIL|SOMETHING FAILED|TIMEOUT)", text, re.M):
        raise ValueError("empty or failed log")


def _require(text, pattern):
    if not re.search(pattern, text, re.M):
        raise ValueError("missing log evidence: " + pattern)


def _validate(gate, raw, candidate, prep):
    texts = {key: value.decode("utf-8-sig", errors="replace") for key, value in raw.items()}
    if gate == "functional":
        for text in texts.values():
            _clean(text)
        _require(texts["Isolation"], r"^\d+ isolation checks passed\s*$")
        _require(texts["Core"], r"\d+ checks passed")
        _require(texts["IDE"], r"lines compiled")
        _require(texts["editor"], r"^PASS .+")
        _require(texts["documents"], r"^PASS .+")
        _require(texts["transport"], r"\d+ tests, 0 not passed")
        _require(texts["methods"], r"^PASS live \d+ checks,")
    elif gate == "freshness":
        for text in texts.values():
            _clean(text)
        _require(texts["watch"], r"\d+ passed, 0 failed\s*$")
        _require(texts["diagnostics"], r"\[PASS\] cmake-configure-error")
        _require(texts["diagnostics"], r"\[PASS\] clang-bad-std")
    elif gate == "recovery":
        for text in texts.values():
            _clean(text)
        for marker in ("live timer copied named and untitled edits", "second instance skipped the live session",
                       "IDE restored both Unicode buffers into a new session without a disk change",
                       "normal exit discarded edits and removed only the session data"):
            if "[PASS] " + marker not in texts["session"]:
                raise ValueError("missing recovery check " + marker)
        for name in ("retry", "teardown", "cycles", "snapshot"):
            _require(texts["isolation"], rf"^PASS {name} \d+ checks,")
    elif gate == "stress":
        for text in texts.values():
            _clean(text)
        for name in ("frames", "slices", "outbox", "client", "outcomes", "fences", "scheduling",
                     "teardown", "wire", "nowait", "heap", "lane", "retry", "cost", "pauses",
                     "pacing", "memory", "cycles", "discovery", "snapshot"):
            _require(texts["isolation"], rf"^PASS {name} \d+ checks,")
        _require(texts["transport"], r"\d+ tests, 0 not passed")
    elif gate == "ui":
        _clean(texts["views"])
        _require(texts["views"], r"^0 failed\.")
        for n in range(1, 4):
            for marker in ("the graph covers the editor", "Source shows the editor", "Spiderweb stays available"):
                _require(texts["views"], rf"^PASS {marker}, round {n}(?:\s|$)")
        for marker in ("typing in the restored editor reaches it", "a double-click in the graph opens the file",
                       "opening from the graph reuses the document"):
            _require(texts["views"], r"^PASS " + re.escape(marker))
        # Native sampler uses QPC ticks. Its frequency must be in each row.
        _cadence(_csv(raw["cadence"]))
    elif gate == "typing":
        meta = json.loads(texts["run"])
        if (meta.get("candidate") != candidate or meta.get("preparation_manifest_sha256") != prep
                or meta.get("ime") != "off" or meta.get("rounds") != 5
                or meta.get("keys_per_round") != 120):
            raise ValueError("typing run identity or protocol differs")
        rows = _csv(raw["keys"])
        groups = {(r["Mode"], int(r["Round"])): [] for r in rows}
        if set(groups) != {(m, n) for m in ("no-tab", "mid-build", "settled") for n in range(1, 6)}:
            raise ValueError("incomplete typing conditions")
        for r in rows:
            groups[r["Mode"], int(r["Round"])].append((_number(r["Ms"]), int(r["Qpc"])))
        if any(len(v) != 120 or any(b[1] <= a[1] for a, b in zip(v, v[1:])) for v in groups.values()):
            raise ValueError("incomplete or unordered typing keys")
        modes = {m: [v for (mode, _), rows in groups.items() if mode == m for v, _ in rows]
                 for m in ("no-tab", "mid-build", "settled")}
        if any(max(v) > 50 for v in modes.values()) or any(
                _p95(modes[m]) - _p95(modes["no-tab"]) > 2 for m in ("mid-build", "settled")):
            raise ValueError("typing latency exceeds limit")
    elif gate == "memory":
        meta = json.loads(texts["run"])
        if (meta.get("candidate") != candidate or meta.get("preparation_manifest_sha256") != prep
                or meta.get("units") != 4200 or meta.get("frequency", 0) <= 0):
            raise ValueError("memory run identity or protocol differs")
        summary = _csv(raw["summary"])
        samples = _csv(raw["samples"])
        pairs = meta.get("pairs")
        if type(pairs) is not int or pairs < 1:
            raise ValueError("invalid memory pair count")
        identities = {(int(r["Pair"]), r["Mode"]) for r in summary}
        expected = {(n, m) for n in range(1, pairs + 1) for m in ("no-tab", "active")}
        if identities != expected or len(summary) != len(expected):
            raise ValueError("incomplete memory pairs")
        peaks = {}
        for identity in expected:
            rows = [r for r in samples if (int(r["Pair"]), r["Mode"]) == identity]
            _cadence(rows, meta["frequency"])
            if int(rows[-1]["members"]) != 0:
                raise ValueError("missing memory shutdown sample")
            peaks[identity] = max(_number(r["ide_private"]) for r in rows)
        for n in range(1, pairs + 1):
            if peaks[n, "active"] - peaks[n, "no-tab"] > 24 * 1024**2:
                raise ValueError("memory budget exceeded")
        # These samples cannot establish short-lived allocation high-water
        # marks, shared message estimates or complete graph memory accounting.
        raise ValueError("native high-water memory accounting collector is not yet bound")
    elif gate == "legacy":
        raise ValueError("legacy reports require complete bound campaign directories")


def _cadence(rows, frequency=None):
    if len(rows) < 2:
        raise ValueError("missing cadence samples")
    freq = frequency or int(rows[0]["frequency"])
    stamps = [int(r["qpc"]) for r in rows]
    if freq <= 0 or any(not 0 < (b-a)*1000 <= 20*freq for a, b in zip(stamps, stamps[1:])):
        raise ValueError("sampling interval exceeds 20 ms or is unordered")


def _identity(meta, manifest):
    for key in ("candidate", "source_tree", "tests_tree", "scripts_tree"):
        expected = manifest["commit" if key == "candidate" else key]
        if meta.get(key) != expected:
            raise ValueError("native gate identity differs: " + key)
    if type(meta.get("exit")) is not int or meta["exit"] != 0:
        raise ValueError("native gate failed")


def _native_typing(read, manifest):
    build = json.loads(read("gates/typing/build.json").decode("utf-8-sig"))
    run = json.loads(read("gates/typing/run.json").decode("utf-8-sig"))
    _identity(build, manifest)
    _identity(run, manifest)
    executable = _hash(read("gates/typing/devcpp.exe"))
    if (build.get("build") != "SPIDER_MEMORY_AUDIT" or build.get("executable_sha256") != executable
            or run.get("executable_sha256") != executable or run.get("ime") != "off"
            or run.get("rounds") != 5 or run.get("keys_per_round") != 120
            or run.get("units") != 10000 or type(run.get("frequency")) is not int
            or run["frequency"] <= 0):
        raise ValueError("native typing protocol differs")
    for name in ("build.log", "run.log"):
        _clean(read("gates/typing/" + name).decode("utf-8-sig"))
    groups = {}
    for rnd in range(1, 6):
        for mode in ("no-tab", "mid-build", "settled"):
            base = f"gates/typing/native/{rnd}-{mode}/"
            rows = _csv(read(base + "keys.csv"))
            conditions = _csv(read(base + "run.csv"))
            trace = list(csv.reader(io.StringIO(read(base + "trace.csv").decode("utf-8-sig"))))
            if len(conditions) != 1 or len(rows) != 120 or any(len(r) != 6 for r in trace):
                raise ValueError("incomplete native typing records")
            condition = conditions[0]
            if condition["Mode"] != mode or int(condition["Round"]) != rnd:
                raise ValueError("wrong typing condition")
            stamps = [int(r["Qpc"]) for r in rows]
            if (any(r["Mode"] != mode or int(r["Round"]) != rnd for r in rows)
                    or any(b <= a for a, b in zip(stamps, stamps[1:]))
                    or stamps[0] <= int(condition["SaveQpc"])):
                raise ValueError("wrong typing key identity or ordering")
            for row, start in zip(rows, stamps):
                end = int(row["EndQpc"])
                if (end < start or abs(_number(row["Ms"]) -
                        (end - start) * 1000 / run["frequency"]) > .01):
                    raise ValueError("typing duration differs from native clock")
            ime = [r for r in trace if r[1] == "input_method"]
            if len(ime) != 1 or int(ime[0][2]) != 0 or int(ime[0][3]) < 0:
                raise ValueError("missing or active input-method trace")
            if mode != "no-tab":
                epoch = condition["Epoch"]
                def events(name):
                    return [int(r[0]) for r in trace if r[1] == name and r[2] == epoch
                            and (name == "settled_paint" or r[3] == "0")]
                builds, paints, stores = events("build"), events("settled_paint"), events("stores")
                ends = events("build_end")
                switch_start = int(condition["SwitchStartQpc"])
                switch = int(condition["SwitchQpc"])
                if (len(builds) != 1 or len(ends) != 1 or not builds[0] <= switch_start <= switch
                        or (mode == "mid-build" and (ends[0] < switch_start or any(s < switch_start for s in stores)))
                        or (mode == "settled" and (not stores or len(paints) != 1
                            or not builds[0] <= stores[0] <= paints[0] <= switch_start))):
                    raise ValueError("missing typing phase evidence")
            groups.setdefault(mode, []).extend(_number(r["Ms"]) for r in rows)
    if any(max(v) > 50 for v in groups.values()) or any(
            _p95(groups[m]) - _p95(groups["no-tab"]) > 2 for m in ("mid-build", "settled")):
        raise ValueError("native typing latency exceeds limit")


def _native_ui(read, manifest):
    run = json.loads(read("gates/ui/run.json").decode("utf-8-sig"))
    build = json.loads(read("gates/ui/build.json").decode("utf-8-sig"))
    _identity(run, manifest)
    _identity(build, manifest)
    if (build.get("build") != "normal" or build.get("executable_sha256") != run.get("executable_sha256")):
        raise ValueError("UI build identity differs")
    _clean(read("gates/ui/build.log").decode("utf-8-sig"))
    if (run.get("sampler") != "WM_NULL" or type(run.get("frequency")) is not int
            or run["frequency"] <= 0 or run.get("executable_sha256") != _hash(read("gates/ui/devcpp.exe"))):
        raise ValueError("native UI identity differs")
    if read("gates/ui/image.sha256").decode().strip() != run["executable_sha256"]:
        raise ValueError("sampled UI process image differs")
    views = read("gates/ui/views.log").decode("utf-8-sig")
    _clean(views)
    _require(views, r"^0 failed\.")
    for n in range(1, 4):
        for marker in ("the graph covers the editor", "Source shows the editor", "Spiderweb stays available"):
            _require(views, rf"^PASS {marker}, round {n}(?:\s|$)")
    for marker in ("typing in the restored editor reaches it", "a double-click in the graph opens the file",
                   "opening from the graph reuses the document"):
        _require(views, r"^PASS " + re.escape(marker))
    rows = _csv(read("gates/ui/samples.csv"))
    _cadence(rows, run["frequency"])
    marks = _csv(read("gates/ui/marks.csv"))
    checks = [base64.b64decode(m["what64"], validate=True).decode("utf-8") for m in marks]
    passed = [line[5:] for line in views.splitlines() if line.startswith("PASS ")]
    stamps = [int(m["qpc"]) for m in marks]
    if (not marks or checks != passed or any(m["ok"] != "1" for m in marks)
            or any(b < a for a, b in zip(stamps, stamps[1:]))
            or int(rows[0]["qpc"]) > stamps[0] or int(rows[-1]["qpc"]) < stamps[-1]):
        raise ValueError("UI cadence does not cover the verified view actions")
    pid, hwnd = int(rows[0]["pid"]), int(rows[0]["hwnd"])
    if pid <= 0 or hwnd == 0:
        raise ValueError("invalid UI window identity")
    for row in rows:
        a, b = int(row["qpc"]), int(row["end_qpc"])
        if (int(row["frequency"]) != run["frequency"] or int(row["pid"]) != pid
                or int(row["hwnd"]) != hwnd or row["ok"] != "1"
                or b < a or (b-a)*1000 > 50*run["frequency"]):
            raise ValueError("UI sampler failed or changed window")


def verify_gate_artifacts(root, manifest):
    """Return errors. Every raw file must be bound by preparation step zero."""
    try:
        root = Path(root).resolve()
        prep = manifest["native_preparation"]
        base = (root / prep["directory"]).resolve()
        if not base.is_relative_to(root):
            raise ValueError("unsafe preparation directory")
        def read_bound(name, expected):
            path = (base / name).resolve()
            if not path.is_relative_to(base) or not path.is_file():
                raise ValueError("missing or unsafe gate artifact " + name)
            raw = path.read_bytes()
            if _hash(raw) != expected.lower():
                raise ValueError("gate artifact hash differs " + name)
            return raw
        read_bound("manifest.json", prep["manifest_sha256"])
        steps = [json.loads(s) for s in read_bound("steps.jsonl", prep["steps_sha256"]).decode("utf-8-sig").splitlines()]
        ends = [s for s in steps if s.get("event") == "end" and s.get("step") == 0]
        if len(ends) != 1 or ends[0].get("valid") is not True or ends[0].get("exit") != 0:
            raise ValueError("preparation did not finish")
        files = ends[0]["files"]
        candidate = json.loads(read_bound("manifest.json", prep["manifest_sha256"]).decode("utf-8-sig"))
        if candidate.get("commit") != manifest["candidate"]:
            raise ValueError("preparation candidate differs")
        def read(name):
            return read_bound(name, files[name])
        errors = []
        for gate, paths in CHECKS.items():
            try:
                if manifest["gate_checks"][gate] != list(paths):
                    raise ValueError("check inventory differs")
                if gate == "typing":
                    _native_typing(read, candidate)
                elif gate == "ui":
                    _native_ui(read, candidate)
                elif gate in ("legacy", "memory"):
                    # Existing logs do not establish full native high-water or
                    # independently bound legacy campaigns.
                    raise ValueError("complete native evidence remains unbound")
                else:
                    _validate(gate, {key: read(name) for key, name in paths.items()},
                              manifest["candidate"], prep["manifest_sha256"])
            except (OSError, ValueError, KeyError, TypeError, AttributeError, OverflowError, UnicodeError) as exc:
                errors.append(f"{gate}: {exc}")
        return ["gate evidence: " + e for e in errors]
    except (OSError, ValueError, KeyError, TypeError, AttributeError, OverflowError, UnicodeError) as exc:
        return ["gate evidence: " + str(exc)]
