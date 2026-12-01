import 'package:flutter/material.dart';

import '../core/i18n.dart';
import 'widgets/entity.dart';

const _src = FieldSpec('source', 'المصدر العلمي/المرجع', 'Source / reference', type: FType.multiline);

class Specs {
  static final breeds = EntitySpec(
    table: 'breeds',
    titleAr: 'السلالات',
    titleEn: 'Breeds',
    titleField: 'name_ar',
    orderBy: 'id',
    icon: Icons.pets,
    subtitle: (r, ar) =>
        '${r['name_en'] ?? ''} • ${r['origin'] ?? ''}${r['verified'] == 1 ? '' : (ar ? ' • بيانات غير مكتملة' : ' • incomplete data')}',
    fields: const [
      FieldSpec('name_ar', 'الاسم العربي', 'Arabic name', required: true),
      FieldSpec('name_en', 'الاسم الإنجليزي', 'English name'),
      FieldSpec('origin', 'بلد المنشأ', 'Origin'),
      FieldSpec('genetics', 'الخصائص الوراثية', 'Genetic traits', type: FType.multiline),
      FieldSpec('birth_weight_g', 'وزن الميلاد (غ)', 'Birth weight (g)', type: FType.number, min: 0),
      FieldSpec('weaning_weight_kg', 'وزن الفطام (كغ)', 'Weaning weight (kg)', type: FType.number, min: 0),
      FieldSpec('weight_8w_kg', 'الوزن بعمر 8 أسابيع (كغ)', 'Weight 8 wk (kg)', type: FType.number, min: 0),
      FieldSpec('weight_12w_kg', 'الوزن بعمر 12 أسبوعاً (كغ)', 'Weight 12 wk (kg)', type: FType.number, min: 0),
      FieldSpec('adult_male_min_kg', 'وزن الذكر البالغ — أدنى (كغ)', 'Adult buck min (kg)', type: FType.number, min: 0),
      FieldSpec('adult_male_max_kg', 'وزن الذكر البالغ — أعلى (كغ)', 'Adult buck max (kg)', type: FType.number, min: 0),
      FieldSpec('adult_female_min_kg', 'وزن الأنثى البالغة — أدنى (كغ)', 'Adult doe min (kg)', type: FType.number, min: 0),
      FieldSpec('adult_female_max_kg', 'وزن الأنثى البالغة — أعلى (كغ)', 'Adult doe max (kg)', type: FType.number, min: 0),
      FieldSpec('maturity_months', 'عمر النضج الجنسي (شهر)', 'Sexual maturity (months)'),
      FieldSpec('breeding_age_months', 'العمر المناسب للتزاوج (شهر)', 'Breeding age (months)', type: FType.number, min: 0),
      FieldSpec('litter_size_avg', 'متوسط عدد المواليد', 'Average litter size', type: FType.number, min: 0),
      FieldSpec('growth_rate_g_day', 'معدل النمو (غ/يوم)', 'Growth rate (g/day)', type: FType.number),
      FieldSpec('fcr', 'معدل التحويل الغذائي', 'Feed conversion ratio', type: FType.number, min: 0),
      FieldSpec('feed_intake_g_day', 'استهلاك العلف (غ/يوم)', 'Feed intake (g/day)', type: FType.number, min: 0),
      FieldSpec('heat_tolerance', 'تحمل الحرارة', 'Heat tolerance'),
      FieldSpec('cold_tolerance', 'تحمل البرودة', 'Cold tolerance'),
      FieldSpec('production_traits', 'الخصائص الإنتاجية', 'Production traits', type: FType.multiline),
      FieldSpec('strengths', 'نقاط القوة', 'Strengths', type: FType.multiline),
      FieldSpec('weaknesses', 'نقاط الضعف', 'Weaknesses', type: FType.multiline),
      FieldSpec('common_diseases', 'الأمراض الشائعة', 'Common diseases', type: FType.multiline),
      FieldSpec('economics', 'الجدوى الاقتصادية', 'Economics', type: FType.multiline),
      _src,
      FieldSpec('verified', 'البيانات موثقة بمصدر', 'Data verified against source', type: FType.check),
    ],
  );

  static final ingredients = EntitySpec(
    table: 'ingredients',
    titleAr: 'المواد الخام',
    titleEn: 'Feed ingredients',
    titleField: 'name',
    orderBy: 'name',
    icon: Icons.grass,
    subtitle: (r, ar) =>
        '${ar ? 'سعر' : 'Price'}: ${r['price_per_kg'] ?? '-'} • CP ${r['cp'] ?? '?'}% • DE ${r['de'] ?? '?'} • CF ${r['cf'] ?? '?'}%'
        '${r['verified'] == 1 ? '' : (ar ? ' • غير موثقة' : ' • unverified')}',
    fields: const [
      FieldSpec('name', 'الاسم', 'Name', required: true),
      FieldSpec('price_per_kg', 'سعر الكيلوغرام', 'Price per kg', type: FType.number, min: 0, required: true),
      FieldSpec('cp', 'البروتين الخام %', 'Crude protein %', type: FType.number, min: 0, max: 100),
      FieldSpec('de', 'الطاقة المهضومة kcal/kg', 'Digestible energy kcal/kg', type: FType.number, min: 0),
      FieldSpec('cf', 'الألياف الخام %', 'Crude fibre %', type: FType.number, min: 0, max: 100),
      FieldSpec('ndf', 'NDF %', 'NDF %', type: FType.number, min: 0, max: 100),
      FieldSpec('adf', 'ADF %', 'ADF %', type: FType.number, min: 0, max: 100),
      FieldSpec('fat', 'الدهون %', 'Fat %', type: FType.number, min: 0, max: 100),
      FieldSpec('moisture', 'الرطوبة %', 'Moisture %', type: FType.number, min: 0, max: 100),
      FieldSpec('ca', 'الكالسيوم %', 'Calcium %', type: FType.number, min: 0, max: 100),
      FieldSpec('p', 'الفوسفور %', 'Phosphorus %', type: FType.number, min: 0, max: 100),
      FieldSpec('lys', 'ليسين %', 'Lysine %', type: FType.number, min: 0, max: 100),
      FieldSpec('metcys', 'ميثيونين+سيستين %', 'Met+Cys %', type: FType.number, min: 0, max: 100),
      FieldSpec('min_incl', 'أدنى نسبة إدخال (0–1)', 'Min inclusion (0–1)', type: FType.number, min: 0, max: 1),
      FieldSpec('max_incl', 'أقصى نسبة إدخال آمنة (0–1)', 'Max safe inclusion (0–1)', type: FType.number, min: 0, max: 1),
      FieldSpec('stock_kg', 'الكمية المتوفرة (كغ)', 'Stock (kg)', type: FType.number, min: 0),
      _src,
      FieldSpec('verified', 'القيم من تحليل مخبري/شهادة مورد', 'Values from lab analysis / certificate', type: FType.check),
    ],
  );

  static final requirements = EntitySpec(
    table: 'requirement_profiles',
    titleAr: 'الاحتياجات الغذائية',
    titleEn: 'Nutrient requirements',
    titleField: 'name',
    orderBy: 'id',
    ownerOnlyEdit: true,
    icon: Icons.science,
    subtitle: (r, ar) => 'CP≥${r['cp_min'] ?? '-'} • DE≥${r['de_min'] ?? '-'} • CF≥${r['cf_min'] ?? '-'}',
    fields: const [
      FieldSpec('name', 'الاسم', 'Name', required: true),
      FieldSpec('category', 'الفئة', 'Category', type: FType.choice, choices: {
        'fattening': ['تسمين', 'Fattening'],
        'lactating': ['مرضعة', 'Lactating'],
        'pregnant': ['حامل', 'Pregnant'],
        'maintenance': ['صيانة/ذكور', 'Maintenance/bucks'],
        'weaned': ['مفطوم', 'Weaned'],
        'mixed': ['موحدة', 'Mixed'],
      }),
      FieldSpec('cp_min', 'بروتين أدنى %', 'CP min %', type: FType.number),
      FieldSpec('cp_max', 'بروتين أعلى %', 'CP max %', type: FType.number),
      FieldSpec('de_min', 'طاقة أدنى kcal/kg', 'DE min', type: FType.number),
      FieldSpec('de_max', 'طاقة أعلى kcal/kg', 'DE max', type: FType.number),
      FieldSpec('cf_min', 'ألياف أدنى %', 'CF min %', type: FType.number),
      FieldSpec('cf_max', 'ألياف أعلى %', 'CF max %', type: FType.number),
      FieldSpec('ndf_min', 'NDF أدنى %', 'NDF min %', type: FType.number),
      FieldSpec('ndf_max', 'NDF أعلى %', 'NDF max %', type: FType.number),
      FieldSpec('adf_min', 'ADF أدنى %', 'ADF min %', type: FType.number),
      FieldSpec('adf_max', 'ADF أعلى %', 'ADF max %', type: FType.number),
      FieldSpec('fat_min', 'دهون أدنى %', 'Fat min %', type: FType.number),
      FieldSpec('fat_max', 'دهون أعلى %', 'Fat max %', type: FType.number),
      FieldSpec('ca_min', 'كالسيوم أدنى %', 'Ca min %', type: FType.number),
      FieldSpec('ca_max', 'كالسيوم أعلى %', 'Ca max %', type: FType.number),
      FieldSpec('p_min', 'فوسفور أدنى %', 'P min %', type: FType.number),
      FieldSpec('p_max', 'فوسفور أعلى %', 'P max %', type: FType.number),
      FieldSpec('lys_min', 'ليسين أدنى %', 'Lys min %', type: FType.number),
      FieldSpec('metcys_min', 'ميثيونين+سيستين أدنى %', 'Met+Cys min %', type: FType.number),
      FieldSpec('daily_intake_g', 'الاستهلاك اليومي (غ/رأس)', 'Daily intake (g/head)', type: FType.number, min: 0),
      _src,
    ],
  );

  static final cages = EntitySpec(
    table: 'cages',
    titleAr: 'الأقفاص',
    titleEn: 'Cages',
    titleField: 'code',
    farmScoped: true,
    orderBy: 'code',
    icon: Icons.grid_view,
    subtitle: (r, ar) => '${Labels.of(Labels.section, r['section'] as String?, ar)} • ${ar ? 'السعة' : 'Capacity'} ${r['capacity'] ?? 1}',
    fields: const [
      FieldSpec('code', 'رقم القفص', 'Cage code', required: true),
      FieldSpec('section', 'القسم', 'Section', type: FType.choice, choices: Labels.section),
      FieldSpec('capacity', 'السعة (رأس)', 'Capacity (head)', type: FType.integer, min: 1, required: true),
      FieldSpec('length_cm', 'الطول (سم)', 'Length (cm)', type: FType.number, min: 0),
      FieldSpec('width_cm', 'العرض (سم)', 'Width (cm)', type: FType.number, min: 0),
      FieldSpec('notes', 'ملاحظات', 'Notes', type: FType.multiline),
    ],
  );

  static final diseases = EntitySpec(
    table: 'diseases',
    titleAr: 'الموسوعة البيطرية',
    titleEn: 'Veterinary encyclopedia',
    titleField: 'name_ar',
    orderBy: 'name_ar',
    ownerOnlyEdit: true,
    icon: Icons.local_hospital,
    subtitle: (r, ar) => '${r['name_en'] ?? ''} • ${r['category'] ?? ''}',
    fields: const [
      FieldSpec('name_ar', 'الاسم', 'Name (Arabic)', required: true),
      FieldSpec('name_en', 'الاسم الإنجليزي', 'English name'),
      FieldSpec('category', 'التصنيف', 'Category'),
      FieldSpec('definition', 'التعريف', 'Definition', type: FType.multiline),
      FieldSpec('causes', 'الأسباب', 'Causes', type: FType.multiline),
      FieldSpec('agent', 'المسبب المرضي', 'Agent', type: FType.multiline),
      FieldSpec('transmission', 'طرق الانتقال', 'Transmission', type: FType.multiline),
      FieldSpec('symptoms', 'الأعراض', 'Signs', type: FType.multiline),
      FieldSpec('risk_factors', 'عوامل الخطورة', 'Risk factors', type: FType.multiline),
      FieldSpec('differential', 'التشخيص التفريقي', 'Differential diagnosis', type: FType.multiline),
      FieldSpec('tests', 'الفحوصات اللازمة', 'Tests', type: FType.multiline),
      FieldSpec('prevention', 'الوقاية', 'Prevention', type: FType.multiline),
      FieldSpec('first_aid', 'الإجراءات الأولية الآمنة', 'Safe first steps', type: FType.multiline),
      FieldSpec('urgent_vet', 'متى يجب التواصل العاجل مع البيطري', 'When to call the vet urgently', type: FType.multiline),
      FieldSpec('isolation', 'العزل والسلامة الحيوية', 'Isolation & biosecurity', type: FType.multiline),
      FieldSpec('treatment_options', 'الخيارات العلاجية (بإشراف بيطري)', 'Treatment options (vet only)', type: FType.multiline),
      FieldSpec('refs', 'المراجع العلمية', 'References', type: FType.multiline),
    ],
  );

  static final thresholds = EntitySpec(
    table: 'env_thresholds',
    titleAr: 'الحدود البيئية',
    titleEn: 'Environmental limits',
    titleField: 'param',
    orderBy: 'id',
    ownerOnlyEdit: true,
    icon: Icons.tune,
    subtitle: (r, ar) =>
        '${ar ? 'تنبيه' : 'warn'} ${r['warn_min'] ?? '–'}…${r['warn_max'] ?? '–'} • ${ar ? 'حرج' : 'crit'} ${r['crit_min'] ?? '–'}…${r['crit_max'] ?? '–'} ${r['unit'] ?? ''}',
    fields: const [
      FieldSpec('param', 'المعامل', 'Parameter', required: true),
      FieldSpec('unit', 'الوحدة', 'Unit'),
      FieldSpec('warn_min', 'تنبيه — أدنى', 'Warn min', type: FType.number),
      FieldSpec('warn_max', 'تنبيه — أعلى', 'Warn max', type: FType.number),
      FieldSpec('crit_min', 'حرج — أدنى', 'Critical min', type: FType.number),
      FieldSpec('crit_max', 'حرج — أعلى', 'Critical max', type: FType.number),
      _src,
    ],
  );

  static final contacts = EntitySpec(
    table: 'contacts',
    titleAr: 'دليل الاتصال',
    titleEn: 'Contacts',
    titleField: 'name',
    orderBy: 'name',
    icon: Icons.contact_phone,
    subtitle: (r, ar) => '${Labels.of(contactCategories, r['category'] as String?, ar)} • ${r['phone'] ?? ''}',
    fields: const [
      FieldSpec('name', 'الاسم', 'Name', required: true),
      FieldSpec('category', 'الفئة', 'Category', type: FType.choice, choices: contactCategories, required: true),
      FieldSpec('phone', 'الهاتف', 'Phone'),
      FieldSpec('email', 'البريد الإلكتروني', 'Email'),
      FieldSpec('address', 'العنوان', 'Address'),
      FieldSpec('notes', 'ملاحظات', 'Notes', type: FType.multiline),
    ],
  );

  static const contactCategories = {
    'vet': ['طبيب بيطري', 'Veterinarian'],
    'clinic': ['عيادة بيطرية', 'Vet clinic'],
    'trader': ['تاجر أرانب', 'Rabbit trader'],
    'feed': ['موزع أعلاف', 'Feed distributor'],
    'pharma': ['شركة أدوية', 'Pharma company'],
    'vaccine': ['شركة لقاحات', 'Vaccine company'],
    'import': ['شركة استيراد', 'Importer'],
    'breed_supplier': ['مورد سلالات', 'Breed supplier'],
    'cage_maker': ['مصنع أقفاص', 'Cage manufacturer'],
    'equipment': ['مورد معدات', 'Equipment supplier'],
    'sensors': ['شركة حساسات', 'Sensor company'],
    'slaughter': ['مسلخ', 'Slaughterhouse'],
    'buyer': ['مشترٍ/مستهلك', 'Buyer / consumer'],
    'other': ['أخرى', 'Other'],
  };

  static const inventoryCategories = {
    'feed': ['أعلاف جاهزة', 'Feed'],
    'raw': ['مواد خام', 'Raw materials'],
    'medicine': ['أدوية', 'Medicines'],
    'vaccine': ['لقاحات', 'Vaccines'],
    'equipment': ['معدات', 'Equipment'],
    'cages': ['أقفاص', 'Cages'],
    'spares': ['قطع غيار', 'Spare parts'],
    'cleaning': ['تنظيف وتعقيم', 'Cleaning & disinfection'],
    'other': ['أخرى', 'Other'],
  };

  static final inventory = EntitySpec(
    table: 'inventory_items',
    titleAr: 'المخزون',
    titleEn: 'Inventory',
    titleField: 'name',
    farmScoped: true,
    orderBy: 'name',
    icon: Icons.inventory_2,
    subtitle: (r, ar) =>
        '${Labels.of(inventoryCategories, r['category'] as String?, ar)} • ${r['qty'] ?? 0} ${r['unit'] ?? ''}${r['expiry'] != null ? ' • ${ar ? 'ينتهي' : 'exp'} ${r['expiry']}' : ''}',
    fields: const [
      FieldSpec('name', 'الصنف', 'Item', required: true),
      FieldSpec('category', 'الفئة', 'Category', type: FType.choice, choices: inventoryCategories, required: true),
      FieldSpec('unit', 'الوحدة', 'Unit', hintAr: 'كغ للأعلاف', hintEn: 'kg for feed'),
      FieldSpec('qty', 'الكمية الحالية', 'Current quantity', type: FType.number, required: true),
      FieldSpec('min_qty', 'حد التنبيه', 'Alert threshold', type: FType.number, min: 0),
      FieldSpec('expiry', 'تاريخ انتهاء الصلاحية', 'Expiry date', type: FType.date),
      FieldSpec('cost_per_unit', 'تكلفة الوحدة', 'Unit cost', type: FType.number, min: 0),
      FieldSpec('location', 'مكان التخزين', 'Storage location'),
      FieldSpec('notes', 'ملاحظات', 'Notes', type: FType.multiline),
    ],
  );

  static final products = EntitySpec(
    table: 'products',
    titleAr: 'اللقاحات والأدوية',
    titleEn: 'Vaccines & medicines',
    titleField: 'name',
    orderBy: 'name',
    icon: Icons.vaccines,
    subtitle: (r, ar) => '${r['type'] == 'vaccine' ? (ar ? 'لقاح' : 'Vaccine') : (ar ? 'دواء' : 'Medicine')} • ${r['target_diseases'] ?? ''} • ${ar ? 'تشغيلة' : 'batch'} ${r['batch'] ?? '-'}',
    fields: const [
      FieldSpec('name', 'الاسم التجاري', 'Product name', required: true),
      FieldSpec('type', 'النوع', 'Type', type: FType.choice, required: true, choices: {
        'vaccine': ['لقاح', 'Vaccine'],
        'medicine': ['دواء', 'Medicine'],
        'supplement': ['مكمل', 'Supplement'],
        'disinfectant': ['مطهر', 'Disinfectant'],
      }),
      FieldSpec('target_diseases', 'الأمراض المستهدفة', 'Target diseases', hintAr: 'مثال: RHD1, RHD2, Myxomatosis', hintEn: 'e.g. RHD1, RHD2, Myxomatosis'),
      FieldSpec('manufacturer', 'الشركة المصنعة', 'Manufacturer'),
      FieldSpec('batch', 'رقم التشغيلة', 'Batch number'),
      FieldSpec('expiry', 'تاريخ الانتهاء', 'Expiry', type: FType.date),
      FieldSpec('storage', 'ظروف التخزين', 'Storage conditions', hintAr: 'حسب نشرة المصنع', hintEn: 'per manufacturer leaflet'),
      FieldSpec('withdrawal_days', 'فترة السحب قبل التسويق (يوم)', 'Withdrawal period (days)', type: FType.integer, min: 0,
          hintAr: 'من نشرة المنتج/البيطري', hintEn: 'from label / vet'),
      FieldSpec('stock_qty', 'الكمية بالمخزون', 'Stock quantity', type: FType.number, min: 0),
      FieldSpec('unit', 'الوحدة', 'Unit'),
      FieldSpec('notes', 'ملاحظات', 'Notes', type: FType.multiline),
    ],
  );

  static final schedules = EntitySpec(
    table: 'vaccine_schedules',
    titleAr: 'جداول التحصين',
    titleEn: 'Vaccination schedules',
    titleField: 'name',
    orderBy: 'id',
    icon: Icons.event_repeat,
    subtitle: (r, ar) =>
        '${ar ? 'أول جرعة بعمر' : 'First dose at'} ${r['first_dose_age_days'] ?? '-'} ${ar ? 'يوم' : 'd'} • ${ar ? 'معزز كل' : 'booster every'} ${r['booster_interval_days'] ?? '-'} • ${r['country'] ?? ''}',
    fields: const [
      FieldSpec('name', 'اسم الجدول', 'Schedule name', required: true),
      FieldSpec('product_id', 'المنتج', 'Product', type: FType.ref, refTable: 'products', refLabel: 'name', refWhere: "type = 'vaccine'"),
      FieldSpec('first_dose_age_days', 'عمر الجرعة الأولى (يوم)', 'First dose age (days)', type: FType.integer, min: 0),
      FieldSpec('booster_interval_days', 'الفاصل للجرعة المعززة (يوم)', 'Booster interval (days)', type: FType.integer, min: 0),
      FieldSpec('country', 'الدولة', 'Country'),
      FieldSpec('prescribed_by', 'معتمد من (البيطري)', 'Approved by (vet)', required: true),
      FieldSpec('notes', 'ملاحظات وتعليمات المصنع', 'Notes / manufacturer instructions', type: FType.multiline),
    ],
  );

  static const txnCategories = {
    'capital': ['رأس المال', 'Capital'],
    'animals': ['شراء أرانب', 'Animal purchase'],
    'cages': ['أقفاص', 'Cages'],
    'feed': ['أعلاف', 'Feed'],
    'vet': ['أدوية وتحصينات', 'Vet & vaccines'],
    'labour': ['عمالة', 'Labour'],
    'utilities': ['كهرباء ومياه', 'Electricity & water'],
    'maintenance': ['صيانة', 'Maintenance'],
    'transport': ['نقل', 'Transport'],
    'daily': ['مصاريف يومية', 'Daily expenses'],
    'sales_live': ['مبيعات أرانب حية', 'Live rabbit sales'],
    'sales_meat': ['مبيعات لحم', 'Meat sales'],
    'sales_breeding': ['مبيعات تربية', 'Breeding stock sales'],
    'manure': ['سماد', 'Manure'],
    'other': ['أخرى', 'Other'],
  };

  static final transactions = EntitySpec(
    table: 'transactions',
    titleAr: 'المعاملات المالية',
    titleEn: 'Transactions',
    titleField: 'description',
    farmScoped: true,
    orderBy: 'date DESC',
    icon: Icons.receipt_long,
    subtitle: (r, ar) =>
        '${r['date']} • ${r['type'] == 'income' ? (ar ? 'إيراد' : 'Income') : (ar ? 'مصروف' : 'Expense')} • ${Labels.of(txnCategories, r['category'] as String?, ar)} • ${r['amount']} ${r['currency'] ?? ''}${r['is_debt'] == 1 && r['paid'] != 1 ? (ar ? ' • دين غير مسدد' : ' • unpaid debt') : ''}',
    fields: const [
      FieldSpec('date', 'التاريخ', 'Date', type: FType.date, required: true),
      FieldSpec('type', 'النوع', 'Type', type: FType.choice, required: true, choices: {
        'income': ['إيراد', 'Income'],
        'expense': ['مصروف', 'Expense'],
      }),
      FieldSpec('category', 'البند', 'Category', type: FType.choice, choices: txnCategories, required: true),
      FieldSpec('amount', 'المبلغ', 'Amount', type: FType.number, min: 0, required: true),
      FieldSpec('currency', 'العملة', 'Currency', type: FType.choice, choices: currencies),
      FieldSpec('description', 'الوصف', 'Description', required: true),
      FieldSpec('counterparty', 'الطرف الآخر', 'Counterparty'),
      FieldSpec('qty', 'العدد (رأس)', 'Quantity (head)', type: FType.number, min: 0),
      FieldSpec('kg', 'الوزن (كغ)', 'Weight (kg)', type: FType.number, min: 0),
      FieldSpec('is_debt', 'دين (آجل)', 'Debt / on credit', type: FType.check),
      FieldSpec('paid', 'مسدد', 'Paid', type: FType.check),
    ],
  );

  static const currencies = {
    'ILS': ['شيكل ₪', 'Shekel ₪'],
    'USD': ['دولار \$', 'Dollar \$'],
    'JOD': ['دينار أردني', 'Jordanian dinar'],
    'EUR': ['يورو €', 'Euro €'],
    'EGP': ['جنيه مصري', 'Egyptian pound'],
    'SAR': ['ريال سعودي', 'Saudi riyal'],
    'OTHER': ['أخرى', 'Other'],
  };

  static final equipment = EntitySpec(
    table: 'equipment',
    titleAr: 'المعدات الكهربائية',
    titleEn: 'Electrical equipment',
    titleField: 'name',
    farmScoped: true,
    icon: Icons.electrical_services,
    subtitle: (r, ar) => '${r['watts']} W × ${r['hours_per_day']} h × ${r['qty']}',
    fields: const [
      FieldSpec('name', 'الجهاز', 'Device', required: true),
      FieldSpec('watts', 'القدرة (واط)', 'Power (W)', type: FType.number, min: 0, required: true),
      FieldSpec('hours_per_day', 'ساعات التشغيل/يوم', 'Hours per day', type: FType.number, min: 0, max: 24, required: true),
      FieldSpec('qty', 'العدد', 'Quantity', type: FType.integer, min: 1, required: true),
      FieldSpec('night', 'يعمل ليلاً (لحساب البطاريات)', 'Runs at night (battery sizing)', type: FType.check),
    ],
  );

  static const customerKinds = {
    'consumer': ['مستهلك', 'Consumer'],
    'trader': ['تاجر', 'Trader'],
    'restaurant': ['مطعم', 'Restaurant'],
    'slaughterhouse': ['مسلخ', 'Slaughterhouse'],
    'breeder': ['مربٍّ', 'Breeder'],
  };

  static final customers = EntitySpec(
    table: 'customers',
    titleAr: 'العملاء',
    titleEn: 'Customers',
    titleField: 'name',
    farmScoped: true,
    orderBy: 'name',
    icon: Icons.storefront,
    subtitle: (r, ar) => '${Labels.of(customerKinds, r['kind'] as String?, ar)} • ${r['phone'] ?? ''}',
    fields: const [
      FieldSpec('name', 'الاسم', 'Name', required: true),
      FieldSpec('kind', 'النوع', 'Type', type: FType.choice, choices: customerKinds),
      FieldSpec('phone', 'الهاتف', 'Phone'),
      FieldSpec('address', 'العنوان', 'Address'),
      FieldSpec('notes', 'ملاحظات', 'Notes', type: FType.multiline),
    ],
  );

  static final aiModels = EntitySpec(
    table: 'ai_models',
    titleAr: 'نماذج الذكاء الاصطناعي',
    titleEn: 'AI models',
    titleField: 'name',
    ownerOnlyEdit: true,
    icon: Icons.memory,
    subtitle: (r, ar) => '${r['task']} • ${r['format'] ?? '-'} • ${r['status']}',
    fields: const [
      FieldSpec('name', 'الاسم', 'Name', required: true),
      FieldSpec('task', 'المهمة', 'Task', type: FType.choice, required: true, choices: {
        'disease_vision': ['رؤية — أمراض ظاهرة', 'Vision — visible lesions'],
        'counting': ['عد الأرانب', 'Counting'],
        'weight_estimation': ['تقدير الوزن', 'Weight estimation'],
        'audio_classification': ['تصنيف صوتي', 'Audio classification'],
      }),
      FieldSpec('format', 'الصيغة', 'Format', type: FType.choice, choices: {
        'tflite': ['TensorFlow Lite', 'TensorFlow Lite'],
        'onnx': ['ONNX', 'ONNX'],
      }),
      FieldSpec('path', 'مسار الملف على الجهاز', 'File path on device'),
      FieldSpec('version', 'الإصدار', 'Version'),
      FieldSpec('validation', 'نتائج التحقق (مجموعة اختبار، دقة، حساسية)', 'Validation results (test set, accuracy, sensitivity)', type: FType.multiline),
      FieldSpec('status', 'الحالة', 'Status', type: FType.choice, required: true, choices: {
        'missing': ['غير متوفر', 'Missing'],
        'not_validated': ['غير مُتحقق منه — لا يُستخدم', 'Not validated — not used'],
        'validated': ['مُتحقق منه', 'Validated'],
      }),
      FieldSpec('notes', 'ملاحظات', 'Notes', type: FType.multiline),
    ],
  );
}
