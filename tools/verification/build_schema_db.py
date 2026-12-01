#!/usr/bin/env python3
"""Builds database/ame_rabbit_smart_farm_schema.db and schema.sql from
lib/core/db.dart (schema + all migrations) so other checks use the real schema."""
import os, re, sqlite3
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]

def statements(block):
    return [(a or b).strip() for a, b in re.findall(r"'''(.*?)'''|'(CREATE [^']*)'", block, re.S)]

def main():
    s = (ROOT / 'lib/core/db.dart').read_text()
    a = s.index('static const List<String> schema = [')
    sql = statements(s[a:s.index('];', a)])
    m = s.index('static const Map<int, List<String>> migrations = {')
    sql += statements(s[m:s.index('};', m)])
    out = ROOT / 'database/ame_rabbit_smart_farm_schema.db'
    if out.exists():
        out.unlink()
    con = sqlite3.connect(out)
    for q in sql:
        con.execute(q)
    con.commit()
    tables = {r[0] for r in con.execute("select name from sqlite_master where type='table' and name not like 'sqlite_%'")}
    t0 = s.index('static const List<String> tables = [')
    listed = set(re.findall(r"'(\w+)'", s[t0:s.index('];', t0)]))
    (ROOT / 'database/schema.sql').write_text(';\n\n'.join(sql) + ';\n')
    print(f'{len(sql)} statements, {len(tables)} tables; backup list matches: {tables == listed} {tables ^ listed or ""}')
    return tables == listed

if __name__ == '__main__':
    raise SystemExit(0 if main() else 1)
