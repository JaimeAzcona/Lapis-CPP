# SPDX-License-Identifier: GPL-2.0-or-later
"""Check matrix source facts and adversarial synthetic replies, offline."""
import ast
from collections import Counter, defaultdict
import json
from pathlib import Path
import re
import runpy
from tempfile import TemporaryDirectory
import unittest


matrix = runpy.run_path(str(Path(__file__).with_name("matrix.py")))


class MatrixTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name) / "space #1"
        matrix["generate"](cls.base, [100, 200, 320, 640])
        cls.plan = json.loads((cls.base / "matrix.json").read_bytes())

    def test_projects(self):
        with self.assertRaises(FileExistsError):
            matrix["generate"](self.base, [100, 200, 320, 640])
        sessions = []
        for size in (40, 150, 1000):
            mixed = []
            for language in ("c", "cpp", "python"):
                key = f"{size}/{language}"
                sessions.append([key])
                mixed.append(key)
                project = self.plan["projects"][key]
                root = self.base / key
                paths = sorted(p.relative_to(root).as_posix() for p in root.rglob("*")
                               if p.is_file() and p.suffix != ".json")
                self.assertEqual(paths, project["files"])
                self.assertEqual(len(paths), size)
                sources = {path: (root / path).read_text(encoding="ascii").splitlines()
                           for path in paths}
                symbols = {f"hub_{n}": n for n in (10, 200, 660, 1300, 5000)}
                if language != "python":
                    symbols.update(probe_50=100, probe_100=200, probe_160=320, probe_320=640)
                    db = json.loads((root / "compile_commands.json").read_bytes())
                    self.assertEqual(sorted(c["file"] for c in db),
                                     [p for p in paths if p.endswith("." + language)])
                    self.assertTrue(all(Path(c["directory"]) == root.resolve() for c in db))
                    self.assertEqual(len(sources[f"heavy.{language}"]), 10000)
                    self.assertGreaterEqual(len(sources["heavy.h"]), 2000)
                    self.assertIn("#define SELECTED alternate",
                                  (self.base / project["overlays"]["hub.h"]).read_text())
                else:
                    for kb in (10, 50, 100, 250, 500):
                        self.assertEqual((root / f"unread_{kb}.py").stat().st_size, kb * 1000)
                    self.assertEqual(len(sources["missing.py"]), 300)
                    self.assertEqual(len(sources["dependency/__init__.pyi"]), 1000)
                    self.assertEqual(sum("if " in s for s in sources["branches.py"]), 3000)
                    for path in paths:
                        ast.parse((root / path).read_bytes(), filename=path)
                entry = project["entry"]
                dirty = (self.base / project["overlays"][entry]).read_text().splitlines()
                self.assertIn("alternate()", dirty[1])
                self.assertEqual(dirty[2:], sources[entry][2:])
                self.assertEqual(project["targets"].keys(), symbols.keys())
                calls = defaultdict(list)
                for path, lines in sources.items():
                    for i, line in enumerate(lines):
                        match = re.search(r"(call_\w+)\(.*return (?:provider\.)?(\w+)\(\)", line)
                        if match:
                            caller, name = match.groups()
                            calls[name].append([path, i, match.start(2), caller])
                for name, count in symbols.items():
                    record = project["targets"][name]
                    self.assertEqual(record["count"], count)
                    self.assertEqual(len(set(row[3] for row in calls[name])), count)
                    self.assertEqual(sum(row[0] == entry for row in calls[name]), 1)
                    self.assertEqual(sorted(calls[name]), sorted(record["callers"]))
                    for field in ("definition", "declaration"):
                        if field in record:
                            path, i, col = record[field]
                            self.assertTrue(sources[path][i][col:].startswith(name + "("))
            sessions.append(mixed)
        self.assertEqual(self.plan["sessions"], sessions)

    def test_candidates(self):
        self.assertEqual([c["size"] for c in self.plan["candidates"]], [1000, 10000])
        for item in self.plan["candidates"]:
            root = self.base / item["root"]
            self.assertEqual(len(list(root.glob("*.py"))), item["size"])
            self.assertEqual(Counter(item["calls"].values()), {
                "direct": 5, "alias": 5, "module_alias": 5, "reexport": 5, "reexport_alias": 5})
            self.assertTrue(item["negatives"].keys().isdisjoint(item["calls"]))
            for path, kind in item["calls"].items():
                source = (root / path).read_text()
                ast.parse(source)
                self.assertEqual("hub" in source, not kind.startswith("reexport"))

    def test_complete_references(self):
        for language in ("cpp", "c"):
            key = f"150/{language}"
            symbol = "hub_5000"
            root = self.base / key
            locations = []
            for path in root.iterdir():
                if path.suffix == ".json":
                    continue
                for line, text in enumerate(path.read_text().splitlines()):
                    col = text.rfind(symbol + "(")
                    if col >= 0:
                        locations.append(dict(uri=path.as_uri().replace(":/", "%3A/").replace(
                            "file%3A", "file:"), range=dict(
                                start=dict(line=line, character=col),
                                end=dict(line=line, character=col + len(symbol)))))

            def check(result):
                raw = json.dumps(dict(jsonrpc="2.0", id=7, result=result)).encode()
                return matrix["check_references"](self.base, 150, language, symbol, raw)

            self.assertEqual(len(locations), 5002)
            self.assertEqual(check(locations)["files"], 148)
            for invalid in (None, locations[:1000], locations[:1], locations + locations[:1],
                            locations[:-1] + locations[:1]):
                with self.assertRaises(ValueError):
                    check(invalid)
            locations[0]["range"]["start"]["line"] += 1
            with self.assertRaises(ValueError):
                check(locations)


if __name__ == "__main__":
    unittest.main()
