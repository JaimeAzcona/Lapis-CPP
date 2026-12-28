"""Fail-closed evaluator for a frozen, matched project-block attempt inventory.

Input is a manifest JSON and an NDJSON attempt stream. This evaluator never
collects measurements, and a passing report is not authorization to activate.
"""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
import math
import random
import re
from pathlib import Path
from native_evidence import validate_native_components

ARMS = ('m7', 'off', 'on')
# The receipt inventory is useful for development, but the native collector and
# gate/proof verifiers are not yet implemented. Keep the public CLI fail-closed
# until a reviewed implementation binds every claim to native artifacts.
NATIVE_EVIDENCE_VERIFIER_AVAILABLE = False
LIMITS = {
    ('passive-diagnostics', 'all'): 60,
    ('passive-diagnostics', 'uncontended'): 20,
    ('passive-diagnostics', 'client'): 20,
    ('deep-completion', 'all'): 100,
    ('deep-definition', 'all'): 100,
    ('deep-rename', 'all'): 150,
    ('deep-diagnostics', 'all'): 100,
}


def quantile(values, probability=.95):
    return sorted(values)[max(0, math.ceil(probability * len(values)) - 1)]


def finite(value):
    return type(value) in (int, float) and math.isfinite(value) and value >= 0


def evaluate(manifest, rows):
    errors = []
    try:
        version = manifest['version']
        if version not in (1, 2) or manifest['replicates'] < 1000:
            raise ValueError('invalid version or bootstrap count')
        if manifest['alpha'] != .05 or type(manifest['seed']) is not int:
            raise ValueError('invalid confidence settings')
        cells = manifest['cells']
        blocks = manifest['blocks']
        if not cells or not blocks:
            raise ValueError('empty design')
        projects = set()
        blockmap = {}
        project_by_block = {}
        design = manifest.get('design', 'independent-projects')
        if design not in ('independent-projects', 'fixed-corpus'):
            raise ValueError('unknown sampling design')
        scoped = version == 2
        if scoped and design != 'fixed-corpus':
            raise ValueError('scenario-separated design requires fixed corpus')
        if type(manifest.get('minimum_projects')) is not int or manifest['minimum_projects'] < 1:
            raise ValueError('minimum_projects must be positive')
        for block in blocks:
            bid, project, stratum = block['id'], block['project'], block['stratum']
            if not all(isinstance(x, str) and x for x in (bid, project, stratum)):
                raise ValueError('empty block identity')
            if bid in blockmap or (design == 'independent-projects' and project in projects):
                raise ValueError('duplicate block or independent project identity')
            blockmap[bid] = stratum
            project_by_block[bid] = project
            projects.add(project)
        if design == 'fixed-corpus':
            frozen = manifest['fixed_projects']
            if type(manifest.get('minimum_sessions')) is not int or manifest['minimum_sessions'] < 2:
                raise ValueError('at least two fixed-corpus sessions required')
            strata = set(blockmap.values())
            if not isinstance(frozen, dict) or set(frozen) != strata:
                raise ValueError('fixed project strata differ from inventory')
            if not manifest.get('session_protocol'):
                raise ValueError('missing reset and ordering protocol')
            for stratum in set(blockmap.values()):
                counts = Counter(project_by_block[b] for b, s in blockmap.items() if s == stratum)
                selected = frozen[stratum]
                if (not isinstance(selected, list) or not selected or len(set(selected)) != len(selected)
                        or set(selected) != set(counts) or len(selected) < manifest['minimum_projects']):
                    raise ValueError('fixed project set differs from stratum inventory')
                if len(set(counts.values())) != 1 or min(counts.values()) < manifest['minimum_sessions']:
                    raise ValueError('fixed corpus requires balanced sufficient sessions per project and stratum')
        strata = set(blockmap.values())
        scenarios = manifest.get('scenarios', {}) if scoped else {
            s: {op: [''] for op, _ in LIMITS} for s in strata}
        if scoped:
            operations = {op for op, _ in LIMITS}
            if not isinstance(scenarios, dict) or set(scenarios) != strata:
                raise ValueError('scenario strata differ')
            for s, mapping in scenarios.items():
                if not isinstance(mapping, dict) or set(mapping) != operations:
                    raise ValueError('incomplete scenario operations')
                for op, names in mapping.items():
                    if (not isinstance(names, list) or not names or len(set(names)) != len(names)
                            or any(not isinstance(n, str) or not n for n in names)):
                        raise ValueError('invalid scenario inventory')
                    if op == 'passive-diagnostics':
                        if names != ['stream']:
                            raise ValueError('invalid passive scenario')
                    elif set(names) not in ({'incoming', 'edit-incoming'}, {'references', 'edit-references'}):
                        raise ValueError('explicit scenarios must include edited and unedited pressure')
                if len({tuple(sorted(names)) for op, names in mapping.items() if op.startswith('deep-')}) != 1:
                    raise ValueError('explicit operation scenarios differ')
        cellmap = {}
        for cell in cells:
            scenario = cell['scenario'] if scoped else ''
            key = cell['stratum'], cell['operation'], cell['mode'], scenario
            if key in cellmap or key[0] not in blockmap.values() or scenario not in scenarios.get(key[0], {}).get(key[1], []):
                raise ValueError('duplicate cell or unknown stratum')
            if key[2] not in ('all', 'uncontended', 'client') or not finite(cell['limit_ms']):
                raise ValueError('invalid metric or limit')
            if (key[1], key[2]) not in LIMITS or cell['limit_ms'] != LIMITS[key[1], key[2]]:
                raise ValueError('unapproved metric or threshold')
            if type(cell['attempts']) is not int or cell['attempts'] < 1:
                raise ValueError('invalid attempt count')
            cellmap[key] = cell
        if set(blockmap.values()) != {k[0] for k in cellmap}:
            raise ValueError('stratum without cells')
        for stratum in strata:
            required = {(op, mode, scenario) for op, mode in LIMITS for scenario in scenarios[stratum][op]}
            if {(op, mode, scenario) for s, op, mode, scenario in cellmap if s == stratum} != required:
                raise ValueError(f'incomplete acceptance family {stratum}')
        expected = {(bid, op, scenario, i, arm) for bid, stratum in blockmap.items()
                    for (s, op, mode, scenario), cell in cellmap.items() if s == stratum
                    for i in range(1, cell['attempts'] + 1) for arm in ARMS}
        # One physical attempt supplies all metric modes for an operation.
        for s, op, _, scenario in cellmap:
            if len({c['attempts'] for (ss, oo, _, sc), c in cellmap.items()
                    if (ss, oo, sc) == (s, op, scenario)}) != 1:
                raise ValueError('inconsistent attempt count across modes')
        data = {}
        measured_progress = []
        for row in rows:
            if row.get('kind') == 'progress':
                measured_progress.append(row)
                continue
            key = row['block'], row['operation'], row['scenario'] if scoped else '', row['attempt'], row['arm']
            if key not in expected or key in data:
                errors.append(f'unexpected or duplicate attempt {key}')
                continue
            data[key] = row
            if row.get('status') != 'delivered':
                errors.append(f'required delivery failed {key}: {row.get("status")}')
            if not finite(row.get('latency_ms')):
                errors.append(f'invalid latency {key}')
            if row.get('contention') not in ('none', 'observed', 'unknown'):
                errors.append(f'invalid contention {key}')
            if row.get('wire_ms') is not None and not finite(row['wire_ms']):
                errors.append(f'invalid wire time {key}')
            stratum = blockmap[key[0]]
            if key[4] == 'on' and (stratum, key[1], 'client', key[2]) in cellmap and not finite(row.get('client_ms')):
                errors.append(f'missing client timing {key}')
        missing = expected - data.keys()
        if missing:
            errors.append(f'{len(missing)} missing required attempts')
        progress = manifest['progress']
        if not progress:
            raise ValueError('missing semantic progress requirement')
        progress_by_block = {}
        for entry in progress:
            bid = entry['block']
            if bid not in blockmap or bid in progress_by_block:
                raise ValueError('invalid progress identity')
            progress_by_block[bid] = entry
            if type(entry.get('minimum')) is not int or entry['minimum'] < 1:
                raise ValueError('invalid minimum semantic progress')
        if progress_by_block.keys() != blockmap.keys():
            errors.append('missing semantic progress blocks')
        observed_progress = {}
        for entry in measured_progress:
            bid = entry['block']
            if bid not in progress_by_block or bid in observed_progress:
                errors.append(f'unexpected or duplicate semantic progress {bid}')
                continue
            observed_progress[bid] = entry
            if (type(entry.get('confirmed')) is not int or type(entry.get('eligible')) is not int
                    or not 0 <= entry['confirmed'] <= entry['eligible']
                    or entry['eligible'] <= 0 or entry['confirmed'] < progress_by_block[bid]['minimum']):
                errors.append(f'insufficient semantic discovery {bid}')
        if observed_progress.keys() != blockmap.keys():
            errors.append('missing measured semantic progress blocks')
        descriptive = []
        grouped = defaultdict(list)
        for (bid, op, scenario, i, arm), row in data.items():
            grouped[blockmap[bid], op, scenario, arm].append(row)
        for (stratum, op, scenario, arm), observations in sorted(grouped.items()):
            latency = [r['latency_ms'] for r in observations if finite(r.get('latency_ms'))]
            wire = [r['wire_ms'] for r in observations if finite(r.get('wire_ms'))]
            descriptive.append(dict(stratum=stratum, operation=op, scenario=scenario, arm=arm,
                                    attempts=len(observations), statuses=dict(Counter(r.get('status') for r in observations)),
                                    contention=dict(Counter(r.get('contention') for r in observations)),
                                    latency_p50_ms=quantile(latency, .5) if latency else None,
                                    latency_p95_ms=quantile(latency) if latency else None,
                                    latency_max_ms=max(latency) if latency else None,
                                    wire_observed=len(wire), wire_p95_ms=quantile(wire) if wire else None))
        if errors:
            return {'pass': False, 'errors': errors, 'comparisons': [], 'descriptive': descriptive}
        # An unknown attribution can change the conditional population. Do not
        # certify the uncontended bound until every on-arm passive attempt is
        # classified. The all-attempt result still includes every delivery.
        for (bid, op, scenario, i, arm), row in data.items():
            if op == 'passive-diagnostics' and arm == 'on' and row.get('contention') == 'unknown':
                errors.append(f'unknown conditional attribution {(bid, op, scenario, i, arm)}')
        # Simultaneous one-sided percentile block bootstrap with Bonferroni.
        # Client timings are directly measured on-arm overhead; other modes
        # compare pooled p95 with each matched control.
        family = sum(1 if c['mode'] == 'client' else 2 for c in cells)
        alpha = manifest['alpha'] / family
        if manifest['replicates'] * alpha < 10:
            raise ValueError('too few bootstrap replicates for multiplicity family')
        rng = random.Random(manifest['seed'])
        reports = []
        for (stratum, op, mode, scenario), cell in cellmap.items():
            ids = [bid for bid, s in blockmap.items() if s == stratum]
            distinct = {project_by_block[b] for b in ids}
            if design == 'independent-projects' and (len(distinct) < manifest['minimum_projects'] or len(ids) < 2):
                errors.append(f'insufficient independent projects {stratum}')
                continue
            by_project = defaultdict(list)
            for bid in ids:
                by_project[project_by_block[bid]].append(bid)
            groups = {}
            for bid in ids:
                group = []
                for i in range(1, cell['attempts'] + 1):
                    on = data[bid, op, scenario, i, 'on']
                    if mode == 'uncontended' and on['contention'] != 'none':
                        continue
                    group.append((on, data[bid, op, scenario, i, 'off'], data[bid, op, scenario, i, 'm7']))
                groups[bid] = group
            def statistic(sample):
                pairs = [pair for bid in sample for pair in groups[bid]]
                if not pairs:
                    return None
                if mode == 'client':
                    return [quantile([p[0]['client_ms'] for p in pairs])]
                on = quantile([p[0]['latency_ms'] for p in pairs])
                return [on - quantile([p[j]['latency_ms'] for p in pairs]) for j in (1, 2)]
            observed = statistic(ids)
            if observed is None:
                errors.append(f'no attributable samples {stratum}/{op}/{mode}')
                continue
            draws = [[] for _ in observed]
            for _ in range(manifest['replicates']):
                if design == 'fixed-corpus':
                    sample = [b for sessions in by_project.values() for b in rng.choices(sessions, k=len(sessions))]
                else:
                    sample = rng.choices(ids, k=len(ids))
                result = statistic(sample)
                if result is None:
                    errors.append(f'empty bootstrap sample {stratum}/{op}/{mode}')
                    break
                for values, value in zip(draws, result):
                    values.append(value)
            if any(len(d) != manifest['replicates'] for d in draws):
                continue
            for j, estimate in enumerate(observed):
                upper = quantile(draws[j], 1 - alpha)
                control = 'direct' if mode == 'client' else ('off', 'm7')[j]
                reports.append(dict(stratum=stratum, operation=op, scenario=scenario, mode=mode, control=control,
                                    estimate_ms=estimate, upper_ms=upper, limit_ms=cell['limit_ms'],
                                    samples=sum(map(len, groups.values())), projects=len(distinct), sessions=len(ids),
                                    passed=upper <= cell['limit_ms']))
        counts = Counter(r.get('contention') for r in data.values())
        return {'pass': not errors and bool(reports) and all(r['passed'] for r in reports),
                'errors': errors, 'comparisons': reports, 'contention_counts': dict(counts),
                'descriptive': descriptive, 'measured_progress': list(observed_progress.values()),
                'design': design, 'inference_scope': ('fixed corpus under independent reset sessions'
                    if design == 'fixed-corpus' else 'sampled independent projects'),
                'family_size': family, 'alpha_per_comparison': alpha}
    except (KeyError, TypeError, ValueError, OverflowError) as exc:
        return {'pass': False, 'errors': errors + [f'invalid design or input: {exc}'], 'comparisons': []}


def validate_evidence(manifest, rows, root):
    """Validate pinned run inventory before permitting a statistical verdict."""
    errors = []
    runs = manifest.get('runs', {})
    blocks = {b['id'] for b in manifest['blocks']}
    strata = Counter(b['stratum'] for b in manifest['blocks'])
    if not strata or dict(strata) != manifest.get('blocks_per_stratum') or min(strata.values()) < 2:
        errors.append('frozen block inventory differs from the approved design')
    for stratum in strata:
        projects = Counter(b['project'] for b in manifest['blocks'] if b['stratum'] == stratum)
        if manifest.get('design') == 'fixed-corpus':
            if min(projects.values()) < manifest.get('minimum_sessions', 0) or manifest.get('minimum_sessions', 0) < 2:
                errors.append(f'insufficient fixed-corpus sessions {stratum}')
        elif len(projects) < manifest.get('minimum_projects', 0) or manifest.get('minimum_projects', 0) < 2:
            errors.append(f'insufficient independent projects {stratum}')
    if any(c['attempts'] < 1 for c in manifest['cells']):
        errors.append('insufficient frozen attempt count')
    if any(p['minimum'] < 1 for p in manifest['progress']):
        errors.append('insufficient semantic progress floor')
    if not re.fullmatch(r'[0-9a-f]{40}', manifest.get('candidate', '')):
        errors.append('invalid candidate commit')
    if not re.fullmatch(r'[0-9a-f]{64}', manifest.get('workload_sha256', '')):
        errors.append('invalid workload hash')
    tools = manifest.get('tools', {})
    if any(not re.fullmatch(r'[0-9a-f]{64}', tools.get(t, '')) for t in ('m7', 'clangd', 'node', 'pyright')):
        errors.append('missing pinned control or server hashes')
    expected = {(b, a) for b in blocks for a in ARMS}
    if not isinstance(runs, dict) or set(runs) != blocks:
        return ['missing run inventory']
    for bid in blocks:
        if set(runs[bid]) != set(ARMS):
            errors.append(f'incomplete run arms {bid}')
    if errors:
        return errors
    def read_evidence(item, label):
        path = (root / item['file']).resolve()
        if not path.is_relative_to(root.resolve()) or not path.is_file():
            raise ValueError(f'missing or unsafe evidence {label}')
        raw = path.read_bytes()
        if hashlib.sha256(raw).hexdigest() != item.get('sha256'):
            raise ValueError(f'evidence hash mismatch {label}')
        return json.loads(raw.decode('utf-8-sig'))

    schedule = manifest.get('schedule', [])
    planned = {(entry['block'], entry['arm']): entry['id'] for entry in schedule}
    positions = {(entry['block'], entry['arm']): i for i, entry in enumerate(schedule)}
    if len(schedule) != len(expected) or set(planned) != expected or len(set(planned.values())) != len(expected):
        errors.append('invalid frozen run schedule')
    if not manifest.get('candidate') or not manifest.get('tools') or not manifest.get('workload_sha256'):
        errors.append('missing candidate, tools or workload identity')
    if errors:
        return errors
    run_ids = [runs[b][a].get('id') for b, a in expected]
    if len(set(run_ids)) != len(run_ids):
        errors.append('duplicate run identities')
    recorded_rows = []
    times = []
    for bid, arm in expected:
        run = runs[bid][arm]
        if run.get('id') != planned[bid, arm] or run.get('status') != 'complete':
            errors.append(f'incomplete run {bid}/{arm}')
            continue
        receipt = read_evidence(run, f'{bid}/{arm}')
        if (receipt.get('id'), receipt.get('block'), receipt.get('arm'), receipt.get('candidate'),
            receipt.get('contract_sha256'), receipt.get('status')) != (
                run['id'], bid, arm, manifest['candidate'], manifest['contract_sha256'], 'complete'):
            errors.append(f'receipt identity mismatch {bid}/{arm}')
        start, end = receipt.get('started_ns'), receipt.get('ended_ns')
        if (type(start) is not int or type(end) is not int or end <= start
                or receipt.get('sequence') != positions[bid, arm]):
            errors.append(f'invalid run ordering {bid}/{arm}')
        else:
            times.append((positions[bid, arm], start, end))
        recorded_rows.extend(receipt.get('attempts', []))
    ordered = sorted(times)
    if any(a[2] > b[1] for a, b in zip(ordered, ordered[1:])):
        errors.append('overlapping or out-of-order runs')
    actual_rows = [r for r in rows if r.get('kind') != 'progress']
    canonical = lambda r: json.dumps(r, sort_keys=True, allow_nan=False)
    if Counter(map(canonical, recorded_rows)) != Counter(map(canonical, actual_rows)):
        errors.append('attempt stream differs from native receipts')
    for row in rows:
        if row.get('kind') == 'progress':
            bid = row.get('block')
            proof = read_evidence(row['proof'], f'progress/{bid}')
            expected_facts = manifest.get('opportunities', {}).get(bid, {})
            facts = proof.get('facts', [])
            ids = [f.get('id') for f in facts]
            if (proof.get('block') != bid or proof.get('candidate') != manifest['candidate']
                    or len(expected_facts) < next(p['minimum'] for p in manifest['progress'] if p['block'] == bid)
                    or len(ids) != len(set(ids))
                    or row.get('eligible') != len(expected_facts) or row.get('confirmed') != len(facts)):
                errors.append(f'invalid semantic proof {bid}')
            for fact in facts:
                if (fact.get('validated') is not True or fact.get('current_revision') != fact.get('revision')
                        or expected_facts.get(fact.get('id')) != [fact.get('revision'), fact.get('fact_sha256')]):
                    errors.append(f'unverified semantic fact {bid}/{fact.get("id")}')
            continue
        try:
            run = runs[row['block']][row['arm']]
            if row.get('run_id') != run['id']:
                errors.append(f'run identity mismatch {row.get("block")}/{row.get("arm")}')
        except KeyError:
            errors.append('attempt outside run inventory')
    for gate in ('functional', 'typing', 'ui', 'memory', 'freshness', 'recovery', 'stress', 'legacy'):
        item = manifest.get('gates', {}).get(gate, {})
        gate_result = read_evidence(item, f'gate/{gate}')
        if (item.get('status') != 'pass' or gate_result.get('status') != 'pass'
                or gate_result.get('gate') != gate or gate_result.get('candidate') != manifest['candidate']
                or gate_result.get('contract_sha256') != manifest['contract_sha256']):
            errors.append(f'missing or failed required gate {gate}')
    return errors


def certify(manifest, rows, root):
    errors = validate_evidence(manifest, rows, root)
    errors.extend(validate_native_components(manifest, rows, root))
    if not NATIVE_EVIDENCE_VERIFIER_AVAILABLE:
        errors.append('native receipt, semantic relationship and gate artifact verification is incomplete')
    return {'pass': False, 'errors': errors} if errors else evaluate(manifest, rows)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('manifest', type=Path)
    parser.add_argument('attempts', type=Path)
    parser.add_argument('--contract', required=True, type=Path, help='frozen pre-run design JSON')
    parser.add_argument('--contract-sha256', required=True, help='operator-approved manifest SHA-256')
    parser.add_argument('--evidence-root', required=True, type=Path)
    args = parser.parse_args()
    try:
        raw = args.contract.read_bytes()
        if hashlib.sha256(raw).hexdigest() != args.contract_sha256.lower():
            raise ValueError('approved manifest hash mismatch')
        contract = json.loads(raw.decode('utf-8-sig'))
        manifest = json.loads(args.manifest.read_text(encoding='utf-8-sig'))
        if manifest.get('contract_sha256') != args.contract_sha256.lower():
            raise ValueError('evidence contract identity mismatch')
        for key in ('version', 'design', 'blocks', 'cells', 'progress', 'replicates', 'alpha', 'seed',
                    'minimum_projects', 'minimum_sessions', 'fixed_projects', 'session_protocol',
                    'candidate', 'tools', 'workload_sha256', 'schedule', 'opportunities', 'blocks_per_stratum',
                    'native_plan', 'semantic_fixtures', 'gate_checks', 'scenarios'):
            if manifest.get(key) != contract.get(key):
                raise ValueError(f'evidence differs from frozen contract: {key}')
        rows = [json.loads(line) for line in args.attempts.read_text(encoding='utf-8-sig').splitlines()]
        report = certify(manifest, rows, args.evidence_root)
    except (OSError, ValueError, KeyError, TypeError) as exc:
        report = {'pass': False, 'errors': [str(exc)]}
    print(json.dumps(report, indent=2, allow_nan=False))
    raise SystemExit(0 if report['pass'] else 1)


if __name__ == '__main__':
    main()
