"""Verify experimental native call-site definition observations.

This is a component verifier, not a certification entry point. Its inventory and
fixture hashes must be independently pinned by the run collector. Native logs
without a matching inventory remain unverified.
"""
import hashlib
import json
import os
import re
from pathlib import Path
from urllib.parse import unquote


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def same_uri(a, b):
    if not isinstance(a, str) or not isinstance(b, str):
        return False
    # Only permit the URI spelling differences used by PathToUri.
    if not a.startswith("file:///") or not b.startswith("file:///"):
        return False
    if any(re.search(r"%(?:2f|5c|00)|%(?![0-9a-fA-F]{2})", x, re.I) or
           any(c in x for c in ("?", "#", "\\")) for x in (a, b)):
        return False
    a, b = unquote(a), unquote(b)
    return os.path.normcase(a) == os.path.normcase(b)


def native_records(lines):
    """Separate submission and completion records from one native process log."""
    submitted, completed = [], []
    for line in lines:
        for prefix, output in (("qual_relationship_submit ", submitted),
                               ("qual_relationship ", completed)):
            if line.startswith(prefix):
                record = json.loads(line[len(prefix):])
                if not isinstance(record, dict):
                    raise ValueError("invalid native record")
                output.append(record)
                break
    return submitted, completed


def bind_submissions(metadata, submissions):
    """Bind native submissions to externally pinned fixture and run metadata.

    The enclosing run manifest must pin the native log hash and this metadata.
    This function alone cannot authenticate a log.
    """
    inventory = dict(metadata, attempts={})
    source = Path(metadata["source"]).resolve().as_uri()
    target = Path(metadata["target"]).resolve().as_uri()
    target_text = Path(metadata["target"]).read_text(encoding="utf-8-sig").splitlines()
    previous = None
    inventory["dispositions"] = []
    for entry in submissions:
        ticket = entry.get("ticket")
        sequence = entry.get("submission")
        if type(sequence) is not int or (previous is not None and sequence != previous + 1):
            raise ValueError("missing or unordered submission")
        previous = sequence
        disposition = entry.get("disposition")
        if type(ticket) is not int or disposition not in ("accepted", "coalesced", "rejected"):
            raise ValueError("invalid submitted ticket")
        if ((disposition == "rejected" and ticket != 0)
                or (disposition != "rejected" and ticket <= 0)):
            raise ValueError("invalid submission disposition")
        if (entry.get("run") != metadata["run"] or entry.get("method") != "textDocument/definition"
                or not same_uri(entry.get("uri"), source)
                or not same_uri(entry.get("target_uri"), target)):
            raise ValueError("submitted request identity mismatch")
        try:
            params = json.loads(entry["params"])
            position = params["position"]
            if (not same_uri(params["textDocument"]["uri"], source)
                    or position != {"line": entry["line"], "character": entry["column"]}):
                raise ValueError("submitted request position mismatch")
        except (KeyError, TypeError, json.JSONDecodeError) as error:
            raise ValueError("invalid submitted request") from error
        if (type(entry.get("target_revision")) is not int or entry["target_revision"] <= 0
                or not isinstance(entry.get("target_text"), str)
                or entry["target_text"].splitlines() != target_text):
            raise ValueError("submitted target buffer differs from fixture")
        inventory["dispositions"].append((sequence, ticket, disposition))
        if disposition == "rejected":
            continue
        key = str(ticket)
        identity = {k: entry[k] for k in ("run", "line", "column", "revision", "lease", "stamp",
                                          "target_revision")}
        if disposition == "coalesced":
            if inventory["attempts"].get(key) != identity:
                raise ValueError("coalesced request differs from original")
        elif key in inventory["attempts"]:
            raise ValueError("duplicate accepted ticket")
        else:
            inventory["attempts"][key] = identity
    return inventory


def verify(events, inventory):
    """Return confirmed relationships and reasons for every rejected observation."""
    confirmed, rejected, seen = [], [], set()
    source = Path(inventory["source"]).resolve()
    target = Path(inventory["target"]).resolve()
    if sha256(source) != inventory["source_sha256"] or sha256(target) != inventory["target_sha256"]:
        raise ValueError("fixture content differs from pinned inventory")
    source_lines = source.read_text(encoding="utf-8-sig").splitlines()
    target_lines = target.read_text(encoding="utf-8-sig").splitlines()
    kind = inventory["kind"]
    if kind not in ("py", "cpp", "c"):
        raise ValueError("unsupported fixture")
    if source == target:
        raise ValueError("source and target must differ")
    target_line, target_col = 4, 8 if kind != "c" else 4
    if target_line >= len(target_lines):
        raise ValueError("missing target")
    declaration = target_lines[target_line]
    if not declaration[target_col:].startswith("area(") or not (
        declaration.startswith("    def area(") if kind == "py" else
        declaration.startswith("    int area(") if kind == "cpp" else
        declaration.startswith("int area(")
    ):
        raise ValueError("target fixture declaration differs")
    expected = inventory["attempts"]
    for event in events:
        ticket = event.get("ticket")
        reason = None
        if type(ticket) is not int or ticket <= 0 or ticket in seen:
            reason = "missing or duplicate ticket"
        else:
            seen.add(ticket)
        attempt = expected.get(str(ticket))
        if not reason and not isinstance(attempt, dict):
            reason = "ticket absent from independent inventory"
        if not reason and any(event.get(k) != attempt.get(k) for k in
                              ("run", "line", "column", "revision", "target_revision")):
            reason = "request identity differs"
        if not reason and (type(event.get("target_revision")) is not int or
                           type(event.get("current_target_revision")) is not int or
                           event["target_revision"] <= 0 or
                           event["target_revision"] != event["current_target_revision"] or
                           not isinstance(event.get("target_text"), str) or
                           event["target_text"].splitlines() != target_lines):
            reason = "stale or mismatched target buffer"
        if not reason and (not same_uri(event.get("uri"), source.as_uri()) or
                           not same_uri(event.get("target_uri"), target.as_uri())):
            reason = "wrong document"
        owner = None
        if not reason:
            line, col = event.get("line"), event.get("column")
            if type(line) is not int or type(col) is not int or not 0 <= line < len(source_lines):
                reason = "invalid call site"
            else:
                text = source_lines[line]
                pattern = (r"def (use_\d+)\(s: Shape\): return s\.area\(\) \+ s\.area\(\)"
                           if kind == "py" else
                           r"int (use_\d+)\((?:Shape|struct Shape) s\) \{ return (?:s\.)?area\(.*")
                match = re.fullmatch(pattern, text)
                if not match or col != text.find("area(") or event.get("source") != text:
                    reason = "call site differs from fixture"
                else:
                    owner = match.group(1)
        if not reason and (type(event.get("revision")) is not int or event["revision"] <= 0
                           or type(event.get("current_revision")) is not int
                           or event["current_revision"] <= 0 or type(event.get("outcome")) is not int):
            reason = "invalid revision or outcome"
        if not reason and event["outcome"] in (9, 14):
            # Explicit stale/deferred outcomes carry no reply. Validate the
            # document and call site above even for these non-confirmations.
            if any(k in event for k in ("reply", "seen", "skipped")):
                reason = "unexpected payload on uncompleted outcome"
            else:
                reason = "stale outcome" if event["outcome"] == 9 else "deferred outcome"
        if not reason and event["revision"] != event["current_revision"]:
            reason = "unverified stale revision"
        if not reason and (event["outcome"] != 0 or
                           any(type(event.get(k)) is not int for k in ("lease", "stamp", "seen", "skipped"))
                           or event["lease"] <= 0 or event["stamp"] <= 0
                           or event["seen"] != 1 or event["skipped"] != 0):
            reason = "incomplete or unsuccessful response"
        if not reason and any(event.get(k) != attempt.get(k) for k in ("lease", "stamp")):
            reason = "response origin differs"
        if not reason:
            try:
                location = json.loads(event["reply"])
                uri = location.get("uri", location.get("targetUri"))
                span = location.get("selectionRange", location.get("targetSelectionRange", location.get("range")))
                wanted = {"start": {"line": target_line, "character": target_col},
                          "end": {"line": target_line, "character": target_col + 4}}
                if not same_uri(uri, target.as_uri()) or span != wanted:
                    reason = "definition target differs"
            except (KeyError, ValueError, TypeError, AttributeError):
                reason = "invalid definition payload"
        if reason:
            rejected.append((ticket, reason))
        else:
            confirmed.append({"ticket": ticket, "owner": owner, "callee": "area",
                              "line": event["line"], "revision": event["revision"]})
    for ticket in expected:
        if int(ticket) not in seen:
            rejected.append((int(ticket), "missing native outcome"))
    return confirmed, rejected
