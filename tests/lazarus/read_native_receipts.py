"""Read pinned native bench receipts for exploration, never infer acceptance.

The legacy CSV does not establish exact delivery, client overhead or useful
semantic progress. Output retains these as unknown. A qualification producer
must supply independently correlated evidence for those fields.
"""
import argparse
import csv
import hashlib
import json
from pathlib import Path


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest().upper()


def read_receipt(path):
    meta = json.loads(path.read_text(encoding='utf-8-sig'))
    if meta['status'] != 'complete' or meta['variant'] not in ('m7', 'candidate'):
        raise ValueError(f'incomplete or unsupported receipt {path}')
    csvpath, logpath = path.with_suffix('.csv'), path.with_suffix('.log')
    for label, file in (('csv', csvpath), ('log', logpath)):
        if digest(file) != meta[label].upper():
            raise ValueError(f'{label} hash mismatch: {path}')
    if 'DONE' not in logpath.read_text(encoding='utf-8-sig').splitlines():
        raise ValueError(f'no completion marker: {path}')
    result = []
    seen = set()
    receipt_hash = digest(path)
    with csvpath.open(encoding='utf-8-sig', newline='') as stream:
        for seq, row in enumerate(csv.reader(stream), 1):
            if len(row) != 48 or row[:4] != [meta['run'], meta['variant'], str(meta['round']), str(seq)]:
                raise ValueError(f'invalid identity or column count: {path} row {seq}')
            target, scenario, operation = row[4:7]
            pair, key = int(row[7]), int(row[8])
            identity = target, scenario, operation, pair, key
            if identity in seen or pair < 1:
                raise ValueError(f'duplicate or invalid row: {path} {identity}')
            seen.add(identity)
            # Preserve warmups and non-latency rows as well as measured rows.
            # A legacy clean flag and overlap flag are evidence, not proof of
            # correlated delivery or verified absence of contention.
            result.append(dict(run=meta['run'], variant=meta['variant'], set=meta['set'],
                               round=meta['round'], sequence=seq, target=target, scenario=scenario,
                               operation=operation, pair=pair, key=key, warmup=pair <= 3,
                               latency_ms=float(row[10]), legacy_overlap=int(row[14]),
                               legacy_clean=int(row[46]), status='unverified', contention='unknown',
                               client_ms=None, wire_ms=None, receipt_sha256=receipt_hash))
    if not result:
        raise ValueError(f'empty CSV: {path}')
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('receipts', type=Path, nargs='+')
    args = parser.parse_args()
    try:
        rows = []
        runs = set()
        for path in args.receipts:
            batch = read_receipt(path)
            run = batch[0]['run']
            if run in runs:
                raise ValueError(f'duplicate receipt {run}')
            runs.add(run)
            rows.extend(batch)
        for row in rows:
            print(json.dumps(row, allow_nan=False))
    except (OSError, ValueError, KeyError, TypeError) as exc:
        parser.exit(1, f'{exc}\n')


if __name__ == '__main__':
    main()
