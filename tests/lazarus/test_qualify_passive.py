import copy
import hashlib
from pathlib import Path
import tempfile
import unittest

from qualify_passive import evaluate, validate_evidence, LIMITS, ARMS


def fixture():
    blocks = [dict(id=f'b{i}', project=f'p{i}', stratum='cpp-indexed') for i in range(3)]
    cells = [dict(stratum='cpp-indexed', operation=op, mode=mode, limit_ms=n, attempts=4)
             for (op, mode), n in LIMITS.items()]
    manifest = dict(version=1, replicates=3000, alpha=.05, seed=34, minimum_projects=3,
                    blocks=blocks, cells=cells, progress=[dict(block=b['id'], minimum=2) for b in blocks])
    rows = [dict(block=b['id'], operation=op, attempt=i, arm=a,
                 status='delivered', latency_ms=10, client_ms=1, contention='none', wire_ms=5)
            for b in blocks for op in sorted({op for op, _ in LIMITS})
            for i in range(1, 5) for a in ('m7', 'off', 'on')]
    rows += [dict(kind='progress', block=b['id'], confirmed=2, eligible=4) for b in blocks]
    return manifest, rows


class EvaluationTests(unittest.TestCase):
    def test_evidence_inventory(self):
        m, rows = fixture()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'receipt').write_bytes(b'example')
            digest = hashlib.sha256(b'example').hexdigest()
            m['runs'] = {b['id']: {a: dict(id=b['id'] + a, status='complete', file='receipt', sha256=digest)
                                   for a in ARMS} for b in m['blocks']}
            m['gates'] = {g: dict(status='pass', file='receipt', sha256=digest)
                          for g in ('functional', 'typing', 'ui', 'memory', 'freshness', 'recovery', 'stress', 'legacy')}
            for r in rows:
                if r.get('kind') == 'progress': r['proof'] = 'test-proof'
                else: r['run_id'] = r['block'] + r['arm']
            self.assertFalse(validate_evidence(m, rows, root))
            rows[0]['run_id'] = 'wrong'
            self.assertTrue(validate_evidence(m, rows, root))
            rows[0]['run_id'] = rows[0]['block'] + rows[0]['arm']
            (root / 'receipt').write_bytes(b'changed')
            self.assertTrue(validate_evidence(m, rows, root))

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


if __name__ == '__main__':
    unittest.main()
