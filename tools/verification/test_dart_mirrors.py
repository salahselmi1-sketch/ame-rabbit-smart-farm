"""Cross-checks of the Dart engines, runnable without a Dart SDK.

Each `mirror_*` function is a line-by-line Python transliteration of the Dart
code that ships in the app; it is compared against an INDEPENDENT reference:

  * lib/engines/simplex.dart          vs SciPy HiGHS (random LPs + feed fixture)
  * lib/engines/feed_formulator.dart  constraint construction vs HiGHS
  * lib/engines/pedigree.dart         recursive kinship vs tabular A-matrix
                                      (Henderson 1976) on random pedigrees
  * lib/engines/inference.dart        weighted-evidence scoring (hand values)

Run:  python3 -m pytest -q tools/verification
"""
import json
import random
import sys
from pathlib import Path

import numpy as np
import pytest
from scipy.optimize import linprog

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
from verify_engines import simplex  # noqa: E402  (transliteration of simplex.dart)

FIX = json.loads((ROOT / 'test/fixtures/feed_case.json').read_text())


# ------------------------------------------------------------ simplex.dart
@pytest.mark.parametrize('seed', range(60))
def test_simplex_matches_highs(seed):
    rng = random.Random(seed)
    n, m = rng.randint(2, 7), rng.randint(1, 7)
    c = [rng.uniform(-3, 5) for _ in range(n)]
    A, senses, b = [], [], []
    for _ in range(m):
        A.append([rng.uniform(-2, 4) for _ in range(n)])
        senses.append(rng.choice(['<=', '>=', '=']))
        b.append(rng.uniform(-3, 10))
    # keep problems bounded
    A.append([1.0] * n); senses.append('<='); b.append(50.0)
    st, x, obj = simplex(c, A, senses, b)
    a_ub, b_ub, a_eq, b_eq = [], [], [], []
    for row, s, rhs in zip(A, senses, b):
        if s == '<=':
            a_ub.append(row); b_ub.append(rhs)
        elif s == '>=':
            a_ub.append([-v for v in row]); b_ub.append(-rhs)
        else:
            a_eq.append(row); b_eq.append(rhs)
    r = linprog(c, A_ub=a_ub or None, b_ub=b_ub or None, A_eq=a_eq or None, b_eq=b_eq or None,
                bounds=[(0, None)] * n, method='highs')
    if r.status == 2:
        assert st == 'infeasible'
    else:
        assert r.status == 0
        assert st == 'optimal'
        assert obj == pytest.approx(r.fun, abs=1e-6)


# ------------------------------------------------- feed_formulator.dart
def mirror_formulate(ings, bounds):
    """Builds exactly the rows FeedFormulator.formulate() builds (hard LP)."""
    n = len(ings)
    A, s, b = [[1.0] * n], ['='], [1.0]
    for j, ing in enumerate(ings):
        if ing['min'] > 0:
            r = [0.0] * n; r[j] = 1.0
            A.append(r); s.append('>='); b.append(ing['min'] / 100)
        r = [0.0] * n; r[j] = 1.0
        A.append(r); s.append('<='); b.append(ing['max'] / 100)
    for bd in bounds:
        row = [i['n'][bd['key']] for i in ings]
        if 'min' in bd:
            A.append(row); s.append('>='); b.append(bd['min'])
        if 'max' in bd:
            A.append(row); s.append('<='); b.append(bd['max'])
    return simplex([i['price'] for i in ings], A, s, b)


def highs_feed(ings, bounds):
    c = [i['price'] for i in ings]
    a, bb = [], []
    for bd in bounds:
        row = [i['n'][bd['key']] for i in ings]
        if 'min' in bd:
            a.append([-v for v in row]); bb.append(-bd['min'])
        if 'max' in bd:
            a.append(row); bb.append(bd['max'])
    return linprog(c, A_ub=a, b_ub=bb, A_eq=[[1.0] * len(ings)], b_eq=[1.0],
                   bounds=[(i['min'] / 100, i['max'] / 100) for i in ings], method='highs')


def test_feed_fixture_cost_matches_highs():
    st, x, obj = mirror_formulate(FIX['ingredients'], FIX['bounds'])
    ref = highs_feed(FIX['ingredients'], FIX['bounds'])
    assert st == 'optimal' and ref.status == 0
    assert obj == pytest.approx(ref.fun, abs=1e-7)
    # the Dart unit test asserts this same number
    assert obj == pytest.approx(1.4191667324, abs=1e-6)
    for bd in FIX['bounds']:
        v = sum(i['n'][bd['key']] * xi for i, xi in zip(FIX['ingredients'], x))
        if 'min' in bd:
            assert v >= bd['min'] - 1e-6
        if 'max' in bd:
            assert v <= bd['max'] + 1e-6


def test_feed_fixture_subset_is_infeasible():
    sub = [i for i in FIX['ingredients'] if i['id'] in FIX['infeasible_ingredients']]
    st, _, _ = mirror_formulate(sub, FIX['bounds'])
    assert st == 'infeasible'
    assert highs_feed(sub, FIX['bounds']).status == 2


# ------------------------------------------------------- pedigree.dart
class MirrorPedigree:
    """Transliteration of PedigreeEngine (topological order + recursion)."""

    def __init__(self, nodes):
        self.nodes = {i: (s, d) for i, s, d in nodes}
        self.order, self.f, self.kin = {}, {}, {}
        state, counter = {}, [0]

        def visit(i):
            if state.get(i) == 2:
                return
            if state.get(i) == 1:
                raise ValueError('cycle')
            state[i] = 1
            s, d = self.nodes[i]
            if s is not None and s in self.nodes:
                visit(s)
            if d is not None and d in self.nodes:
                visit(d)
            state[i] = 2
            self.order[i] = counter[0]; counter[0] += 1

        for i in self.nodes:
            visit(i)

    def sire(self, i):
        s = self.nodes.get(i, (None, None))[0] if i is not None else None
        return s if s in self.nodes else None

    def dam(self, i):
        d = self.nodes.get(i, (None, None))[1] if i is not None else None
        return d if d in self.nodes else None

    def inbreeding(self, i):
        if i in self.f:
            return self.f[i]
        v = self.kinship(self.sire(i), self.dam(i))
        self.f[i] = v
        return v

    def kinship(self, a, b):
        if a is None or b is None or a not in self.nodes or b not in self.nodes:
            return 0.0
        if a == b:
            return 0.5 * (1 + self.inbreeding(a))
        x, y = a, b
        if self.order[x] < self.order[y]:
            x, y = b, a
        key = (x, y)
        if key in self.kin:
            return self.kin[key]
        v = 0.5 * (self.kinship(self.sire(x), y) + self.kinship(self.dam(x), y))
        self.kin[key] = v
        return v


def tabular_inbreeding(nodes):
    """Henderson's tabular method for the numerator relationship matrix."""
    ids = [i for i, _, _ in nodes]
    par = {i: (s, d) for i, s, d in nodes}
    # order so parents precede offspring
    order, seen = [], set()

    def add(i):
        if i in seen or i is None:
            return
        s, d = par[i]
        add(s); add(d)
        seen.add(i); order.append(i)

    for i in ids:
        add(i)
    idx = {a: k for k, a in enumerate(order)}
    n = len(order)
    A = np.zeros((n, n))
    for k, a in enumerate(order):
        s, d = par[a]
        si, di = idx.get(s), idx.get(d)
        for j in range(k):
            v = 0.0
            if si is not None:
                v += 0.5 * A[j, si]
            if di is not None:
                v += 0.5 * A[j, di]
            A[k, j] = A[j, k] = v
        A[k, k] = 1 + (0.5 * A[si, di] if si is not None and di is not None else 0)
    return {a: A[idx[a], idx[a]] - 1 for a in order}


def test_known_inbreeding_values():
    # 1,2 founders; 3,4 full sibs; 5 = 3x4 (full-sib mating) -> F = 0.25
    # 6 = 3 x 1 (parent-offspring) -> 0.25 ; 7,8 half sibs (sire 1) ; 9 = 7x8 -> 0.125
    nodes = [(1, None, None), (2, None, None), (3, 1, 2), (4, 1, 2), (5, 3, 4), (6, 3, 2),
             (10, None, None), (11, None, None), (7, 1, 10), (8, 1, 11), (9, 7, 8),
             (12, 3, 10), (13, 4, 11), (14, 12, 13)]  # 14: first cousins -> 0.0625
    p = MirrorPedigree(nodes)
    assert p.inbreeding(5) == pytest.approx(0.25)
    assert p.inbreeding(6) == pytest.approx(0.25)
    assert p.inbreeding(9) == pytest.approx(0.125)
    assert p.inbreeding(14) == pytest.approx(0.0625)


@pytest.mark.parametrize('seed', range(40))
def test_kinship_matches_tabular(seed):
    rng = random.Random(seed)
    nodes = []
    for i in range(1, 8):
        nodes.append((i, None, None))
    for i in range(8, 45):
        cands = [n[0] for n in nodes]
        s = rng.choice(cands + [None])
        d = rng.choice(cands + [None])
        if s == d:
            d = None
        nodes.append((i, s, d))
    rng.shuffle(nodes)  # Dart map order must not matter
    p = MirrorPedigree(nodes)
    ref = tabular_inbreeding(nodes)
    for i, _, _ in nodes:
        assert p.inbreeding(i) == pytest.approx(ref[i], abs=1e-12)


# ------------------------------------------------------ inference.dart
def mirror_assess(conds, min_score, facts):
    def test(c):
        f = facts.get(c['fact'])
        if f is None:
            return None
        op, v = c['op'], c.get('value')
        if op == 'true':
            return f if isinstance(f, bool) else None
        if op == 'false':
            return (not f) if isinstance(f, bool) else None
        if op == 'between':
            return v[0] <= f <= v[1]
        return {'>': f > v, '>=': f >= v, '<': f < v, '<=': f <= v}[op]
    tw = sum(c['weight'] for c in conds)
    mw = sum(c['weight'] for c in conds if test(c) is True)
    ew = sum(c['weight'] for c in conds if test(c) is not None)
    return mw / tw, ew / tw, mw / tw >= min_score


HEAT = [
    {'fact': 'temp_c', 'op': '>=', 'value': 28, 'weight': 3},
    {'fact': 'feed_intake_change_pct', 'op': '<=', 'value': -15, 'weight': 1.5},
    {'fact': 'rapid_breathing', 'op': 'true', 'weight': 2},
    {'fact': 'lethargy', 'op': 'true', 'weight': 1.5},
    {'fact': 'ears_hot_red', 'op': 'true', 'weight': 1},
    {'fact': 'humidity_pct', 'op': '>=', 'value': 70, 'weight': 0.5},
]


def test_heat_stress_scoring_values_used_by_dart_test():
    s, cov, ok = mirror_assess(HEAT, 0.5, {'temp_c': 31.0, 'rapid_breathing': True, 'lethargy': True,
                                            'feed_intake_change_pct': -20.0})
    assert ok and s == pytest.approx(8 / 9.5) and cov == pytest.approx(8 / 9.5)
    s2, cov2, ok2 = mirror_assess(HEAT, 0.5, {'temp_c': 24.0})
    assert not ok2 and s2 == 0 and cov2 == pytest.approx(3 / 9.5)
