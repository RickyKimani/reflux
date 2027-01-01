"""The Python package's names, signatures and docstrings, as JSON on stdout.

    python reference.py CHECKOUT

It reads python/reflux/*.py without importing them, so it needs neither the
library nor NumPy: only Python 3.11 or later.
"""
import ast
import inspect
import json
import sys
from pathlib import Path


def signature(node, drop_first):
    """A function's arguments as they're written: "T, P, z=None, *, root='stable'"."""
    a = node.args
    if drop_first:
        for group in (a.posonlyargs, a.args):
            if group:
                group.pop(0)
                break
    return ast.unparse(a)


def doc(node):
    return inspect.cleandoc(ast.get_docstring(node, clean=False) or '')


def function(node, inside=None):
    kinds = {d.id for d in node.decorator_list if isinstance(d, ast.Name)}
    kind = ('property' if 'property' in kinds else 'classmethod' if 'classmethod' in kinds
            else 'method' if inside else 'function')
    static = 'staticmethod' in kinds
    return {'name': node.name, 'kind': kind, 'doc': doc(node), 'line': node.lineno,
            'signature': signature(node, bool(inside) and not static)}


def members(node, lines):
    """A class's public methods, its constructor, and an enumeration's values with
    the comments beside them."""
    methods, values, init = [], [], None
    for n in node.body:
        if isinstance(n, ast.FunctionDef):
            if n.name == '__init__':
                init = function(n, node)
            elif not n.name.startswith('_') and not any(
                    isinstance(d, ast.Attribute) and d.attr == 'setter' for d in n.decorator_list):
                methods.append(function(n, node))
        elif isinstance(n, ast.Assign) and isinstance(n.targets[0], ast.Name) and isinstance(
                n.value, (ast.Constant, ast.UnaryOp)) and not n.targets[0].id.startswith('_'):
            _, _, note = lines[n.end_lineno - 1].partition('  # ')
            values.append({'name': n.targets[0].id, 'value': ast.unparse(n.value),
                           'note': note.strip()})
    return methods, values, init


def main():
    package = Path(sys.argv[1]) / 'python' / 'reflux'
    found, public = {}, None
    for path in sorted(package.glob('*.py')):
        text = path.read_text(encoding='utf-8')
        lines = text.splitlines()
        for node in ast.parse(text).body:
            where = f'python/reflux/{path.name}'
            if isinstance(node, ast.FunctionDef):
                found[path.stem, node.name] = {**function(node), 'file': where}
            elif isinstance(node, ast.ClassDef):
                methods, values, init = members(node, lines)
                found[path.stem, node.name] = {
                    'name': node.name, 'kind': 'class', 'doc': doc(node), 'line': node.lineno,
                    'file': where, 'bases': [ast.unparse(b) for b in node.bases],
                    'signature': init['signature'] if init else None, 'init': init['doc'] if init else '',
                    'methods': methods, 'values': values}
            elif path.stem == '__init__' and isinstance(node, ast.Assign) and any(
                    isinstance(t, ast.Name) and t.id == '__all__' for t in node.targets):
                public = ast.literal_eval(node.value)
    out = []
    for name in public:
        # What __init__ itself defines comes first, then the module that does.
        at = sorted((k for k in found if k[1] == name), key=lambda k: k[0] != '__init__')
        out.append(found[at[0]] if at else {'name': name, 'kind': 'constant', 'doc': ''})
    sys.stdout.buffer.write(json.dumps(out, ensure_ascii=False).encode())


main()
