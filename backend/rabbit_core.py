"""Independent Python reference implementations used to cross-check the Dart
engines and as an optional server-side optimiser (see app.py).

* least_cost_feed: SciPy HiGHS linear programming.
* inbreeding: additive relationship matrix (tabular method, Henderson 1976),
  an algorithm independent from the recursive method used in Dart.
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import date, timedelta

import numpy as np
from scipy.optimize import linprog


@dataclass
class FeedResult:
    status: str
    fractions: dict
    cost_per_kg: float | None
    profile: dict


def least_cost_feed(ingredients: list[dict], bounds: list[dict], batch_kg: float = 100.0) -> FeedResult:
    n = len(ingredients)
    c = np.array([i["price"] for i in ingredients], dtype=float)
    a_ub, b_ub = [], []
    for b in bounds:
        row = np.array([i["n"].get(b["key"], 0.0) or 0.0 for i in ingredients], dtype=float)
        if b.get("min") is not None:
            a_ub.append(-row)
            b_ub.append(-b["min"])
        if b.get("max") is not None:
            a_ub.append(row)
            b_ub.append(b["max"])
    var_bounds = []
    for i in ingredients:
        hi = i.get("max", 100) / 100.0
        if i.get("stock") is not None and batch_kg > 0:
            hi = min(hi, i["stock"] / batch_kg)
        var_bounds.append((i.get("min", 0) / 100.0, hi))
    res = linprog(c, A_ub=np.array(a_ub) if a_ub else None, b_ub=np.array(b_ub) if b_ub else None,
                  A_eq=np.ones((1, n)), b_eq=np.array([1.0]), bounds=var_bounds, method="highs")
    if res.status != 0:
        return FeedResult("infeasible" if res.status == 2 else f"status_{res.status}", {}, None, {})
    x = res.x
    keys = {b["key"] for b in bounds}
    profile = {k: float(sum(i["n"].get(k, 0.0) * x[j] for j, i in enumerate(ingredients))) for k in keys}
    return FeedResult("optimal", {ingredients[j]["id"]: float(x[j]) for j in range(n) if x[j] > 1e-7},
                      float(res.fun), profile)


def inbreeding(animals: dict[str, tuple[str | None, str | None]]) -> dict[str, float]:
    """animals: id -> (sire, dam). Returns F for every animal (tabular method)."""
    order: list[str] = []
    seen: set[str] = set()

    def visit(a: str | None):
        if a is None or a in seen:
            return
        s, d = animals.get(a, (None, None))
        visit(s)
        visit(d)
        seen.add(a)
        order.append(a)

    for a in animals:
        visit(a)
    idx = {a: i for i, a in enumerate(order)}
    n = len(order)
    A = np.zeros((n, n))
    for i, a in enumerate(order):
        s, d = animals.get(a, (None, None))
        si = idx.get(s) if s else None
        di = idx.get(d) if d else None
        for j in range(i):
            v = 0.0
            if si is not None:
                v += 0.5 * A[j, si]
            if di is not None:
                v += 0.5 * A[j, di]
            A[i, j] = A[j, i] = v
        A[i, i] = 1.0 + (0.5 * A[si, di] if si is not None and di is not None else 0.0)
    return {a: float(A[idx[a], idx[a]] - 1.0) for a in order}


def mating_schedule(mating: date, gestation=31, palpation=12, nest_box=27, overdue=34) -> dict:
    return {
        "palpation": mating + timedelta(days=palpation),
        "nest_box": mating + timedelta(days=nest_box),
        "kindling": mating + timedelta(days=gestation),
        "overdue": mating + timedelta(days=overdue),
    }


def thi_rabbit(temp_c: float, rh_percent: float) -> float:
    rh = rh_percent / 100.0
    return temp_c - ((0.31 - 0.31 * rh) * (temp_c - 14.4))
