import copy
from collections import Counter
import unittest

from make_qualification_plan import LANES, LIMITS, make_plan
from qualify_passive import LIMITS as EVALUATOR_LIMITS, evaluate


class PlanTests(unittest.TestCase):
    def spec(self):
        return dict(workload_sha256='a' * 64, tools={k: 'b' * 64 for k in
                    ('m7', 'clangd', 'node', 'pyright')}, lanes={
            lane: dict(kind=kind, project=lane, source_sha256='c' * 64, target_sha256='d' * 64,
                       opportunities=[dict(id=f'op{i}', line=i, revision=1, fact_sha256='e' * 64)
                                      for i in range(20)]) for lane, kind in LANES.items()})

    def test_balanced_and_separate(self):
        p = make_plan(self.spec(), 'a' * 40, 'b' * 64, 6)
        self.assertFalse(p['execution_ready'])
        self.assertEqual(len(p['blocks']), 24)
        self.assertEqual(len(p['schedule']), 72)
        self.assertEqual(sum(1 if c['mode'] == 'client' else 2 for c in p['cells']), 84)
        for lane in LANES:
            orders = [tuple(r['arm'] for r in p['schedule'] if r['block'] == b['id'])
                      for b in p['blocks'] if b['stratum'] == lane]
            self.assertEqual(len(Counter(orders)), 6)
        first = p['native_plan']['py-b001']['on']
        self.assertEqual(len(first), 63)
        self.assertEqual(len({(x['scenario'], x['pair']) for x in first}), len(first))
        self.assertIn('edit-incoming/diagnostics', {x['scenario'] for x in first})
        self.assertEqual(p, make_plan(self.spec(), 'a' * 40, 'b' * 64, 6))

    def test_invalid_truth_and_schedule_size(self):
        spec = self.spec()
        spec['lanes']['py']['opportunities'][1]['line'] = 0
        with self.assertRaises(ValueError):
            make_plan(spec, 'a' * 40, 'b' * 64)
        with self.assertRaises(ValueError):
            make_plan(self.spec(), 'a' * 40, 'b' * 64, 7)

    def test_evaluator_accepts_plan_shape_but_rejects_missing_evidence(self):
        self.assertEqual(LIMITS, EVALUATOR_LIMITS)
        plan = make_plan(self.spec(), 'a' * 40, 'b' * 64, 6)
        report = evaluate(plan, [])
        self.assertFalse(report['pass'])
        self.assertTrue(any('missing required attempts' in e for e in report['errors']))


if __name__ == '__main__':
    unittest.main()
