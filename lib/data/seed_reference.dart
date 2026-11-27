/// Reference data with explicit provenance.
library;

const faoSource =
    'FAO (Lebas et al., 1997) The Rabbit: Husbandry, Health and Production, Table 21 (89% DM) — after Lebas 1979; Lang 1981';

/// FAO Table 21 recommendations. Only values present in the table are
/// filled. Crude fibre is given as a single figure; it is used as a minimum.
/// NDF/ADF are not in Table 21 and are left empty (user may add).
const seedRequirementProfiles = <Map<String, Object?>>[
  {
    'name': 'أرانب نامية/تسمين (4–12 أسبوع) — Growing 4–12 wk',
    'category': 'fattening',
    'cp_min': 16.0, 'de_min': 2500.0, 'cf_min': 14.0, 'fat_min': 3.0,
    'ca_min': 0.40, 'p_min': 0.30, 'lys_min': 0.65, 'metcys_min': 0.60,
    'daily_intake_g': 120.0, // FAO: 110–130 g/day for fatteners 4–11 wk
    'source': '$faoSource; intake: same chapter (110–130 g/d)',
  },
  {
    'name': 'أم مرضعة مع صغارها — Lactating doe + litter',
    'category': 'lactating',
    'cp_min': 18.0, 'de_min': 2600.0, 'cf_min': 12.0, 'fat_min': 3.0,
    'ca_min': 1.10, 'p_min': 0.80, 'lys_min': 0.75, 'metcys_min': 0.60,
    'daily_intake_g': 365.0, // FAO: 350–380 g/day with litter (weaning 4 wk)
    'source': '$faoSource; intake: 350–380 g/d',
  },
  {
    'name': 'أنثى حامل غير مرضعة — Pregnant, not lactating',
    'category': 'pregnant',
    'cp_min': 16.0, 'de_min': 2500.0, 'cf_min': 14.0, 'fat_min': 3.0,
    'ca_min': 0.80, 'p_min': 0.50,
    'daily_intake_g': null, // not given by source — user must enter
    'source': faoSource,
  },
  {
    'name': 'بالغون في راحة (ذكور، إناث غير منتجة) — Resting adults',
    'category': 'maintenance',
    'cp_min': 13.0, 'de_min': 2200.0, 'cf_min': 15.0, 'fat_min': 3.0,
    'ca_min': 0.40, 'p_min': 0.30,
    'daily_intake_g': 120.0, // FAO: adult maintenance 120 g/day
    'source': '$faoSource; intake: 120 g/d',
  },
  {
    'name': 'خلطة موحدة أمهات + تسمين — Mixed (does + fatteners)',
    'category': 'mixed',
    'cp_min': 17.0, 'de_min': 2500.0, 'cf_min': 14.0, 'fat_min': 3.0,
    'ca_min': 1.10, 'p_min': 0.80, 'lys_min': 0.70, 'metcys_min': 0.60,
    'daily_intake_g': null,
    'source': faoSource,
  },
];

/// Typical feedstuff composition (as-fed). These are APPROXIMATE textbook
/// values entered for convenience and flagged verified = 0. The formulator
/// warns whenever an unverified ingredient is used; replace with your lab
/// analysis or supplier certificate (then tick "verified").
const seedIngredients = <Map<String, Object?>>[
  {'name': 'شعير Barley', 'cp': 11.0, 'de': 3000.0, 'cf': 5.0, 'fat': 1.9, 'ca': 0.06, 'p': 0.35, 'lys': 0.38, 'metcys': 0.38, 'moisture': 11.0, 'max_incl': 0.35},
  {'name': 'قمح Wheat', 'cp': 12.0, 'de': 3100.0, 'cf': 2.6, 'fat': 1.7, 'ca': 0.05, 'p': 0.33, 'lys': 0.33, 'metcys': 0.45, 'moisture': 12.0, 'max_incl': 0.20},
  {'name': 'ذرة Maize', 'cp': 8.5, 'de': 3200.0, 'cf': 2.2, 'fat': 3.7, 'ca': 0.03, 'p': 0.27, 'lys': 0.25, 'metcys': 0.36, 'moisture': 12.0, 'max_incl': 0.20},
  {'name': 'نخالة قمح Wheat bran', 'cp': 15.5, 'de': 2400.0, 'cf': 10.0, 'fat': 3.5, 'ca': 0.13, 'p': 1.00, 'lys': 0.60, 'metcys': 0.55, 'moisture': 12.0, 'max_incl': 0.30},
  {'name': 'برسيم مجفف Alfalfa hay', 'cp': 16.0, 'de': 1900.0, 'cf': 26.0, 'fat': 2.0, 'ca': 1.40, 'p': 0.22, 'lys': 0.70, 'metcys': 0.45, 'moisture': 10.0, 'max_incl': 0.50},
  {'name': 'تبن قمح Wheat straw', 'cp': 3.5, 'de': 900.0, 'cf': 38.0, 'fat': 1.3, 'ca': 0.25, 'p': 0.07, 'lys': 0.10, 'metcys': 0.10, 'moisture': 10.0, 'max_incl': 0.15},
  {'name': 'كسب صويا 44% Soybean meal', 'cp': 44.0, 'de': 3000.0, 'cf': 6.5, 'fat': 1.5, 'ca': 0.30, 'p': 0.62, 'lys': 2.70, 'metcys': 1.30, 'moisture': 11.0, 'max_incl': 0.20},
  {'name': 'كسب عباد الشمس Sunflower meal', 'cp': 30.0, 'de': 2200.0, 'cf': 22.0, 'fat': 1.5, 'ca': 0.35, 'p': 0.95, 'lys': 1.05, 'metcys': 1.20, 'moisture': 10.0, 'max_incl': 0.20},
  {'name': 'حجر جيري Limestone', 'cp': 0.0, 'de': 0.0, 'cf': 0.0, 'fat': 0.0, 'ca': 38.0, 'p': 0.0, 'lys': 0.0, 'metcys': 0.0, 'moisture': 0.0, 'max_incl': 0.02},
  {'name': 'فوسفات ثنائي الكالسيوم DCP', 'cp': 0.0, 'de': 0.0, 'cf': 0.0, 'fat': 0.0, 'ca': 23.0, 'p': 18.0, 'lys': 0.0, 'metcys': 0.0, 'moisture': 0.0, 'max_incl': 0.02},
  {'name': 'ملح Salt', 'cp': 0.0, 'de': 0.0, 'cf': 0.0, 'fat': 0.0, 'ca': 0.0, 'p': 0.0, 'lys': 0.0, 'metcys': 0.0, 'moisture': 0.0, 'min_incl': 0.003, 'max_incl': 0.005},
  {'name': 'بريمكس فيتامينات ومعادن Premix', 'cp': 0.0, 'de': 0.0, 'cf': 0.0, 'fat': 0.0, 'ca': 0.0, 'p': 0.0, 'lys': 0.0, 'metcys': 0.0, 'moisture': 0.0, 'min_incl': 0.005, 'max_incl': 0.005},
];

const ingredientSource =
    'قيم تقريبية نموذجية (جداول تركيب الأعلاف العامة) — غير موثقة؛ استبدلها بتحليل مخبري';

/// Environment thresholds. warn = outside comfort; crit = act now.
const seedThresholds = <Map<String, Object?>>[
  {'param': 'temp_c', 'unit': '°C', 'warn_min': 16.0, 'warn_max': 22.0, 'crit_min': 5.0, 'crit_max': 28.0,
    'source': 'Merck Vet Manual: optimal 61–72°F (16–22°C); critical limits = management defaults (editable)'},
  {'param': 'humidity_pct', 'unit': '%', 'warn_min': 30.0, 'warn_max': 70.0, 'crit_min': 20.0, 'crit_max': 85.0,
    'source': 'Guide for the Care and Use of Laboratory Animals p.44: 30–70%; critical = management defaults'},
  {'param': 'nh3_ppm', 'unit': 'ppm', 'warn_min': null, 'warn_max': 10.0, 'crit_min': null, 'crit_max': 25.0,
    'source': 'Management defaults — verify with local welfare regulation (ammonia predisposes to respiratory disease, Merck)'},
  {'param': 'co2_ppm', 'unit': 'ppm', 'warn_min': null, 'warn_max': 3000.0, 'crit_min': null, 'crit_max': 5000.0,
    'source': 'Management defaults — verify with local regulation'},
  {'param': 'air_speed_ms', 'unit': 'm/s', 'warn_min': null, 'warn_max': null, 'crit_min': null, 'crit_max': null,
    'source': 'No default — set according to your ventilation design'},
  {'param': 'light_lux', 'unit': 'lux', 'warn_min': null, 'warn_max': null, 'crit_min': null, 'crit_max': null,
    'source': 'No default — set according to your lighting programme'},
  {'param': 'water_temp_c', 'unit': '°C', 'warn_min': null, 'warn_max': null, 'crit_min': null, 'crit_max': null,
    'source': 'No default — set by owner'},
];
