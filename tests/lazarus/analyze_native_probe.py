"""Reproduce exploratory native checks using a post-run CSV inventory.

This cannot establish predeclared qualification attempts. Use a fresh output
directory to preserve prior observations.
"""
import argparse
import csv
import hashlib
import json
from pathlib import Path

from verify_native_delivery import verify_delivery


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--diagnostics-only', action='store_true')
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=False)
    paths = sorted(args.directory.glob('*.csv'))
    if not paths:
        raise ValueError('no native CSV files')
    failed = False
    for path in paths:
        with path.open(encoding='utf-8-sig', newline='') as stream:
            rows = list(csv.reader(stream))
        run = rows[0][0]
        expected = {}
        for row in rows:
            op = row[6]
            if args.diagnostics_only:
                if op != 'diagnostics':
                    continue
                scenario = row[4]
            else:
                if op not in ('completion', 'definition', 'rename', 'diagnostics'):
                    continue
                scenario = row[4] + '/' + op
            arm = ('m7' if row[1] == 'm7' else 'graph-off'
                   if row[5] in ('off', 'edit-off') else 'graph-on')
            pair = int(row[7])
            key = (scenario, arm, pair, pair <= 3)
            if key in expected:
                raise ValueError('duplicate CSV attempt')
            expected[key] = op
        trace = path.with_suffix('.lifecycle.jsonl')
        inventory = dict(run=run, scope='exploratory', csv=str(path), csv_sha256=digest(path),
                         trace=str(trace), trace_sha256=digest(trace),
                         attempts=[dict(identity=list(k), operation=v) for k, v in expected.items()])
        (args.output / (run + '.inventory.json')).write_text(json.dumps(inventory, indent=2), encoding='utf-8')
        try:
            events = [json.loads(s) for s in trace.read_text(encoding='utf-8-sig').splitlines()]
            measurements = verify_delivery(events, expected, run)
            result = dict(run=run, status='pass', count=len(measurements), measurements=measurements)
        except (ValueError, KeyError, TypeError, OSError) as exc:
            failed = True
            result = dict(run=run, status='fail', error=str(exc))
        result['scope'] = 'exploratory'
        (args.output / (run + '.verification.json')).write_text(json.dumps(result, indent=2), encoding='utf-8')
    raise SystemExit(int(failed))


if __name__ == '__main__':
    main()
