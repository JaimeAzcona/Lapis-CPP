import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from verify_preparation import PREP_LOGS, REGRESSION_LOGS, verify


class PreparationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.hashes = {}
        for name in PREP_LOGS:
            self.put(name, 'test artifact')
        bench = self.put('bench/m7.exe', 'test binary')
        for name in REGRESSION_LOGS:
            self.put(f'regressions/{name}.log', 'PASS test')
        summary = '\n'.join(f'{n} exit 0, pass 1, fail 0,' for n in REGRESSION_LOGS)
        self.put('logs/0-regressions.log', summary + '\nALL PASSED\n')
        trees = ['source', 'tests', 'scripts']
        self.manifest = self.put('manifest.json', json.dumps({
            'commit': 'candidate', 'source_tree': trees[0], 'tests_tree': trees[1], 'scripts_tree': trees[2],
            'benches': {'m7': bench}, 'regressions': {'commit': 'candidate', 'result': 'ALL PASSED',
                                                   'trees': trees, 'benches': {'m7': bench}}}))
        self.record()

    def put(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        raw = text.encode()
        path.write_bytes(raw)
        h = hashlib.sha256(raw).hexdigest()
        self.hashes[name] = h
        return h

    def record(self):
        files = {k: v for k, v in self.hashes.items() if k not in ('manifest.json', 'steps.jsonl')}
        self.steps = self.put('steps.jsonl', json.dumps({'event': 'begin', 'step': 0, 'name': 'preparation'}) + '\n' +
                              json.dumps({'event': 'end', 'step': 0, 'name': 'preparation',
                                          'valid': True, 'exit': 0, 'files': files}) + '\n')

    def check(self):
        return verify(self.root, self.manifest, self.steps, 'candidate')

    def test_valid_and_wrong_candidate(self):
        self.assertEqual(self.check(), [])
        self.assertTrue(verify(self.root, self.manifest, self.steps, 'other'))

    def test_tampered_nested_log(self):
        (self.root / 'regressions/transport.log').write_text('PASS forged')
        self.assertTrue(self.check())

    def test_missing_inventory(self):
        del self.hashes['regressions/transport.log']
        self.record()
        self.assertTrue(self.check())

    def test_failed_nested_even_if_rehashed(self):
        self.put('regressions/transport.log', 'FAIL transport')
        self.record()
        self.assertTrue(self.check())

    def test_untrusted_steps_hash(self):
        self.steps = '0' * 64
        self.assertTrue(self.check())

    def test_different_trace_even_if_rehashed(self):
        self.put('trace-graph.txt', 'different')
        self.record()
        self.assertTrue(self.check())


if __name__ == '__main__':
    unittest.main()
