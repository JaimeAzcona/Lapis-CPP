"""Verify preparation artifacts against independently pinned recorder hashes.

This is not qualification or native timing provenance verification.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re

PREP_LOGS = (
    'logs/0-regressions.log', 'logs/0-Build-QualProbe.log',
    'logs/0-Build-TickSteps.log', 'logs/0-SelfTest.log',
    'logs/0-Trace.log', 'logs/0-files.log', 'logs/HiddenDesktop.exe',
    'trace-m7.txt', 'trace-m7.log', 'trace-off.txt', 'trace-off.log',
    'trace-graph.txt', 'trace-graph.log',
)
PREP_LOGS += tuple(f'gates/typing/{name}' for name in ('build.json', 'run.json', 'build.log', 'run.log', 'devcpp.exe'))
PREP_LOGS += tuple(f'gates/typing/native/{n}-{mode}/{name}' for n in range(1, 6)
                   for mode in ('no-tab', 'mid-build', 'settled') for name in ('keys.csv', 'run.csv', 'trace.csv'))
PREP_LOGS += tuple(f'gates/ui/{name}' for name in ('build.json', 'build.log', 'run.json', 'views.log', 'samples.csv', 'marks.csv', 'image.sha256', 'devcpp.exe'))
REGRESSION_LOGS = (
    'Isolation', 'Core', 'IDE', 'editor', 'documents', 'spider-host',
    'spider-python', 'language-guards', 'test-python', 'test-recovery',
    'test-diagnostics', 'test-spider-debug', 'test-ide-views', 'locations',
    'file-watch', 'transport', 'methods', 'pyright-pauses', 'campaign',
    'verify-preparation', 'verify-relationships', 'verify-native-delivery', 'native-evidence', 'qualify-passive',
    'qualification-plan', 'verify-gates', 'native-scopes', 'native-gates', 'planned-arms',
)


def verify(root, manifest_hash, steps_hash, candidate):
    root = Path(root).resolve()
    errors = []

    def read(name, expected):
        if not isinstance(name, str) or not re.fullmatch(r'[0-9a-fA-F]{64}', expected or ''):
            raise ValueError(f'invalid artifact identity {name}')
        path = (root / name).resolve()
        if not path.is_relative_to(root) or not path.is_file():
            raise ValueError(f'missing or unsafe artifact {name}')
        raw = path.read_bytes()
        if hashlib.sha256(raw).hexdigest() != expected.lower():
            raise ValueError(f'artifact hash mismatch {name}')
        return raw

    try:
        manifest = json.loads(read('manifest.json', manifest_hash).decode('utf-8-sig'))
        records = [json.loads(s) for s in read('steps.jsonl', steps_hash).decode('utf-8-sig').splitlines()]
        if manifest.get('commit') != candidate or manifest.get('regressions', {}).get('commit') != candidate:
            errors.append('preparation candidate mismatch')
        if manifest.get('regressions', {}).get('result') != 'ALL PASSED':
            errors.append('regressions did not pass')
        begins = [r for r in records if r.get('event') == 'begin' and r.get('step') == 0]
        ends = [r for r in records if r.get('event') == 'end' and r.get('step') == 0]
        if (len(begins) != 1 or begins[0].get('name') != 'preparation' or len(ends) != 1
                or ends[0].get('name') != 'preparation' or ends[0].get('exit') != 0
                or ends[0].get('valid') is not True or records.index(begins[0]) > records.index(ends[0])):
            raise ValueError('missing or unsuccessful preparation step')
        files = ends[0].get('files', {})
        required = set(PREP_LOGS) | {f'regressions/{n}.log' for n in REGRESSION_LOGS}
        benches = manifest.get('benches', {})
        if not benches or benches != manifest.get('regressions', {}).get('benches'):
            errors.append('preparation bench identity mismatch')
        if manifest.get('regressions', {}).get('trees') != [
                manifest.get(k) for k in ('source_tree', 'tests_tree', 'scripts_tree')]:
            errors.append('preparation source tree mismatch')
        required.update(f'bench/{name}.exe' for name in benches)
        for name, expected in benches.items():
            if not re.fullmatch(r'[a-zA-Z0-9-]+', name) or files.get(f'bench/{name}.exe', '').lower() != expected.lower():
                errors.append(f'preparation bench hash mismatch {name}')
        missing = required - files.keys()
        if missing:
            raise ValueError('missing bound artifacts: ' + ', '.join(sorted(missing)))
        for name, expected in files.items():
            if not isinstance(name, str) or '\\' in name or ':' in name or any(p in ('', '.', '..') for p in name.split('/')):
                raise ValueError(f'unsafe artifact name {name}')
            read(name, expected)
        if len({hashlib.sha256(read(f'trace-{arm}.txt', files[f'trace-{arm}.txt'])).hexdigest()
                for arm in ('m7', 'off', 'graph')}) != 1:
            errors.append('foreground traces differ')
        for name in ('logs/0-Build-QualProbe.log', 'logs/0-Build-TickSteps.log',
                     'logs/0-SelfTest.log', 'logs/0-Trace.log', 'logs/0-files.log'):
            text = read(name, files[name]).decode('utf-8-sig', errors='replace')
            if not text.strip() or re.search(r'^\s*(?:FAIL|SOMETHING FAILED)', text, re.M):
                errors.append(f'failed or empty preparation log {name}')
        summary = read('logs/0-regressions.log', files['logs/0-regressions.log']).decode('utf-8-sig')
        lines = summary.splitlines()
        if not lines or lines[-1] != 'ALL PASSED' or re.search(r'^\s*FAIL', summary, re.M):
            errors.append('regression summary failed')
        for name in REGRESSION_LOGS:
            matches = re.findall(r'^' + re.escape(name) + r' exit (\d+), pass (\d+), fail (\d+),', summary, re.M)
            if len(matches) != 1 or matches[0][0] != '0' or matches[0][2] != '0':
                errors.append(f'missing or failed regression {name}')
            text = read(f'regressions/{name}.log', files[f'regressions/{name}.log']).decode('utf-8', errors='replace')
            if re.search(r'^\s*FAIL', text, re.M):
                errors.append(f'failed nested regression {name}')
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
        errors.append(str(exc))
    return errors


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('root', type=Path)
    parser.add_argument('--manifest-sha256', required=True)
    parser.add_argument('--steps-sha256', required=True)
    parser.add_argument('--candidate', required=True)
    args = parser.parse_args()
    errors = verify(args.root, args.manifest_sha256, args.steps_sha256, args.candidate)
    print(json.dumps({'preparation_valid': not errors, 'errors': errors}, indent=2))
    raise SystemExit(bool(errors))
