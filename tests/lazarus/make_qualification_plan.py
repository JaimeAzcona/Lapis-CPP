"""Plan fixed-corpus observations without executing or approving a campaign."""
import argparse
import hashlib
import itertools
import json
from pathlib import Path
import random
import re
from verify_gate_artifacts import CHECKS

LANES = {'py': 'py', 'cpp-indexed': 'cpp', 'cpp-unindexed': 'cpp', 'c-indexed': 'c'}
LIMITS = {('passive-diagnostics', 'all'): 60, ('passive-diagnostics', 'uncontended'): 20,
          ('passive-diagnostics', 'client'): 20, ('deep-completion', 'all'): 100,
          ('deep-definition', 'all'): 100, ('deep-rename', 'all'): 150,
          ('deep-diagnostics', 'all'): 100}
ARMS = ('m7', 'off', 'on')


def sha(value):
    return isinstance(value, str) and re.fullmatch('[0-9a-f]{64}', value) is not None


def make_plan(spec, candidate, spec_hash, blocks=30):
    if not re.fullmatch('[0-9a-f]{40}', candidate) or not sha(spec_hash) or blocks < 6 or blocks % 6:
        raise ValueError('invalid candidate, specification hash or balanced block count')
    if set(spec['lanes']) != set(LANES) or not sha(spec['workload_sha256']):
        raise ValueError('incomplete fixed corpus')
    if any(not sha(spec['tools'].get(k)) for k in ('m7', 'clangd', 'node', 'pyright')):
        raise ValueError('missing pinned tool hashes')
    for lane, kind in LANES.items():
        f = spec['lanes'][lane]
        truth = f['opportunities']
        if (f['kind'] != kind or not f['project'] or not sha(f['source_sha256'])
                or not sha(f['target_sha256']) or len(truth) != 20):
            raise ValueError('invalid fixture: ' + lane)
        if (len({o['id'] for o in truth}) != 20 or len({o['line'] for o in truth}) != 20
                or any(not isinstance(o['id'], str) or not o['id'] or type(o['line']) is not int
                       or o['line'] < 0 or type(o['revision']) is not int or o['revision'] <= 0
                       or not sha(o['fact_sha256']) for o in truth)):
            raise ValueError('invalid distinct fixture truths: ' + lane)
    rng = random.Random(8303)
    orders = {}
    for lane in LANES:
        orders[lane] = []
        for _ in range(blocks // 6):
            cycle = list(itertools.permutations(ARMS))
            rng.shuffle(cycle)
            orders[lane].extend(cycle)
    plan = dict(version=2, design='fixed-corpus', candidate=candidate,
                fixture_spec_sha256=spec_hash, workload_sha256=spec['workload_sha256'],
                tools=spec['tools'], seed=8303, replicates=20000, alpha=.05,
                minimum_projects=1, minimum_sessions=blocks,
                session_protocol='fresh server per arm; balanced permutations; serialize all sessions',
                fixed_projects={}, blocks=[], blocks_per_stratum={}, cells=[], scenarios={},
                gate_checks={gate: list(checks) for gate, checks in CHECKS.items()},
                progress=[], opportunities={}, semantic_fixtures={}, schedule=[], native_plan={},
                planning_status='unapproved and unpowered', execution_ready=False)
    for lane, kind in LANES.items():
        f = spec['lanes'][lane]
        pressure = ('incoming', 'edit-incoming') if kind == 'py' else ('references', 'edit-references')
        scenarios = {op: ['stream'] if op == 'passive-diagnostics' else list(pressure) for op, _ in LIMITS}
        plan['scenarios'][lane] = scenarios
        plan['fixed_projects'][lane] = [f['project']]
        plan['blocks_per_stratum'][lane] = blocks
        for (op, mode), limit in LIMITS.items():
            for scenario in scenarios[op]:
                plan['cells'].append(dict(stratum=lane, operation=op, mode=mode, scenario=scenario,
                                          limit_ms=limit, attempts=20 if op == 'passive-diagnostics' else 2))
    for n in range(blocks):
        lanes = list(LANES)
        rng.shuffle(lanes)
        for lane in lanes:
            f = spec['lanes'][lane]
            bid = f'{lane}-b{n+1:03}'
            plan['blocks'].append(dict(id=bid, project=f['project'], stratum=lane))
            plan['progress'].append(dict(block=bid, minimum=16))
            plan['opportunities'][bid] = {o['id']: [o['revision'], o['fact_sha256']] for o in f['opportunities']}
            plan['semantic_fixtures'][bid] = dict(kind=f['kind'], source_sha256=f['source_sha256'],
                target_sha256=f['target_sha256'], opportunity_by_line={str(o['line']): o['id'] for o in f['opportunities']})
            plan['native_plan'][bid] = {}
            for arm in orders[lane][n]:
                run = hashlib.sha256(f'{candidate}:{spec_hash}:{bid}:{arm}:8303'.encode()).hexdigest()[:32]
                plan['schedule'].append(dict(block=bid, arm=arm, id=run))
                entries = []
                for op, names in plan['scenarios'][lane].items():
                    for name in names:
                        scenario = name if op == 'passive-diagnostics' else name + '/' + op.removeprefix('deep-')
                        count = 20 if op == 'passive-diagnostics' else 2
                        for pair in range(1, count + 4):
                            entry = dict(scenario=scenario, operation=op, pair=pair, warmup=pair <= 3)
                            if pair > 3:
                                entry['attempt'] = pair - 3
                            entries.append(entry)
                plan['native_plan'][bid][arm] = entries
    return plan


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('fixture_spec', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--candidate', required=True)
    parser.add_argument('--blocks', type=int, default=30)
    args = parser.parse_args()
    raw = args.fixture_spec.read_bytes()
    result = make_plan(json.loads(raw.decode('utf-8-sig')), args.candidate,
                       hashlib.sha256(raw).hexdigest(), args.blocks)
    with args.output.open('x', encoding='utf-8') as stream:
        json.dump(result, stream, indent=2)
        stream.write('\n')
