/// Business & epidemiology helpers (pure, unit-tested): price trends,
/// production planning backwards from a delivery, sales balances, outbreak
/// clustering and farm KPI comparison.
library business;

// ---------------------------------------------------------------- prices
class PricePoint {
  final DateTime date;
  final double price;
  const PricePoint(this.date, this.price);
}

class PriceTrend {
  final double latest;
  final DateTime latestDate;
  final double? changePct; // vs. the last price at least [days] earlier
  final double? min;
  final double? max;
  const PriceTrend(this.latest, this.latestDate, this.changePct, this.min, this.max);
}

PriceTrend? priceTrend(List<PricePoint> pts, {int days = 30}) {
  if (pts.isEmpty) return null;
  final s = [...pts]..sort((a, b) => a.date.compareTo(b.date));
  final last = s.last;
  final cutoff = last.date.subtract(Duration(days: days));
  PricePoint? ref;
  for (final p in s) {
    if (!p.date.isAfter(cutoff)) ref = p;
  }
  final vals = s.map((e) => e.price);
  return PriceTrend(
    last.price,
    last.date,
    ref == null || ref.price == 0 ? null : (last.price - ref.price) / ref.price * 100,
    vals.reduce((a, b) => a < b ? a : b),
    vals.reduce((a, b) => a > b ? a : b),
  );
}

/// Margin per kg live weight at the current price and the farm's cost.
double? marginPerKg(double? salePricePerKg, double? costPerKg) =>
    (salePricePerKg == null || costPerKg == null) ? null : salePricePerKg - costPerKg;

// ------------------------------------------------------- production plan
class PlanInput {
  final double targetKg;
  final DateTime deliveryDate;
  final double marketWeightKg;
  final double bornAlivePerLitter;
  final double preWeaningSurvival; // 0..1
  final double fatteningSurvival; // 0..1
  final double kindlingRate; // successful matings 0..1
  final int gestationDays;
  final int weaningDays;
  final int fatteningDays; // weaning → market
  const PlanInput({
    required this.targetKg,
    required this.deliveryDate,
    required this.marketWeightKg,
    required this.bornAlivePerLitter,
    required this.preWeaningSurvival,
    required this.fatteningSurvival,
    required this.kindlingRate,
    this.gestationDays = 31,
    this.weaningDays = 35,
    this.fatteningDays = 42,
  });
}

class PlanResult {
  final int rabbitsToSell;
  final int litters;
  final int matings;
  final DateTime matingDate;
  final DateTime kindlingDate;
  final DateTime weaningDate;
  final double soldPerMating;
  const PlanResult(this.rabbitsToSell, this.litters, this.matings, this.matingDate, this.kindlingDate, this.weaningDate,
      this.soldPerMating);
}

/// Works backwards from a delivery: how many matings, and when.
/// Returns null when any productivity input is zero.
PlanResult? planProduction(PlanInput i) {
  final perLitter = i.bornAlivePerLitter * i.preWeaningSurvival * i.fatteningSurvival;
  if (i.marketWeightKg <= 0 || perLitter <= 0 || i.kindlingRate <= 0) return null;
  final heads = (i.targetKg / i.marketWeightKg).ceil();
  final litters = (heads / perLitter).ceil();
  final matings = (litters / i.kindlingRate).ceil();
  final d = i.deliveryDate;
  final weaning = DateTime(d.year, d.month, d.day - i.fatteningDays);
  final kindling = DateTime(weaning.year, weaning.month, weaning.day - i.weaningDays);
  final mating = DateTime(kindling.year, kindling.month, kindling.day - i.gestationDays);
  return PlanResult(heads, litters, matings, mating, kindling, weaning, perLitter * i.kindlingRate);
}

// ------------------------------------------------------------------ sales
class SaleBalance {
  final double total;
  final double paid;
  const SaleBalance(this.total, this.paid);
  double get due => total - paid;
  bool get settled => due <= 0.005;
}

SaleBalance saleBalance(List<Map<String, Object?>> sales) {
  var t = 0.0, p = 0.0;
  for (final s in sales) {
    if (s['status'] == 'cancelled') continue;
    t += (s['total'] as num?)?.toDouble() ?? 0;
    p += (s['paid'] as num?)?.toDouble() ?? 0;
  }
  return SaleBalance(t, p);
}

/// Invoice number like AME-2026-0007 (per farm, per year, sequential).
String invoiceNumber(int year, int sequence) => 'AME-$year-${sequence.toString().padLeft(4, '0')}';

// ---------------------------------------------------- outbreak clustering
class CaseEvent {
  final DateTime date;
  final String section; // cage section / house
  final String cage;
  final bool death;
  const CaseEvent(this.date, this.section, this.cage, {this.death = false});
}

class Cluster {
  final String section;
  final int cases;
  final int deaths;
  final int cages;
  final DateTime first;
  final DateTime last;
  const Cluster(this.section, this.cases, this.deaths, this.cages, this.first, this.last);
}

/// Sections where at least [minCases] health events (sickness or death) in at
/// least [minCages] different cages happened within the last [windowDays].
/// A signal for investigation and isolation, not a diagnosis.
List<Cluster> detectClusters(List<CaseEvent> events, DateTime now,
    {int windowDays = 7, int minCases = 3, int minCages = 2}) {
  final from = now.subtract(Duration(days: windowDays));
  final bySection = <String, List<CaseEvent>>{};
  for (final e in events) {
    if (e.date.isBefore(from) || e.date.isAfter(now)) continue;
    bySection.putIfAbsent(e.section.isEmpty ? '-' : e.section, () => []).add(e);
  }
  final out = <Cluster>[];
  bySection.forEach((s, l) {
    final cages = l.map((e) => e.cage).toSet().length;
    if (l.length >= minCases && cages >= minCages) {
      l.sort((a, b) => a.date.compareTo(b.date));
      out.add(Cluster(s, l.length, l.where((e) => e.death).length, cages, l.first.date, l.last.date));
    }
  });
  out.sort((a, b) => b.cases.compareTo(a.cases));
  return out;
}

// ------------------------------------------------------- farm comparison
class FarmKpi {
  final String farm;
  final Map<String, double?> values;
  const FarmKpi(this.farm, this.values);
}

/// Rank (1 = best) per KPI; [lowerIsBetter] lists KPIs where smaller wins.
Map<String, Map<String, int>> rankFarms(List<FarmKpi> farms, Set<String> lowerIsBetter) {
  final keys = {for (final f in farms) ...f.values.keys};
  final out = <String, Map<String, int>>{};
  for (final k in keys) {
    final withV = farms.where((f) => f.values[k] != null).toList()
      ..sort((a, b) => lowerIsBetter.contains(k)
          ? a.values[k]!.compareTo(b.values[k]!)
          : b.values[k]!.compareTo(a.values[k]!));
    out[k] = {for (var i = 0; i < withV.length; i++) withV[i].farm: i + 1};
  }
  return out;
}
