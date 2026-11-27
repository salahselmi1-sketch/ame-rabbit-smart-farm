"""
Reference (oracle) verification for AME Rabbit Smart Farm engines.

This script mirrors, line by line, the algorithms implemented in Dart:
  - lib/engines/simplex.dart        (two-phase simplex, Bland's rule)
  - kinship by the classic recursive method (textbook values)
NOTE: the pytest suite test_dart_mirrors.py is the authoritative check; it
imports `simplex` from here and mirrors the current pedigree.dart,
feed_formulator.dart and inference.dart.
and checks them against independent oracles:
  - scipy.optimize.linprog (HiGHS) for random LPs
  - textbook inbreeding values (full sibs 0.25, half sibs 0.125, ...)

It also prints the expected values that are hard-coded in test/*.dart so the
Dart tests use numbers produced by an independent solver, not invented ones.

Run:  python3 -I tools/verification/verify_engines.py
"""
import random
import numpy as np
from scipy.optimize import linprog

EPS = 1e-9


# ----------------------------------------------------------------- simplex
def simplex(c, A, senses, b, max_iter=5000):
    m, n = len(A), len(c)
    A = [list(map(float, r)) for r in A]
    b = list(map(float, b))
    senses = list(senses)
    for i in range(m):
        if b[i] < 0:
            A[i] = [-v for v in A[i]]
            b[i] = -b[i]
            senses[i] = {'<=': '>=', '>=': '<=', '=': '='}[senses[i]]
    n_slack = sum(1 for s in senses if s in ('<=', '>='))
    n_art = sum(1 for s in senses if s in ('>=', '='))
    N = n + n_slack + n_art
    T = [[0.0] * (N + 1) for _ in range(m)]
    basis = [0] * m
    art_cols = set()
    si, ai = n, n + n_slack
    for i in range(m):
        for j in range(n):
            T[i][j] = A[i][j]
        T[i][N] = b[i]
        if senses[i] == '<=':
            T[i][si] = 1.0; basis[i] = si; si += 1
        elif senses[i] == '>=':
            T[i][si] = -1.0; si += 1
            T[i][ai] = 1.0; basis[i] = ai; art_cols.add(ai); ai += 1
        else:
            T[i][ai] = 1.0; basis[i] = ai; art_cols.add(ai); ai += 1

    def pivot(r, col):
        pv = T[r][col]
        T[r] = [v / pv for v in T[r]]
        for i in range(len(T)):
            if i != r and abs(T[i][col]) > EPS:
                f = T[i][col]
                T[i] = [a - f * bb for a, bb in zip(T[i], T[r])]
        basis[r] = col

    def run(cost, forbidden):
        for _ in range(max_iter):
            enter = -1
            for j in range(N):
                if j in forbidden or j in basis:
                    continue
                z = sum(cost[basis[i]] * T[i][j] for i in range(len(T)))
                if cost[j] - z < -1e-9:
                    enter = j
                    break
            if enter < 0:
                return 'optimal'
            leave, best = -1, None
            for i in range(len(T)):
                if T[i][enter] > 1e-9:
                    ratio = T[i][N] / T[i][enter]
                    if best is None or ratio < best - 1e-12 or (abs(ratio - best) <= 1e-12 and basis[i] < basis[leave]):
                        best, leave = ratio, i
            if leave < 0:
                return 'unbounded'
            pivot(leave, enter)
        return 'iteration_limit'

    if art_cols:
        cost1 = [1.0 if j in art_cols else 0.0 for j in range(N)]
        run(cost1, set())
        infeas = sum(T[i][N] for i in range(len(T)) if basis[i] in art_cols)
        if infeas > 1e-7:
            return 'infeasible', None, None
        i = 0
        while i < len(T):
            if basis[i] in art_cols:
                col = next((j for j in range(N) if j not in art_cols and abs(T[i][j]) > 1e-9), -1)
                if col >= 0:
                    pivot(i, col); i += 1
                else:
                    T.pop(i); basis.pop(i)
            else:
                i += 1
    cost2 = [c[j] if j < n else 0.0 for j in range(N)]
    st = run(cost2, art_cols)
    if st != 'optimal':
        return st, None, None
    x = [0.0] * n
    for i, bv in enumerate(basis):
        if bv < n:
            x[bv] = T[i][N]
    return 'optimal', x, sum(ci * xi for ci, xi in zip(c, x))


def test_simplex_random(trials=400):
    random.seed(7)
    agree = 0
    for t in range(trials):
        n = random.randint(2, 7)
        m = random.randint(1, 7)
        A, senses, b = [], [], []
        x0 = [random.uniform(0, 3) for _ in range(n)]  # guarantees feasibility
        for _ in range(m):
            row = [random.uniform(-2, 4) for _ in range(n)]
            val = sum(r * x for r, x in zip(row, x0))
            s = random.choice(['<=', '>=', '='])
            rhs = val + (random.uniform(0, 2) if s == '<=' else -random.uniform(0, 2) if s == '>=' else 0)
            A.append(row); senses.append(s); b.append(rhs)
        # bound every var to keep bounded
        for j in range(n):
            row = [0.0] * n; row[j] = 1.0
            A.append(row); senses.append('<='); b.append(10.0)
        c = [random.uniform(-3, 5) for _ in range(n)]
        st, x, obj = simplex(c, A, senses, b)
        Aub, bub, Aeq, beq = [], [], [], []
        for r, s, v in zip(A, senses, b):
            if s == '<=': Aub.append(r); bub.append(v)
            elif s == '>=': Aub.append([-q for q in r]); bub.append(-v)
            else: Aeq.append(r); beq.append(v)
        res = linprog(c, A_ub=Aub or None, b_ub=bub or None, A_eq=Aeq or None, b_eq=beq or None,
                      bounds=[(0, None)] * n, method='highs')
        if res.status == 0 and st == 'optimal' and abs(res.fun - obj) < 1e-6:
            agree += 1
        elif res.status == 2 and st == 'infeasible':
            agree += 1
        else:
            print('MISMATCH', t, st, obj, res.status, res.fun)
    print(f'simplex vs HiGHS: {agree}/{trials} agree')
    return agree == trials


# ----------------------------------------------------- feed test vector
def feed_vector():
    # ingredients: barley, alfalfa hay, soybean meal 44, wheat bran
    # columns: price/kg, CP%, DE kcal/kg, CF%
    ings = [
        ('barley', 1.00, 11.0, 3000, 5.0),
        ('alfalfa', 0.80, 17.0, 1900, 26.0),
        ('soy44', 2.20, 44.0, 3000, 6.0),
        ('bran', 0.70, 15.5, 2400, 10.0),
    ]
    c = [i[1] for i in ings]
    A = [[1, 1, 1, 1]]; S = ['=']; B = [1]
    A.append([i[2] for i in ings]); S.append('>='); B.append(16.0)   # CP >= 16
    A.append([i[3] for i in ings]); S.append('>='); B.append(2500)   # DE >= 2500
    A.append([i[4] for i in ings]); S.append('>='); B.append(14.0)   # CF >= 14
    A.append([i[4] for i in ings]); S.append('<='); B.append(17.0)   # CF <= 17
    A.append([0, 1, 0, 0]); S.append('<='); B.append(0.50)           # alfalfa <= 50%
    st, x, obj = simplex(c, A, S, B)
    res = linprog(c, A_ub=[[-v for v in A[1]], [-v for v in A[2]], [-v for v in A[3]], A[4], A[5]],
                  b_ub=[-16, -2500, -14, 17, 0.5], A_eq=[A[0]], b_eq=[1], method='highs')
    print('feed vector:', st, [round(v, 6) for v in x], round(obj, 6), '| HiGHS', round(res.fun, 6))
    # infeasible case: CP >= 40 with alfalfa+barley only
    st2, _, _ = simplex([1.0, 0.8], [[1, 1], [11, 17]], ['=', '>='], [1, 40])
    print('infeasible vector:', st2)
    return x, obj


# ------------------------------------------------------------- kinship
def kinship_tests():
    # id: (sire, dam)
    ped = {
        'A': (None, None), 'B': (None, None), 'C': (None, None), 'D': (None, None),
        'S1': ('A', 'B'), 'S2': ('A', 'B'),      # full sibs
        'H1': ('A', 'C'),                          # half sib of S1 via A
        'FS': ('S1', 'S2'),                        # full-sib mating -> 0.25
        'HS': ('S1', 'H1'),                        # half-sib mating -> 0.125
        'PO': ('A', 'S1'),                         # parent-offspring -> 0.25
        'C1': ('S1', 'C'), 'C2': ('S2', 'D'),      # first cousins
        'FC': ('C1', 'C2'),                        # first-cousin mating -> 0.0625
        'FS2': ('FS', 'S2'),                       # back-cross to inbred line
    }
    depth = {}

    def d(x):
        if x is None: return -1
        if x not in depth:
            s, m = ped[x]
            depth[x] = max(d(s), d(m)) + 1
        return depth[x]

    memo = {}

    def f(a, b):
        if a is None or b is None: return 0.0
        key = tuple(sorted((a, b)))
        if key in memo: return memo[key]
        if a == b:
            s, m = ped[a]
            v = 0.5 * (1 + f(s, m))
        else:
            if d(a) < d(b): a, b = b, a
            s, m = ped[a]
            v = 0.5 * (f(s, b) + f(m, b))
        memo[key] = v
        return v

    F = lambda x: f(*ped[x])
    out = {k: F(k) for k in ['FS', 'HS', 'PO', 'FC', 'FS2', 'S1']}
    print('inbreeding:', out)
    assert abs(out['FS'] - 0.25) < 1e-12
    assert abs(out['HS'] - 0.125) < 1e-12
    assert abs(out['PO'] - 0.25) < 1e-12
    assert abs(out['FC'] - 0.0625) < 1e-12
    assert out['S1'] == 0.0
    return out


if __name__ == '__main__':
    ok = test_simplex_random()
    feed_vector()
    kinship_tests()
    print('ALL OK' if ok else 'FAILURES')


# ------------------------------------------------- periodicity (breathing)
def periodicity_test():
    import math
    fs_cam = 12.0
    true_hz = 1.0  # 60 /min
    ts = [i / fs_cam for i in range(int(30 * fs_cam))]
    v = [100 + 3 * math.sin(2 * math.pi * true_hz * t) + random.gauss(0, 0.5) for t in ts]
    fs = 10; n = int(ts[-1] * fs)
    y = np.interp([i / fs for i in range(n)], ts, v); y -= y.mean()
    freqs = np.arange(0.4, 5.0, 0.02)
    p = [abs(np.sum(y * np.exp(-2j * np.pi * f * np.arange(n) / fs))) ** 2 for f in freqs]
    best = freqs[int(np.argmax(p))]
    print('periodicity: true 1.00 Hz -> est', round(best, 2), 'prominence', round(max(p) / np.mean(p), 1))
    assert abs(best - true_hz) < 0.05


if __name__ == '__main__':
    periodicity_test()
