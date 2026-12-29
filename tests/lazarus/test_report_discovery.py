# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline only. All rows below are made up."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import report_discovery as report


def stalls(on, off, ms=60, discovery=0):
    """Waits with so many stalls in each round of the arms."""
    return [(arm, 'resize', str(i), ms, discovery, 1.0)
            for arm, counts in (('on', on), ('off', off)) for i, n in enumerate(counts) for _ in range(n)]


def verdict(waits, rounds=20):
    return report.judge(waits, [str(i) for i in range(rounds)])['verdict']


class Decision(unittest.TestCase):
    def test_chance_is_exact(self):
        self.assertEqual(report.by_chance([]), 1)
        self.assertEqual(report.by_chance([0, 0]), 1)
        self.assertEqual(report.by_chance([1] * 5), 1 / 32)
        self.assertEqual(report.by_chance([2, 1, -1]), 3 / 8)
        self.assertEqual(report.by_chance([-1]), 1)

    def test_no_stall_is_met(self):
        self.assertEqual(verdict([]), 'met')

    def test_one_attributable_stall_fails_in_any_step(self):
        for step in ('graph', 'between'):
            self.assertEqual(verdict([('on', step, '1', 50.1, 10.1, 0)]), 'not met, attributable stall')

    def test_the_limits_themselves_are_allowed(self):
        self.assertEqual(verdict([('on', 'graph', '1', 50.0, 50.0, 0), ('on', 'graph', '1', 90.0, 10.0, 0)]), 'met')

    def test_graph_off_is_not_attributable(self):
        self.assertEqual(verdict([('off', 'graph', '1', 90.0, 90.0, 0)]), 'met')

    def test_attributable_stall_decides_even_with_few_rounds(self):
        self.assertEqual(verdict(stalls([1], [0], 60, 11), 1), 'not met, attributable stall')

    def test_few_rounds_do_not_decide(self):
        self.assertEqual(verdict([], 19), 'not decided, 19 of 20 rounds')

    def test_increase_takes_more_rounds_once(self):
        waits = stalls([1] * 6 + [0] * 14, [0] * 20)
        self.assertEqual(verdict(waits), 'take 20 more rounds')
        self.assertEqual(verdict(waits, 40), 'not met, material increase')

    def test_all_three_conditions_are_needed(self):
        self.assertEqual(verdict(stalls([1] * 4, [0] * 4)), 'met')  # 4 more
        self.assertEqual(verdict(stalls([6] * 10, [5] * 10)), 'met')  # exactly 1.2 times
        self.assertEqual(verdict(stalls([30], [0])), 'met')  # one group
        self.assertEqual(verdict(stalls([1] * 5, [0] * 5)), 'take 20 more rounds')  # 1 in 32

    def test_between_does_not_count_as_a_step(self):
        waits = [('on', 'between', str(i), 60, 0, 0) for i in range(20)]
        self.assertEqual(verdict(waits), 'met')


class Files(unittest.TestCase):
    def show(self, *files):
        with TemporaryDirectory() as folder:
            folders = []
            for i, rows in enumerate(files):
                folders.append(f'{folder}/{i}')
                Path(folders[-1]).mkdir()
                Path(folders[-1], 'c.csv').write_text('\n'.join(rows), encoding='utf-8')
            with redirect_stdout(StringIO()) as text:
                report.main(folders)
            return text.getvalue()

    def rounds(self, bad):
        rows = [f'round,{arm},{i},5,900' for i in range(1, 21) for arm in ('on', 'off')]
        return rows + [f'wait,on,resize,{i},10.0,70.000,0.100,30.000' for i in range(1, bad + 1)]

    def test_two_runs_count_together(self):
        self.assertIn('20 rounds in each arm: take 20 more rounds', self.show(self.rounds(6)))
        text = self.show(self.rounds(6), self.rounds(6))
        self.assertIn('40 rounds in each arm: not met, material increase', text)
        self.assertIn('0 off, 12 on', text)
        self.assertIn('40 rounds in each arm: met', self.show(self.rounds(4), self.rounds(0)))

    def test_every_stall_is_listed(self):
        rows = self.rounds(0) + ['wait,on,graph,3,10.0,63.400,63.000,2.500', 'wait,on,graph,3,99.0,30.000,0.000,2.500',
                                 'part,on,graph,3,10.0,63.000,2.500,0,refresh 0']
        text = self.show(rows)
        self.assertRegex(text, r'graph +3 +63\.4 +63\.0 +2\.5  <- discovery')
        self.assertRegex(text, r'graph +0 +1 +0 +1 +0\.0 +63\.4 +63\.0')
        self.assertIn('not met, attributable stall', text)

    def test_an_unfinished_round_does_not_count(self):
        self.assertIn('Item 9, 19 rounds in each arm: not decided', self.show(self.rounds(0)[:-1]))


if __name__ == '__main__':
    unittest.main()
