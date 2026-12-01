#!/usr/bin/env python3
"""Validates SQL fragments and column names used in the Dart code against the
real schema (database/ame_rabbit_smart_farm_schema.db):
  * Repo.i.query/count/sum(table, where: '...')  -> EXPLAIN SELECT ... WHERE ...
  * Repo.i.raw('SELECT ...')                      -> EXPLAIN
  * Repo.i.insert/update(table, {...keys})        -> keys must be columns
Dynamic fragments (string interpolation) are skipped and reported.
"""
import re, sqlite3, sys
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
import subprocess
subprocess.run([sys.executable, str(Path(__file__).with_name('build_schema_db.py'))], check=True, stdout=subprocess.DEVNULL)
con = sqlite3.connect(ROOT / 'database/ame_rabbit_smart_farm_schema.db')
cols = {t: {r[1] for r in con.execute(f'PRAGMA table_info({t})')} for (t,) in con.execute("select name from sqlite_master where type='table'")}
errors, skipped, checked = [], 0, 0

def lit(s):
    # join adjacent Dart string literals ('a' 'b') and strip quotes
    parts = re.findall(r"'((?:[^'\\]|\\.)*)'|\"((?:[^\"\\]|\\.)*)\"", s)
    return ''.join(a or b for a, b in parts)

def explain(sql, where):
    global checked, skipped
    dynamic = '$' in sql or sql.rstrip().endswith('WHERE')
    if '$' in sql:
        sql = re.sub(r'\$\{[^}]*\}|\$\w+', 'NULL', sql)
    try:
        con.execute('EXPLAIN ' + sql.replace('?', 'NULL'))
        checked += 1
    except sqlite3.Error as e:
        if dynamic:
            skipped += 1  # built at run time; covered by database_test.dart
        else:
            errors.append(f'{where}: {e} :: {sql[:160]}')

for p in sorted((ROOT / 'lib').rglob('*.dart')):
    src = p.read_text()
    rel = p.relative_to(ROOT)
    for m in re.finditer(r"\.(query|count|sum)\(\s*'(\w+)'((?:[^;]|\n)*?)\)\s*[;,)]", src):
        kind, table, rest = m.groups()
        line = src[:m.start()].count('\n') + 1
        if table not in cols:
            errors.append(f'{rel}:{line}: unknown table {table}'); continue
        w = re.search(r"where:\s*((?:'[^']*'|\"[^\"]*\"|\s|\$\w+)+)", rest)
        o = re.search(r"orderBy:\s*('[^']*')", rest)
        col = re.match(r"\s*,\s*'(\w+)'", rest) if kind == 'sum' else None
        sql = f"SELECT {col.group(1) if col else '*'} FROM {table}"
        if w: sql += ' WHERE ' + lit(w.group(1))
        if o: sql += ' ORDER BY ' + lit(o.group(1))
        explain(sql, f'{rel}:{line}')
    for m in re.finditer(r"\.raw(?:Query)?\(\s*((?:'[^']*'|\"[^\"]*\"|\s)+)", src):
        line = src[:m.start()].count('\n') + 1
        explain(lit(m.group(1)), f'{rel}:{line}')
    for m in re.finditer(r"\.(insert|update)\(\s*'(\w+)',\s*(?:[\w!\[\]']+,\s*)?\{", src):
        table = m.group(2)
        if table not in cols:
            errors.append(f'{rel}: unknown table {table}'); continue
        i, depth = m.end(), 1
        while depth and i < len(src):
            depth += {'{': 1, '}': -1}.get(src[i], 0); i += 1
        body = src[m.end():i - 1]
        flat = body
        while True:
            nxt = re.sub(r'\{[^{}]*\}', '', flat)
            if nxt == flat:
                break
            flat = nxt
        for k in re.findall(r"^\s*'(\w+)'\s*:", flat, re.M) + re.findall(r"[{,]\s*'(\w+)'\s*:", '{' + flat):
            if k not in cols[table]:
                line = src[:m.start()].count('\n') + 1
                errors.append(f'{rel}:{line}: column {table}.{k} does not exist')
for e in sorted(set(errors)):
    print('ERROR', e)
print(f'{checked} SQL statements validated, {skipped} dynamic statements skipped, {len(set(errors))} errors')
sys.exit(1 if errors else 0)
