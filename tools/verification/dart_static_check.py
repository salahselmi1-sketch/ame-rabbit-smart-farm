#!/usr/bin/env python3
"""Lightweight static checks for the Dart sources, used where no Dart SDK is
available. It is NOT a replacement for `flutter analyze` (which CI runs), but
catches the most common integration errors between files:

  1. imports that point to missing files
  2. project classes / top-level functions used in a file without importing
     the file that declares them
  3. `ProjectClass.member` / `Singleton.i.member` references to members that
     the class does not declare
  4. unbalanced brackets per file

Usage:  python3 tools/verification/dart_static_check.py [lib_dir]
"""
import os
import re
import sys
from collections import defaultdict

ROOT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else 'lib')
PKG = 'ame_rabbit_smart_farm'


def strip_code(src):
    """Remove comments and string literal bodies, keep interpolated code."""
    out = []
    i, n = 0, len(src)

    def read_string(i, quote, raw):
        triple = src.startswith(quote * 3, i)
        q = quote * 3 if triple else quote
        i += len(q)
        buf = []
        while i < n:
            if not raw and src[i] == '\\':
                i += 2
                continue
            if src.startswith(q, i):
                return i + len(q), ' '.join(buf)
            if not raw and src[i] == '$':
                if i + 1 < n and src[i + 1] == '{':
                    depth, j = 1, i + 2
                    start = j
                    while j < n and depth:
                        c = src[j]
                        if c in '\'"':
                            j, inner = read_string(j, c, False)
                            buf.append(inner)
                            continue
                        if c == '{':
                            depth += 1
                        elif c == '}':
                            depth -= 1
                        j += 1
                    buf.append(strip_code(src[start:j - 1]))
                    i = j
                    continue
                m = re.match(r'\$([A-Za-z_]\w*)', src[i:])
                if m:
                    buf.append(m.group(1))
                    i += len(m.group(0))
                    continue
            if not triple and src[i] == '\n':
                return i, ' '.join(buf)
            i += 1
        return i, ' '.join(buf)

    while i < n:
        c = src[i]
        if src.startswith('//', i):
            j = src.find('\n', i)
            i = n if j < 0 else j
            continue
        if src.startswith('/*', i):
            j = src.find('*/', i + 2)
            i = n if j < 0 else j + 2
            continue
        if c == 'r' and i + 1 < n and src[i + 1] in '\'"' and (i == 0 or not (src[i - 1].isalnum() or src[i - 1] == '_')):
            i, _ = read_string(i + 1, src[i + 1], True)
            out.append('""')
            continue
        if c in '\'"':
            i, inner = read_string(i, c, False)
            out.append('"" ' + (' /*I*/ ' + inner + ' ' if inner.strip() else ''))
            continue
        out.append(c)
        i += 1
    return ''.join(out)


files = {}
for d, _, fs in os.walk(ROOT):
    for f in fs:
        if f.endswith('.dart'):
            p = os.path.normpath(os.path.join(d, f))
            raw = open(p, encoding='utf-8').read()
            files[p] = (raw, strip_code(raw))

errors = []
warnings = []

# ---------- declarations ----------
decl_re = re.compile(r'^(?:(?:abstract|sealed|final|base|interface)\s+)*(class|enum|mixin|extension(?:\s+type)?)\s+(\w+)', re.M)
typedef_re = re.compile(r'^typedef\s+(\w+)', re.M)
topfn_re = re.compile(r'^(?!(?:import|export|part|library|class|enum|mixin|extension|typedef|abstract|final|const|var|late|return|if|for|while|switch)\b)'
                      r'(?:[A-Za-z_][\w<>?,\[\] ]*?\s+)?([a-z_]\w*)\s*(?:<[^>]*>)?\s*\([^;]*\)\s*(?:async\s*)?(?:\{|=>)', re.M)
topvar_re = re.compile(r'^(?:const|final|var|late\s+final|late)\s+(?:[A-Za-z_][\w<>?,\[\] ]*\s+)?(\w+)\s*=', re.M)
toptyped_var_re = re.compile(r'^(?:[A-Z][\w<>?,\[\]]*|int|double|bool|String|num)\s+(\w+)\s*=', re.M)

declared = defaultdict(set)   # file -> names
decl_owner = defaultdict(set)  # name -> files
classes = {}  # name -> (file, body)
for p, (raw, code) in files.items():
    for m in decl_re.finditer(code):
        name = m.group(2)
        if m.group(1).startswith('extension') and name == 'on':
            continue
        declared[p].add(name)
    for rx in (typedef_re, topfn_re, topvar_re, toptyped_var_re):
        for m in rx.finditer(code):
            name = m.group(1)
            if name in ('main',):
                declared[p].add(name)
                continue
            declared[p].add(name)
    for name in declared[p]:
        decl_owner[name].add(p)
    # class bodies
    for m in re.finditer(r'^(?:(?:abstract|sealed|final|base)\s+)*(class|enum|mixin|extension)\s+(\w+)[^{]*\{', code, re.M):
        start = m.end()
        depth, j = 1, start
        while j < len(code) and depth:
            if code[j] == '{':
                depth += 1
            elif code[j] == '}':
                depth -= 1
            j += 1
        classes.setdefault(m.group(2), (p, code[start:j - 1], m.group(1)))

# ---------- imports ----------
imp_re = re.compile(r"^(import|export)\s+'([^']+)'([^;]*);", re.M)
imports = defaultdict(list)  # file -> [(target, prefix, show, hide, kind)]
for p, (raw, code) in files.items():
    for m in imp_re.finditer(raw):
        kind, uri, rest = m.groups()
        if uri.startswith('dart:') or (uri.startswith('package:') and not uri.startswith(f'package:{PKG}/')):
            continue
        if uri.startswith(f'package:{PKG}/'):
            target = os.path.normpath(os.path.join(ROOT, uri.split('/', 1)[1]))
        else:
            target = os.path.normpath(os.path.join(os.path.dirname(p), uri))
        if target not in files:
            errors.append(f'{p}: import target not found: {uri}')
            continue
        prefix = re.search(r'\bas\s+(\w+)', rest)
        show = re.search(r'\bshow\s+([\w,\s]+)', rest)
        hide = re.search(r'\bhide\s+([\w,\s]+)', rest)
        imports[p].append((target, prefix.group(1) if prefix else None,
                           set(x.strip() for x in show.group(1).split(',')) if show else None,
                           set(x.strip() for x in hide.group(1).split(',')) if hide else None, kind))


def exported(p, seen=None):
    seen = seen or set()
    if p in seen:
        return set()
    seen.add(p)
    names = set(declared[p])
    for t, pre, show, hide, kind in imports[p]:
        if kind == 'export':
            sub = exported(t, seen)
            if show:
                sub &= show
            if hide:
                sub -= hide
            names |= sub
    return names


visible = {}
for p in files:
    v = set(declared[p])
    for t, pre, show, hide, kind in imports[p]:
        if kind != 'import' or pre:
            continue
        sub = exported(t)
        if show:
            sub &= show
        if hide:
            sub -= hide
        v |= sub
    visible[p] = v

# ---------- usage of project symbols ----------
ident_re = re.compile(r'(?<![\w.$])([A-Za-z_]\w*)\b')
project_types = {n for n, fs in decl_owner.items() if n[:1].isupper()}
project_funcs = {n for n, fs in decl_owner.items() if n[:1].islower() and len(n) > 2}
for p, (raw, code) in files.items():
    body = re.sub(imp_re, '', code)
    used = set(ident_re.findall(body))
    # identifiers declared locally as params/locals are hard to see; only check
    # UpperCamel names strictly and lowerCamel names only when called `name(`.
    called = set(re.findall(r'(?<![\w.$])([a-z]\w*)\s*\(', body))
    for name in sorted(used & project_types):
        if name not in visible[p]:
            errors.append(f'{p}: uses {name} (declared in {", ".join(sorted(decl_owner[name]))}) without importing it')
    for name in sorted(called & project_funcs):
        if name not in visible[p]:
            # could be a method of the enclosing class or a local closure
            local_def = re.search(r'\b' + re.escape(name) + r'\s*(?:<[^>]*>)?\s*\([^;{]*\)\s*(?:async\s*)?(?:\{|=>)', body)
            local_var = re.search(r'(?:final|var|late)\s+(?:[\w<>?]+\s+)?' + re.escape(name) + r'\b', body)
            if not local_def and not local_var:
                warnings.append(f'{p}: calls {name}() declared in {", ".join(sorted(decl_owner[name]))} but not imported')

# ---------- member references ----------
def members_of(cname):
    if cname not in classes:
        return None
    _, body, kind = classes[cname]
    # flatten to depth-0 statements of the class body
    depth = 0
    top = []
    for ch in body:
        if ch == '{':
            depth += 1
            top.append(' { ')
            continue
        if ch == '}':
            depth -= 1
            top.append(' } ')
            continue
        top.append(ch if depth == 0 else ' ')
    flat = ''.join(top)
    names = set(re.findall(r'(\w+)\s*(?:<[\w?, <>]*>)?\s*\(', flat))
    names |= set(re.findall(r'\b(?:get|set)\s+(\w+)', flat))
    names |= set(re.findall(r'(\w+)\s*(?:=|;|,)', flat))
    names |= set(re.findall(r'\b' + cname + r'\.(\w+)\s*\(', flat))
    if kind == 'enum':
        first = flat.split(';')[0]
        names |= set(re.findall(r'\b(\w+)\b', first))
        names |= {'values', 'name', 'index', 'byName'}
    return names


inherit_re = re.compile(r'^(?:(?:abstract|sealed|final|base)\s+)*class\s+(\w+)[^{]*?\b(?:extends|with|implements)\b', re.M)
has_super = {m.group(1) for p, (_, code) in files.items() for m in inherit_re.finditer(code)}

static_ref = re.compile(r'(?<![\w.])([A-Z]\w*)\.(\w+)')
for p, (raw, code) in files.items():
    for m in static_ref.finditer(code):
        cname, mem = m.groups()
        if cname not in classes or cname in has_super:
            continue
        mems = members_of(cname)
        if mems is not None and mem not in mems:
            line = code[:m.start()].count('\n') + 1
            errors.append(f'{p}:{line}: {cname}.{mem} — member not declared in class {cname}')
    # singleton instance access  X.i.member / X.instance.member
    for m in re.finditer(r'(?<![\w.])([A-Z]\w*)\.(i|instance|I)\.(\w+)', code):
        cname, _, mem = m.groups()
        if cname not in classes or cname in has_super:
            continue
        mems = members_of(cname)
        if mems is not None and mem not in mems:
            line = code[:m.start()].count('\n') + 1
            errors.append(f'{p}:{line}: {cname}.{m.group(2)}.{mem} — member not declared')

# ---------- bracket balance ----------
for p, (raw, code) in files.items():
    stack = []
    pairs = {')': '(', ']': '[', '}': '{'}
    for idx, ch in enumerate(code):
        if ch in '([{':
            stack.append((ch, idx))
        elif ch in ')]}':
            if not stack or stack[-1][0] != pairs[ch]:
                line = code[:idx].count('\n') + 1
                errors.append(f'{p}:{line}: unbalanced "{ch}"')
                break
            stack.pop()
    else:
        if stack:
            line = code[:stack[-1][1]].count('\n') + 1
            errors.append(f'{p}:{line}: unclosed "{stack[-1][0]}"')

# ---------- duplicate top-level declarations within a library ----------
for p in files:
    seen = defaultdict(list)
    for t, pre, show, hide, kind in imports[p]:
        if kind == 'import' and not pre:
            for n in exported(t):
                if show and n not in show:
                    continue
                if hide and n in hide:
                    continue
                seen[n].append(t)
    for n, srcs in seen.items():
        srcs = set(srcs)
        if len(srcs) > 1 and n[:1].isupper() and n in classes:
            owners = {o for s in srcs for o in decl_owner[n] if o in srcs or n in declared[s]}
            if len(owners) > 1:
                errors.append(f'{p}: ambiguous import of {n} from {sorted(owners)}')

for e in errors:
    print('ERROR  ', e)
for w in warnings:
    print('WARN   ', w)
print(f'\n{len(files)} files, {len(errors)} errors, {len(warnings)} warnings')
sys.exit(1 if errors else 0)
