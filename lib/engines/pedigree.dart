/// Pedigree engine: coefficient of coancestry (kinship) and Wright's
/// inbreeding coefficient by the recursive method, pedigree completeness,
/// family tree and common ancestors.
///
/// Animals with unknown parents are treated as unrelated, non-inbred founders,
/// so with an incomplete pedigree the values are a LOWER BOUND —
/// [completeness] reports how much of the pedigree is actually recorded.
library pedigree;

import 'dart:math' as math;

class PedigreeNode {
  final int id;
  final int? sire;
  final int? dam;
  const PedigreeNode(this.id, this.sire, this.dam);
}

class PedigreeCycleError extends StateError {
  PedigreeCycleError(int id) : super('Pedigree cycle detected at animal #$id (an animal is recorded as its own ancestor)');
}

class PedigreeEngine {
  final Map<int, PedigreeNode> nodes;
  final Map<int, int> _order = {};
  final Map<int, double> _f = {};
  final Map<int, double> _kin = {};

  PedigreeEngine(Iterable<PedigreeNode> list) : nodes = {for (final n in list) n.id: n} {
    var counter = 0;
    final state = <int, int>{}; // 1 = visiting, 2 = done
    void visit(int id) {
      final s = state[id];
      if (s == 2) return;
      if (s == 1) throw PedigreeCycleError(id);
      state[id] = 1;
      final n = nodes[id];
      if (n != null) {
        final si = n.sire, di = n.dam;
        if (si != null && nodes.containsKey(si)) visit(si);
        if (di != null && nodes.containsKey(di)) visit(di);
      }
      state[id] = 2;
      _order[id] = counter++;
    }

    for (final id in nodes.keys) {
      visit(id);
    }
  }

  int? sireOf(int? id) {
    if (id == null) return null;
    final s = nodes[id]?.sire;
    return (s != null && nodes.containsKey(s)) ? s : null;
  }

  int? damOf(int? id) {
    if (id == null) return null;
    final d = nodes[id]?.dam;
    return (d != null && nodes.containsKey(d)) ? d : null;
  }

  /// Wright's inbreeding coefficient F of [id] (= kinship of its parents).
  double inbreeding(int id) {
    final c = _f[id];
    if (c != null) return c;
    final v = kinship(sireOf(id), damOf(id));
    _f[id] = v;
    return v;
  }

  /// Coefficient of coancestry f(a,b).
  double kinship(int? a, int? b) {
    if (a == null || b == null) return 0;
    if (!nodes.containsKey(a) || !nodes.containsKey(b)) return 0;
    if (a == b) return 0.5 * (1 + inbreeding(a));
    // Recurse on the younger animal (higher topological index): it cannot be
    // an ancestor of the other one.
    var x = a, y = b;
    if (_order[x]! < _order[y]!) {
      x = b;
      y = a;
    }
    final key = x * 1000003 + y;
    final cached = _kin[key];
    if (cached != null) return cached;
    final v = 0.5 * (kinship(sireOf(x), y) + kinship(damOf(x), y));
    _kin[key] = v;
    return v;
  }

  /// Expected inbreeding coefficient of offspring from [sire] × [dam].
  double offspringInbreeding(int sire, int dam) => kinship(sire, dam);

  /// Fraction of ancestors known within [generations] (2 + 4 + 8 … slots).
  double completeness(int id, [int generations = 3]) {
    var known = 0, possible = 0;
    var level = <int?>[id];
    for (var g = 0; g < generations; g++) {
      final next = <int?>[];
      for (final x in level) {
        next
          ..add(sireOf(x))
          ..add(damOf(x));
      }
      possible += next.length;
      known += next.where((e) => e != null).length;
      level = next;
    }
    return possible == 0 ? 0 : known / possible;
  }

  /// Nested map for drawing a family tree: {'id', 'sire', 'dam'}; parents are
  /// null when unknown. Keys 'sire'/'dam' exist only while generations remain.
  Map<String, dynamic>? tree(int? id, int generations) {
    if (id == null) return null;
    final m = <String, dynamic>{'id': id};
    if (generations > 1) {
      m['sire'] = tree(sireOf(id), generations - 1);
      m['dam'] = tree(damOf(id), generations - 1);
    }
    return m;
  }

  Set<int> ancestors(int? id, [int maxDepth = 20]) {
    final out = <int>{};
    void walk(int? x, int d) {
      if (x == null || d > maxDepth) return;
      for (final p in [sireOf(x), damOf(x)]) {
        if (p != null && out.add(p)) walk(p, d + 1);
      }
    }

    walk(id, 1);
    return out;
  }

  /// Ancestors shared by [a] and [b] (including a or b themselves if one is an
  /// ancestor of the other).
  List<int> commonAncestors(int? a, int? b) {
    if (a == null || b == null) return const [];
    final aa = ancestors(a)..add(a);
    final bb = ancestors(b)..add(b);
    final out = aa.intersection(bb).toList()..sort((x, y) => _order[x]!.compareTo(_order[y]!));
    return out;
  }

  /// Additive genetic relationship r(a,b) = 2 f(a,b) / √((1+Fa)(1+Fb)).
  double relationship(int a, int b) {
    final fa = inbreeding(a), fb = inbreeding(b);
    final den = (1 + fa) * (1 + fb);
    return den <= 0 ? 0 : 2 * kinship(a, b) / math.sqrt(den);
  }
}
