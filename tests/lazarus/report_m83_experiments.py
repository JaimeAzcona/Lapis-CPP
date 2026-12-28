import csv, json, math, sys
from collections import defaultdict, Counter
from pathlib import Path

root = Path(sys.argv[1])
groups = defaultdict(list)
receipts = Counter()
for file in root.glob('*.json'):
    m = json.loads(file.read_text(encoding='utf-8-sig'))
    receipts[m['status']] += 1
    path = file.with_suffix('.csv')
    if not path.exists():
        continue
    with path.open(encoding='utf-8-sig', newline='') as f:
        for row in csv.reader(f):
            if len(row) != 48:
                raise ValueError(f'Malformed row in {path}')
            if int(row[7]) <= 3:
                continue
            arm = 'm7' if m['variant'] == 'm7' else ('off' if row[5].endswith('off') else 'on')
            groups[m['set'], row[4], row[6], arm].append(float(row[10]))
def p95(v):
    return sorted(v)[math.ceil(.95 * len(v)) - 1]
print('Receipts:', dict(receipts))
print('\n| Lane | Graph workload | Operation | M7 p95 (n) | Off p95 (n) | On p95 (n) | On minus M7 | On minus off |')
print('| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |')
for lane, scenario, op in sorted({k[:3] for k in groups}):
    if op not in ('completion', 'definition', 'rename') or scenario not in ('incoming', 'edit-incoming', 'references', 'edit-references'):
        continue
    vals = [groups[lane, scenario, op, arm] for arm in ('m7', 'off', 'on')]
    if not all(vals):
        continue
    q = list(map(p95, vals))
    print(f'| {lane} | {scenario} | {op} | ' + ' | '.join(f'{x:.1f} ({len(v)})' for x,v in zip(q,vals)) +
          f' | {q[2]-q[0]:+.1f} | {q[2]-q[1]:+.1f} |')
