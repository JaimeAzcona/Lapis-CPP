"""Additional fail-closed checks for experimental native component evidence.

These checks do not authenticate the recorder. The public certification guard
remains closed until a trusted collector supplies and binds these artifacts.
"""
import hashlib
import json
import math
from pathlib import Path

from verify_native_delivery import METHODS, verify_delivery
from verify_relationships import bind_submissions, native_records, verify
from verify_preparation import verify as verify_preparation
from verify_gate_artifacts import verify_gate_artifacts


def validate_native_components(manifest, rows, root):
    errors = []
    root = Path(root).resolve()

    def artifact(item):
        path = (root / item["file"]).resolve()
        if not path.is_relative_to(root) or not path.is_file():
            raise ValueError("missing or unsafe native artifact")
        raw = path.read_bytes()
        if hashlib.sha256(raw).hexdigest() != item["sha256"].lower():
            raise ValueError("native artifact hash mismatch")
        return raw.decode("utf-8-sig")

    try:
        # The preparation pins must ultimately be supplied by the trusted
        # recorder. A self-consistent local copy alone is insufficient.
        prep = manifest["native_preparation"]
        prep_root = (root / prep["directory"]).resolve()
        if not prep_root.is_relative_to(root):
            raise ValueError("unsafe preparation directory")
        prep_errors = verify_preparation(prep_root, prep["manifest_sha256"],
                                         prep["steps_sha256"], manifest["candidate"])
        if prep_errors:
            raise ValueError("invalid preparation: " + "; ".join(prep_errors))
        gate_errors = verify_gate_artifacts(root, manifest)
        if gate_errors:
            raise ValueError("invalid gate artifacts: " + "; ".join(gate_errors))
        for gate in ("functional", "typing", "ui", "memory", "freshness", "recovery", "stress", "legacy"):
            receipt = json.loads(artifact(manifest["gates"][gate]))
            if (receipt.get("gate") != gate or receipt.get("status") != "pass"
                    or receipt.get("candidate") != manifest["candidate"]
                    or receipt.get("contract_sha256") != manifest["contract_sha256"]
                    or receipt.get("preparation_manifest_sha256") != prep["manifest_sha256"]):
                raise ValueError("gate is not bound to this preparation: " + gate)
            # Status alone cannot establish a gate. Require a separately
            # hashed result artifact and bind it to the preparation receipt.
            result = json.loads(artifact(receipt["result_artifact"]))
            if (result.get("gate") != gate or result.get("status") != "pass"
                    or result.get("candidate") != manifest["candidate"]
                    or result.get("contract_sha256") != manifest["contract_sha256"]
                    or result.get("preparation_manifest_sha256") != prep["manifest_sha256"]
                    or not isinstance(result.get("checks"), list) or not result["checks"]
                    or any(not isinstance(check, dict) or check.get("passed") is not True
                           for check in result["checks"])):
                raise ValueError("missing or failed gate result artifact: " + gate)
            required = manifest["gate_checks"][gate]
            checks = result["checks"]
            if (not isinstance(required, list) or not required or len(set(required)) != len(required)
                    or [check.get("id") for check in checks] != required):
                raise ValueError("gate check inventory differs: " + gate)
            for check in checks:
                if not artifact(check["artifact"]).strip():
                    raise ValueError("empty gate artifact: " + gate)

        blocks = {b["id"] for b in manifest["blocks"]}
        runs = manifest["runs"]
        plan = manifest["native_plan"]
        evidence = manifest["native_evidence"]
        if set(plan) != blocks or set(evidence) != blocks:
            raise ValueError("native block inventory differs")
        measured = {}
        for row in rows:
            if row.get("kind") == "progress":
                continue
            key = (row["block"], row["arm"], row["operation"],
                   row.get("scenario", "") if manifest.get("version") == 2 else "", row["attempt"])
            if key in measured:
                raise ValueError("duplicate statistical attempt")
            measured[key] = row
        used = set()
        trace_hashes = set()
        for bid in sorted(blocks):
            if set(plan[bid]) != {"m7", "off", "on"} or set(evidence[bid]) != set(plan[bid]):
                raise ValueError("native arm inventory differs")
            for arm in ("m7", "off", "on"):
                run = runs[bid][arm]
                item = evidence[bid][arm]
                receipt = json.loads(artifact(run))
                if item["trace"]["sha256"].lower() != receipt.get("native_trace_sha256"):
                    raise ValueError("trace is not bound to run receipt")
                trace_hash = item["trace"]["sha256"].lower()
                if trace_hash in trace_hashes:
                    raise ValueError("reused native trace")
                trace_hashes.add(trace_hash)
                events = [json.loads(line) for line in artifact(item["trace"]).splitlines()]
                native_arm = {"m7": "m7", "off": "graph-off", "on": "graph-on"}[arm]
                expected = {}
                links = {}
                for entry in plan[bid][arm]:
                    if (type(entry["pair"]) is not int or entry["pair"] < 1
                            or type(entry["warmup"]) is not bool):
                        raise ValueError("invalid native attempt identity")
                    identity = (entry["scenario"], native_arm, entry["pair"], entry["warmup"])
                    op = entry["operation"]
                    method = ("diagnostics" if op in ("passive-diagnostics", "deep-diagnostics")
                              else op.removeprefix("deep-"))
                    if identity in expected or method not in ("diagnostics", "completion", "definition", "rename"):
                        raise ValueError("duplicate or unsupported native attempt")
                    scenario = entry["scenario"]
                    if op == "passive-diagnostics":
                        if scenario != "stream":
                            raise ValueError("passive scenario differs")
                    elif (not op.startswith("deep-") or "/" not in scenario
                          or scenario.rsplit("/", 1)[0] not in
                          ("incoming", "edit-incoming", "references", "edit-references")
                          or scenario.rsplit("/", 1)[1] != method):
                        raise ValueError("explicit scenario differs from operation")
                    expected[identity] = method
                    if not entry["warmup"]:
                        if type(entry.get("attempt")) is not int or entry["attempt"] < 1:
                            raise ValueError("invalid statistical attempt identity")
                        scope = (scenario.split("/", 1)[0] if manifest.get("version") == 2 else "")
                        key = (bid, arm, op, scope, entry["attempt"])
                        if key in used or key not in measured:
                            raise ValueError("native attempt has no unique statistical row")
                        used.add(key)
                        links[identity] = key
                        row = measured[key]
                        if (row.get("native_scenario") != scenario or row.get("native_pair") != entry["pair"]):
                            raise ValueError("statistical scenario or pair differs from native plan")
                if not expected:
                    raise ValueError("empty native attempt plan")
                results = verify_delivery(events, expected, run["id"])
                for result in results:
                    identity = result["identity"]
                    if identity not in links:
                        continue
                    row = measured[links[identity]]
                    latency = row.get("latency_ms")
                    if (row.get("run_id") != run["id"] or row.get("status") != "delivered"
                            or type(latency) not in (int, float) or not math.isfinite(latency)
                            or abs(latency - result["milliseconds"]) > .01):
                        raise ValueError("native delivery differs from statistical row")
                    # Current lifecycle records do not prove complete client
                    # overhead or absence of contention. Reject asserted
                    # values until those collectors have been reviewed.
                    if row.get("client_ms") is not None or row.get("contention") != "unknown":
                        raise ValueError("unverified client overhead or contention classification")
                    conn = result["connection"]
                    records = [e for e in events if e["connection"] == conn]
                    token = result["attempt"]
                    markers = {e["event"]: e["stamp"] for e in records
                               if e.get("attempt") == token}
                    if expected[identity] == "diagnostics" or arm == "m7":
                        if row.get("wire_ms") is not None:
                            raise ValueError("wire time unavailable for this native observation")
                    else:
                        visible = next(e for e in records if e.get("event") == "visible"
                                       and e.get("method") == METHODS[expected[identity]]
                                       and markers["attempt_input"] <= e["stamp"] <= markers["attempt_end"])
                        request = [e for e in records if e.get("request") == visible["request"]
                                   and e.get("id") == visible["id"]]
                        stages = {e["event"]: e["stamp"] for e in request}
                        frequency = next(e["frequency"] for e in records if e["event"] == "trace_start")
                        wire = (stages["first"] - stages["written"]) * 1000 / frequency
                        value = row.get("wire_ms")
                        if (type(value) not in (int, float) or not math.isfinite(value)
                                or abs(value - wire) > .01):
                            raise ValueError("native wire time differs from statistical row")
        if used != set(measured):
            raise ValueError("statistical rows lack native delivery evidence")

        for bid in sorted(blocks):
            item = evidence[bid]["on"]
            receipt = json.loads(artifact(runs[bid]["on"]))
            sem = item["semantic"]
            for name in ("inventory", "log"):
                if sem[name]["sha256"].lower() != receipt.get("semantic_" + name + "_sha256"):
                    raise ValueError("semantic evidence is not bound to run receipt")
            metadata = json.loads(artifact(sem["inventory"]))
            frozen = manifest["semantic_fixtures"][bid]
            if any(metadata.get(k) != frozen.get(k) for k in
                   ("kind", "source_sha256", "target_sha256")):
                raise ValueError("semantic fixture differs from frozen contract")
            if metadata.get("run") != runs[bid]["on"]["id"]:
                raise ValueError("semantic run identity differs")
            for field in ("source", "target"):
                path = (root / metadata[field]).resolve()
                if not path.is_relative_to(root) or not path.is_file():
                    raise ValueError("unsafe or missing semantic fixture")
                metadata[field] = str(path)
            if metadata["source"] == metadata["target"]:
                raise ValueError("semantic source and target must differ")
            submitted, completed = native_records(artifact(sem["log"]).splitlines())
            inventory = bind_submissions(metadata, submitted)
            confirmed, rejected = verify(completed, inventory)
            if any(reason not in ("stale outcome", "deferred outcome") for _, reason in rejected):
                raise ValueError("invalid or missing semantic outcome")
            opportunities = manifest["opportunities"][bid]
            by_line = frozen["opportunity_by_line"]
            ids = set()
            for fact in confirmed:
                oid = by_line.get(str(fact["line"]))
                truth = opportunities.get(oid)
                payload = {k: fact[k] for k in ("owner", "callee", "line", "revision")}
                digest = hashlib.sha256(json.dumps(payload, sort_keys=True,
                    separators=(",", ":")).encode()).hexdigest()
                if (oid is None or oid in ids or truth != [fact["revision"], digest]):
                    raise ValueError("confirmed relationship differs from fixture truth")
                ids.add(oid)
            progress = [r for r in rows if r.get("kind") == "progress" and r.get("block") == bid]
            if (len(progress) != 1 or progress[0].get("confirmed") != len(ids)
                    or progress[0].get("eligible") != len(opportunities)):
                raise ValueError("semantic progress differs from native confirmations")
            # Rejected observations remain in the native log and count toward
            # neither confirmed opportunities nor the acceptance floor.
            if len(confirmed) + len(rejected) < len(inventory["attempts"]):
                raise ValueError("incomplete semantic outcome inventory")
    except (OSError, ValueError, KeyError, TypeError, AttributeError, OverflowError) as exc:
        errors.append("native evidence: " + str(exc))
    return errors
