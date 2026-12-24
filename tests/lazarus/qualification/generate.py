# SPDX-License-Identifier: GPL-2.0-or-later
"""Generate offline source trees and a provider-independent call manifest."""
import argparse
import json
from pathlib import Path


def generate(folder, modules=500, depth=128, rows=20000):
    if min(modules, depth, rows) < 1:
        raise ValueError("modules, depth and rows must all be positive")
    folder.mkdir(parents=True, exist_ok=False)
    for root in ("primary", "secondary", "native", "overlays"):
        (folder / root).mkdir()

    def write(path, content):
        (folder / path).write_bytes(content.encode("ascii"))

    disk = {}

    def leaf(path, name, value):
        write(path, f"def {name}() -> int:\n    return {value}\n")

    def caller(root, module, name, provider, symbol, prefix="", definition_line=0):
        path = f"{root}/{module}.py"
        text = (f"from {provider} import {symbol}\n\n" + prefix +
                f"def {name}() -> int:\n    return {symbol}()\n")
        write(path, text)
        disk[path] = {
            "caller": name, "target": f"{root}/{provider}.py", "symbol": symbol,
            "definition": [definition_line, 4], "calls": [[3 + prefix.count("\n"), 11]],
        }

    for root, value in (("primary", 1), ("secondary", 2)):
        leaf(f"{root}/provider.py", "hub", value)
        caller(root, "entry", "run", "provider", "hub")
    for i in range(modules):
        caller("primary", f"user_{i:05}", f"use_{i:05}", "provider", "hub")
    leaf("primary/seldom.py", "rare", 3)
    caller("primary", "only", "once", "seldom", "rare")

    # Each chain terminates locally. Neither has any path to the hub.
    for label, length in (("chain", depth), ("island", 3)):
        for i in range(length):
            name = f"{label}_{i:05}"
            target = f"{label}_{i+1:05}"
            caller("primary", name, name, target, target, definition_line=2 if i+1 < length else 0)
        tail = f"{label}_{length:05}"
        leaf(f"primary/{tail}.py", tail, length)

    prefix = "".join(f"def generated_{i:05}(value: int) -> int:\n    return value + {i}\n\n"
                     for i in range(rows))
    caller("primary", "large", "last", "provider", "hub", prefix)

    # Same spelled call at the same position, different module after the edit.
    leaf("primary/alternate.py", "hub", 4)
    edited = "primary/entry.py"
    overlay = "overlays/entry.txt"
    write(overlay, "from alternate import hub\n\ndef run() -> int:\n    return hub() + hub()\n")
    dirty = dict(disk[edited], target="primary/alternate.py", calls=[[3, 11], [3, 19]])

    # A single translation unit needs no build database or system headers.
    cpp = "native/main.cpp"
    write(cpp, "int hub() { return 1; }\nint main() {\n    int total = 0;\n" +
          "    total += hub();\n" * 3600 + "    return total;\n}\n")
    disk[cpp] = {"caller": "main", "target": cpp, "symbol": "hub",
                 "definition": [0, 4], "calls": [[i+3, 13] for i in range(3600)]}
    manifest = {
        "schema": 1, "roots": {"primary": "python", "secondary": "python", "native": "cpp"},
        "parameters": {"modules": modules, "depth": depth, "rows": rows},
        "disk": disk,
        "dirty": {"path": edited, "overlay": overlay, "replace": dirty},
    }
    write("expected.json", json.dumps(manifest, sort_keys=True) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--modules", type=int, default=500)
    parser.add_argument("--depth", type=int, default=128)
    parser.add_argument("--rows", type=int, default=20000)
    args = parser.parse_args()
    generate(**vars(args))
