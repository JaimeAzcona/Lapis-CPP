import copy
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from qualify_passive import evaluate, validate_evidence, certify, LIMITS, ARMS


def fixture(block_count=3, attempts=4):
    blocks = [dict(id=f'b{i}', project=f'p{i}', stratum='cpp-indexed') for i in range(block_count)]
    cells = [dict(stratum='cpp-indexed', operation=op, mode=mode, limit_ms=n, attempts=attempts)
             for (op, mode), n in LIMITS.items()]
    manifest = dict(version=1, replicates=3000, alpha=.05, seed=34, minimum_projects=3,
                    blocks=blocks, cells=cells, progress=[dict(block=b['id'], minimum=2) for b in blocks])
    rows = [dict(block=b['id'], operation=op, attempt=i, arm=a,
                 status='delivered', latency_ms=10, client_ms=1, contention='none', wire_ms=5)
            for b in blocks for op in sorted({op for op, _ in LIMITS})
            for i in range(1, attempts + 1) for a in ('m7', 'off', 'on')]
    rows += [dict(kind='progress', block=b['id'], confirmed=2, eligible=4) for b in blocks]
    return manifest, rows


class EvaluationTests(unittest.TestCase):
    def test_evidence_inventory(self):
        m, rows = fixture(30, 20)
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            def save(name, data):
                raw = json.dumps(data).encode()
                (root / name).write_bytes(raw)
                return dict(file=name, sha256=hashlib.sha256(raw).hexdigest())
            m.update(candidate='a' * 40, contract_sha256='b' * 64, minimum_projects=30,
                     blocks_per_stratum={'cpp-indexed': 30},
                     tools={t: 'c' * 64 for t in ('m7', 'clangd', 'node', 'pyright')},
                     workload_sha256='d' * 64, schedule=[], opportunities={}, runs={})
            for p in m['progress']: p['minimum'] = 16
            for r in rows:
                if r.get('kind') != 'progress': r['run_id'] = r['block'] + r['arm']
                else: r['eligible'] = r['confirmed'] = 20
            for b in m['blocks']:
                bid = b['id']
                m['runs'][bid] = {}
                for arm in ARMS:
                    rid = bid + arm
                    seq = len(m['schedule'])
                    m['schedule'].append(dict(block=bid, arm=arm, id=rid))
                    receipt = dict(id=rid, block=bid, arm=arm, candidate=m['candidate'],
                                   contract_sha256=m['contract_sha256'], status='complete',
                                   sequence=seq, started_ns=seq * 2, ended_ns=seq * 2 + 1,
                                   attempts=[r for r in rows if r.get('block') == bid and r.get('arm') == arm])
                    m['runs'][bid][arm] = dict(id=rid, status='complete', **save(rid, receipt))
                m['opportunities'][bid] = {f'f{i}': [1, f'truth{i}'] for i in range(1, 21)}
                proof = dict(block=bid, candidate=m['candidate'], facts=[
                    dict(id=f'f{i}', revision=1, current_revision=1, fact_sha256=f'truth{i}', validated=True)
                    for i in range(1, 21)])
                next(r for r in rows if r.get('kind') == 'progress' and r['block'] == bid)['proof'] = save(bid, proof)
            m['gates'] = {g: dict(status='pass', **save(g, dict(gate=g, status='pass', candidate=m['candidate'],
                          contract_sha256=m['contract_sha256'])))
                          for g in ('functional', 'typing', 'ui', 'memory', 'freshness', 'recovery', 'stress', 'legacy')}
            self.assertFalse(validate_evidence(m, rows, root))
            result = certify(m, rows, root)
            self.assertFalse(result['pass'])
            self.assertIn('native receipt', result['errors'][-1])
            rows[0]['run_id'] = 'wrong'
            self.assertTrue(validate_evidence(m, rows, root))
            (root / 'b0m7').write_bytes(b'changed')
            with self.assertRaises(ValueError): validate_evidence(m, rows, root)

    def test_complete(self):
        m, r = fixture()
        result = evaluate(m, r)
        self.assertTrue(result['pass'], result)
        self.assertEqual(len(result['comparisons']), 13)

    def test_frozen_family(self):
        m, r = fixture()
        m['cells'].pop()
        self.assertFalse(evaluate(m, r)['pass'])
        m, r = fixture()
        m['cells'][0]['limit_ms'] += 1
        self.assertFalse(evaluate(m, r)['pass'])

    def test_missing_duplicate_failed(self):
        for change in ('missing', 'duplicate', 'failed', 'bad-latency', 'missing-progress', 'no-progress'):
            with self.subTest(change=change):
                m, r = fixture()
                if change == 'missing': r.pop(0)
                if change == 'duplicate': r.append(copy.deepcopy(r[0]))
                if change == 'failed': r[0]['status'] = 'timeout'
                if change == 'bad-latency': r[0]['latency_ms'] = float('nan')
                if change == 'missing-progress': r.pop()
                if change == 'no-progress': r[-1]['confirmed'] = 0
                self.assertFalse(evaluate(m, r)['pass'])

    def test_duplicate_project_and_insufficient_blocks(self):
        m, r = fixture()
        m['blocks'][1]['project'] = m['blocks'][0]['project']
        self.assertFalse(evaluate(m, r)['pass'])
        m, r = fixture()
        m['minimum_projects'] = 30
        self.assertFalse(evaluate(m, r)['pass'])

    def test_adverse_control_and_unknown(self):
        m, r = fixture()
        for row in r:
            if row.get('arm') == 'on': row['latency_ms'] = 200
        self.assertFalse(evaluate(m, r)['pass'])
        m, r = fixture()
        for row in r:
            if row.get('arm') == 'on': row['contention'] = 'unknown'
        self.assertFalse(evaluate(m, r)['pass'])

    def test_deterministic(self):
        m, r = fixture()
        self.assertEqual(evaluate(m, r), evaluate(m, r))

    def test_fixed_corpus_scope_and_balance(self):
        m, r = fixture()
        m.update(design='fixed-corpus', fixed_projects={'cpp-indexed': ['p0']}, minimum_projects=1, minimum_sessions=3,
                 session_protocol='fresh reset and randomized order')
        for b in m['blocks']:
            b['project'] = 'p0'
        report = evaluate(m, r)
        self.assertTrue(report['pass'], report)
        self.assertEqual(report['comparisons'][0]['projects'], 1)
        self.assertIn('fixed corpus', report['inference_scope'])
        m['minimum_sessions'] = 4
        self.assertFalse(evaluate(m, r)['pass'])

    def test_separate_fixed_corpus_scenarios(self):
        m, rows = fixture()
        m.update(version=2, design='fixed-corpus', minimum_projects=1, minimum_sessions=3,
                 fixed_projects={'cpp-indexed': ['p0']}, session_protocol='fresh sessions',
                 replicates=5000)
        for block in m['blocks']:
            block['project'] = 'p0'
        ops = {op for op, _ in LIMITS}
        mapping = {op: (['stream'] if op == 'passive-diagnostics'
                        else ['incoming', 'edit-incoming']) for op in ops}
        m['scenarios'] = {'cpp-indexed': mapping}
        m['cells'] = [dict(cell, scenario=scenario) for cell in m['cells']
                      for scenario in mapping[cell['operation']]]
        rows = [dict(row, scenario=scenario) for row in rows if row.get('kind') != 'progress'
                for scenario in mapping[row['operation']]] + [
                    row for row in rows if row.get('kind') == 'progress']
        result = evaluate(m, rows)
        self.assertTrue(result['pass'], result)
        self.assertEqual(result['family_size'], 21)
        self.assertEqual(len(result['comparisons']), 21)
        for row in rows:
            if row.get('scenario') == 'edit-incoming' and row['arm'] == 'on':
                row['latency_ms'] = 300
        result = evaluate(m, rows)
        self.assertFalse(result['pass'])
        self.assertTrue(any(not c['passed'] and c['scenario'] == 'edit-incoming'
                            for c in result['comparisons']))
        missing = copy.deepcopy(m)
        missing['cells'].pop()
        self.assertFalse(evaluate(missing, rows)['pass'])
        missing = copy.deepcopy(m)
        del missing['scenarios']['cpp-indexed']['deep-diagnostics']
        self.assertFalse(evaluate(missing, rows)['pass'])


if __name__ == '__main__':
    unittest.main()
