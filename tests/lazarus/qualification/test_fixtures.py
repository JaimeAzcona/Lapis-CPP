# SPDX-License-Identifier: GPL-2.0-or-later
"""Verify the generated fixture grammar without importing any fixture code."""
import ast
import json
from pathlib import Path
import runpy
from tempfile import TemporaryDirectory
import unittest


generate = runpy.run_path(str(Path(__file__).with_name("generate.py")))["generate"]


def python_calls(folder, root, overlay=None):
    definitions = {}
    calls = {}
    for path in sorted((folder / root).glob("*.py")):
        key = path.relative_to(folder).as_posix()
        text = (folder / overlay["overlay"] if overlay and key == overlay["path"]
                else path).read_bytes().decode("ascii")
        tree = ast.parse(text, filename=key)
        imports = {}
        for stmt in tree.body:
            if isinstance(stmt, ast.ImportFrom):
                for item in stmt.names:
                    imports[item.name] = f"{root}/{stmt.module}.py"
            elif isinstance(stmt, ast.FunctionDef):
                definitions[key, stmt.name] = [stmt.lineno - 1, stmt.col_offset + len("def ")]
                for node in ast.walk(stmt):
                    if isinstance(node, ast.Call):
                        symbol = node.func.id
                        target = imports[symbol]
                        sites = calls.setdefault((key, stmt.name, target, symbol), [])
                        sites.append([node.lineno - 1, node.col_offset])
            else:
                raise ValueError(f"Unexpected statement in {key}")
    if len({group[0] for group in calls}) != len(calls):
        raise ValueError("Multiple distinct call groups in one fixture file")
    return {
        key: {"caller": name, "target": target, "symbol": symbol,
              "definition": definitions[target, symbol], "calls": sorted(sites)}
        for (key, name, target, symbol), sites in calls.items()
    }


class FixtureTests(unittest.TestCase):
    def test_default_manifest(self):
        with TemporaryDirectory() as temp:
            base = Path(temp) / "project"
            generate(base)
            expected = json.loads((base / "expected.json").read_bytes())
            self.assertEqual(expected["roots"], {
                "primary": "python", "secondary": "python", "native": "cpp"})
            disk = expected["disk"]
            edit = expected["dirty"]
            self.assertEqual(edit["path"], "primary/entry.py")
            self.assertEqual(disk[edit["path"]]["target"], "primary/provider.py")
            self.assertEqual(edit["replace"]["target"], "primary/alternate.py")
            self.assertGreater((base / "primary/large.py").stat().st_size, 1024**2)
            for state in (None, edit):
                observed = python_calls(base, "primary", state)
                observed.update(python_calls(base, "secondary", state))
                wanted = {key: value for key, value in disk.items() if key.endswith(".py")}
                if state:
                    wanted[edit["path"]] = edit["replace"]
                self.assertEqual(observed.keys(), wanted.keys())
                for path in observed:
                    self.assertEqual(observed[path], wanted[path], path)
                self.assertEqual(sum(len(r["calls"]) for r in observed.values()
                                     if r["symbol"] == "rare"), 1)
                self.assertEqual(sum(len(r["calls"]) for r in observed.values()
                                     if r["target"] == "primary/provider.py"), 501 if state else 502)
                for label, length in (("chain", 128), ("island", 3)):
                    path = f"primary/{label}_00000.py"
                    for step in range(1, length+1):
                        path = observed[path]["target"]
                        self.assertEqual(path, f"primary/{label}_{step:05}.py")
                    self.assertNotIn(path, observed)

            cpp = "native/main.cpp"
            lines = (base / cpp).read_text(encoding="ascii").splitlines()
            self.assertEqual(lines[0], "int hub() { return 1; }")
            self.assertEqual(lines[1], "int main() {")
            sites = [[i, line.index("hub")] for i, line in enumerate(lines)
                     if i and "hub(" in line]
            self.assertEqual(len(sites), 3600)
            self.assertEqual(disk[cpp], {"caller": "main", "target": cpp, "symbol": "hub",
                                         "definition": [0, lines[0].index("hub")], "calls": sites})

    def test_repeatable_and_fresh(self):
        with TemporaryDirectory() as temp:
            a, b = Path(temp) / "one", Path(temp) / "two"
            for path in (a, b):
                generate(path, modules=40, depth=4, rows=5)
            with self.assertRaises(FileExistsError):
                generate(a)

            def snapshot(folder):
                return {p.relative_to(folder): p.read_bytes() for p in folder.rglob("*") if p.is_file()}

            self.assertEqual(snapshot(a), snapshot(b))


if __name__ == "__main__":
    unittest.main()
