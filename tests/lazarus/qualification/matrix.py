# SPDX-License-Identifier: GPL-2.0-or-later
"""Generate offline M8 qualification inputs or check a captured clangd reply."""
import argparse
import json
import os
from pathlib import Path
from urllib.parse import unquote, urlsplit


SIZES = (40, 150, 1000)
CALLERS = (10, 200, 660, 1300, 5000)
LANGUAGES = ("c", "cpp", "python")
INCOMING_KB = (50, 100, 160, 320)


def write(path, text):
    path.parent.mkdir(exist_ok=True, parents=True)
    path.write_bytes(text.encode("ascii"))


def write_json(path, data):
    write(path, json.dumps(data, sort_keys=True, indent=2) + "\n")


def difficult(language):
    if language == "python":
        result = {
            "branches.py": "def branches(x: int) -> int:\n" +
                "".join(f"    if x == {i}: return {i}\n" for i in range(3000)) +
                "    return -1\n",
            "missing.py": "".join(f"import missing_lapis_{i}\n" for i in range(300)),
            "stubs.py": "import dependency\nvalue = dependency.api999()\n",
            "dependency/__init__.pyi": "".join(
                f"def api{i}() -> int: ...\n" for i in range(1000)),
        }
        for kb in (10, 50, 100, 250, 500):
            lines = ""
            i = 0
            while len(lines) + 100 < kb * 1000:
                lines += f"def unread_{i}() -> int: return {i}\n"
                i += 1
            result[f"unread_{kb}.py"] = lines + "#" * (kb * 1000 - len(lines) - 1) + "\n"
        return result

    if language == "cpp":
        header = ("#pragma once\ntemplate<int N> struct Box { static constexpr int value = N; };\n"
                  + "".join(f"template struct Box<{i}>;\n" for i in range(2000)))
        line = "int heavy_{0}() {{ return Box<{0}>::value; }}\n"
    else:
        header = "#pragma once\n" + "".join(
            f"#define MACRO_{i}(x) ((x) + {i})\n" for i in range(2000))
        line = "int heavy_{0}(void) {{ return MACRO_{1}({0}); }}\n"
    unit = '#include "heavy.h"\n' + "".join(line.format(i, i % 2000) for i in range(9999))
    return {"heavy.h": header, f"heavy.{language}": unit}


def project(folder, size, language, calibration):
    key = f"{size}/{language}"
    root = folder / key
    native = language != "python"
    ext = language if native else "py"
    provider = "provider." + ext
    entry = "entry." + ext
    targets = {f"hub_{n}": n for n in CALLERS}
    if native:
        targets.update({f"probe_{kb}": n for kb, n in zip(INCOMING_KB, calibration)})
    files = difficult(language)
    difficult_files = sorted(files)
    files[provider] = ""
    if native:
        files["hub.h"] = "#pragma once\n"
    records = {}
    for symbol, count in targets.items():
        definition = [provider, files[provider].count("\n"), 4]
        records[symbol] = dict(definition=definition, callers=[], count=count)
        if native:
            records[symbol]["declaration"] = ["hub.h", files["hub.h"].count("\n"), 4]
            files["hub.h"] += f"int {symbol}(void);\n"
            files[provider] += f"int {symbol}(void) {{ return {count}; }}\n"
        else:
            files[provider] += f"def {symbol}() -> int: return {count}\n"

    if native:
        files["hub.h"] += ("int original(void);\nint alternate(void);\n"
                           "#define SELECTED original\n")
        files[provider] += "int original(void) { return 1; }\nint alternate(void) { return 2; }\n"
        prefix = '#include "hub.h"\n'
        selector = "int select_target(void) { return SELECTED(); }\n"
    else:
        files[provider] += "def original(): return 1\ndef alternate(): return 2\n"
        prefix = "import provider\n"
        selector = "def select_target(): return provider.original()\n"
    files[entry] = prefix + selector
    others = [f"client_{i:04}.{ext}" for i in range(size - len(files))]
    files.update(dict.fromkeys(others, prefix))
    for symbol, count in targets.items():
        for i in range(count):
            path = entry if i == 0 else others[(i - 1) % len(others)]
            caller = f"call_{symbol}_{i}"
            line = (f"int {caller}(void) {{ return {symbol}(); }}\n" if native else
                    f"def {caller}() -> int: return provider.{symbol}()\n")
            records[symbol]["callers"].append(
                [path, files[path].count("\n"), line.rindex(symbol), caller])
            files[path] += line
    for path, content in files.items():
        write(root / path, content)
    overlays = {}
    for path in ([entry, "hub.h"] if native else [entry]):
        overlay = f"overlays/{key}/{path}.txt"
        changed = files[path].replace("original", "alternate") if not native else (
            files[path].replace("SELECTED original", "SELECTED alternate") if path == "hub.h"
            else files[path].replace("SELECTED()", "alternate()"))
        write(folder / overlay, changed)
        overlays[path] = overlay
    if native:
        compiler, standard = ("clang", "-std=c17") if language == "c" else ("clang++", "-std=c++17")
        write_json(root / "compile_commands.json", [
            dict(directory=str(root.resolve()), file=path, arguments=[compiler, standard, "-c", path])
            for path in sorted(files) if path.endswith("." + ext)])
    return dict(root=key, files=sorted(files), targets=records, entry=entry,
                difficult=difficult_files, overlays=overlays,
                edit=dict(caller="select_target", disk="original", dirty="alternate"))


def candidates(folder, size):
    key = f"candidates/{size}"
    root = folder / key
    write(root / "provider.py", "def hub(): return 1\n")
    write(root / "facade.py", "from provider import hub as public\n")
    cases = {
        "direct": "from provider import hub\ndef run(): return hub()\n",
        "alias": "from provider import hub as local\ndef run(): return local()\n",
        "module_alias": "import provider as p\ndef run(): return p.hub()\n",
        "reexport": "from facade import public\ndef run(): return public()\n",
        "reexport_alias": "from facade import public as run_it\ndef run(): return run_it()\n",
        "shadow": "def run(hub): return hub()\n",
        "rebound": "from provider import hub\nhub = lambda: 2\ndef run(): return hub()\n",
        "comment": "# hub()\n",
    }
    calls = {}
    negatives = {}
    for i in range(size - 2):
        path = f"candidate_{i:05}.py"
        if i < 5 * len(cases):
            kind = list(cases)[i % len(cases)]
            source = cases[kind]
            if kind in ("shadow", "rebound", "comment"):
                negatives[path] = kind
            else:
                calls[path] = kind
        else:
            source = f"value = {i}\n"
        write(root / path, source)
    return dict(root=key, size=size, target="provider.hub", calls=calls, negatives=negatives)


def generate(folder, calibration):
    if len(calibration) != len(INCOMING_KB) or min(calibration) < 2:
        raise ValueError("provide four probe caller counts, each at least two")
    folder.mkdir(parents=True, exist_ok=False)
    matrix = {
        "schema": 1,
        "projects": {},
        "sessions": [],
        "states": {"index": ["cold", "building", "ready", "warm-restart"],
                   "edit": ["clean", "just-edited", "unsaved-header-native"]},
        "methods": ["definition", "prepareCallHierarchy", "outgoingCalls",
                    "documentSymbol", "workspace/symbol"],
        "native_methods": ["references", "incomingCalls"],
        "editor": ["first-character", "following-character", "completion", "definition",
                   "rename-with-dialog", "hover", "code-actions", "navigation-history"],
        "incoming_target_bytes": {f"probe_{kb}": kb * 1000 for kb in INCOMING_KB},
        "candidates": [candidates(folder, n) for n in (1000, 10000)],
    }
    for size in SIZES:
        roots = []
        for language in LANGUAGES:
            item = project(folder, size, language, calibration)
            matrix["projects"][item["root"]] = item
            roots.append(item["root"])
            matrix["sessions"].append([item["root"]])
        matrix["sessions"].append(roots)
    write_json(folder / "matrix.json", matrix)


def check_references(folder, size, language, symbol, reply):
    """Require the exact multiset of locations for includeDeclaration=true."""
    key = f"{size}/{language}"
    project_data = json.loads((folder / "matrix.json").read_bytes())["projects"][key]
    record = project_data["targets"][symbol]
    root = (folder / key).resolve()
    expected = [record["definition"], record["declaration"]] + record["callers"]
    wanted = {(root / path, line, col) for path, line, col, *_ in expected}
    if len(wanted) != record["count"] + 2:
        raise ValueError("invalid fixture cardinality")
    message = json.loads(reply)
    if (message.get("jsonrpc") != "2.0" or message.get("id") is None or "error" in message
            or not isinstance(message.get("result"), list)):
        raise ValueError("expected a successful references response")
    observed = set()
    for location in message["result"]:
        uri = urlsplit(location["uri"])
        if uri.scheme != "file" or uri.netloc or uri.query or uri.fragment:
            raise ValueError("expected a local file URI")
        # clangd also emits percent-encoded drive colons on Windows.
        name = unquote(uri.path, errors="strict")
        if os.name == "nt" and name.startswith("/") and name[2:3] == ":":
            name = name[1:]
        path = Path(name)
        if not path.is_absolute():
            raise ValueError("expected an absolute path")
        start, end = location["range"]["start"], location["range"]["end"]
        line, col = start["line"], start["character"]
        if (any(type(v) is not int for v in (line, col, end["line"], end["character"]))
                or end != dict(line=line, character=col + len(symbol))):
            raise ValueError("invalid symbol range")
        observed.add((path, line, col))
    if len(message["result"]) != len(observed) or observed != wanted:
        raise ValueError(f"invalid references: {len(wanted - observed)} missing, "
                         f"{len(observed - wanted)} unexpected, "
                         f"{len(message['result']) - len(observed)} duplicates")
    return dict(locations=len(observed), files=len({p for p, _, _ in observed}), bytes=len(reply))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    build = commands.add_parser("generate")
    build.add_argument("folder", type=Path)
    build.add_argument("--probe-callers", type=int, nargs=4, default=[100, 200, 320, 640])
    check = commands.add_parser("check-references")
    check.add_argument("folder", type=Path)
    check.add_argument("size", type=int, choices=SIZES)
    check.add_argument("language", choices=("c", "cpp"))
    check.add_argument("symbol")
    check.add_argument("reply", type=Path)
    args = parser.parse_args()
    if args.command == "generate":
        generate(args.folder, args.probe_callers)
    else:
        print(json.dumps(check_references(args.folder, args.size, args.language, args.symbol,
                                          args.reply.read_bytes())))
