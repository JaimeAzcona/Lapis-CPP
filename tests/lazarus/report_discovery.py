"""Summary of measure-discovery.ps1. It describes one machine and one project. Its exit
code only says whether the files could be read: a person decides about the gate.
"""
import csv
import math
import pathlib
import sys

WARM_UP = 3  # pairs


def p(values, share):
    ordered = sorted(values)
    return ordered[max(0, math.ceil(share * len(ordered)) - 1)]


def main(folder):
    files = sorted(pathlib.Path(folder).glob('*.csv'))
    if not files:
        sys.exit('no results in ' + folder)
    for path in files:
        rows = list(csv.reader(path.open(encoding='utf-8')))
        print(f'\n{path.stem}: ' + ' '.join(r for row in rows if row[0] == 'total' for r in row[1:]))
        print(f'{"latency, ms":26}{"pairs":>6}{"p50 off":>9}{"on":>7}{"p95 off":>9}{"on":>7}{"added p95":>11}{"max off":>9}{"on":>8}{"owed":>6}{"most added":>12}')
        for mode in ('natural', 'forced'):
            for action in ('definition', 'completion', 'diagnostics'):
                arms = {'on': {}, 'off': {}}
                owed = 0
                for r in rows:
                    if r[0] == mode and r[2] == action and int(r[3]) > (WARM_UP if mode == 'natural' else 0):
                        arms[r[1]][int(r[3])] = float(r[7])
                        owed += r[1] == 'on' and r[6] == '1'
                on, off = list(arms['on'].values()), list(arms['off'].values())
                if not on or len(on) != len(off):
                    continue
                added = max(arms['on'][k] - arms['off'][k] for k in arms['on'])
                print(f'{mode + " " + action:26}{len(on):6}{p(off, .5):9.1f}{p(on, .5):7.1f}{p(off, .95):9.1f}{p(on, .95):7.1f}'
                      f'{p(on, .95) - p(off, .95):+11.1f}{max(off):9.1f}{max(on):8.1f}{owed:6}{added:+12.1f}')
        waits = {}
        for r in rows:
            if r[0] == 'wait' and r[2] != 'between':
                waits.setdefault(r[2], {'off': [], 'on': []})[r[1]].append(float(r[4]))
        print(f'{"UI thread did not answer":26}{"off >20":>9}{">50":>5}{"max":>8}{"on >20":>9}{">50":>5}{"max":>8}')
        for phase, arms in waits.items():
            cells = ''.join(f'{sum(w > 20 for w in arms[a]):9}{sum(w > 50 for w in arms[a]):5}{max(arms[a], default=0):8.1f}' for a in ('off', 'on'))
            print(f'{phase:26}{cells}')


main(sys.argv[1])
