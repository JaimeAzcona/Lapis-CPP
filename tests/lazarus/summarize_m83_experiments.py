"""Describe exploratory receipts without applying qualification verdicts."""
import argparse
import csv
import json
import math
from collections import defaultdict
from pathlib import Path
from statistics import median


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('directory', type=Path)
    args = parser.parse_args()
    groups = defaultdict(list)
    receipts = []
    for receipt in sorted(args.directory.glob('*.json')):
        meta = json.loads(receipt.read_text(encoding='utf-8-sig'))
        receipts.append({k: meta.get(k) for k in ('set', 'variant', 'round', 'status', 'error')})
        path = receipt.with_suffix('.csv')
        if not path.exists():
            continue
        with path.open(encoding='utf-8-sig', newline='') as stream:
            for row in csv.reader(stream):
                try:
                    if len(row) != 48:
                        raise ValueError('wrong column count')
                    if int(row[7]) <= 3:
                        continue  # warmups remain in the original CSV
                    arm = 'm7' if meta['variant'] == 'm7' else ('off' if row[5].endswith('off') else 'on')
                    key = (meta['set'], row[4], row[6], arm)
                    groups[key].append((float(row[10]), int(row[14]), meta['status']))
                except (ValueError, IndexError, KeyError) as exc:
                    print('unreadable row', path.name, str(exc))
    print('Receipts', json.dumps(receipts, indent=2))
    print('set scenario operation arm n median_ms p95_ms max_ms legacy_overlap incomplete_receipt_rows')
    for key, rows in sorted(groups.items()):
        values = sorted(r[0] for r in rows)
        p95 = values[math.ceil(.95 * len(values)) - 1]
        print(*key, len(rows), f'{median(values):.3f}', f'{p95:.3f}', f'{max(values):.3f}',
              sum(r[1] for r in rows), sum(r[2] != 'complete' for r in rows))
    print('All post-warmup rows included, including incomplete receipts. Legacy overlap is a proxy. '
          'Pooled quantiles are descriptive and do not establish server execution or qualification.')


if __name__ == '__main__':
    main()
