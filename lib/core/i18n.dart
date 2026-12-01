import 'package:flutter/widgets.dart';

/// Lightweight bilingual helper: every UI string is written once in Arabic
/// and once in English at the call site — `context.tr('عربي', 'English')`.
/// No code generation is needed and no string can be left untranslated.
extension Tr on BuildContext {
  bool get isAr => Localizations.localeOf(this).languageCode == 'ar';
  String tr(String ar, String en) => isAr ? ar : en;
}

class Labels {
  static const status = {
    'present': ['موجود', 'Present'],
    'sick': ['مريض', 'Sick'],
    'isolated': ['معزول', 'Isolated'],
    'sold': ['مباع', 'Sold'],
    'dead': ['نافق', 'Dead'],
  };
  static const production = {
    'none': ['غير محدد', 'None'],
    'breeding': ['تربية', 'Breeding'],
    'pregnant': ['حامل', 'Pregnant'],
    'lactating': ['مرضعة', 'Lactating'],
    'resting': ['راحة', 'Resting'],
    'kit': ['رضيع', 'Kit'],
    'weaned': ['مفطوم', 'Weaned'],
    'fattening': ['تسمين', 'Fattening'],
    'replacement': ['إحلال', 'Replacement'],
  };
  static const sex = {
    'M': ['ذكر', 'Male'],
    'F': ['أنثى', 'Female'],
  };
  static const severity = {
    'info': ['معلومة', 'Info'],
    'low': ['منخفضة', 'Low'],
    'medium': ['متوسطة', 'Medium'],
    'high': ['عالية', 'High'],
    'critical': ['حرجة', 'Critical'],
  };
  static const incidentStatus = {
    'open': ['مفتوحة', 'Open'],
    'corrected': ['تم التصحيح — بانتظار التحقق', 'Corrected — awaiting check'],
    'rechecking': ['قيد إعادة الفحص', 'Re-checking'],
    'resolved': ['محلولة (تم التحقق)', 'Resolved (verified)'],
    'overridden': ['استُكملت بتجاوز من المستخدم', 'Continued by user override'],
  };
  static const roles = {
    'owner': ['المالك', 'Owner'],
    'manager': ['مدير', 'Manager'],
    'vet': ['طبيب بيطري', 'Veterinarian'],
    'worker': ['عامل', 'Worker'],
    'viewer': ['مشاهد', 'Viewer'],
  };
  static const section = {
    'breeding': ['أمهات', 'Does'],
    'males': ['ذكور', 'Bucks'],
    'maternity': ['ولادة', 'Maternity'],
    'fattening': ['تسمين', 'Fattening'],
    'quarantine': ['حجر صحي', 'Quarantine'],
    'replacement': ['إحلال', 'Replacement'],
  };

  static String of(Map<String, List<String>> m, String? key, bool ar) {
    if (key == null) return '-';
    final v = m[key];
    if (v == null) return key;
    return ar ? v[0] : v[1];
  }
}

/// Application modules (owner can enable / disable each one).
class Modules {
  static const all = <String, List<String>>{
    'tasks': ['مهام اليوم', "Today's tasks"],
    'quick': ['الوضع السريع للعامل', 'Quick worker mode'],
    'herd': ['إدارة القطيع', 'Herd management'],
    'breeds': ['السلالات', 'Breeds'],
    'breeding': ['التزاوج والتكاثر', 'Mating & reproduction'],
    'genetics': ['الوراثة والانتخاب', 'Genetics & selection'],
    'feed': ['التغذية وتصنيع الأعلاف', 'Nutrition & feed milling'],
    'environment': ['مراقبة البيئة', 'Environment monitoring'],
    'vision': ['الكاميرا والرؤية الحاسوبية', 'Camera & computer vision'],
    'audio': ['تحليل الأصوات', 'Sound analysis'],
    'health': ['التشخيص البيطري والتشريح', 'Veterinary diagnosis & necropsy'],
    'vaccines': ['التحصينات والأدوية', 'Vaccines & medicines'],
    'incidents': ['المراقبة والإرشاد', 'Monitoring & guidance'],
    'design': ['تصميم المزرعة', 'Farm design'],
    'production': ['الإنتاج والتسمين', 'Production & fattening'],
    'finance': ['الإدارة المالية', 'Finance'],
    'business': ['السوق والمبيعات والتخطيط', 'Market, sales & planning'],
    'inventory': ['المخزون والمشتريات', 'Inventory & purchasing'],
    'waste': ['المخلفات والسماد', 'Waste & manure'],
    'contacts': ['دليل الاتصال', 'Contacts'],
    'sync': ['المزامنة بين الأجهزة', 'Device sync'],
    'assistant': ['المساعد الذكي', 'Smart assistant'],
    'reports': ['التقارير', 'Reports'],
  };
}
