/// Central hybrid inference engine — rule-based expert system with weighted
/// evidence over a "fact" map built from every module (environment, feed,
/// water, health records, production, guided examination, necropsy findings,
/// audio / vision measurements and external sensors).
///
/// Every hypothesis shows: the evidence it used, the evidence that argued
/// against it, the data that was missing, alternatives, actions and severity.
/// Scores are a *weight-of-evidence match*, never a probability and never a
/// confirmed diagnosis.
library inference;

import 'dart:convert';

class Condition {
  final String fact;
  final String op; // > >= < <= == != true false in between
  final dynamic value;
  final double weight;
  /// A required condition must be MET for the rule to be supported.
  final bool required;
  const Condition(this.fact, this.op, [this.value, this.weight = 1, this.required = false]);

  static const ops = ['>', '>=', '<', '<=', '==', '!=', 'true', 'false', 'in', 'between'];

  factory Condition.fromJson(Map<String, dynamic> j) => Condition(
        j['fact'] as String,
        j['op'] as String,
        j['value'],
        (j['weight'] as num?)?.toDouble() ?? 1,
        j['required'] == true,
      );

  Map<String, dynamic> toJson() =>
      {'fact': fact, 'op': op, if (value != null) 'value': value, 'weight': weight, if (required) 'required': true};

  /// true / false, or null when the fact is missing or not comparable.
  bool? test(Map<String, dynamic> facts) {
    final f = facts[fact];
    if (f == null) return null;
    switch (op) {
      case 'true':
        return f is bool ? f : null;
      case 'false':
        return f is bool ? !f : null;
      case '==':
        if (f is num && value is num) return (f - (value as num)).abs() < 1e-9;
        return f == value;
      case '!=':
        if (f is num && value is num) return (f - (value as num)).abs() >= 1e-9;
        return f != value;
      case 'in':
        return value is List ? (value as List).contains(f) : null;
    }
    if (f is! num) return null;
    if (op == 'between') {
      final v = value;
      if (v is! List || v.length != 2 || v[0] is! num || v[1] is! num) return null;
      return f >= (v[0] as num) && f <= (v[1] as num);
    }
    final v = value;
    if (v is! num) return null;
    switch (op) {
      case '>':
        return f > v;
      case '>=':
        return f >= v;
      case '<':
        return f < v;
      case '<=':
        return f <= v;
    }
    return null;
  }
}

class Rule {
  final int? id;
  final String code;
  final String nameAr;
  final String nameEn;
  final String severity; // info / low / medium / high / critical
  final List<Condition> conditions;
  final double minScore;
  final String conclusionAr;
  final String conclusionEn;
  final List<String> actionsAr;
  final List<String> actionsEn;
  final List<String> alternativesAr;
  final List<String> alternativesEn;
  final bool urgentVet;
  final bool enabled;
  final String source;
  final int version;

  const Rule({
    this.id,
    required this.code,
    required this.nameAr,
    this.nameEn = '',
    this.severity = 'medium',
    required this.conditions,
    this.minScore = 0.5,
    this.conclusionAr = '',
    this.conclusionEn = '',
    this.actionsAr = const [],
    this.actionsEn = const [],
    this.alternativesAr = const [],
    this.alternativesEn = const [],
    this.urgentVet = false,
    this.enabled = true,
    this.source = '',
    this.version = 1,
  });

  static List<String> _strings(dynamic v) => v is List ? v.map((e) => '$e').toList() : const [];

  /// Builds a rule from a `rules` table row (`body_json` holds conditions etc.).
  /// Throws [FormatException] on malformed definitions.
  factory Rule.fromRow(Map<String, Object?> r) {
    final raw = r['body_json'];
    final body = raw is String && raw.trim().isNotEmpty ? jsonDecode(raw) : const <String, dynamic>{};
    if (body is! Map) throw const FormatException('body_json must be a JSON object');
    final conds = body['conditions'];
    if (conds is! List || conds.isEmpty) throw const FormatException('"conditions" must be a non-empty list');
    final list = <Condition>[];
    for (final c in conds) {
      if (c is! Map || c['fact'] is! String || c['op'] is! String) {
        throw const FormatException('each condition needs "fact" and "op"');
      }
      final cond = Condition.fromJson(Map<String, dynamic>.from(c));
      if (cond.weight <= 0) throw FormatException('weight must be > 0 (${cond.fact})');
      list.add(cond);
    }
    final ms = (body['min_score'] as num?)?.toDouble() ?? 0.5;
    if (ms <= 0 || ms > 1) throw const FormatException('min_score must be in (0, 1]');
    return Rule(
      id: (r['id'] as num?)?.toInt(),
      code: (r['code'] as String?) ?? '',
      nameAr: (r['name_ar'] as String?) ?? '',
      nameEn: (r['name_en'] as String?) ?? '',
      severity: (r['severity'] as String?) ?? 'medium',
      conditions: list,
      minScore: ms,
      conclusionAr: (body['conclusion_ar'] as String?) ?? '',
      conclusionEn: (body['conclusion_en'] as String?) ?? '',
      actionsAr: _strings(body['actions_ar']),
      actionsEn: _strings(body['actions_en']),
      alternativesAr: _strings(body['alternatives_ar']),
      alternativesEn: _strings(body['alternatives_en']),
      urgentVet: body['urgent_vet'] == true,
      enabled: (r['enabled'] as num? ?? 1) == 1,
      source: (r['source'] as String?) ?? '',
      version: (r['version'] as num?)?.toInt() ?? 1,
    );
  }

  double get totalWeight => conditions.fold<double>(0, (s, c) => s + c.weight);
}

class Evidence {
  final Condition condition;
  final dynamic observed;
  const Evidence(this.condition, this.observed);
}

class Hypothesis {
  final Rule rule;
  final List<Evidence> matched;
  final List<Evidence> unmet;
  final List<Condition> missing;
  /// Σ weight(matched) / Σ weight(all conditions).
  final double score;
  /// Σ weight(evaluable) / Σ weight(all) — how much of the rule had data.
  final double coverage;
  const Hypothesis(this.rule, this.matched, this.unmet, this.missing, this.score, this.coverage);

  /// Every `required` condition must be among the matched evidence.
  bool get requiredMet => rule.conditions.where((c) => c.required).every((c) => matched.any((e) => identical(e.condition, c)));

  bool get supported => score >= rule.minScore && requiredMet;

  /// Could reach the threshold if the missing data turned out positive.
  bool get undetermined {
    if (supported || missing.isEmpty) return false;
    // a failed required condition can never be rescued by missing data
    if (rule.conditions.any((c) => c.required && unmet.any((e) => identical(e.condition, c)))) return false;
    final mw = missing.fold<double>(0, (s, c) => s + c.weight);
    final tw = rule.totalWeight;
    return tw > 0 && score + mw / tw >= rule.minScore;
  }

  String strength(bool ar) {
    if (supported && score >= 0.75 && coverage >= 0.75) return ar ? 'اشتباه قوي' : 'Strong suspicion';
    if (supported) return ar ? 'اشتباه' : 'Suspicion';
    if (undetermined) return ar ? 'غير محسوم — بيانات ناقصة' : 'Undetermined — missing data';
    return ar ? 'غير مدعوم' : 'Not supported';
  }
}

const _sevRank = {'info': 0, 'low': 1, 'medium': 2, 'high': 3, 'critical': 4};
int severityRank(String s) => _sevRank[s] ?? 2;

class InferenceEngine {
  final List<Rule> rules;
  const InferenceEngine(this.rules);

  Hypothesis assess(Rule r, Map<String, dynamic> facts) {
    final matched = <Evidence>[], unmet = <Evidence>[];
    final missing = <Condition>[];
    var mw = 0.0, ew = 0.0;
    for (final c in r.conditions) {
      final t = c.test(facts);
      if (t == null) {
        missing.add(c);
      } else {
        ew += c.weight;
        if (t) {
          mw += c.weight;
          matched.add(Evidence(c, facts[c.fact]));
        } else {
          unmet.add(Evidence(c, facts[c.fact]));
        }
      }
    }
    final tw = r.totalWeight;
    return Hypothesis(r, matched, unmet, missing, tw == 0 ? 0 : mw / tw, tw == 0 ? 0 : ew / tw);
  }

  /// Supported hypotheses (score ≥ rule threshold), most severe first.
  List<Hypothesis> evaluate(Map<String, dynamic> facts) {
    final out = <Hypothesis>[];
    for (final r in rules) {
      if (!r.enabled) continue;
      final h = assess(r, facts);
      if (h.supported && h.matched.isNotEmpty) out.add(h);
    }
    _sort(out);
    return out;
  }

  /// Hypotheses that cannot be decided without more data — used to tell the
  /// user exactly which information is missing.
  List<Hypothesis> undetermined(Map<String, dynamic> facts) {
    final out = <Hypothesis>[];
    for (final r in rules) {
      if (!r.enabled) continue;
      final h = assess(r, facts);
      if (h.undetermined && h.matched.isNotEmpty) out.add(h);
    }
    _sort(out);
    return out;
  }

  static void _sort(List<Hypothesis> l) => l.sort((a, b) {
        final s = severityRank(b.rule.severity).compareTo(severityRank(a.rule.severity));
        return s != 0 ? s : b.score.compareTo(a.score);
      });
}

/// Catalogue of facts the app can collect: key → [type, Arabic, English].
/// Types: num (measured value), bool (observed yes/no), sensor (external).
class FactCatalog {
  static const facts = <String, List<String>>{
    // environment (manual entry or external sensors — never the phone itself)
    'temp_c': ['num', 'درجة حرارة الحظيرة °م', 'Barn temperature °C'],
    'humidity_pct': ['num', 'الرطوبة النسبية %', 'Relative humidity %'],
    'nh3_ppm': ['num', 'الأمونيا ppm', 'Ammonia ppm'],
    'co2_ppm': ['num', 'ثاني أكسيد الكربون ppm', 'CO₂ ppm'],
    'water_available': ['bool', 'الماء متوفر في المشارب', 'Water available at drinkers'],
    // records & trends
    'feed_intake_change_pct': ['num', 'تغير استهلاك العلف % (آخر 3 أيام مقابل السابق)', 'Feed intake change % (last 3 d vs before)'],
    'water_intake_change_pct': ['num', 'تغير استهلاك الماء %', 'Water intake change %'],
    'mortality_7d_pct': ['num', 'النفوق خلال 7 أيام %', 'Mortality last 7 days %'],
    'kit_mortality_pct': ['num', 'نفوق المواليد % (60 يوماً)', 'Kit mortality % (60 d)'],
    'multiple_sudden_deaths': ['bool', 'نفوق مفاجئ لأكثر من أرنب خلال يومين', 'Several sudden deaths within 2 days'],
    'age_days': ['num', 'العمر (يوم)', 'Age (days)'],
    'adg_g': ['num', 'الزيادة اليومية في الوزن (غ/يوم)', 'Average daily gain (g/day)'],
    'weight_loss': ['bool', 'نقص الوزن', 'Weight loss'],
    'lactating': ['bool', 'أنثى مرضعة', 'Lactating doe'],
    'vaccinated_rhd': ['bool', 'محصن ضد النزف الفيروسي RHD', 'Vaccinated against RHD'],
    'vaccinated_myxo': ['bool', 'محصن ضد الميكسوماتوز', 'Vaccinated against myxomatosis'],
    // audio / vision measurements (signal properties, human-confirmed labels)
    'audio_sneeze_events_h': ['num', 'أحداث عطس مؤكدة بالمراجعة / ساعة', 'Reviewer-confirmed sneeze events / hour'],
    'activity_drop_pct': ['num', 'انخفاض النشاط بالكاميرا %', 'Camera activity drop %'],
    'resp_rate_bpm': ['num', 'معدل التنفس /دقيقة', 'Respiratory rate /min'],
    // guided examination — general
    'lethargy': ['bool', 'خمول', 'Lethargy'],
    'hunched_posture': ['bool', 'وضعية منحنية/متكورة', 'Hunched posture'],
    'anorexia': ['bool', 'فقدان الشهية', 'Not eating'],
    'fever_suspected': ['bool', 'اشتباه حمى (أذنان ساخنتان مع خمول)', 'Suspected fever'],
    'rapid_breathing': ['bool', 'تنفس سريع / لهاث', 'Rapid breathing / panting'],
    'ears_hot_red': ['bool', 'أذنان ساخنتان محمرتان', 'Hot red ears'],
    'convulsions': ['bool', 'تشنجات', 'Convulsions'],
    // head
    'nasal_discharge': ['bool', 'إفرازات أنفية', 'Nasal discharge'],
    'sneezing': ['bool', 'عطس', 'Sneezing'],
    'eye_discharge': ['bool', 'إفرازات عينية', 'Eye discharge'],
    'eyelid_swelling': ['bool', 'تورم الجفون', 'Swollen eyelids'],
    'epistaxis': ['bool', 'نزف من الأنف', 'Nose bleeding'],
    'drooling': ['bool', 'سيلان اللعاب / بلل الذقن', 'Drooling / wet chin'],
    'selective_eating': ['bool', 'أكل انتقائي / صعوبة المضغ', 'Selective eating / difficulty chewing'],
    'teeth_grinding': ['bool', 'صرير الأسنان', 'Teeth grinding'],
    'head_tilt': ['bool', 'ميلان الرأس', 'Head tilt'],
    // ears, skin, feet
    'head_shaking': ['bool', 'هز الرأس وحك الأذن', 'Head shaking / ear scratching'],
    'ear_crusts': ['bool', 'قشور بنية داخل الأذن', 'Brown crusts inside the ear'],
    'skin_crusts': ['bool', 'قشور جلدية', 'Skin crusts'],
    'alopecia': ['bool', 'تساقط الشعر', 'Hair loss'],
    'itching': ['bool', 'حكة', 'Itching'],
    'skin_nodules': ['bool', 'عقيدات / تورمات جلدية', 'Skin nodules / swellings'],
    'visible_wound': ['bool', 'جرح ظاهر', 'Visible wound'],
    'sore_hocks': ['bool', 'تقرحات باطن القدم', 'Sore hocks'],
    'genital_swelling': ['bool', 'تورم الأعضاء التناسلية', 'Genital swelling'],
    'jaundice': ['bool', 'اصفرار الأغشية', 'Jaundice'],
    // digestive
    'diarrhea': ['bool', 'إسهال', 'Diarrhoea'],
    'perineal_soiling': ['bool', 'اتساخ منطقة الشرج بالبراز', 'Faecal soiling of the perineum'],
    'no_feces': ['bool', 'لا يوجد براز', 'No droppings'],
    'small_feces': ['bool', 'براز صغير / قليل', 'Small / few droppings'],
    'abdominal_distension': ['bool', 'انتفاخ البطن', 'Abdominal distension'],
    'pot_belly': ['bool', 'بطن منتفخ مع هزال', 'Pot belly with emaciation'],
    'recent_feed_change': ['bool', 'تغيير حديث في العلف', 'Recent feed change'],
    // reproductive
    'hot_swollen_mammary': ['bool', 'ضرع ساخن متورم', 'Hot swollen mammary gland'],
    // necropsy findings (recorded by a qualified person)
    'nec_lung_hemorrhage': ['bool', 'تشريح: نزف رئوي', 'Necropsy: lung haemorrhage'],
    'nec_lung_consolidation': ['bool', 'تشريح: تكبد/تصلب الرئة', 'Necropsy: lung consolidation'],
    'nec_trachea_froth': ['bool', 'تشريح: رغوة دموية في القصبة', 'Necropsy: bloody froth in trachea'],
    'nec_liver_white_nodules': ['bool', 'تشريح: عقيدات بيضاء في الكبد', 'Necropsy: white liver nodules'],
    'nec_liver_pale_necrotic': ['bool', 'تشريح: كبد شاحب متنخر', 'Necropsy: pale necrotic liver'],
    'nec_stomach_trichobezoar': ['bool', 'تشريح: كتلة شعر في المعدة', 'Necropsy: trichobezoar'],
    'nec_intestine_thickened': ['bool', 'تشريح: جدار أمعاء متثخن', 'Necropsy: thickened intestinal wall'],
    'nec_cecum_impaction': ['bool', 'تشريح: انحشار الأعور', 'Necropsy: caecal impaction'],
    'nec_cecum_gas_fluid': ['bool', 'تشريح: غازات وسوائل في الأعور', 'Necropsy: caecal gas / fluid'],
    'nec_spleen_enlarged': ['bool', 'تشريح: تضخم الطحال', 'Necropsy: enlarged spleen'],
    'nec_uterus_abnormal': ['bool', 'تشريح: تغيرات في الرحم', 'Necropsy: uterine changes'],
  };
}
