import 'simplex.dart';

/// Nutrient keys used across the app (per kg of feed, as-fed basis).
class Nutrients {
  static const cp = 'cp'; // crude protein %
  static const de = 'de'; // digestible energy kcal/kg
  static const cf = 'cf'; // crude fibre %
  static const ndf = 'ndf'; // %
  static const adf = 'adf'; // %
  static const fat = 'fat'; // %
  static const ca = 'ca'; // %
  static const p = 'p'; // %
  static const lys = 'lys'; // %
  static const metcys = 'metcys'; // %
  static const all = [cp, de, cf, ndf, adf, fat, ca, p, lys, metcys];

  static String label(String k, bool ar) {
    const m = {
      cp: ['البروتين الخام %', 'Crude protein %'],
      de: ['الطاقة المهضومة kcal/kg', 'Digestible energy kcal/kg'],
      cf: ['الألياف الخام %', 'Crude fibre %'],
      ndf: ['NDF %', 'NDF %'],
      adf: ['ADF %', 'ADF %'],
      fat: ['الدهون %', 'Fat %'],
      ca: ['الكالسيوم %', 'Calcium %'],
      p: ['الفوسفور %', 'Phosphorus %'],
      lys: ['ليسين %', 'Lysine %'],
      metcys: ['ميثيونين+سيستين %', 'Met+Cys %'],
    };
    final v = m[k];
    if (v == null) return k;
    return ar ? v[0] : v[1];
  }
}

class Ingredient {
  final int? id;
  final String name;
  final double pricePerKg;
  /// nutrient key -> value. A missing key means "not analysed" (unknown),
  /// never zero. Unknown values block constraints that need them.
  final Map<String, double> composition;
  final double minIncl; // fraction 0..1
  final double maxIncl; // fraction 0..1
  final double? stockKg;
  final bool verified;

  const Ingredient({
    this.id,
    required this.name,
    required this.pricePerKg,
    required this.composition,
    this.minIncl = 0,
    this.maxIncl = 1,
    this.stockKg,
    this.verified = false,
  });
}

class NutrientBound {
  final double? min;
  final double? max;
  const NutrientBound({this.min, this.max});
}

class FormulationResult {
  final bool feasible;
  final Map<String, double> inclusion; // ingredient name -> fraction
  final double costPerKg;
  final Map<String, double> nutrients; // achieved
  /// Only filled when infeasible: nutrient -> shortage (+) or excess (-)
  final Map<String, double> deficits;
  final List<String> messages;
  final List<String> unverifiedIngredients;
  const FormulationResult({
    required this.feasible,
    required this.inclusion,
    required this.costPerKg,
    required this.nutrients,
    required this.deficits,
    required this.messages,
    required this.unverifiedIngredients,
  });

  double batchCost(double kg) => costPerKg * kg;
  Map<String, double> batchQuantities(double kg) =>
      inclusion.map((k, v) => MapEntry(k, v * kg));
}

/// Least-cost feed formulation for rabbits.
///
/// If no formula satisfies every constraint, the engine does NOT return a
/// "valid" mix. It solves an elastic LP to show which nutrient targets cannot
/// be met and by how much, and marks the result as infeasible.
class FeedFormulator {
  static FormulationResult formulate({
    required List<Ingredient> ingredients,
    required Map<String, NutrientBound> requirements,
    double batchKg = 1,
    bool respectStock = false,
  }) {
    final msgs = <String>[];
    final ings = ingredients;
    final n = ings.length;
    if (n == 0) {
      return const FormulationResult(
          feasible: false,
          inclusion: {},
          costPerKg: 0,
          nutrients: {},
          deficits: {},
          messages: ['no_ingredients'],
          unverifiedIngredients: []);
    }
    // Unknown composition check: a constrained nutrient must be known for
    // every ingredient, otherwise the result cannot be trusted.
    final active = <String, NutrientBound>{};
    requirements.forEach((k, v) {
      if (v.min == null && v.max == null) return;
      final missing =
          ings.where((i) => !i.composition.containsKey(k)).map((i) => i.name);
      if (missing.isNotEmpty) {
        msgs.add('missing:$k:${missing.join(", ")}');
      } else {
        active[k] = v;
      }
    });

    final minSum = ings.fold<double>(0, (s, i) => s + i.minIncl);
    double effMax(Ingredient i) {
      var mx = i.maxIncl;
      if (respectStock && i.stockKg != null && batchKg > 0) {
        final byStock = i.stockKg! / batchKg;
        if (byStock < mx) mx = byStock;
      }
      return mx < 0 ? 0 : mx;
    }

    final maxSum = ings.fold<double>(0, (s, i) => s + effMax(i));
    if (minSum > 1 + 1e-9 || maxSum < 1 - 1e-9) {
      msgs.add('inclusion_limits_infeasible');
      return FormulationResult(
          feasible: false,
          inclusion: const {},
          costPerKg: 0,
          nutrients: const {},
          deficits: const {},
          messages: msgs,
          unverifiedIngredients: _unverified(ings));
    }

    // ---- hard LP
    final a = <List<double>>[];
    final s = <Sense>[];
    final b = <double>[];
    a.add(List<double>.filled(n, 1));
    s.add(Sense.eq);
    b.add(1);
    for (var j = 0; j < n; j++) {
      if (ings[j].minIncl > 0) {
        final r = List<double>.filled(n, 0);
        r[j] = 1;
        a.add(r);
        s.add(Sense.ge);
        b.add(ings[j].minIncl);
      }
      final r = List<double>.filled(n, 0);
      r[j] = 1;
      a.add(r);
      s.add(Sense.le);
      b.add(effMax(ings[j]));
    }
    active.forEach((k, bound) {
      final row = [for (final i in ings) i.composition[k]!];
      if (bound.min != null) {
        a.add(row);
        s.add(Sense.ge);
        b.add(bound.min!);
      }
      if (bound.max != null) {
        a.add(row);
        s.add(Sense.le);
        b.add(bound.max!);
      }
    });
    final cost = [for (final i in ings) i.pricePerKg];
    final res = SimplexSolver.minimize(c: cost, a: a, senses: s, b: b);
    if (res.isOptimal) {
      final x = res.x;
      return FormulationResult(
        feasible: msgs.isEmpty,
        inclusion: {
          for (var j = 0; j < n; j++)
            if (x[j] > 1e-7) ings[j].name: x[j]
        },
        costPerKg: res.objective,
        nutrients: _achieved(ings, x),
        deficits: const {},
        messages: msgs,
        unverifiedIngredients: _unverified(ings),
      );
    }

    // ---- elastic LP: find the smallest violations (diagnostic only)
    final keys = active.keys.toList();
    final rowsE = <List<double>>[];
    final sE = <Sense>[];
    final bE = <double>[];
    // variables: n ingredients + 2 slacks (short, excess) per active nutrient
    final nv = n + 2 * keys.length;
    List<double> pad(List<double> r) =>
        [...r, ...List<double>.filled(nv - r.length, 0)];
    rowsE.add(pad(List<double>.filled(n, 1)));
    sE.add(Sense.eq);
    bE.add(1);
    for (var j = 0; j < n; j++) {
      if (ings[j].minIncl > 0) {
        final r = List<double>.filled(nv, 0);
        r[j] = 1;
        rowsE.add(r);
        sE.add(Sense.ge);
        bE.add(ings[j].minIncl);
      }
      final r = List<double>.filled(nv, 0);
      r[j] = 1;
      rowsE.add(r);
      sE.add(Sense.le);
      bE.add(effMax(ings[j]));
    }
    final costE = List<double>.filled(nv, 0);
    for (var j = 0; j < n; j++) {
      costE[j] = ings[j].pricePerKg * 1e-6; // tie-breaker only
    }
    for (var k = 0; k < keys.length; k++) {
      final bound = active[keys[k]]!;
      final row = [for (final i in ings) i.composition[keys[k]]!];
      final scale = _scale(bound);
      final shortIdx = n + 2 * k;
      final excessIdx = n + 2 * k + 1;
      costE[shortIdx] = 1 / scale;
      costE[excessIdx] = 1 / scale;
      if (bound.min != null) {
        final r = pad(row);
        r[shortIdx] = 1;
        rowsE.add(r);
        sE.add(Sense.ge);
        bE.add(bound.min!);
      }
      if (bound.max != null) {
        final r = pad(row);
        r[excessIdx] = -1;
        rowsE.add(r);
        sE.add(Sense.le);
        bE.add(bound.max!);
      }
    }
    final el = SimplexSolver.minimize(c: costE, a: rowsE, senses: sE, b: bE);
    final deficits = <String, double>{};
    var achieved = <String, double>{};
    if (el.isOptimal) {
      for (var k = 0; k < keys.length; k++) {
        final sh = el.x[n + 2 * k];
        final ex = el.x[n + 2 * k + 1];
        if (sh > 1e-6) deficits[keys[k]] = sh;
        if (ex > 1e-6) deficits[keys[k]] = -ex;
      }
      achieved = _achieved(ings, el.x.sublist(0, n));
    }
    msgs.add('infeasible');
    return FormulationResult(
      feasible: false,
      inclusion: const {},
      costPerKg: 0,
      nutrients: achieved,
      deficits: deficits,
      messages: msgs,
      unverifiedIngredients: _unverified(ings),
    );
  }

  static double _scale(NutrientBound b) {
    final v = (b.min ?? b.max ?? 1).abs();
    return v < 1e-9 ? 1 : v;
  }

  static List<String> _unverified(List<Ingredient> ings) =>
      ings.where((i) => !i.verified).map((i) => i.name).toList();

  static Map<String, double> _achieved(List<Ingredient> ings, List<double> x) {
    final out = <String, double>{};
    for (final k in Nutrients.all) {
      if (ings.every((i) => i.composition.containsKey(k))) {
        var v = 0.0;
        for (var j = 0; j < ings.length; j++) {
          v += ings[j].composition[k]! * x[j];
        }
        out[k] = v;
      }
    }
    return out;
  }
}
