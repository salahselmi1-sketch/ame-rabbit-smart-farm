/// Financial engine: profit & loss, cost per kg, break-even, ROI, payback,
/// NPV and a feasibility study with pessimistic / base / optimistic scenarios.
/// All inputs come from the user's records or quotes — nothing here is a
/// market price.
library finance;

import 'dart:math' as math;

class Txn {
  final DateTime date;
  final bool income;
  final String category;
  final double amount;
  const Txn(this.date, this.income, this.category, this.amount);
}

class ProfitLoss {
  final double income;
  final double expenses;
  /// category → signed amount (income positive, expense negative)
  final Map<String, double> byCategory;
  const ProfitLoss(this.income, this.expenses, this.byCategory);
  double get net => income - expenses;
  double? get margin => income == 0 ? null : net / income;
}

class FinanceEngine {
  static ProfitLoss profitLoss(Iterable<Txn> txns, {DateTime? from, DateTime? to}) {
    var inc = 0.0, exp = 0.0;
    final cat = <String, double>{};
    for (final t in txns) {
      if (from != null && t.date.isBefore(from)) continue;
      if (to != null && t.date.isAfter(to)) continue;
      if (t.income) {
        inc += t.amount;
      } else {
        exp += t.amount;
      }
      cat[t.category] = (cat[t.category] ?? 0) + (t.income ? t.amount : -t.amount);
    }
    return ProfitLoss(inc, exp, cat);
  }

  /// Production cost per kg. Null when nothing was produced.
  static double? costPerKg(double totalCost, double kg) => kg <= 0 ? null : totalCost / kg;

  /// Units to sell to cover fixed costs. Null when price ≤ variable cost.
  static double? breakEvenUnits(double fixedCosts, double pricePerUnit, double variableCostPerUnit) {
    final cm = pricePerUnit - variableCostPerUnit;
    if (cm <= 0) return null;
    return fixedCosts / cm;
  }

  /// Return on investment in PERCENT.
  static double? roi(double netProfit, double investment) => investment <= 0 ? null : netProfit / investment * 100;

  /// Years to recover the investment from annual net cash flow.
  static double? paybackYears(double investment, double annualNet) =>
      (investment <= 0 || annualNet <= 0) ? null : investment / annualNet;

  /// Net present value of a constant annual cash flow.
  static double npv(double investment, double annualNet, int years, double rate) {
    var v = -investment;
    for (var t = 1; t <= years; t++) {
      v += annualNet / math.pow(1 + rate, t);
    }
    return v;
  }
}

class FeasibilityInput {
  final int does;
  final int bucks;
  final double littersPerDoeYear;
  final double bornAlivePerLitter;
  final double preWeaningMortality; // 0..1
  final double fatteningMortality; // 0..1
  final double marketWeightKg;
  final double weaningWeightKg;
  final double fcrFattening; // kg feed per kg gain weaning→market
  final double doeFeedKgPerYear; // doe incl. litter until weaning
  final double buckFeedKgPerYear;
  final double feedPricePerKg;
  final double salePricePerKgLive;
  final double breedingStockCostPerHead;
  final double cagesAndEquipmentCost;
  final double buildingCost;
  final double otherCapex;
  final double labourPerYear;
  final double vetMedsPerDoeYear;
  final double energyWaterPerYear;
  final double maintenancePerYear;
  final double otherOpexPerYear;
  final double manureIncomePerYear;
  final double replacementRatePerYear; // 0..1 of does replaced per year
  final int years;
  final double discountRate; // 0..1

  const FeasibilityInput({
    required this.does,
    required this.bucks,
    required this.littersPerDoeYear,
    required this.bornAlivePerLitter,
    required this.preWeaningMortality,
    required this.fatteningMortality,
    required this.marketWeightKg,
    required this.weaningWeightKg,
    required this.fcrFattening,
    required this.doeFeedKgPerYear,
    required this.buckFeedKgPerYear,
    required this.feedPricePerKg,
    required this.salePricePerKgLive,
    this.breedingStockCostPerHead = 0,
    this.cagesAndEquipmentCost = 0,
    this.buildingCost = 0,
    this.otherCapex = 0,
    this.labourPerYear = 0,
    this.vetMedsPerDoeYear = 0,
    this.energyWaterPerYear = 0,
    this.maintenancePerYear = 0,
    this.otherOpexPerYear = 0,
    this.manureIncomePerYear = 0,
    this.replacementRatePerYear = 0,
    this.years = 5,
    this.discountRate = 0,
  });

  /// Scenario variant: productivity and sale price × [factor], feed price ÷ [factor].
  FeasibilityInput withFactor(double factor) => FeasibilityInput(
        does: does,
        bucks: bucks,
        littersPerDoeYear: littersPerDoeYear * factor,
        bornAlivePerLitter: bornAlivePerLitter * factor,
        preWeaningMortality: preWeaningMortality,
        fatteningMortality: fatteningMortality,
        marketWeightKg: marketWeightKg,
        weaningWeightKg: weaningWeightKg,
        fcrFattening: fcrFattening,
        doeFeedKgPerYear: doeFeedKgPerYear,
        buckFeedKgPerYear: buckFeedKgPerYear,
        feedPricePerKg: factor <= 0 ? feedPricePerKg : feedPricePerKg / factor,
        salePricePerKgLive: salePricePerKgLive * factor,
        breedingStockCostPerHead: breedingStockCostPerHead,
        cagesAndEquipmentCost: cagesAndEquipmentCost,
        buildingCost: buildingCost,
        otherCapex: otherCapex,
        labourPerYear: labourPerYear,
        vetMedsPerDoeYear: vetMedsPerDoeYear,
        energyWaterPerYear: energyWaterPerYear,
        maintenancePerYear: maintenancePerYear,
        otherOpexPerYear: otherOpexPerYear,
        manureIncomePerYear: manureIncomePerYear,
        replacementRatePerYear: replacementRatePerYear,
        years: years,
        discountRate: discountRate,
      );
}

class FeasibilityResult {
  final double weanedPerYear;
  final double rabbitsSoldPerYear;
  final double kgSoldPerYear;
  final double feedKgPerYear;
  final double feedCostPerYear;
  final double revenuePerYear;
  final double opexPerYear;
  final double netPerYear;
  final double capex;
  final double? roiPercent;
  final double? paybackYears;
  final double npv;
  final double? costPerKgLive;
  final double? costPerRabbit;
  final double? breakEvenPricePerKg;
  const FeasibilityResult({
    required this.weanedPerYear,
    required this.rabbitsSoldPerYear,
    required this.kgSoldPerYear,
    required this.feedKgPerYear,
    required this.feedCostPerYear,
    required this.revenuePerYear,
    required this.opexPerYear,
    required this.netPerYear,
    required this.capex,
    required this.roiPercent,
    required this.paybackYears,
    required this.npv,
    required this.costPerKgLive,
    required this.costPerRabbit,
    required this.breakEvenPricePerKg,
  });
}

class FeasibilityEngine {
  static FeasibilityResult run(FeasibilityInput i) {
    final weaned = i.does * i.littersPerDoeYear * i.bornAlivePerLitter * (1 - i.preWeaningMortality);
    final sold = weaned * (1 - i.fatteningMortality);
    final kg = sold * i.marketWeightKg;
    final gain = math.max(0.0, i.marketWeightKg - i.weaningWeightKg);
    final feedKg = sold * gain * i.fcrFattening + i.does * i.doeFeedKgPerYear + i.bucks * i.buckFeedKgPerYear;
    final feedCost = feedKg * i.feedPricePerKg;
    final replacement = i.does * i.replacementRatePerYear * i.breedingStockCostPerHead;
    final opex = feedCost +
        replacement +
        i.labourPerYear +
        i.vetMedsPerDoeYear * i.does +
        i.energyWaterPerYear +
        i.maintenancePerYear +
        i.otherOpexPerYear;
    final revenue = kg * i.salePricePerKgLive + i.manureIncomePerYear;
    final net = revenue - opex;
    final capex = (i.does + i.bucks) * i.breedingStockCostPerHead +
        i.cagesAndEquipmentCost +
        i.buildingCost +
        i.otherCapex;
    // Capital recovered straight-line over the study period in unit costs.
    final capexPerYear = i.years <= 0 ? 0.0 : capex / i.years;
    final fullCost = opex + capexPerYear;
    return FeasibilityResult(
      weanedPerYear: weaned,
      rabbitsSoldPerYear: sold,
      kgSoldPerYear: kg,
      feedKgPerYear: feedKg,
      feedCostPerYear: feedCost,
      revenuePerYear: revenue,
      opexPerYear: opex,
      netPerYear: net,
      capex: capex,
      roiPercent: FinanceEngine.roi(net, capex),
      paybackYears: FinanceEngine.paybackYears(capex, net),
      npv: FinanceEngine.npv(capex, net, i.years, i.discountRate),
      costPerKgLive: kg <= 0 ? null : fullCost / kg,
      costPerRabbit: sold <= 0 ? null : fullCost / sold,
      breakEvenPricePerKg: kg <= 0 ? null : (fullCost - i.manureIncomePerYear) / kg,
    );
  }

  /// Returns {'pessimistic', 'base', 'optimistic'}.
  static Map<String, FeasibilityResult> scenarios(FeasibilityInput i,
      {double pessimistic = 0.85, double optimistic = 1.10}) {
    return {
      'pessimistic': run(i.withFactor(pessimistic)),
      'base': run(i),
      'optimistic': run(i.withFactor(optimistic)),
    };
  }
}
