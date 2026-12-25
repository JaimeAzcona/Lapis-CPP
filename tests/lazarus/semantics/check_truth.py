# SPDX-License-Identifier: GPL-2.0-or-later
"""Checks the hand-written truths of the fixtures against something that is no
language server: the code that clang makes and the tree it builds, and for Python
a real run. A truth that only repeats what a server says would prove nothing.

  python -I -B check_truth.py <clang> <work folder> [fixture ...]

C and C++, for each `call`: the function makes a direct call to this target on this
line, and at this column unless brackets or a macro hide it. For `use`, `open` and
`not`: it does not. Every call in the machine code has to be in the truth, and so
has every place where the tree refers to a function of the fixture.

Python, for each `call`: running the lines `run ...` of the truth calls this target
from this function at this place, and never another one there. Every call between
functions of the fixture that happens has to be in the truth.

A line `unchecked <site> ... : reason` names what cannot be seen this way, and
`reached <site> ... : reason` each `use` that the run did call, although another
object could call something else.
"""
import ast, json, pathlib, re, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
MARK = re.compile(r'@\[([^\]]*)\]')
SOURCES = {'.c', '.cpp'}


class Edge:
    def __init__(self, kind, source, target, site, line):
        self.kind, self.source, self.target, self.site, self.line, self.seen = kind, source, target, site, line, False

    def __str__(self):
        return f'{self.kind} {self.source} > {self.target} @ {self.site} (truth.txt line {self.line})'


class Truth:
    def __init__(self, folder, out):
        self.places, self.names, self.lines = {}, {}, {}
        self.functions, self.classes, self.declared = [], [], {}
        self.edges, self.runs, self.unchecked, self.reached = [], [], set(), set()
        for path in sorted(folder.rglob('*')):
            if path.is_dir() or path.name == 'truth.txt':
                continue
            rel, text = path.relative_to(folder).as_posix(), []
            for number, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
                while mark := MARK.search(line):
                    label, _, name = mark[1].partition('=')
                    line = line[:mark.start()] + line[mark.end():]
                    self.places[label] = (rel, number, mark.start() + 1)
                    self.names[label] = name or re.match(r'operator *(?:\(\)|[^\s(]+)|~?\w*', line[mark.start():])[0]
                text.append(line)
            self.lines[rel] = text
            (out / rel).parent.mkdir(parents=True, exist_ok=True)
            (out / rel).write_bytes(('\n'.join(text) + '\n').encode())
        for number, line in enumerate((folder / 'truth.txt').read_text(encoding='utf-8').splitlines(), 1):
            body = line.split(' : ')[0].split()
            if not body or body[0].startswith('#'):
                continue
            word = body[0]
            if word == 'fn': self.functions.append(body[1])
            elif word == 'class': self.classes.append(body[1])
            elif word == 'decl': self.declared[body[1]] = body[3] if len(body) > 2 else body[1]
            elif word == 'run': self.runs.append(line.split(None, 1)[1])
            elif word == 'reached': self.reached.update(body[1:])
            elif word == 'unchecked': self.unchecked.update(body[1:])
            elif word in ('call', 'use', 'not'): self.edges.append(Edge(word, body[1], body[3], body[5], number))
            elif word == 'open': self.edges.append(Edge(word, body[1], '', body[3], number))
            elif word == 'silent': self.edges.append(Edge(word, body[1], body[3], '', number))

    def at(self, place, labels):
        return next((s for s in labels if self.places[s] == place), None)


def judge(truth, fixture, compare):
    problems, checked = compare()
    for line in problems:
        print(f'  WRONG {fixture}: {line}')
    # A check that cannot fail proves nothing: a truth with one wrong line must be refused.
    noticed, tried, missed = 0, 0, []
    if not problems:
        for e in list(truth.edges):
            if e.kind not in ('call', 'use') or e.site in truth.unchecked or truth.declared.get(e.target) == e.target:
                continue
            kind, at = e.kind, truth.edges.index(e)
            for change in ('the other kind', 'left out'):
                if kind == 'use' and change == 'left out' and fixture.startswith('py'):
                    continue # a run shows no uses
                if change == 'left out': truth.edges.remove(e)
                else: e.kind = 'use' if kind == 'call' else 'call'
                tried += 1
                if compare()[0]: noticed += 1
                else: missed.append(f'{change}: {e}')
                e.kind = kind
                if change == 'left out': truth.edges.insert(at, e)
        for line in missed:
            print(f'  BLIND {fixture}: nobody notices {line}')
    print(f'truth {fixture}: {checked}, {len(problems)} wrong. Of {tried} changed truths {noticed} were refused')
    return len(problems) + len(missed)


# ---------------------------------------------------------------- C and C++

NODE = re.compile(r'^!(\d+) = (?:distinct )?!(\w+)\((.*)\)$')
CALL = re.compile(r'\b(?:call|invoke)\b[^@%]*?(?:%[\w.]+[^@%(]*?)?@("[^"]+"|[\w.$]+)\(.*?(?:!dbg !(\d+))?$')


def field(text, name):
    found = re.search(r'\b' + name + r': (?:!(\d+)|(\d+)|"([^"]*)")', text)
    return next((x for x in found.groups() if x is not None), None) if found else None


def unit_calls(clang, root, source, flags):
    """All direct calls of one source: (caller, callee symbol, line, column), and its functions."""
    out = root / (source.replace('/', '_') + '.ll')
    subprocess.run([clang, '-g', '-O0', '-w', '-S', '-emit-llvm', '-Xclang', '-femit-all-decls', *flags, source, '-o', str(out)], cwd=root, check=True)
    # An invoke has its place on the second line.
    lines = re.sub(r'\n +to label', ' to label', out.read_text(encoding='utf-8')).splitlines()
    meta = {m[1]: (m[2], m[3]) for m in map(NODE.match, lines) if m}

    def file_of(node):
        kind, text = meta[node]
        name = pathlib.PurePath(field(text if kind == 'DIFile' else meta[field(text, 'file')][1], 'filename'))
        path = name if name.is_absolute() else root / name
        path = path.resolve()
        return path.relative_to(root).as_posix() if path.is_relative_to(root) else str(path)

    def program(node):
        while meta[node][0] != 'DISubprogram':
            node = field(meta[node][1], 'scope')
        return node

    functions, calls, current = {}, [], None
    for line in lines:
        if line.startswith('define '):
            symbol = re.search(r'@("[^"]+"|[\w.$]+)\(', line)[1]
            tag = re.search(r'!dbg !(\d+)', line)
            current = None
            if tag:
                text = meta[tag[1]][1]
                current = (file_of(tag[1]), int(field(text, 'line')), field(text, 'name'))
                functions[symbol] = current
        elif line == '}':
            current = None
        elif current and (call := CALL.search(line)) and call[2]:
            kind, text = meta[call[2]]
            # A default argument keeps its own place, in the file of its declaration.
            calls.append((current, call[1], file_of(field(text, 'scope')), int(field(text, 'line') or 0), int(field(text, 'column') or 0)))
    # A constructor has two names, and one is an alias of the other.
    for line in lines:
        alias = re.match(r'@("[^"]+"|[\w.$]+) = .*\balias\b.*, ptr @("[^"]+"|[\w.$]+)$', line)
        if alias and alias[2] in functions:
            functions[alias[1]] = functions[alias[2]]
    return functions, calls


def references(clang, root, source, flags):
    """All places where the tree refers to a function: (file, first offset, last offset, place of the function)."""
    tree = json.loads(subprocess.run([clang, '-w', '-fsyntax-only', '-Xclang', '-ast-dump=json', *flags, source], cwd=root, check=True, capture_output=True).stdout)
    state, functions, found = {'file': '', 'line': 0}, {}, []

    def where(loc):
        if not loc:
            return []
        if 'spellingLoc' in loc or 'expansionLoc' in loc:
            return where(loc.get('spellingLoc')) + where(loc.get('expansionLoc'))
        if 'offset' not in loc:
            return []
        state['file'] = loc.get('file', state['file'])
        state['line'] = loc.get('line', state['line'])
        path = (root / state['file']).resolve()
        return [(path.relative_to(root).as_posix() if path.is_relative_to(root) else str(path), state['line'], loc['col'])]

    def walk(node):
        # The dump leaves out what did not change since the location before, so the order counts.
        loc = where(node.get('loc'))
        span = node.get('range', {})
        begin, end = where(span.get('begin')), where(span.get('end'))
        if node.get('kind') in ('FunctionDecl', 'CXXMethodDecl', 'CXXConstructorDecl', 'CXXDestructorDecl', 'CXXConversionDecl') and loc:
            functions[node['id']] = loc
        target = node.get('referencedMemberDecl') or node.get('referencedDecl', {}).get('id')
        if node.get('kind') in ('DeclRefExpr', 'MemberExpr') and target and begin and end:
            found.append((begin, end, target))
        for value in node.get('inner', []):
            walk(value)

    walk(tree)
    return [(b, e, functions[t]) for b, e, t in found if t in functions]


def study_native(truth, clang, root, flags):
    calls, units, named = [], [], []
    for rel in sorted(truth.lines):
        if pathlib.PurePath(rel).suffix in SOURCES:
            functions, made = unit_calls(clang, root, rel, flags)
            units.append((rel, functions))
            calls += [(rel, *call) for call in made]
            named += references(clang, root, rel, flags)
    return calls, units, named


def compare_native(truth, calls, units, references):
    problems = []
    for e in truth.edges: e.seen = False
    bodies = truth.functions

    def label_of(place):
        path, line, name = place
        simple = re.sub(r'<.*', '', name)
        same = [s for s in bodies if truth.places[s][:2] == (path, line)]
        return next((s for s in same if truth.names[s] == simple), same[0] if len(same) == 1 and simple != 'operator()' else None)

    def target_of(unit, symbol):
        own = next(f for r, f in units if r == unit)
        if symbol in own: return own[symbol]
        folder = pathlib.PurePath(unit).parent
        near = [f[symbol] for r, f in units if symbol in f and pathlib.PurePath(r).parent == folder]
        return near[0] if near else next((f[symbol] for _, f in units if symbol in f), None)

    def around(path, line, col):
        before = [s for s in bodies if truth.places[s][0] == path and truth.places[s][1:] <= (line, col)]
        return max(before, key=lambda s: truth.places[s][1:], default=None)

    calling = [e for e in truth.edges if e.kind == 'call']
    silent = [e for e in truth.edges if e.kind == 'silent']
    marked = set(truth.places.values())
    # How often each place calls each function. An instance of a template or a second name of
    # a constructor repeats the calls of the first, so only the largest number counts.
    groups, seen = {}, set()
    for unit, caller, symbol, path, line, col in calls:
        target = target_of(unit, symbol)
        target = target and label_of(target)
        if not target:
            continue
        source = label_of(caller) or around(path, line, col) # a lambda belongs to the function around it
        if source == target and truth.names[target].startswith('~'):
            continue # one destructor is several functions, which call each other
        seen.add((caller, target, path, line, col))
        spots = groups.setdefault((source, target, path, line), {}).setdefault(col, {})
        spots[unit, caller] = spots.get((unit, caller), 0) + 1
    for (source, target, path, line), columns in groups.items():
        left = {col: max(by.values()) for col, by in columns.items()}
        same = [e for e in calling if truth.declared.get(e.target, e.target) == target and e.source in (source, '-') and truth.places[e.site][:2] == (path, line)]
        for e in same:
            if truth.places[e.site][2] in left:
                left[truth.places[e.site][2]] = 0
                e.seen = True
        # What a template calls depends on its types, and the program has some of them.
        for e in truth.edges:
            if e.kind == 'open' and truth.places[e.site][:2] == (path, line):
                left.pop(truth.places[e.site][2], None)
        for e in truth.edges:
            if e.kind in ('use', 'not') and truth.places[e.site][:2] == (path, line) and left.get(truth.places[e.site][2]) and e.target == target:
                problems.append(f'the program makes a call at {e}')
        # A default value is computed at the call that leaves it out.
        for e in calling:
            place = truth.places[e.site]
            if e.source == '-' and e.target == target:
                for col in columns:
                    if any(key[1:] == (around(*place), path, line) and col in there for key, there in groups.items()):
                        left[col] = 0
                        e.seen = True
        left = {col: count for col, count in left.items() if count}
        # Brackets and macros give the call another column, but never another line or number.
        rest = [e for e in same if not e.seen]
        if len(left) <= len(rest) <= sum(left.values()):
            for e in rest: e.seen = True
        else:
            for col in left:
                hidden = (path, line, col) not in marked and any(e.target == target and e.source == source for e in silent)
                if rest or not hidden:
                    problems.append(f'the program calls {target} from {source} at {path}:{line}:{col}, the truth does not say so')
    external = [e for e in calling if truth.declared.get(e.target) == e.target]
    for e in calling:
        if not e.seen and e.site not in truth.unchecked and e not in external:
            problems.append(f'the program makes no such call: {e}')

    places = [e for e in truth.edges if e.kind in ('call', 'use')]
    named = set()
    for begin, end, target in references:
        label = next((s for s in truth.functions + list(truth.declared) if truth.places[s] in target), None)
        if not label:
            continue
        label = truth.declared.get(label, label)
        # A function that each program defines for itself has no one body to compare.
        alone = truth.declared.get(label) == label
        hit = [e for e in places if (truth.declared.get(e.target, e.target) == label or alone and truth.names.get(e.target) == truth.names[label]) and
            any(b[0] == truth.places[e.site][0] and b[1:] <= truth.places[e.site][1:] <= f[1:] for b, f in zip(begin, end))]
        named.update(e.site for e in hit)
        opened = [e for e in truth.edges if e.kind == 'open' and any(b[0] == truth.places[e.site][0] and b[1:] <= truth.places[e.site][1:] <= f[1:] for b, f in zip(begin, end))]
        if not hit and not opened:
            problems.append(f'the tree refers to {label} at {begin[0]}, the truth does not say so')
    for e in places:
        missing = e.site not in named and not e.target.startswith('outside.') and not re.search(r'\.ctor|\.convert', e.target)
        if missing and e.site not in truth.unchecked:
            problems.append(f'the tree has no reference for: {e}')
        elif not missing and e.site in truth.unchecked and (e.kind == 'use' or e.seen):
            problems.append(f'this can be checked after all: {e}')
    return problems, f'{len(calling)} calls and {len(places) - len(calling)} uses, {len(seen)} calls in the program'


# ---------------------------------------------------------------- Python

DRIVER = r'''
import sys, json
root, runs = sys.argv[1], json.loads(sys.argv[2])
sys.path.insert(0, root)
sys.dont_write_bytecode = True
events, tool, m = [], 3, sys.monitoring
prefix = root.replace('/', '\\').lower()
def mine(code): return code.co_filename.replace('/', '\\').lower().startswith(prefix)
def span(code, offset):
    return list(list(code.co_positions())[offset // 2])
def body(f):
    f = getattr(f, '__func__', f)
    c = getattr(f, '__code__', None)
    if c is not None and mine(c): return ['code', c.co_filename, c.co_firstlineno, c.co_name]
    if isinstance(f, type) and f.__module__ and getattr(sys.modules.get(f.__module__), '__file__', None) and mine_file(sys.modules[f.__module__].__file__):
        return ['class', sys.modules[f.__module__].__file__, 0, f.__qualname__]
    return ['outside', '', 0, getattr(f, '__name__', type(f).__name__)]
def mine_file(name): return name.replace('/', '\\').lower().startswith(prefix)
def on_call(code, offset, function, first):
    if mine(code): events.append([[code.co_filename, code.co_firstlineno, code.co_name], span(code, offset), body(function)])
def on_start(code, offset):
    if not mine(code): return
    f = sys._getframe(1).f_back
    if f and mine(f.f_code): events.append([[f.f_code.co_filename, f.f_code.co_firstlineno, f.f_code.co_name], span(f.f_code, f.f_lasti), ['started', code.co_filename, code.co_firstlineno, code.co_name]])
m.use_tool_id(tool, 'truth')
m.register_callback(tool, m.events.CALL, on_call)
m.register_callback(tool, m.events.PY_START, on_start)
m.set_events(tool, m.events.CALL | m.events.PY_START)
space = {}
for line in runs: exec(line, space)
m.set_events(tool, 0)
print(json.dumps(events))
'''


def study_python(truth, root):
    trees, first = {}, {}
    for rel, text in truth.lines.items():
        if not rel.endswith('.py'):
            continue
        tree = trees[rel] = ast.parse('\n'.join(text))
        for node in ast.walk(tree):
            for child in ast.iter_child_nodes(node):
                child.up = node
        for node in ast.walk(tree):
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                line = min([d.lineno for d in node.decorator_list] + [node.lineno])
                name = next((s for s in truth.functions if truth.places[s][:2] == (rel, node.lineno) and truth.names[s] == node.name), None)
                first[rel, line, node.name] = (name, node)

    def name_place(rel, node):
        if isinstance(node, ast.Name):
            return node.lineno, node.col_offset + 1
        if isinstance(node, ast.Attribute):
            return node.end_lineno, node.end_col_offset - len(node.attr) + 1
        return None

    def owner(rel, node):
        """The innermost def around the code. What stands in its head runs outside of it."""
        while up := getattr(node, 'up', None):
            if isinstance(up, (ast.FunctionDef, ast.AsyncFunctionDef)) and node in up.body:
                return next(n for (r, _, _), (n, d) in first.items() if r == rel and d is up) or up.name
            node = up
        return '-'

    result = subprocess.run([sys.executable, '-I', '-B', '-c', DRIVER, str(root), json.dumps(truth.runs)], capture_output=True, text=True, timeout=120)
    if result.returncode:
        raise RuntimeError('the run failed: ' + result.stderr.strip().splitlines()[-1])
    rel_of = lambda name: pathlib.Path(name).resolve().relative_to(root).as_posix()
    happened, applied, started, marked = {}, {}, set(), set(truth.places.values())
    dressing = {d for tree in trees.values() for n in ast.walk(tree) for d in getattr(n, 'decorator_list', [])}
    for (file, first_line, caller), (l1, l2, c1, c2), (kind, target_file, line, name) in json.loads(result.stdout.splitlines()[-1]):
        rel = rel_of(file)
        if kind == 'started':
            below = first.get((rel, first_line, caller), (None,))[0]
            start = first.get((rel_of(target_file), line, name), (None,))[0]
            if below and start: under = (below, start)
            else: under = None
        node = next((n for n in ast.walk(trees[rel]) if (isinstance(n, (ast.Call, ast.Attribute)) or n in dressing) and
            (n.lineno, n.end_lineno, n.col_offset, n.end_col_offset) == (l1, l2, c1, c2)), None)
        if kind == 'started' and under:
            started.add((*under, (rel, name_place(rel, node.func if isinstance(node, ast.Call) else node)) if node else None))
        # A function that starts below a call is what the call reached, by whatever way.
        if node is None or kind == 'started' and (isinstance(node, ast.Call) or node in dressing):
            continue
        # The result of a decorator with arguments is called at the same place, right after it.
        if isinstance(node, ast.Call) and node in dressing:
            applied[node] = applied.get(node, 0) + 1
            if applied[node] % 2 == 0:
                continue
        # super() before a name is one instruction, which reports the place of the whole.
        if isinstance(node, ast.Attribute) and isinstance(node.value, ast.Call) and name == 'super':
            node = node.value
        place = name_place(rel, node.func if isinstance(node, ast.Call) else node)
        if place and (rel, *place) not in marked and isinstance(node, ast.Call) and (rel, node.lineno, node.col_offset + 1) in marked:
            place = node.lineno, node.col_offset + 1 # the name is in brackets
        if kind in ('code', 'started'):
            target = first.get((rel_of(target_file), line, name), (name,))[0] or name
        elif kind == 'class':
            target = next((s for s in truth.classes if truth.places[s][0] == rel_of(target_file) and truth.names[s] == name.split('.')[-1]), name)
        else:
            target = 'outside.' + name
        happened.setdefault((rel, place), set()).add((owner(rel, node), target))

    return happened, started


def compare_python(truth, happened, started):
    problems, counted = [], 0
    for e in truth.edges: e.seen = False
    known = set(truth.functions) | set(truth.classes)
    sites = {truth.places[e.site]: e.site for e in truth.edges if e.site}
    silent = {(e.source, e.target) for e in truth.edges if e.kind == 'silent'}
    free = {truth.places[e.site] for e in truth.edges if e.kind == 'open'}
    marked = set(truth.places.values())
    for (rel, place), what in happened.items():
        site = place and sites.get((rel, *place))
        here = [e for e in truth.edges if site and e.site == site]
        for source, target in what:
            counted += 1
            named = [e for e in here if e.source == source and e.target == target and e.kind in ('call', 'use')]
            for e in named: e.seen = True
            for e in here:
                if e.kind == 'call' and e not in named:
                    problems.append(f'at {site} the run calls {target}, but: {e}')
                if e.kind == 'not' and (e.source, e.target) == (source, target) and not any(o.kind == 'open' for o in here):
                    problems.append(f'the run does it: {e}')
            indirect = (source, target) in silent and ((rel, *place) not in marked if place and not here else True)
            told = target in known or target.startswith('outside.') and place and not here and (rel, *place) in marked
            if told and not named and not indirect and not any(e.kind == 'open' for e in here):
                problems.append(f'the run calls {target} from {source} at {rel}:{place}, the truth ' + (f'says {here[0]}' if here else 'does not say so'))
    for e in truth.edges:
        if e.kind == 'call' and not e.seen and e.site not in truth.unchecked:
            problems.append(f'the run made no such call: {e}')
        if e.kind == 'call' and e.seen and e.site in truth.unchecked:
            problems.append(f'this can be checked after all: {e}')
        if e.kind == 'call' and e.site in truth.reached:
            problems.append(f'this is no use, so reached says nothing: {e}')
        # One run shows what was called, not what is always called, so this has to be explained.
        if e.kind == 'use' and e.seen != (e.site in truth.reached):
            problems.append(f'the run {"calls" if e.seen else "does not call"} it: {e}')
        if e.kind == 'silent' and (e.source, e.target) not in {s[:2] for s in started}:
            problems.append(f'the run does not do it: {e}')
    said = {(e.source, e.target) for e in truth.edges if e.kind in ('call', 'use', 'silent')}
    for source, target, place in started:
        if (source, target) not in said and not (place and place[1] and (place[0], *place[1]) in free):
            problems.append(f'{target} starts below {source}, the truth does not say so')
    calls = [e for e in truth.edges if e.kind == 'call']
    return problems, f'{len(calls)} calls, {counted} different calls in the run'


def main():
    clang = sys.argv[1]
    names = sys.argv[3:] or sorted(p.parent.name for p in HERE.glob('*/truth.txt'))
    wrong = 0
    for name in names:
        with tempfile.TemporaryDirectory(dir=sys.argv[2]) as folder:
            wrong += check(name, clang, pathlib.Path(folder).resolve())
    return 1 if wrong else 0


def check(name, clang, root):
    truth = Truth(HERE / name, root)
    if name.startswith('py'):
        happened = study_python(truth, root)
        return judge(truth, name, lambda: compare_python(truth, *happened))
    seen = study_native(truth, clang, root, ['-std=c++20'] if name.startswith('cpp') else [])
    return judge(truth, name, lambda: compare_native(truth, *seen))


if __name__ == '__main__':
    sys.exit(main())
