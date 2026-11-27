import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../engines/breeding_calendar.dart';
import '../../engines/finance.dart';
import '../../services/reports.dart';
import '../breeding/breeding_screen.dart';
import '../production/production_screen.dart';
import '../widgets/common.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  String type = 'herd';
  String period = 'monthly';
  bool busy = false;

  static const types = {
    'herd': ['تقرير القطيع', 'Herd report'],
    'health': ['التقرير الصحي', 'Health report'],
    'production': ['التقرير الإنتاجي', 'Production report'],
    'genetics': ['التقرير الوراثي', 'Genetics report'],
    'financial': ['التقرير المالي', 'Financial report'],
    'environment': ['التقرير البيئي', 'Environment report'],
    'incidents': ['سجل المشكلات والإجراءات', 'Incidents & actions log'],
    'inventory': ['تقرير المخزون', 'Inventory report'],
    'dataset': ['بيانات التدريب (صور/أصوات)', 'Training data (photos/audio)'],
  };
  static const periods = {
    'daily': ['يومي', 'Daily', 1],
    'weekly': ['أسبوعي', 'Weekly', 7],
    'monthly': ['شهري', 'Monthly', 30],
    'yearly': ['سنوي', 'Yearly', 365],
  };

  Future<ReportData> _build() async {
    final st = context.read<AppState>();
    final ar = context.isAr;
    String t(String a, String e) => ar ? a : e;
    final days = periods[period]![2] as int;
    final since = DateTime.now().subtract(Duration(days: days));
    final sinceIso = Repo.dayIso(since)!;
    final title = '${types[type]![ar ? 0 : 1]} — ${periods[period]![ar ? 0 : 1]}';
    final sub = '${st.farmName} • ${fmtDate(since)} → ${fmtDate(DateTime.now())} • ${st.userName}';
    final breeds = {for (final b in await Repo.i.query('breeds')) b['id']: b['name_ar']};
    final cages = {for (final c in await Repo.i.query('cages')) c['id']: c['code']};
    final tags = {for (final r in await Repo.i.query('rabbits', where: 'farm_id = ?', args: [st.farmId])) r['id']: r['tag']};
    switch (type) {
      case 'herd':
        final rs = await Repo.i.query('rabbits', where: 'farm_id = ?', args: [st.farmId], orderBy: 'tag');
        return ReportData(title, sub, [
          ReportSection(t('الأرانب', 'Rabbits'), [t('الرقم', 'Tag'), t('الجنس', 'Sex'), t('السلالة', 'Breed'), t('الميلاد', 'Born'), t('العمر يوم', 'Age d'), t('الحالة', 'Status'), t('الإنتاج', 'Production'), t('القفص', 'Cage')], [
            for (final r in rs)
              [
                '${r['tag']}',
                Labels.of(Labels.sex, r['sex'] as String?, ar),
                '${breeds[r['breed_id']] ?? '-'}',
                '${r['birth_date'] ?? '-'}',
                r['birth_date'] == null ? '-' : '${daysBetween(DateTime.parse(r['birth_date'] as String), DateTime.now())}',
                Labels.of(Labels.status, r['status'] as String?, ar),
                Labels.of(Labels.production, r['production_status'] as String?, ar),
                '${cages[r['cage_id']] ?? '-'}',
              ]
          ]),
        ]);
      case 'health':
        final cases = await Repo.i.query('health_cases', where: 'farm_id = ? AND date >= ?', args: [st.farmId, sinceIso], orderBy: 'date');
        final tr = await Repo.i.raw('SELECT t.*, p.name pn FROM treatments t LEFT JOIN products p ON p.id = t.product_id WHERE t.date_start >= ?', [sinceIso]);
        final vc = await Repo.i.raw('SELECT v.*, p.name pn FROM vaccinations v LEFT JOIN products p ON p.id = v.product_id WHERE v.date >= ?', [sinceIso]);
        return ReportData(title, sub, [
          ReportSection(t('الحالات الصحية', 'Health cases'), [t('التاريخ', 'Date'), t('الأرنب', 'Rabbit'), t('الاشتباه', 'Suspected'), t('التشخيص', 'Diagnosis'), t('بيطري', 'Vet')], [
            for (final c in cases) ['${c['date']}', '${tags[c['rabbit_id']] ?? '-'}', '${c['suspected'] ?? '-'}', '${c['diagnosis'] ?? '-'}', c['confirmed_by_vet'] == 1 ? '✓' : ''],
          ]),
          ReportSection(t('العلاجات', 'Treatments'), [t('البداية', 'Start'), t('الأرنب/المجموعة', 'Rabbit/group'), t('الدواء', 'Drug'), t('الجرعة', 'Dose'), t('البيطري', 'Vet'), t('نهاية السحب', 'Withdrawal end')], [
            for (final x in tr) ['${x['date_start']}', '${tags[x['rabbit_id']] ?? x['group_label'] ?? '-'}', '${x['pn'] ?? '-'}', '${x['dose_text'] ?? ''}', '${x['prescribed_by'] ?? ''}', '${x['withdrawal_end'] ?? '-'}'],
          ]),
          ReportSection(t('التحصينات', 'Vaccinations'), [t('التاريخ', 'Date'), t('الأرنب/المجموعة', 'Rabbit/group'), t('اللقاح', 'Vaccine'), t('التشغيلة', 'Batch'), t('التالية', 'Next')], [
            for (final x in vc) ['${x['date']}', '${tags[x['rabbit_id']] ?? x['group_label'] ?? '-'}', '${x['pn'] ?? '-'}', '${x['batch'] ?? '-'}', '${x['next_due'] ?? '-'}'],
          ]),
        ]);
      case 'production':
        final k = await ProductionKpis.load(st.farmId, days, double.tryParse(await Repo.i.setting('prod.target.market_kg') ?? ''));
        return ReportData(title, sub, [
          ReportSection(t('المؤشرات', 'Indicators'), [t('المؤشر', 'Indicator'), t('القيمة', 'Value')], [
            [t('ولادات', 'Kindlings'), '${k.kindlings}'],
            [t('وزن الميلاد/مولود غ', 'Birth wt/kit g'), fmt(k.birthWeightPerKitG, digits: 0)],
            [t('وزن الفطام/رأس كغ', 'Weaning wt/kit kg'), fmt(k.weaningWeightPerKitKg, digits: 3)],
            [t('الزيادة اليومية غ', 'ADG g'), fmt(k.adgG)],
            ['FCR', fmt(k.fcr, digits: 2)],
            [t('النفوق %', 'Mortality %'), fmt(k.mortalityPct)],
            [t('الخصوبة %', 'Fertility %'), fmt(k.fertilityPct)],
            [t('نجاح الحمل %', 'Pregnancy %'), fmt(k.pregnancyPct)],
            [t('أحياء/بطن', 'Born alive/litter'), fmt(k.litterSize)],
            [t('نجاح الفطام %', 'Weaning success %'), fmt(k.weaningSuccessPct)],
          ]),
          ReportSection(t('الدورات', 'Cycles'), [t('الشهر', 'Month'), t('ولادات', 'Litters'), t('أحياء/بطن', 'Alive/litter'), t('مفطوم/بطن', 'Weaned/litter'), t('نفوق', 'Mortality')], k.cycles),
        ]);
      case 'genetics':
        final ped = await loadPedigree(st.farmId);
        final rs = await Repo.i.query('rabbits', where: "farm_id = ? AND status IN ('present','sick','isolated')", args: [st.farmId], orderBy: 'tag');
        return ReportData(title, sub, [
          ReportSection(t('معامل القرابة واكتمال النسب', 'Inbreeding & pedigree completeness'), [t('الرقم', 'Tag'), t('الأب', 'Sire'), t('الأم', 'Dam'), 'F %', t('اكتمال النسب %', 'Completeness %')], [
            for (final r in rs)
              [
                '${r['tag']}',
                '${tags[r['sire_id']] ?? '-'}',
                '${tags[r['dam_id']] ?? '-'}',
                (ped.inbreeding(r['id'] as int) * 100).toStringAsFixed(2),
                (ped.completeness(r['id'] as int) * 100).toStringAsFixed(0),
              ]
          ], note: t('محسوب من النسب المسجل فقط', 'Computed from recorded pedigree only')),
        ]);
      case 'financial':
        final rows = await Repo.i.query('transactions', where: 'farm_id = ? AND date >= ?', args: [st.farmId, sinceIso], orderBy: 'date');
        final pl = FinanceEngine.profitLoss([
          for (final r in rows.where((r) => (r['currency'] ?? st.currency) == st.currency))
            Txn(DateTime.parse(r['date'] as String), r['type'] == 'income', '${r['category']}', Repo.d(r['amount']) ?? 0)
        ]);
        return ReportData(title, sub, [
          ReportSection(t('الملخص', 'Summary'), [t('البند', 'Item'), st.currency], [
            [t('الإيرادات', 'Income'), pl.income.toStringAsFixed(2)],
            [t('المصروفات', 'Expenses'), pl.expenses.toStringAsFixed(2)],
            [t('الصافي', 'Net'), pl.net.toStringAsFixed(2)],
          ], note: t('يشمل العملة الأساسية فقط', 'Base currency only')),
          ReportSection(t('المعاملات', 'Transactions'), [t('التاريخ', 'Date'), t('النوع', 'Type'), t('البند', 'Category'), t('المبلغ', 'Amount'), t('العملة', 'Currency'), t('الوصف', 'Description')], [
            for (final r in rows) ['${r['date']}', '${r['type']}', '${r['category']}', '${r['amount']}', '${r['currency'] ?? ''}', '${r['description'] ?? ''}'],
          ]),
        ]);
      case 'environment':
        final rows = await Repo.i.raw(
            'SELECT substr(ts,1,10) d, param, MIN(value) mn, AVG(value) av, MAX(value) mx, COUNT(*) n FROM env_readings WHERE farm_id = ? AND ts >= ? GROUP BY d, param ORDER BY d, param',
            [st.farmId, since.toIso8601String()]);
        return ReportData(title, sub, [
          ReportSection(t('ملخص يومي', 'Daily summary'), [t('اليوم', 'Day'), t('المعامل', 'Parameter'), 'min', 'avg', 'max', 'n'], [
            for (final r in rows) ['${r['d']}', '${r['param']}', fmt(Repo.d(r['mn'])), fmt(Repo.d(r['av'])), fmt(Repo.d(r['mx'])), '${r['n']}'],
          ]),
        ]);
      case 'incidents':
        final inc = await Repo.i.query('incidents', where: 'farm_id = ? AND ts >= ?', args: [st.farmId, since.toIso8601String()], orderBy: 'ts');
        final ev = await Repo.i.raw('SELECT e.* FROM incident_events e JOIN incidents i ON i.id = e.incident_id WHERE i.farm_id = ? AND e.ts >= ? ORDER BY e.id',
            [st.farmId, since.toIso8601String()]);
        return ReportData(title, sub, [
          ReportSection(t('المشكلات', 'Incidents'), ['#', t('الوقت', 'Time'), t('العنوان', 'Title'), t('الخطورة', 'Severity'), t('الحالة', 'Status'), t('سبب التجاوز', 'Override')], [
            for (final i in inc) ['${i['id']}', '${i['ts']}'.substring(0, 16), '${i['title']}', '${i['severity']}', '${i['status']}', '${i['override_reason'] ?? ''}'],
          ]),
          ReportSection(t('سجل الإجراءات', 'Action log'), ['#', t('الوقت', 'Time'), t('الإجراء', 'Action'), t('المستخدم', 'User'), t('ملاحظة', 'Note')], [
            for (final e in ev) ['${e['incident_id']}', '${e['ts']}'.substring(0, 16), '${e['action']}', '${e['user'] ?? ''}', '${e['note'] ?? ''}'],
          ]),
        ]);
      case 'inventory':
        final it = await Repo.i.query('inventory_items', where: 'farm_id = ?', args: [st.farmId], orderBy: 'category, name');
        return ReportData(title, sub, [
          ReportSection(t('الأصناف', 'Items'), [t('الصنف', 'Item'), t('الفئة', 'Category'), t('الكمية', 'Qty'), t('الوحدة', 'Unit'), t('الحد', 'Min'), t('الصلاحية', 'Expiry')], [
            for (final i in it) ['${i['name']}', '${i['category']}', '${i['qty']}', '${i['unit'] ?? ''}', '${i['min_qty'] ?? ''}', '${i['expiry'] ?? ''}'],
          ]),
        ]);
      default:
        final media = await Repo.i.query('media', where: 'ts >= ?', args: [since.toIso8601String()]);
        final audio = await Repo.i.query('audio_clips', where: 'ts >= ?', args: [since.toIso8601String()]);
        return ReportData(title, sub, [
          ReportSection(t('الصور', 'Photos'), ['ts', 'kind', 'path', 'quality'], [
            for (final m in media) ['${m['ts']}', '${m['kind']}', '${m['path']}', '${m['quality_json'] ?? ''}'],
          ]),
          ReportSection(t('التسجيلات الصوتية', 'Audio clips'), ['ts', 'path', 'duration_s', 'label', 'labeled_by', 'events'], [
            for (final a in audio) ['${a['ts']}', '${a['path']}', '${a['duration_s']}', '${a['label'] ?? ''}', '${a['labeled_by'] ?? ''}', '${a['events_json'] ?? ''}'],
          ], note: t('ملفات الصوت والصور على الجهاز في المسارات المذكورة', 'Audio/photo files are on the device at the listed paths')),
        ]);
    }
  }

  Future<void> _export(String fmtName) async {
    setState(() => busy = true);
    try {
      final d = await _build();
      if (!mounted) return;
      final ar = context.isAr;
      File f;
      switch (fmtName) {
        case 'pdf':
          f = await ReportService.pdf(d, rtl: ar);
          break;
        case 'xlsx':
          f = await ReportService.excel(d);
          break;
        case 'csv':
          f = await ReportService.csv(d);
          break;
        default:
          f = await ReportService.json(d);
      }
      await Share.shareXFiles([XFile(f.path)], text: d.title);
    } catch (e, s) {
      await Repo.i.logError('report.$fmtName', e, s);
      if (mounted) toast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('التقارير', 'Reports'))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        for (final e in types.entries)
          RadioListTile<String>(value: e.key, groupValue: type, onChanged: (v) => setState(() => type = v!), title: Text(ar ? e.value[0] : e.value[1])),
        const Divider(),
        Wrap(spacing: 6, children: [
          for (final e in periods.entries)
            ChoiceChip(label: Text(ar ? e.value[0] as String : e.value[1] as String), selected: period == e.key, onSelected: (_) => setState(() => period = e.key)),
        ]),
        const SizedBox(height: 12),
        if (busy) const LinearProgressIndicator(),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(onPressed: busy ? null : () => _export('pdf'), icon: const Icon(Icons.picture_as_pdf), label: const Text('PDF')),
          FilledButton.icon(onPressed: busy ? null : () => _export('xlsx'), icon: const Icon(Icons.table_chart), label: const Text('Excel')),
          OutlinedButton.icon(onPressed: busy ? null : () => _export('csv'), icon: const Icon(Icons.description), label: const Text('CSV')),
          OutlinedButton.icon(onPressed: busy ? null : () => _export('json'), icon: const Icon(Icons.data_object), label: const Text('JSON')),
        ]),
        const SizedBox(height: 12),
        Text(context.tr('لطباعة بطاقات الأرانب ورموز QR: القطيع ← زر QR (يطبع المحدد أو كل القائمة).', 'To print rabbit cards & QR codes: Herd → QR button (selected or whole list).'),
            style: const TextStyle(fontSize: 12)),
      ]),
    );
  }
}
