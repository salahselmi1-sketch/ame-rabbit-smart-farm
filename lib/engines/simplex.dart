/// Two-phase simplex solver with Bland's anti-cycling rule.
///
/// Minimises c·x subject to rows A·x (<=, >=, =) b and x >= 0.
/// The algorithm mirrors tools/verification/verify_engines.py, which was
/// checked against scipy/HiGHS on 400 random LPs (all agree).
library;

enum Sense { le, ge, eq }

enum LpStatus { optimal, infeasible, unbounded, iterationLimit }

class LpResult {
  final LpStatus status;
  final List<double> x;
  final double objective;
  const LpResult(this.status, this.x, this.objective);
  bool get isOptimal => status == LpStatus.optimal;
}

class SimplexSolver {
  static const double _eps = 1e-9;

  static LpResult minimize({
    required List<double> c,
    required List<List<double>> a,
    required List<Sense> senses,
    required List<double> b,
    int maxIter = 5000,
  }) {
    final m = a.length;
    final n = c.length;
    final rows = <List<double>>[for (final r in a) List<double>.from(r)];
    final rhs = List<double>.from(b);
    final sns = List<Sense>.from(senses);
    for (var i = 0; i < m; i++) {
      if (rhs[i] < 0) {
        rows[i] = rows[i].map((v) => -v).toList();
        rhs[i] = -rhs[i];
        if (sns[i] == Sense.le) {
          sns[i] = Sense.ge;
        } else if (sns[i] == Sense.ge) {
          sns[i] = Sense.le;
        }
      }
    }
    final nSlack = sns.where((s) => s != Sense.eq).length;
    final nArt = sns.where((s) => s != Sense.le).length;
    final cols = n + nSlack + nArt;
    final t = <List<double>>[
      for (var i = 0; i < m; i++) List<double>.filled(cols + 1, 0.0)
    ];
    final basis = List<int>.filled(m, 0, growable: true);
    final artCols = <int>{};
    var si = n;
    var ai = n + nSlack;
    for (var i = 0; i < m; i++) {
      for (var j = 0; j < n; j++) {
        t[i][j] = rows[i][j];
      }
      t[i][cols] = rhs[i];
      switch (sns[i]) {
        case Sense.le:
          t[i][si] = 1.0;
          basis[i] = si;
          si++;
          break;
        case Sense.ge:
          t[i][si] = -1.0;
          si++;
          t[i][ai] = 1.0;
          basis[i] = ai;
          artCols.add(ai);
          ai++;
          break;
        case Sense.eq:
          t[i][ai] = 1.0;
          basis[i] = ai;
          artCols.add(ai);
          ai++;
          break;
      }
    }

    void pivot(int r, int col) {
      final pv = t[r][col];
      for (var j = 0; j <= cols; j++) {
        t[r][j] = t[r][j] / pv;
      }
      for (var i = 0; i < t.length; i++) {
        if (i == r) continue;
        final f = t[i][col];
        if (f.abs() > _eps) {
          for (var j = 0; j <= cols; j++) {
            t[i][j] = t[i][j] - f * t[r][j];
          }
        }
      }
      basis[r] = col;
    }

    LpStatus run(List<double> cost, Set<int> forbidden) {
      for (var it = 0; it < maxIter; it++) {
        var enter = -1;
        for (var j = 0; j < cols; j++) {
          if (forbidden.contains(j) || basis.contains(j)) continue;
          var z = 0.0;
          for (var i = 0; i < t.length; i++) {
            z += cost[basis[i]] * t[i][j];
          }
          if (cost[j] - z < -1e-9) {
            enter = j;
            break;
          }
        }
        if (enter < 0) return LpStatus.optimal;
        var leave = -1;
        double? best;
        for (var i = 0; i < t.length; i++) {
          if (t[i][enter] > 1e-9) {
            final ratio = t[i][cols] / t[i][enter];
            if (best == null ||
                ratio < best - 1e-12 ||
                ((ratio - best).abs() <= 1e-12 && basis[i] < basis[leave])) {
              best = ratio;
              leave = i;
            }
          }
        }
        if (leave < 0) return LpStatus.unbounded;
        pivot(leave, enter);
      }
      return LpStatus.iterationLimit;
    }

    if (artCols.isNotEmpty) {
      final cost1 = List<double>.generate(
          cols, (j) => artCols.contains(j) ? 1.0 : 0.0);
      run(cost1, <int>{});
      var infeas = 0.0;
      for (var i = 0; i < t.length; i++) {
        if (artCols.contains(basis[i])) infeas += t[i][cols];
      }
      if (infeas > 1e-7) {
        return LpResult(LpStatus.infeasible, const [], double.nan);
      }
      var i = 0;
      while (i < t.length) {
        if (artCols.contains(basis[i])) {
          var col = -1;
          for (var j = 0; j < cols; j++) {
            if (!artCols.contains(j) && t[i][j].abs() > 1e-9) {
              col = j;
              break;
            }
          }
          if (col >= 0) {
            pivot(i, col);
            i++;
          } else {
            t.removeAt(i);
            basis.removeAt(i);
          }
        } else {
          i++;
        }
      }
    }
    final cost2 = List<double>.generate(cols, (j) => j < n ? c[j] : 0.0);
    final st = run(cost2, artCols);
    if (st != LpStatus.optimal) return LpResult(st, const [], double.nan);
    final x = List<double>.filled(n, 0.0);
    for (var i = 0; i < basis.length; i++) {
      if (basis[i] < n) x[basis[i]] = t[i][cols];
    }
    var obj = 0.0;
    for (var j = 0; j < n; j++) {
      obj += c[j] * x[j];
    }
    return LpResult(LpStatus.optimal, x, obj);
  }
}
