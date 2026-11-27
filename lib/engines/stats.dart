import 'dart:math' as math;

/// Statistical, production and predictive helpers. All functions return
/// null when the input is insufficient instead of inventing a value.
class Stats {
  static double? mean(List<double> v) =>
      v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length;

  static double? median(List<double> v) {
    if (v.isEmpty) return null;
    final s = [...v]..sort();
    final m = s.length ~/ 2;
    return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
  }

  static double? stdDev(List<double> v) {
    if (v.length < 2) return null;
    final m = mean(v)!;
    final ss = v.fold<double>(0, (a, x) => a + (x - m) * (x - m));
    return math.sqrt(ss / (v.length - 1));
  }

  /// Average daily gain (g/day) between two weighings.
  static double? adg(double w1Kg, DateTime d1, double w2Kg, DateTime d2) {
    final days = d2.difference(d1).inHours / 24.0;
    if (days <= 0) return null;
    return (w2Kg - w1Kg) * 1000 / days;
  }

  /// Feed conversion ratio = feed consumed / live-weight gain.
  static double? fcr(double feedKg, double gainKg) =>
      gainKg <= 0 ? null : feedKg / gainKg;

  static double? rate(num part, num total) =>
      total <= 0 ? null : part / total;

  /// Least-squares line y = a + b x. Returns null with < 2 points.
  static ({double a, double b, double r2})? linearFit(
      List<double> x, List<double> y) {
    if (x.length != y.length || x.length < 2) return null;
    final mx = mean(x)!;
    final my = mean(y)!;
    var sxy = 0.0, sxx = 0.0, syy = 0.0;
    for (var i = 0; i < x.length; i++) {
      sxy += (x[i] - mx) * (y[i] - my);
      sxx += (x[i] - mx) * (x[i] - mx);
      syy += (y[i] - my) * (y[i] - my);
    }
    if (sxx == 0) return null;
    final b = sxy / sxx;
    final a = my - b * mx;
    final r2 = syy == 0 ? 1.0 : (sxy * sxy) / (sxx * syy);
    return (a: a, b: b, r2: r2);
  }

  /// Days from the last weighing until [targetKg] using a linear trend on
  /// recent weights. Labelled as a statistical projection in the UI.
  static double? daysToTarget(
      List<DateTime> dates, List<double> weights, double targetKg) {
    if (dates.length < 2) return null;
    final t0 = dates.first;
    final x = [for (final d in dates) d.difference(t0).inHours / 24.0];
    final fit = linearFit(x, weights);
    if (fit == null || fit.b <= 0) return null;
    final dayAtTarget = (targetKg - fit.a) / fit.b;
    return dayAtTarget - x.last;
  }

  /// Robust anomaly detection: modified z-score using median & MAD
  /// (Iglewicz & Hoaglin). |z| > 3.5 is flagged.
  static List<int> anomalies(List<double> v, {double threshold = 3.5}) {
    if (v.length < 5) return const [];
    final med = median(v)!;
    final mad = median([for (final x in v) (x - med).abs()])!;
    if (mad == 0) return const [];
    final out = <int>[];
    for (var i = 0; i < v.length; i++) {
      final z = 0.6745 * (v[i] - med) / mad;
      if (z.abs() > threshold) out.add(i);
    }
    return out;
  }

  /// Percent change of the mean of the last [recent] values versus the
  /// preceding [baseline] values (e.g. feed intake drop).
  static double? percentChange(List<double> series,
      {int recent = 3, int baseline = 7}) {
    if (series.length < recent + 2) return null;
    final r = series.sublist(series.length - recent);
    final startB = math.max(0, series.length - recent - baseline);
    final b = series.sublist(startB, series.length - recent);
    final mb = mean(b);
    final mr = mean(r);
    if (mb == null || mr == null || mb == 0) return null;
    return (mr - mb) / mb * 100;
  }

  /// Days until stock runs out given recorded daily consumption.
  static double? daysOfStock(double stockKg, List<double> dailyUseKg) {
    final m = mean(dailyUseKg);
    if (m == null || m <= 0) return null;
    return stockKg / m;
  }
}

/// Projects herd size against cage capacity to warn before overcrowding.
class ExpansionForecaster {
  /// [currentHead] animals now, [capacity] head that cages can hold,
  /// [netDailyGrowth] mean daily net change (births − exits) from records.
  static int? daysUntilFull(int currentHead, int capacity, double netDailyGrowth) {
    if (currentHead >= capacity) return 0;
    if (netDailyGrowth <= 0) return null;
    return ((capacity - currentHead) / netDailyGrowth).ceil();
  }
}

class DoePerformance {
  final int doeId;
  final int litters;
  final double avgBornAlive;
  final double avgWeaned;
  final double kitMortality; // 0..1
  final double? avgKindlingInterval;
  final int consecutiveFailed;
  const DoePerformance({
    required this.doeId,
    required this.litters,
    required this.avgBornAlive,
    required this.avgWeaned,
    required this.kitMortality,
    this.avgKindlingInterval,
    this.consecutiveFailed = 0,
  });
}

class SelectionCriteria {
  final int minLittersForEvaluation;
  final double minWeanedPerLitter;
  final double maxKitMortality;
  final int maxConsecutiveFailed;
  const SelectionCriteria({
    this.minLittersForEvaluation = 3,
    this.minWeanedPerLitter = 6,
    this.maxKitMortality = 0.25,
    this.maxConsecutiveFailed = 3,
  });
}

class SelectionAdvice {
  final int doeId;
  final double index; // relative to herd mean (1.0 = average)
  final bool suggestCull;
  final List<String> reasons;
  const SelectionAdvice(this.doeId, this.index, this.suggestCull, this.reasons);
}

/// Ranks does on recorded performance only. Culling is only *suggested*;
/// the criteria are visible and editable by the owner.
class SelectionEngine {
  static List<SelectionAdvice> evaluate(
      List<DoePerformance> does, SelectionCriteria c) {
    final evaluated = does.where((d) => d.litters > 0).toList();
    final herdWeaned = Stats.mean([for (final d in evaluated) d.avgWeaned]);
    final out = <SelectionAdvice>[];
    for (final d in does) {
      final reasons = <String>[];
      var cull = false;
      if (d.consecutiveFailed >= c.maxConsecutiveFailed) {
        cull = true;
        reasons.add('failed:${d.consecutiveFailed}');
      }
      if (d.litters >= c.minLittersForEvaluation) {
        if (d.avgWeaned < c.minWeanedPerLitter) {
          cull = true;
          reasons.add('weaned:${d.avgWeaned.toStringAsFixed(1)}');
        }
        if (d.kitMortality > c.maxKitMortality) {
          cull = true;
          reasons.add('mortality:${(d.kitMortality * 100).toStringAsFixed(0)}%');
        }
      } else {
        reasons.add('insufficient_records');
      }
      final idx = (herdWeaned == null || herdWeaned == 0)
          ? 0.0
          : d.avgWeaned / herdWeaned;
      out.add(SelectionAdvice(d.doeId, idx, cull, reasons));
    }
    out.sort((a, b) => b.index.compareTo(a.index));
    return out;
  }
}

/// Quantitative genetics helpers (breeder's equation R = i · h² · σP).
class QuantGen {
  static double normalPdf(double z) => math.exp(-0.5 * z * z) / math.sqrt(2 * math.pi);

  /// Inverse standard normal CDF (Acklam's rational approximation,
  /// relative error < 1.15e-9).
  static double invNorm(double p) {
    if (p <= 0 || p >= 1) throw ArgumentError('p must be in (0,1)');
    const a = [-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02, 1.383577518672690e+02, -3.066479806614716e+01, 2.506628277459239e+00];
    const b = [-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02, 6.680131188771972e+01, -1.328068155288572e+01];
    const c = [-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00, -2.549732539343734e+00, 4.374664141464968e+00, 2.938163982698783e+00];
    const d = [7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00];
    const pl = 0.02425;
    if (p < pl) {
      final q = math.sqrt(-2 * math.log(p));
      return (((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1);
    }
    if (p > 1 - pl) {
      final q = math.sqrt(-2 * math.log(1 - p));
      return -(((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1);
    }
    final q = p - 0.5;
    final r = q * q;
    return (((((a[0] * r + a[1]) * r + a[2]) * r + a[3]) * r + a[4]) * r + a[5]) * q /
        (((((b[0] * r + b[1]) * r + b[2]) * r + b[3]) * r + b[4]) * r + 1);
  }

  /// Selection intensity for truncation selection keeping fraction [p].
  static double intensity(double p) {
    final z = invNorm(1 - p);
    return normalPdf(z) / p;
  }

  /// Expected response per generation. Returns null if inputs are missing.
  static double? response({required double retainedFraction, required double heritability, required double phenotypicSd}) {
    if (retainedFraction <= 0 || retainedFraction >= 1 || heritability <= 0 || heritability > 1 || phenotypicSd <= 0) return null;
    return intensity(retainedFraction) * heritability * phenotypicSd;
  }
}
