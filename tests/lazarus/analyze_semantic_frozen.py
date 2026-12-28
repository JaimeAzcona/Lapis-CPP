"""Check a predeclared exploratory subset against native relationship outcomes."""
import argparse
from collections import Counter
import json
from pathlib import Path

from verify_relationships import bind_submissions, native_records, sha256, verify

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('spec', type=Path)
parser.add_argument('run_dir', type=Path)
args = parser.parse_args()
spec = json.loads(args.spec.read_text(encoding='utf-8-sig'))
log = next(args.run_dir.glob('*.log'))
source = next(args.run_dir.rglob('main.py'))
target = source.with_name('shapes.py')
receipt = json.loads(log.with_suffix('.json').read_text(encoding='utf-8-sig'))
if sha256(source) != spec['source_sha256'] or sha256(target) != spec['target_sha256']:
    raise ValueError('frozen fixture differs')
submitted, completed = native_records(log.read_text(encoding='utf-8-sig').splitlines())
metadata = dict(run=receipt['run'], kind='py', source=str(source), target=str(target),
                source_sha256=spec['source_sha256'], target_sha256=spec['target_sha256'])
inventory = bind_submissions(metadata, submitted)
confirmed, rejected = verify(completed, inventory)
truth = {o['line']: (o['owner'], o['callee']) for o in spec['opportunities']}
matched = {f['line']: f for f in confirmed if f['line'] in truth
           and (f['owner'], f['callee']) == truth[f['line']]}
print(json.dumps(dict(run=receipt['run'], scope=spec['scope'], log_sha256=sha256(log),
    source_sha256=sha256(source), target_sha256=sha256(target), submissions=len(submitted),
    accepted=len(inventory['attempts']), outcomes=len(completed), confirmed=len(confirmed),
    rejected=dict(Counter(reason for _, reason in rejected)), eligible=len(truth),
    matched=list(matched.values()), minimum=spec['proposed_floor'],
    floor_met=len(matched) >= spec['proposed_floor']), indent=2))
