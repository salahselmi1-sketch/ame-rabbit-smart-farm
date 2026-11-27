/// Farm engineering: cage numbers, areas, ventilation, water, feed storage
/// and electrical / solar sizing. Every coefficient is an input the user can
/// change; the defaults shown in the UI are management assumptions.
library farm_design;

class FarmDesignInput {
  final int does;
  final int bucks;
  final double littersPerDoeYear;
  final double weanedPerLitter;
  final int fatteningDays;
  final int fattenersPerCage;
  final double cageLengthM;
  final double cageWidthM;
  final int tiers;
  final double serviceAreaFactor; // building floor = cage footprint per tier × factor
  final double quarantineFraction;
  final double spareFraction;
  final double roomHeightM;
  final double airChangesPerHour;
  final double ventM3hPerKg; // optional (0 = not used)
  final double avgWeightBreederKg;
  final double avgWeightFattenerKg;
  final double waterLPerBreederDay;
  final double waterLPerFattenerDay;
  final double feedKgPerDay;
  final double feedStorageDays;
  final double feedBulkDensityKgM3;

  const FarmDesignInput({
    required this.does,
    required this.bucks,
    required this.littersPerDoeYear,
    required this.weanedPerLitter,
    required this.fatteningDays,
    required this.fattenersPerCage,
    required this.cageLengthM,
    required this.cageWidthM,
    this.tiers = 1,
    this.serviceAreaFactor = 1.5,
    this.quarantineFraction = 0.05,
    this.spareFraction = 0.10,
    this.roomHeightM = 3,
    this.airChangesPerHour = 10,
    this.ventM3hPerKg = 0,
    this.avgWeightBreederKg = 0,
    this.avgWeightFattenerKg = 0,
    this.waterLPerBreederDay = 0,
    this.waterLPerFattenerDay = 0,
    this.feedKgPerDay = 0,
    this.feedStorageDays = 14,
    this.feedBulkDensityKgM3 = 0,
  });
}

class FarmDesignResult {
  final int breedingCages;
  final double avgFatteners;
  final int fatteningCages;
  final int quarantineCages;
  final int spareCages;
  final int nestBoxes;
  final int feeders;
  final int drinkers;
  final double cageFloorAreaM2;
  final double buildingAreaM2;
  final double roomVolumeM3;
  final double ventilationAchM3h;
  final double ventilationPerKgM3h;
  final double liveWeightKg;
  final double waterLPerDay;
  final double feedStorageM3;
  const FarmDesignResult({
    required this.breedingCages,
    required this.avgFatteners,
    required this.fatteningCages,
    required this.quarantineCages,
    required this.spareCages,
    required this.nestBoxes,
    required this.feeders,
    required this.drinkers,
    required this.cageFloorAreaM2,
    required this.buildingAreaM2,
    required this.roomVolumeM3,
    required this.ventilationAchM3h,
    required this.ventilationPerKgM3h,
    required this.liveWeightKg,
    required this.waterLPerDay,
    required this.feedStorageM3,
  });

  int get totalCages => breedingCages + fatteningCages + quarantineCages + spareCages;
}

class FarmDesignEngine {
  static FarmDesignResult run(FarmDesignInput i) {
    final breeding = i.does + i.bucks;
    final weanedYear = i.does * i.littersPerDoeYear * i.weanedPerLitter;
    final avgFat = weanedYear * i.fatteningDays / 365.0;
    final fatCages = i.fattenersPerCage <= 0 ? 0 : (avgFat / i.fattenersPerCage).ceil();
    final quarantine = (breeding * i.quarantineFraction).ceil();
    final spare = ((breeding + fatCages) * i.spareFraction).ceil();
    final total = breeding + fatCages + quarantine + spare;
    final cageArea = i.cageLengthM * i.cageWidthM;
    final footprint = total * cageArea;
    final tiers = i.tiers < 1 ? 1 : i.tiers;
    final building = footprint / tiers * i.serviceAreaFactor;
    final volume = building * i.roomHeightM;
    final live = breeding * i.avgWeightBreederKg + avgFat * i.avgWeightFattenerKg;
    return FarmDesignResult(
      breedingCages: breeding,
      avgFatteners: avgFat,
      fatteningCages: fatCages,
      quarantineCages: quarantine,
      spareCages: spare,
      nestBoxes: i.does,
      feeders: total,
      drinkers: total,
      cageFloorAreaM2: footprint,
      buildingAreaM2: building,
      roomVolumeM3: volume,
      ventilationAchM3h: volume * i.airChangesPerHour,
      ventilationPerKgM3h: (live > 0 && i.ventM3hPerKg > 0) ? live * i.ventM3hPerKg : 0,
      liveWeightKg: live,
      waterLPerDay: breeding * i.waterLPerBreederDay + avgFat * i.waterLPerFattenerDay,
      feedStorageM3: (i.feedBulkDensityKgM3 > 0 && i.feedKgPerDay > 0)
          ? i.feedKgPerDay * i.feedStorageDays / i.feedBulkDensityKgM3
          : 0,
    );
  }
}

class Equipment {
  final String name;
  final double watts;
  final double hoursPerDay;
  final int qty;
  final bool night; // runs at night (battery-backed when solar)
  const Equipment(this.name, this.watts, this.hoursPerDay, this.qty, {this.night = false});
  double get kwhPerDay => watts * hoursPerDay * qty / 1000;
}

class EnergyResult {
  final double kwhPerDay;
  final double nightKwh;
  final double? pvKwp;
  final double? batteryKwh;
  const EnergyResult(this.kwhPerDay, this.nightKwh, this.pvKwp, this.batteryKwh);
  double get kwhPerMonth => kwhPerDay * 30;
}

class EnergyEngine {
  /// PV size = daily kWh / (peak sun hours × performance ratio);
  /// battery = night kWh × autonomy days / allowed depth of discharge.
  static EnergyResult run(List<Equipment> loads,
      {double peakSunHours = 0, double performanceRatio = 0.75, double autonomyDays = 1, double depthOfDischarge = 0.8}) {
    final day = loads.fold<double>(0, (s, e) => s + e.kwhPerDay);
    final night = loads.where((e) => e.night).fold<double>(0, (s, e) => s + e.kwhPerDay);
    final pv = (peakSunHours > 0 && performanceRatio > 0 && day > 0) ? day / (peakSunHours * performanceRatio) : null;
    final batt = (depthOfDischarge > 0 && night > 0) ? night * autonomyDays / depthOfDischarge : null;
    return EnergyResult(day, night, pv, batt);
  }
}

class WasteResult {
  final double manureDmKgDay;
  final double manureWetKgDay;
  final double? compostKgMonth;
  final double? revenueMonth;
  final double? costMonth;
  const WasteResult(this.manureDmKgDay, this.manureWetKgDay, this.compostKgMonth, this.revenueMonth, this.costMonth);
  double get manureWetKgMonth => manureWetKgDay * 30;
}

/// Manure model: faecal DM = feed × DM × (1 − DM digestibility);
/// wet manure = faecal DM ÷ (1 − moisture). Coefficients are user inputs.
class WasteEngine {
  static WasteResult run({
    required double feedKgPerDay,
    double feedDm = 0.89,
    required double dmDigestibility,
    required double manureMoisture,
    double? compostYield,
    double? compostPricePerKg,
    double? handlingCostPerKg,
  }) {
    final dm = feedKgPerDay * feedDm * (1 - dmDigestibility);
    final wet = manureMoisture >= 1 ? 0.0 : dm / (1 - manureMoisture);
    final month = wet * 30;
    final compost = compostYield == null ? null : month * compostYield;
    final rev = (compost == null || compostPricePerKg == null) ? null : compost * compostPricePerKg;
    final cost = handlingCostPerKg == null ? null : month * handlingCostPerKg;
    return WasteResult(dm, wet, compost, rev, cost);
  }
}
