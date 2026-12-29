"""Summary of measure-discovery.ps1. It describes one machine and one project. Its exit
code only says whether the files could be read: a person decides about the gate. Several
folders count as one run with more rounds.
"""
from collections import Counter
import csv
import math
import pathlib
import sys

WARM_UP = 3  # pairs, natural only
# Item 9 of docs/milestones/M8_ACCEPTANCE.md. Written before measuring, not to be tuned.
ROUNDS = 20
STALL, HITCH = 50, 20  # ms
SHARE = 10  # ms of discovery in one stall
MORE, TIMES, CHANCE = 5, 1.2, .05


def p(values, share):
    ordered = sorted(values)
    return ordered[max(0, math.ceil(share * len(ordered)) - 1)]


def pairs(rows):
    arms = {'on': {}, 'off': {}}
    for r in rows:
        arms[r[1]][r[2], int(r[3])] = r
    return arms


def by_chance(differences):
    """How often the sum is at least this large when each sign is as likely as the other. Exact."""
    ways = Counter({0: 1})
    for d in differences:
        following = Counter()
        for total, count in ways.items():
            following[total + d] += count
            following[total - d] += count
        ways = following
    return sum(c for total, c in ways.items() if total >= sum(differences)) / 2 ** len(differences)


def judge(waits, rounds):
    """Waits: (arm, step, round, ms, ms of discovery, ms computed). Rounds: the pairs that
    both arms finished. Only those count for the second criterion, but every wait for the
    first."""
    guilty = [w for w in waits if w[0] == 'on' and w[3] > STALL and w[4] > SHARE]
    count = Counter((w[0], w[2]) for w in waits if w[2] in rounds and w[1] != 'between' and w[3] > STALL)
    on, off = (sum(count[arm, r] for r in rounds) for arm in ('on', 'off'))
    chance = by_chance([count['on', r] - count['off', r] for r in rounds])
    more = on - off >= MORE and on > TIMES * off and chance < CHANCE
    if guilty:
        verdict = 'not met, attributable stall'
    elif len(rounds) < ROUNDS:
        verdict = f'not decided, {len(rounds)} of {ROUNDS} rounds'
    elif not more:
        verdict = 'met'
    elif len(rounds) < 2 * ROUNDS:
        verdict = 'take 20 more rounds'
    else:
        verdict = 'not met, material increase'
    return {'guilty': guilty, 'on': on, 'off': off, 'chance': chance, 'more': more, 'verdict': verdict}


def item9(rows):
    waits = [(r[1], r[2], r[3], float(r[5]), float(r[6]), float(r[7])) for r in rows if r[0] == 'wait']
    finished = {arm: {r[2] for r in rows if r[0] == 'round' and r[1] == arm} for arm in ('on', 'off')}
    rounds = sorted(finished['on'] & finished['off'])
    result = judge(waits, rounds)
    without = sum(w[0] == 'off' and w[3] > STALL and w[4] > SHARE for w in waits)
    print(f'\nItem 9, {len(rounds)} rounds in each arm: {result["verdict"]}')
    print(f'  1. Stalls over {STALL} ms with more than {SHARE} ms of discovery: {len(result["guilty"])}, allowed 0. '
          f'With discovery off, where the report pane is there too: {without}')
    print(f'  2. Stalls over {STALL} ms in the rounds: {result["off"]} off, {result["on"]} on. By chance in '
          f'{result["chance"]:.1%} of the cases. {"A" if result["more"] else "No"} material increase')
    print(f'  {"Step":24}{"20-50 ms off":>13}{"on":>5}{">50 ms off":>12}{"on":>5}{"longest off":>13}{"on":>7}{"most of discovery":>19}')
    for step in dict.fromkeys(w[1] for w in waits):
        some = {arm: [w for w in waits if w[0] == arm and w[1] == step] for arm in ('off', 'on')}
        hitches, stalls, longest = ([f([w[3] for w in some[arm]]) for arm in ('off', 'on')] for f in (
            lambda ms: sum(HITCH < t <= STALL for t in ms), lambda ms: sum(t > STALL for t in ms), lambda ms: max(ms, default=0)))
        print(f'  {step:24}{hitches[0]:13}{hitches[1]:5}{stalls[0]:12}{stalls[1]:5}{longest[0]:13.1f}{longest[1]:7.1f}'
              f'{max((w[4] for w in some["on"]), default=0):19.1f}')
    print(f'  Every stall over {STALL} ms with discovery on. Without a cause that was found it is unexplained, not unrelated.')
    print(f'  {"Step":24}{"round":>8}{"ms":>8}{"discovery":>11}{"computed":>10}')
    for w in sorted((w for w in waits if w[0] == 'on' and w[3] > STALL), key=lambda w: -w[3]):
        print(f'  {w[1]:24}{w[2].split("/")[-1]:>8}{w[3]:8.1f}{w[4]:11.1f}{w[5]:10.1f}{"  <- discovery" if w in result["guilty"] else ""}')


def latency(rows):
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


def main(folders):
    results = {}
    for number, folder in enumerate(folders, 1):
        for path in sorted(pathlib.Path(folder).glob('*.csv')):
            for r in csv.reader(path.read_text(encoding='utf-8').splitlines()):
                # Rounds of different runs are different rounds.
                if r[0] in ('wait', 'round'):
                    at = 3 if r[0] == 'wait' else 2
                    r[at] = f'{number}/{r[at]}'
                results.setdefault(path.stem, []).append(r)
    if not results:
        sys.exit('no results in ' + ' '.join(folders))
    for name, rows in results.items():
        print(f'\n{name}: ' + ' '.join(r for row in rows if row[0] == 'total' for r in row[1:]))
        if any(r[0] in ('natural', 'forced') for r in rows):
            latency(rows)
        item9(rows)


if __name__ == '__main__':
    main(sys.argv[1:])
