"""Summary of measure-discovery.ps1. It describes one machine and one project. Its exit
code only says whether the files could be read: a person decides about the gate.
"""
import csv
import math
import pathlib
import sys

WARM_UP = 3  # pairs, natural only


def p(values, share):
    ordered = sorted(values)
    return ordered[max(0, math.ceil(share * len(ordered)) - 1)]


def pairs(rows):
    arms = {'on': {}, 'off': {}}
    for r in rows:
        arms[r[1]][r[2], int(r[3])] = r
    return arms


def main(folder):
    files = sorted(pathlib.Path(folder).glob('*.csv'))
    if not files:
        sys.exit('no results in ' + folder)
    for path in files:
        rows = list(csv.reader(path.open(encoding='utf-8')))
        print(f'\n{path.stem}: ' + ' '.join(r for row in rows if row[0] == 'total' for r in row[1:]))
        print(f'{"natural latency, ms":26}{"pairs":>6}{"p50 off":>9}{"on":>7}{"p95 off":>9}{"on":>7}{"added p95":>11}{"max off":>9}{"on":>8}{"owed":>6}')
        for action in ('definition', 'completion', 'diagnostics'):
            arms = pairs(r for r in rows if r[0] == 'natural' and r[2] == action and int(r[3]) > WARM_UP)
            on, off = ([float(r[7]) for r in arms[a].values()] for a in ('on', 'off'))
            if not on or len(on) != len(off):
                continue
            owed = sum(r[6] == '1' for r in arms['on'].values())
            print(f'{action:26}{len(on):6}{p(off, .5):9.1f}{p(on, .5):7.1f}{p(off, .95):9.1f}{p(on, .95):7.1f}'
                  f'{p(on, .95) - p(off, .95):+11.1f}{max(off):9.1f}{max(on):8.1f}{owed:6}')
        # Only attempts that met a request of the method count. The three commands differ
        # too much for one percentile, so the added time is that of each pair.
        print(f'{"forced, ms added":36}{"met":>5}{"of":>5}{"p50":>8}{"p95":>8}{"most":>8}{"longest":>9}')
        for method in dict.fromkeys(r[8] for r in rows if r[0] == 'forced'):
            arms = pairs(r for r in rows if r[0] == 'forced' and r[8] == method)
            met = [k for k, r in arms['on'].items() if r[6] == '1' and k in arms['off']]
            if met:
                added = [float(arms['on'][k][7]) - float(arms['off'][k][7]) for k in met]
                print(f'{method:36}{len(met):5}{len(arms["on"]):5}{p(added, .5):+8.1f}{p(added, .95):+8.1f}{max(added):+8.1f}'
                      f'{max(float(arms["on"][k][7]) for k in met):9.1f}')
        # Graph: the most that the graph used of the UI thread inside of one such wait.
        waits = {}
        for r in rows:
            if r[0] == 'wait' and r[2] != 'between':
                waits.setdefault(r[2], {'off': [], 'on': []})[r[1]].append((float(r[4]), float(r[5])))
        head = ''.join(f'{a + " >20":>9}{">50":>5}{"max":>8}{"graph":>7}' for a in ('off', 'on'))
        print(f'{"UI thread did not answer":26}{head}')
        for phase, arms in waits.items():
            cells = ''.join(f'{sum(w > 20 for w, _ in arms[a]):9}{sum(w > 50 for w, _ in arms[a]):5}'
                            f'{max((w for w, _ in arms[a]), default=0):8.1f}{max((g for w, g in arms[a] if w > 20), default=0):7.1f}'
                            for a in ('off', 'on'))
            print(f'{phase:26}{cells}')


main(sys.argv[1])
