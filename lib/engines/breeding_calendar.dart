/// Reproduction calendar and mating-compatibility rules.
///
/// Every interval below is a default that the owner can change in the
/// Owner Panel (settings table, key prefix `repro.`). Sources for defaults:
///  - Gestation 29–35 d: Basic Rabbit Reproductive Reference Values
///    (PMC7150119, Table 7.10); Merck Veterinary Manual.
///  - Nest box 28–29 d after breeding: Merck Veterinary Manual,
///    "Breeding and Reproduction of Rabbits".
///  - Re-breeding 14–21 d after kindling in commercial units: Michigan State
///    University Extension, "Rabbit Tracks: Breeding Techniques".
///  - Weaning 4–6 weeks: UWM Animal Care; 5–8 weeks: PMC7150119.
///  - Buck use 4–6 does per 7 days at 12 months; cull bucks >= 6 years:
///    Utah State University Extension (Okoh & Hadfield, 2025).
library;

class ReproParams {
  final int gestationDays;
  final int palpationDay;
  final int nestBoxDay;
  final int weaningAgeDays;
  final int rebreedAfterKindlingDays;
  final int minDoeAgeDays;
  final int minBuckAgeDays;
  final double maxOffspringInbreeding;
  final int maxBuckMatingsPer7Days;
  final int buckMaxAgeYears;
  final int failedMatingsBeforeReview;

  const ReproParams({
    this.gestationDays = 31,
    this.palpationDay = 12,
    this.nestBoxDay = 28,
    this.weaningAgeDays = 35,
    this.rebreedAfterKindlingDays = 14,
    this.minDoeAgeDays = 135, // ~4.5 months (medium breeds, Merck)
    this.minBuckAgeDays = 180,
    this.maxOffspringInbreeding = 0.0625,
    this.maxBuckMatingsPer7Days = 4,
    this.buckMaxAgeYears = 6,
    this.failedMatingsBeforeReview = 3,
  });

  factory ReproParams.fromMap(Map<String, String> s) {
    int i(String k, int d) => int.tryParse(s['repro.$k'] ?? '') ?? d;
    double f(String k, double d) => double.tryParse(s['repro.$k'] ?? '') ?? d;
    const d = ReproParams();
    return ReproParams(
      gestationDays: i('gestationDays', d.gestationDays),
      palpationDay: i('palpationDay', d.palpationDay),
      nestBoxDay: i('nestBoxDay', d.nestBoxDay),
      weaningAgeDays: i('weaningAgeDays', d.weaningAgeDays),
      rebreedAfterKindlingDays:
          i('rebreedAfterKindlingDays', d.rebreedAfterKindlingDays),
      minDoeAgeDays: i('minDoeAgeDays', d.minDoeAgeDays),
      minBuckAgeDays: i('minBuckAgeDays', d.minBuckAgeDays),
      maxOffspringInbreeding:
          f('maxOffspringInbreeding', d.maxOffspringInbreeding),
      maxBuckMatingsPer7Days:
          i('maxBuckMatingsPer7Days', d.maxBuckMatingsPer7Days),
      buckMaxAgeYears: i('buckMaxAgeYears', d.buckMaxAgeYears),
      failedMatingsBeforeReview:
          i('failedMatingsBeforeReview', d.failedMatingsBeforeReview),
    );
  }

  Map<String, String> toMap() => {
        'repro.gestationDays': '$gestationDays',
        'repro.palpationDay': '$palpationDay',
        'repro.nestBoxDay': '$nestBoxDay',
        'repro.weaningAgeDays': '$weaningAgeDays',
        'repro.rebreedAfterKindlingDays': '$rebreedAfterKindlingDays',
        'repro.minDoeAgeDays': '$minDoeAgeDays',
        'repro.minBuckAgeDays': '$minBuckAgeDays',
        'repro.maxOffspringInbreeding': '$maxOffspringInbreeding',
        'repro.maxBuckMatingsPer7Days': '$maxBuckMatingsPer7Days',
        'repro.buckMaxAgeYears': '$buckMaxAgeYears',
        'repro.failedMatingsBeforeReview': '$failedMatingsBeforeReview',
      };
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

DateTime addDays(DateTime d, int days) =>
    DateTime(d.year, d.month, d.day + days); // DST-safe calendar arithmetic

int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day)
        .difference(DateTime.utc(a.year, a.month, a.day))
        .inDays;

class MatingSchedule {
  final DateTime mating;
  final DateTime palpation;
  final DateTime nestBox;
  final DateTime expectedKindling;
  final DateTime earliestKindling;
  final DateTime latestKindling;
  const MatingSchedule({
    required this.mating,
    required this.palpation,
    required this.nestBox,
    required this.expectedKindling,
    required this.earliestKindling,
    required this.latestKindling,
  });
}

class BreedingCalendar {
  final ReproParams p;
  const BreedingCalendar([this.p = const ReproParams()]);

  MatingSchedule fromMating(DateTime mating) {
    final m = dateOnly(mating);
    return MatingSchedule(
      mating: m,
      palpation: addDays(m, p.palpationDay),
      nestBox: addDays(m, p.nestBoxDay),
      expectedKindling: addDays(m, p.gestationDays),
      earliestKindling: addDays(m, 29),
      latestKindling: addDays(m, 35),
    );
  }

  DateTime weaningDate(DateTime kindling) =>
      addDays(dateOnly(kindling), p.weaningAgeDays);

  DateTime earliestRebreed(DateTime kindling) =>
      addDays(dateOnly(kindling), p.rebreedAfterKindlingDays);

  /// Days the doe is overdue (positive) relative to the latest normal
  /// kindling date. Used by the alert engine.
  int overdueDays(DateTime mating, DateTime today) =>
      daysBetween(addDays(dateOnly(mating), 35), today);
}

enum CheckLevel { ok, warning, block }

class CompatibilityIssue {
  final CheckLevel level;
  final String code;
  final String messageAr;
  final String messageEn;
  const CompatibilityIssue(this.level, this.code, this.messageAr, this.messageEn);
}

class AnimalSnapshot {
  final int id;
  final String sex; // 'M' / 'F'
  final String status; // present, sick, isolated, sold, dead
  final DateTime? birthDate;
  final double? weightKg;
  final double? minBreedingWeightKg; // from breed data, if known
  final bool pregnant;
  final DateTime? lastKindling;
  final int matingsLast7Days;
  final int consecutiveFailed;
  const AnimalSnapshot({
    required this.id,
    required this.sex,
    required this.status,
    this.birthDate,
    this.weightKg,
    this.minBreedingWeightKg,
    this.pregnant = false,
    this.lastKindling,
    this.matingsLast7Days = 0,
    this.consecutiveFailed = 0,
  });
}

class MatingChecker {
  final ReproParams p;
  const MatingChecker([this.p = const ReproParams()]);

  List<CompatibilityIssue> check({
    required AnimalSnapshot doe,
    required AnimalSnapshot buck,
    required double offspringF,
    required double pedigreeCompleteness,
    required DateTime date,
  }) {
    final out = <CompatibilityIssue>[];
    if (doe.sex != 'F') {
      out.add(const CompatibilityIssue(CheckLevel.block, 'doe_sex',
          'الحيوان المختار كأنثى ليس أنثى', 'Selected doe is not female'));
    }
    if (buck.sex != 'M') {
      out.add(const CompatibilityIssue(CheckLevel.block, 'buck_sex',
          'الحيوان المختار كذكر ليس ذكراً', 'Selected buck is not male'));
    }
    for (final a in [doe, buck]) {
      if (a.status != 'present') {
        out.add(CompatibilityIssue(CheckLevel.block, 'status_${a.id}',
            'الحيوان #${a.id} حالته (${a.status}) — لا يُزاوج',
            'Animal #${a.id} status is ${a.status} — do not mate'));
      }
    }
    void ageCheck(AnimalSnapshot a, int minDays, String who) {
      if (a.birthDate == null) {
        out.add(CompatibilityIssue(CheckLevel.warning, 'age_unknown_$who',
            'تاريخ ميلاد $who غير مسجل — لا يمكن التحقق من العمر',
            '$who birth date unknown — age cannot be verified'));
        return;
      }
      final age = daysBetween(a.birthDate!, date);
      if (age < minDays) {
        out.add(CompatibilityIssue(CheckLevel.block, 'age_$who',
            'عمر $who $age يوماً أقل من الحد الأدنى $minDays',
            '$who age $age d is below minimum $minDays d'));
      }
    }

    ageCheck(doe, p.minDoeAgeDays, 'الأنثى/doe');
    ageCheck(buck, p.minBuckAgeDays, 'الذكر/buck');
    if (buck.birthDate != null &&
        daysBetween(buck.birthDate!, date) > p.buckMaxAgeYears * 365) {
      out.add(CompatibilityIssue(CheckLevel.warning, 'buck_old',
          'عمر الذكر يتجاوز ${p.buckMaxAgeYears} سنوات — قد تنخفض جودة السائل المنوي',
          'Buck older than ${p.buckMaxAgeYears} years — semen quality may decline'));
    }
    for (final a in [doe, buck]) {
      if (a.weightKg != null &&
          a.minBreedingWeightKg != null &&
          a.weightKg! < a.minBreedingWeightKg!) {
        out.add(CompatibilityIssue(CheckLevel.warning, 'weight_${a.id}',
            'وزن #${a.id} (${a.weightKg} كغ) أقل من الحد المحدد ${a.minBreedingWeightKg} كغ',
            '#${a.id} weight ${a.weightKg} kg below set minimum ${a.minBreedingWeightKg} kg'));
      }
      if (a.weightKg == null) {
        out.add(CompatibilityIssue(CheckLevel.warning, 'weight_unknown_${a.id}',
            'لا يوجد وزن مسجل للحيوان #${a.id}', 'No weight recorded for #${a.id}'));
      }
    }
    if (doe.pregnant) {
      out.add(const CompatibilityIssue(CheckLevel.block, 'pregnant',
          'الأنثى مسجلة حاملاً أو بانتظار فحص الحمل',
          'Doe is recorded pregnant / awaiting palpation'));
    }
    if (doe.lastKindling != null) {
      final since = daysBetween(doe.lastKindling!, date);
      if (since < p.rebreedAfterKindlingDays) {
        out.add(CompatibilityIssue(CheckLevel.warning, 'rebreed_early',
            'مضى $since يوماً فقط على الولادة (الحد ${p.rebreedAfterKindlingDays})',
            'Only $since d since kindling (setting ${p.rebreedAfterKindlingDays})'));
      }
    }
    if (buck.matingsLast7Days >= p.maxBuckMatingsPer7Days) {
      out.add(CompatibilityIssue(CheckLevel.warning, 'buck_overuse',
          'استُخدم الذكر ${buck.matingsLast7Days} مرات خلال 7 أيام',
          'Buck used ${buck.matingsLast7Days} times in 7 days'));
    }
    if (offspringF > p.maxOffspringInbreeding) {
      out.add(CompatibilityIssue(CheckLevel.block, 'inbreeding',
          'معامل القرابة للمواليد ${(offspringF * 100).toStringAsFixed(2)}% يتجاوز الحد ${(p.maxOffspringInbreeding * 100).toStringAsFixed(2)}%',
          'Offspring inbreeding ${(offspringF * 100).toStringAsFixed(2)}% exceeds limit'));
    }
    if (pedigreeCompleteness < 0.5) {
      out.add(CompatibilityIssue(CheckLevel.warning, 'pedigree_incomplete',
          'سجل النسب غير مكتمل (${(pedigreeCompleteness * 100).round()}%) — معامل القرابة قد يكون أقل من الحقيقي',
          'Pedigree incomplete — inbreeding may be underestimated'));
    }
    for (final a in [doe, buck]) {
      if (a.consecutiveFailed >= p.failedMatingsBeforeReview) {
        out.add(CompatibilityIssue(CheckLevel.warning, 'fertility_${a.id}',
            '#${a.id}: ${a.consecutiveFailed} تلقيحات فاشلة متتالية — يُنصح بتقييم الخصوبة',
            '#${a.id}: ${a.consecutiveFailed} consecutive failed matings — review fertility'));
      }
    }
    return out;
  }
}
