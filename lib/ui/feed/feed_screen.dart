import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/feed_formulator.dart';
import '../herd/herd_screen.dart';
import '../specs.dart';
import '../widgets/common.dart';
import '../widgets/entity.dart';

class FeedScreen extends StatelessWidget {
  const FeedScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('التغذية والأعلاف', 'Nutrition & feed')),
          actions: [
            IconButton(
                tooltip: context.tr('المواد الخام', 'Ingredients'),
                icon: const Icon(Icons.grass),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EntityListScreen(spec: Specs.ingredients)))),
            IconButton(
                tooltip: context.tr('الاحتياجات', 'Requirements'),
                icon: const Icon(Icons.science),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EntityListScreen(spec: Specs.requirements)))),
          ],
          bottom: TabBar(isScrollable: true, tabs: [
            Tab(text: context.tr('تركيب العلف', 'Formulate')),
            Tab(text: context.tr('التركيبات المحفوظة', 'Saved formulas')),
            Tab(text: context.tr('الاحتياج اليومي', 'Herd needs')),
            Tab(text: context.tr('سجل التغذية والماء', 'Feed & water log')),
          ]),
        ),
        body: const TabBarView(children: [FormulateTab(), FormulasTab(), NeedsTab(), FeedLogTab()]),
      ),
    );
  }
}

Map<String, NutrientBound> boundsFromProfile(DbRow p) {
  NutrientBound b(String k) => NutrientBound(min: Repo.d(p['${k}_min']), max: Repo.d(p['${k}_max']));
  return {
    Nutrients.cp: b('cp'),
    Nutrients.de: b('de'),
    Nutrients.cf: b('cf'),
    Nutrients.ndf: b('ndf'),
    Nutrients.adf: b('adf'),
    Nutrients.fat: b('fat'),
    Nutrients.ca: b('ca'),
    Nutrients.p: b('p'),
    Nutrients.lys: NutrientBound(min: Repo.d(p['lys_min'])),
    Nutrients.metcys: NutrientBound(min: Repo.d(p['metcys_min'])),
  };
}

Ingredient ingredientFromRow(DbRow r) => Ingredient(
      id: r['id'] as int,
      name: r['name'] as String,
      pricePerKg: Repo.d(r['price_per_kg']) ?? 0,
      composition: {
        for (final k in Nutrients.all)
          if (r[k] != null) k: Repo.d(r[k])!,
      },
      minIncl: Repo.d(r['min_incl']) ?? 0,
      maxIncl: Repo.d(r['max_incl']) ?? 1,
      stockKg: Repo.d(r['stock_kg']),
      verified: r['verified'] == 1,
    );

class FormulateTab extends StatefulWidget {
  const FormulateTab({super.key});
  @override
  State<FormulateTab> createState() => _FormulateTabState();
}

class _FormulateTabState extends State<FormulateTab> {
  List<DbRow> profiles = [], ingredients = [];
  int? profileId;
  final Set<int> chosen = {};
  final Map<String, TextEditingController> minC = {}, maxC = {};
  final batch = TextEditingController(text: '100');
  bool respectStock = false;
  FormulationResult? result;

  @override
  void initState() {
    super.initState();
    for (final k in Nutrients.all) {
      minC[k] = TextEditingController();
      maxC[k] = TextEditingController();
    }
    _load();
  }

  Future<void> _load() async {
    profiles = await Repo.i.query('requirement_profiles', orderBy: 'id');
    ingredients = await Repo.i.query('ingredients', orderBy: 'name');
    if (mounted) setState(() {});
  }

  void _applyProfile(int? id) {
    profileId = id;
    final p = profiles.firstWhere((x) => x['id'] == id);
    final b = boundsFromProfile(p);
    for (final k in Nutrients.all) {
      minC[k]!.text = b[k]?.min?.toString() ?? '';
      maxC[k]!.text = b[k]?.max?.toString() ?? '';
    }
    setState(() => result = null);
  }

  void _run() {
    final reqs = <String, NutrientBound>{
      for (final k in Nutrients.all)
        k: NutrientBound(min: double.tryParse(minC[k]!.text.replaceAll(',', '.')), max: double.tryParse(maxC[k]!.text.replaceAll(',', '.'))),
    };
    final ings = [for (final r in ingredients.where((r) => chosen.contains(r['id']))) ingredientFromRow(r)];
    setState(() {
      result = FeedFormulator.formulate(
        ingredients: ings,
        requirements: reqs,
        batchKg: double.tryParse(batch.text) ?? 1,
        respectStock: respectStock,
      );
    });
  }

  Future<void> _saveFormula() async {
    final r = result;
    if (r == null || !r.feasible) return;
    final name = await promptText(context, context.tr('اسم التركيبة', 'Formula name'));
    if (name == null) return;
    await Repo.i.insert('formulas', {
      'name': name,
      'profile_id': profileId,
      'created_at': DateTime.now().toIso8601String(),
      'cost_per_kg': r.costPerKg,
      'composition_json': jsonEncode(r.inclusion),
      'nutrients_json': jsonEncode(r.nutrients),
      'feasible': 1,
    });
    if (mounted) toast(context, context.tr('تم الحفظ', 'Saved'));
  }

  Future<void> _produce() async {
    final r = result;
    final st = context.read<AppState>();
    if (r == null || !r.feasible) return;
    final kg = double.tryParse(batch.text) ?? 0;
    if (kg <= 0) return;
    final q = r.batchQuantities(kg);
    final short = <String>[];
    for (final e in q.entries) {
      final row = ingredients.firstWhere((x) => x['name'] == e.key);
      final s = Repo.d(row['stock_kg']);
      if (s == null || s < e.value) short.add('${e.key}: ${fmt(s)} < ${fmt(e.value)}');
    }
    if (short.isNotEmpty) {
      if (!await confirm(context,
          '${context.tr('المخزون المسجل غير كافٍ أو غير مسجل لـ', 'Recorded stock insufficient or missing for')}:\n${short.join('\n')}\n${context.tr('متابعة التسجيل؟ (سيصبح المخزون سالباً)', 'Continue? (stock becomes negative)')}')) {
        return;
      }
    }
    if (!mounted) return;
    final name = await promptText(context, context.tr('اسم العلف المنتج في المخزون', 'Inventory name for produced feed'));
    if (name == null) return;
    for (final e in q.entries) {
      final row = ingredients.firstWhere((x) => x['name'] == e.key);
      await Repo.i.update('ingredients', row['id'] as int, {'stock_kg': (Repo.d(row['stock_kg']) ?? 0) - e.value});
    }
    final ex = await Repo.i.query('inventory_items', where: 'farm_id = ? AND name = ? AND category = ?', args: [st.farmId, name, 'feed']);
    int itemId;
    if (ex.isEmpty) {
      itemId = await Repo.i.insert('inventory_items',
          {'farm_id': st.farmId, 'name': name, 'category': 'feed', 'unit': 'kg', 'qty': kg, 'cost_per_unit': r.costPerKg});
    } else {
      itemId = ex.first['id'] as int;
      await Repo.i.update('inventory_items', itemId, {'qty': (Repo.d(ex.first['qty']) ?? 0) + kg, 'cost_per_unit': r.costPerKg});
    }
    await Repo.i.insert('inventory_moves', {'item_id': itemId, 'date': Repo.dayIso(DateTime.now()), 'qty_change': kg, 'reason': 'production'});
    await _load();
    if (mounted) toast(context, context.tr('سُجل تصنيع $kg كغ', 'Recorded production of $kg kg'));
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final r = result;
    return ListView(padding: const EdgeInsets.all(12), children: [
      DropdownButtonFormField<int>(
        value: profileId,
        isExpanded: true,
        decoration: InputDecoration(labelText: context.tr('الفئة/الاحتياجات المستهدفة', 'Target requirement profile')),
        items: [for (final p in profiles) DropdownMenuItem(value: p['id'] as int, child: Text('${p['name']}', overflow: TextOverflow.ellipsis))],
        onChanged: _applyProfile,
      ),
      if (profileId != null)
        Text('${context.tr('المصدر', 'Source')}: ${profiles.firstWhere((p) => p['id'] == profileId)['source'] ?? '-'}', style: const TextStyle(fontSize: 11)),
      const SizedBox(height: 8),
      ExpansionTile(
        title: Text(context.tr('الحدود الغذائية (لكل كغ علف)', 'Nutrient limits (per kg feed)')),
        initiallyExpanded: false,
        children: [
          for (final k in Nutrients.all)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Expanded(flex: 3, child: Text(Nutrients.label(k, ar))),
                Expanded(flex: 2, child: TextField(controller: minC[k], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'min'))),
                const SizedBox(width: 6),
                Expanded(flex: 2, child: TextField(controller: maxC[k], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'max'))),
              ]),
            ),
        ],
      ),
      SectionTitle(context.tr('المواد الخام المتوفرة', 'Available ingredients')),
      if (ingredients.isEmpty) EmptyState(context.tr('أضف المواد الخام أولاً', 'Add ingredients first')),
      for (final i in ingredients)
        CheckboxListTile(
          dense: true,
          value: chosen.contains(i['id']),
          onChanged: (v) => setState(() => v == true ? chosen.add(i['id'] as int) : chosen.remove(i['id'])),
          title: Text('${i['name']}'),
          subtitle: Text(
              '${context.tr('السعر', 'Price')} ${i['price_per_kg'] ?? 0} • ${context.tr('الإدخال', 'Incl.')} ${((Repo.d(i['min_incl']) ?? 0) * 100).round()}–${((Repo.d(i['max_incl']) ?? 1) * 100).round()}% • ${context.tr('المخزون', 'Stock')} ${i['stock_kg'] ?? '-'}'
              '${i['verified'] == 1 ? '' : (ar ? ' • قيم غير موثقة' : ' • unverified values')}',
              style: TextStyle(color: (Repo.d(i['price_per_kg']) ?? 0) <= 0 ? AppColors.danger : null)),
        ),
      Row(children: [
        Expanded(
            child: TextField(
                controller: batch,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: context.tr('حجم الدفعة (كغ)', 'Batch size (kg)')))),
        Expanded(
          child: CheckboxListTile(
              value: respectStock,
              onChanged: (v) => setState(() => respectStock = v ?? false),
              title: Text(context.tr('التقيد بالمخزون', 'Limit to stock'), style: const TextStyle(fontSize: 13))),
        ),
      ]),
      const SizedBox(height: 8),
      FilledButton.icon(
          onPressed: chosen.isEmpty ? null : _run,
          icon: const Icon(Icons.calculate),
          label: Text(context.tr('احسب أقل تركيبة تكلفة', 'Compute least-cost formula'))),
      if (r != null) ...[
        const SizedBox(height: 12),
        if (r.unverifiedIngredients.isNotEmpty)
          InfoBanner(
              '${context.tr('تحذير: قيم تركيب غير موثقة لهذه المواد — استبدلها بتحليل مخبري', 'Warning: unverified composition for')}: ${r.unverifiedIngredients.join(', ')}'),
        for (final m in r.messages.where((m) => m.startsWith('missing:')))
          InfoBanner(
              '${context.tr('قيد لم يُطبق لنقص بيانات المادة', 'Constraint not applied — missing data')}: ${Nutrients.label(m.split(':')[1], ar)} (${m.split(':').sublist(2).join(':')})',
              color: AppColors.danger),
        if (r.messages.contains('inclusion_limits_infeasible'))
          InfoBanner(context.tr('حدود الإدخال لا تسمح بمجموع 100% — راجع الحدود الدنيا والعليا أو المخزون.', 'Inclusion limits cannot sum to 100% — check min/max or stock.'),
              color: AppColors.danger),
        if (!r.feasible && r.deficits.isNotEmpty) ...[
          InfoBanner(
              context.tr('لا يمكن تحقيق تركيبة آمنة بالمواد المختارة. لن يُعرض أي خليط على أنه صالح. العجز/الزيادة المطلوب معالجتها:',
                  'No safe formula is possible with the chosen ingredients. No mix is presented as valid. Gaps to resolve:'),
              color: AppColors.danger,
              icon: Icons.block),
          for (final e in r.deficits.entries)
            ListTile(
              dense: true,
              leading: Icon(e.value > 0 ? Icons.arrow_downward : Icons.arrow_upward, color: AppColors.danger),
              title: Text(Nutrients.label(e.key, ar)),
              subtitle: Text(e.value > 0
                  ? '${context.tr('عجز', 'Shortfall')}: ${e.value.toStringAsFixed(3)}'
                  : '${context.tr('زيادة', 'Excess')}: ${(-e.value).toStringAsFixed(3)}'),
            ),
          Text(context.tr('أضف مواد غنية بالعنصر الناقص أو عدّل حدود الإدخال.', 'Add ingredients rich in the missing nutrient or adjust inclusion limits.')),
        ],
        if (r.feasible || (r.inclusion.isNotEmpty && r.messages.every((m) => m.startsWith('missing:')))) ...[
          SectionTitle('${context.tr('التركيبة', 'Formula')} — ${r.costPerKg.toStringAsFixed(3)} ${context.tr('لكل كغ', 'per kg')}'),
          for (final e in (r.inclusion.entries.toList()..sort((a, b) => b.value.compareTo(a.value))))
            ListTile(dense: true, title: Text(e.key), trailing: Text('${(e.value * 100).toStringAsFixed(2)}%')),
          SectionTitle(context.tr('القيم الغذائية المحققة', 'Achieved nutrients')),
          for (final e in r.nutrients.entries)
            ListTile(
              dense: true,
              title: Text(Nutrients.label(e.key, ar)),
              trailing: Text('${e.value.toStringAsFixed(e.key == Nutrients.de ? 0 : 2)}'
                  '  [${minC[e.key]!.text.isEmpty ? '–' : minC[e.key]!.text} … ${maxC[e.key]!.text.isEmpty ? '–' : maxC[e.key]!.text}]'),
            ),
          SectionTitle(context.tr('الكميات والتكلفة حسب حجم التصنيع', 'Quantities & cost by batch size')),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(columns: [
              DataColumn(label: Text(context.tr('المادة', 'Ingredient'))),
              for (final kg in [1, 10, 50, 100, 1000, double.tryParse(batch.text) ?? 0]) DataColumn(label: Text('$kg kg')),
            ], rows: [
              for (final e in r.inclusion.entries)
                DataRow(cells: [
                  DataCell(Text(e.key)),
                  for (final kg in [1, 10, 50, 100, 1000, double.tryParse(batch.text) ?? 0]) DataCell(Text((e.value * kg).toStringAsFixed(kg <= 1 ? 3 : 2))),
                ]),
              DataRow(cells: [
                DataCell(Text(context.tr('التكلفة', 'Cost'), style: const TextStyle(fontWeight: FontWeight.bold))),
                for (final kg in [1, 10, 50, 100, 1000, double.tryParse(batch.text) ?? 0])
                  DataCell(Text(r.batchCost(kg.toDouble()).toStringAsFixed(2), style: const TextStyle(fontWeight: FontWeight.bold))),
              ]),
            ]),
          ),
          if (r.feasible)
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(onPressed: _saveFormula, icon: const Icon(Icons.save), label: Text(context.tr('حفظ التركيبة', 'Save formula'))),
              FilledButton.icon(onPressed: _produce, icon: const Icon(Icons.factory), label: Text(context.tr('تسجيل تصنيع الدفعة', 'Record batch production'))),
            ]),
        ],
      ],
    ]);
  }
}

class FormulasTab extends StatefulWidget {
  const FormulasTab({super.key});
  @override
  State<FormulasTab> createState() => _FormulasTabState();
}

class _FormulasTabState extends State<FormulasTab> {
  List<DbRow> rows = [];
  final Set<int> cmp = {};
  @override
  void initState() {
    super.initState();
    Repo.i.query('formulas', orderBy: 'id DESC').then((r) => setState(() => rows = r));
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final sel = rows.where((r) => cmp.contains(r['id'])).toList();
    final nutr = {for (final r in sel) r['id'] as int: Map<String, dynamic>.from(jsonDecode(r['nutrients_json'] as String? ?? '{}') as Map)};
    final comp = {for (final r in sel) r['id'] as int: Map<String, dynamic>.from(jsonDecode(r['composition_json'] as String? ?? '{}') as Map)};
    final ingNames = {for (final c in comp.values) ...c.keys}.toList()..sort();
    return ListView(children: [
      if (rows.isEmpty) EmptyState(context.tr('لا توجد تركيبات محفوظة', 'No saved formulas')),
      for (final r in rows)
        CheckboxListTile(
          value: cmp.contains(r['id']),
          onChanged: (v) => setState(() => v == true ? cmp.add(r['id'] as int) : cmp.remove(r['id'])),
          title: Text('${r['name']}'),
          subtitle: Text('${context.tr('التكلفة/كغ', 'Cost/kg')} ${fmt(Repo.d(r['cost_per_kg']), digits: 3)} • ${(r['created_at'] as String).substring(0, 10)}'),
          secondary: IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                await Repo.i.delete('formulas', r['id'] as int);
                final x = await Repo.i.query('formulas', orderBy: 'id DESC');
                setState(() {
                  rows = x;
                  cmp.remove(r['id']);
                });
              }),
        ),
      if (sel.length >= 2) ...[
        SectionTitle(context.tr('مقارنة التركيبات', 'Formula comparison')),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(columns: [
            const DataColumn(label: Text('')),
            for (final r in sel) DataColumn(label: Text('${r['name']}')),
          ], rows: [
            DataRow(cells: [
              DataCell(Text(context.tr('التكلفة/كغ', 'Cost/kg'))),
              for (final r in sel) DataCell(Text(fmt(Repo.d(r['cost_per_kg']), digits: 3))),
            ]),
            for (final k in Nutrients.all)
              DataRow(cells: [
                DataCell(Text(Nutrients.label(k, ar))),
                for (final r in sel) DataCell(Text(fmt((nutr[r['id']]?[k] as num?)?.toDouble(), digits: 2))),
              ]),
            for (final n in ingNames)
              DataRow(cells: [
                DataCell(Text(n)),
                for (final r in sel) DataCell(Text('${(((comp[r['id']]?[n] as num?) ?? 0) * 100).toStringAsFixed(1)}%')),
              ]),
          ]),
        ),
      ],
    ]);
  }
}

class NeedsTab extends StatefulWidget {
  const NeedsTab({super.key});
  @override
  State<NeedsTab> createState() => _NeedsTabState();
}

class _NeedsTabState extends State<NeedsTab> {
  Map<String, int> counts = {};
  Map<String, DbRow?> profiles = {};
  final price = TextEditingController();
  final waterRatio = TextEditingController();
  final pregIntake = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    Future<int> c(String w) => Repo.i.count('rabbits', where: "farm_id = ? AND $aliveWhere AND $w", args: [st.farmId]);
    counts = {
      'bucks': await c("sex = 'M' AND production_status IN ('breeding','resting','replacement')"),
      'does_empty': await c("sex = 'F' AND production_status IN ('breeding','resting','replacement')"),
      'pregnant': await c("production_status = 'pregnant'"),
      'lactating': await c("production_status = 'lactating'"),
      'growing': await c("production_status IN ('weaned','fattening')"),
    };
    final ps = await Repo.i.query('requirement_profiles');
    DbRow? byCat(String cat) {
      for (final p in ps) {
        if (p['category'] == cat) return p;
      }
      return null;
    }

    profiles = {
      'bucks': byCat('maintenance'),
      'does_empty': byCat('maintenance'),
      'pregnant': byCat('pregnant'),
      'lactating': byCat('lactating'),
      'growing': byCat('fattening'),
    };
    waterRatio.text = await Repo.i.setting('feed.waterLitersPerKgFeed') ?? '';
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final labels = {
      'bucks': context.tr('الذكور', 'Bucks'),
      'does_empty': context.tr('إناث غير حوامل', 'Non-pregnant does'),
      'pregnant': context.tr('إناث حوامل', 'Pregnant does'),
      'lactating': context.tr('مرضعات (مع البطن)', 'Lactating (with litter)'),
      'growing': context.tr('مفطوم وتسمين', 'Weaned & fattening'),
    };
    final p = double.tryParse(price.text.replaceAll(',', '.'));
    final wr = double.tryParse(waterRatio.text.replaceAll(',', '.'));
    var totalKg = 0.0;
    final missing = <String>[];
    final rows = <List<String>>[];
    for (final k in labels.keys) {
      final n = counts[k] ?? 0;
      double? g = Repo.d(profiles[k]?['daily_intake_g']);
      if (k == 'pregnant' && g == null) g = double.tryParse(pregIntake.text);
      if (g == null) {
        if (n > 0) missing.add(labels[k]!);
        rows.add([labels[k]!, '$n', '-', '-']);
        continue;
      }
      final kg = n * g / 1000;
      totalKg += kg;
      rows.add([labels[k]!, '$n', fmt(g, digits: 0), fmt(kg, digits: 2)]);
    }
    return ListView(padding: const EdgeInsets.all(12), children: [
      InfoBanner(
          context.tr('الاستهلاك اليومي من FAO (تسمين 110–130 غ، مرضعة مع البطن 350–380 غ، صيانة 120 غ). لا يوجد رقم للحوامل في المصدر — أدخله.',
              'Daily intake from FAO (fattening 110–130 g, lactating doe+litter 350–380 g, maintenance 120 g). Source gives no figure for pregnant does — enter one.'),
          color: AppColors.grey),
      Table(border: TableBorder.all(color: Colors.grey.shade300), children: [
        TableRow(children: [
          for (final h in [context.tr('الفئة', 'Category'), context.tr('العدد', 'Head'), context.tr('غ/رأس/يوم', 'g/head/day'), context.tr('كغ/يوم', 'kg/day')])
            Padding(padding: const EdgeInsets.all(4), child: Text(h, style: const TextStyle(fontWeight: FontWeight.bold))),
        ]),
        for (final r in rows) TableRow(children: [for (final c in r) Padding(padding: const EdgeInsets.all(4), child: Text(c))]),
      ]),
      const SizedBox(height: 8),
      TextField(
          controller: pregIntake,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: context.tr('استهلاك الحامل (غ/يوم) — من مرجعك', 'Pregnant doe intake (g/day) — from your reference')),
          onChanged: (_) => setState(() {})),
      if (missing.isNotEmpty) InfoBanner('${context.tr('لا يوجد معدل استهلاك لـ', 'No intake rate for')}: ${missing.join(', ')}'),
      SectionTitle(context.tr('الإجمالي', 'Totals')),
      Text('${context.tr('يومي', 'Daily')}: ${fmt(totalKg, digits: 2)} kg'),
      Text('${context.tr('أسبوعي', 'Weekly')}: ${fmt(totalKg * 7, digits: 1)} kg'),
      Text('${context.tr('شهري (30 يوماً)', 'Monthly (30 d)')}: ${fmt(totalKg * 30, digits: 1)} kg'),
      Text('${context.tr('سنوي', 'Yearly')}: ${fmt(totalKg * 365, digits: 0)} kg'),
      const SizedBox(height: 10),
      TextField(
          controller: price,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: context.tr('سعر كغ العلف', 'Feed price per kg')),
          onChanged: (_) => setState(() {})),
      if (p != null) ...[
        Text('${context.tr('التكلفة اليومية', 'Daily cost')}: ${fmt(totalKg * p, digits: 2)}'),
        Text('${context.tr('التكلفة الشهرية', 'Monthly cost')}: ${fmt(totalKg * p * 30, digits: 2)}'),
        Text('${context.tr('التكلفة السنوية', 'Yearly cost')}: ${fmt(totalKg * p * 365, digits: 0)}'),
      ],
      const SizedBox(height: 10),
      TextField(
        controller: waterRatio,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
            labelText: context.tr('لتر ماء لكل كغ علف (أدخله من مرجعك أو قياساتك)', 'Litres water per kg feed (from your reference / measurements)')),
        onChanged: (v) {
          Repo.i.setSetting('feed.waterLitersPerKgFeed', v);
          setState(() {});
        },
      ),
      if (wr != null) Text('${context.tr('احتياج الماء التقديري', 'Estimated water need')}: ${fmt(totalKg * wr, digits: 1)} L/${context.tr('يوم', 'day')}'),
      SectionTitle(context.tr('احتياج الدورة الإنتاجية لأم واحدة', 'Feed per doe production cycle')),
      Builder(builder: (_) {
        final lac = Repo.d(profiles['lactating']?['daily_intake_g']);
        final preg = Repo.d(profiles['pregnant']?['daily_intake_g']) ?? double.tryParse(pregIntake.text);
        if (lac == null || preg == null) {
          return Text(context.tr('يلزم معدلا الحامل والمرضعة', 'Needs pregnant and lactating intake rates'));
        }
        const gest = 31, lacDays = 35;
        final kg = (gest * preg + lacDays * lac) / 1000;
        return Text('${context.tr('حمل 31 يوماً + رضاعة 35 يوماً', '31 d gestation + 35 d lactation')}: ${fmt(kg, digits: 1)} kg${p != null ? ' • ${fmt(kg * p, digits: 2)}' : ''}');
      }),
    ]);
  }
}

class FeedLogTab extends StatefulWidget {
  const FeedLogTab({super.key});
  @override
  State<FeedLogTab> createState() => _FeedLogTabState();
}

class _FeedLogTabState extends State<FeedLogTab> {
  List<DbRow> logs = [], water = [], feedItems = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    logs = await Repo.i.query('feed_logs', where: 'farm_id = ?', args: [st.farmId], orderBy: 'date DESC', limit: 60);
    water = await Repo.i.query('water_logs', where: 'farm_id = ?', args: [st.farmId], orderBy: 'date DESC', limit: 30);
    feedItems = await Repo.i.query('inventory_items', where: "farm_id = ? AND category = 'feed'", args: [st.farmId]);
    if (mounted) setState(() {});
  }

  Future<void> _addFeed() async {
    final st = context.read<AppState>();
    final qty = TextEditingController();
    final target = TextEditingController(text: 'farm');
    int? item;
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('تسجيل علف مقدم', 'Record feed given')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<int>(
                value: item,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('من المخزون', 'From inventory')),
                items: [for (final i in feedItems) DropdownMenuItem(value: i['id'] as int, child: Text('${i['name']} (${i['qty']})'))],
                onChanged: (v) => set(() => item = v),
              ),
              TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('الكمية (كغ)', 'Quantity (kg)'))),
              TextField(
                  controller: target,
                  decoration: InputDecoration(
                      labelText: context.tr('الهدف', 'Target'), helperText: context.tr('farm أو cage:رقم أو rabbit:رقم أو group:اسم', 'farm, cage:ID, rabbit:ID or group:name'))),
              TextButton.icon(
                  onPressed: () async {
                    final d = await showDatePicker(context: c, firstDate: DateTime(2010), lastDate: DateTime.now(), initialDate: date);
                    if (d != null) set(() => date = d);
                  },
                  icon: const Icon(Icons.calendar_month),
                  label: Text(fmtDate(date))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final q = double.tryParse(qty.text.replaceAll(',', '.'));
    if (q == null || q <= 0) return;
    double? cost;
    if (item != null) {
      final it = feedItems.firstWhere((x) => x['id'] == item);
      final cpu = Repo.d(it['cost_per_unit']);
      cost = cpu == null ? null : cpu * q;
      await Repo.i.update('inventory_items', item!, {'qty': (Repo.d(it['qty']) ?? 0) - q});
      await Repo.i.insert('inventory_moves', {'item_id': item, 'date': Repo.dayIso(date), 'qty_change': -q, 'reason': 'feeding'});
    }
    final head = await Repo.i.count('rabbits', where: "farm_id = ? AND $aliveWhere", args: [st.farmId]);
    await Repo.i.insert('feed_logs', {
      'farm_id': st.farmId,
      'date': Repo.dayIso(date),
      'target': target.text.trim().isEmpty ? 'farm' : target.text.trim(),
      'quantity_kg': q,
      'inventory_item_id': item,
      'cost': cost,
      'head_count': head,
    });
    _load();
  }

  Future<void> _addWater() async {
    final st = context.read<AppState>();
    final v = await promptText(context, context.tr('استهلاك الماء اليوم (لتر) — من عداد أو قياس', 'Water used today (L) — from meter'));
    final l = double.tryParse((v ?? '').replaceAll(',', '.'));
    if (l == null || l < 0) return;
    await Repo.i.insert('water_logs', {'farm_id': st.farmId, 'date': Repo.dayIso(DateTime.now()), 'liters': l});
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final byDay = <String, double>{};
    for (final l in logs) {
      byDay[l['date'] as String] = (byDay[l['date'] as String] ?? 0) + (Repo.d(l['quantity_kg']) ?? 0);
    }
    final days = byDay.keys.toList()..sort();
    return ListView(children: [
      if (st.canEdit)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(children: [
            Expanded(child: FilledButton.icon(onPressed: _addFeed, icon: const Icon(Icons.grass), label: Text(context.tr('علف', 'Feed')))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(onPressed: _addWater, icon: const Icon(Icons.water_drop), label: Text(context.tr('ماء', 'Water')))),
          ]),
        ),
      SectionTitle(context.tr('العلف اليومي (كغ)', 'Daily feed (kg)')),
      Padding(
          padding: const EdgeInsets.all(8),
          child: SimpleChart(values: [for (final d in days) byDay[d]!], labels: [for (final d in days) d.substring(5)], bars: true)),
      for (final l in logs)
        ListTile(
            dense: true,
            title: Text('${l['date']} — ${l['quantity_kg']} kg → ${l['target']}'),
            subtitle: Text('${context.tr('التكلفة', 'Cost')}: ${fmt(Repo.d(l['cost']), digits: 2)}')),
      SectionTitle(context.tr('الماء (لتر/يوم)', 'Water (L/day)')),
      for (final w in water) ListTile(dense: true, title: Text('${w['date']} — ${w['liters']} L')),
    ]);
  }
}
