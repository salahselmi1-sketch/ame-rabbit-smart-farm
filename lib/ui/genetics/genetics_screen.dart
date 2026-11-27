import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/pedigree.dart';
import '../../engines/stats.dart';
import '../breeding/breeding_screen.dart';
import '../herd/herd_screen.dart';
import '../widgets/common.dart';

class GeneticsScreen extends StatefulWidget {
  const GeneticsScreen({super.key});
  @override
  State<GeneticsScreen> createState() => _GeneticsScreenState();
}

class _GeneticsScreenState extends State<GeneticsScreen> {
  PedigreeEngine? ped;
  Map<int, DbRow> all = {};
  List<DbRow> alive = [];
  Map<int, String> breedNames = {};
  int? focus;
  List<SelectionAdvice> advice = [];
  Map<int, DoePerformance> perf = {};
  List<List<String>> crosses = [];
  // improvement plan inputs (user-provided)
  final h2 = TextEditingController();
  final retained = TextEditingController(text: '20');
  final gens = TextEditingController(text: '5');
  double? adgSd, adgMean;
  int adgN = 0;
  SelectionCriteria crit = const SelectionCriteria();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    ped = await loadPedigree(st.farmId);
    final rs = await Repo.i.query('rabbits', where: 'farm_id = ?', args: [st.farmId]);
    all = {for (final r in rs) r['id'] as int: r};
    alive = rs.where((r) => ['present', 'sick', 'isolated'].contains(r['status'])).toList()
      ..sort((a, b) => '${a['tag']}'.compareTo('${b['tag']}'));
    final b = await Repo.i.query('breeds');
    breedNames = {for (final x in b) x['id'] as int: x['name_ar'] as String};
    final s = await Repo.i.settingsWithPrefix('select.');
    crit = SelectionCriteria(
      minLittersForEvaluation: int.tryParse(s['select.minLitters'] ?? '') ?? 3,
      minWeanedPerLitter: double.tryParse(s['select.minWeaned'] ?? '') ?? 6,
      maxKitMortality: double.tryParse(s['select.maxKitMortality'] ?? '') ?? 0.25,
      maxConsecutiveFailed: int.tryParse(s['select.maxFailed'] ?? '') ?? 3,
    );
    // doe performance from records
    final does = alive.where((r) => r['sex'] == 'F').toList();
    final list = <DoePerformance>[];
    for (final d in does) {
      final id = d['id'] as int;
      final k = await Repo.i.query('kindlings', where: 'doe_id = ?', args: [id], orderBy: 'date');
      final ms = await Repo.i.query('matings', where: "doe_id = ? AND status IN ('failed','kindled')", args: [id], orderBy: 'date DESC');
      var failed = 0;
      for (final m in ms) {
        if (m['status'] == 'failed') {
          failed++;
        } else {
          break;
        }
      }
      if (k.isEmpty && failed == 0) continue;
      final ba = k.map((e) => (e['born_alive'] as int? ?? 0).toDouble()).toList();
      final weanedRows = k.where((e) => e['weaned_count'] != null).toList();
      final wn = weanedRows.map((e) => (e['weaned_count'] as int).toDouble()).toList();
      final totalBorn = k.fold<int>(0, (s, e) => s + (e['born_alive'] as int? ?? 0) + (e['born_dead'] as int? ?? 0));
      final dead = k.fold<int>(0, (s, e) => s + (e['born_dead'] as int? ?? 0) + (e['died_pre_weaning'] as int? ?? 0));
      final intervals = <double>[];
      for (var i = 1; i < k.length; i++) {
        intervals.add(DateTime.parse(k[i]['date'] as String).difference(DateTime.parse(k[i - 1]['date'] as String)).inDays.toDouble());
      }
      final p = DoePerformance(
        doeId: id,
        litters: k.length,
        avgBornAlive: Stats.mean(ba) ?? 0,
        avgWeaned: Stats.mean(wn) ?? 0,
        kitMortality: totalBorn == 0 ? 0 : dead / totalBorn,
        avgKindlingInterval: Stats.mean(intervals),
        consecutiveFailed: failed,
      );
      list.add(p);
      perf[id] = p;
    }
    advice = SelectionEngine.evaluate(list, crit);
    // crossbreeding comparison (recorded data only)
    final rows = await Repo.i.raw('''
      SELECT sb.breed_id sire_breed, db.breed_id dam_breed, COUNT(k.id) n, AVG(k.born_alive) ba,
             AVG(CASE WHEN k.weaned_count > 0 THEN k.weaning_weight_total_kg / k.weaned_count END) ww
      FROM kindlings k JOIN matings m ON m.id = k.mating_id
      JOIN rabbits db ON db.id = m.doe_id LEFT JOIN rabbits sb ON sb.id = m.buck_id
      WHERE db.farm_id = ? GROUP BY sb.breed_id, db.breed_id''', [st.farmId]);
    crosses = [
      for (final r in rows)
        [
          '${breedNames[r['sire_breed']] ?? '-'} × ${breedNames[r['dam_breed']] ?? '-'}',
          '${r['n']}',
          fmt(Repo.d(r['ba'])),
          fmt(Repo.d(r['ww']), digits: 3),
        ]
    ];
    // ADG of fattening/weaned animals (two latest weights)
    final adgs = <double>[];
    for (final r in alive.where((r) => ['weaned', 'fattening'].contains(r['production_status']))) {
      final w = await Repo.i.query('weights', where: 'rabbit_id = ?', args: [r['id']], orderBy: 'date');
      if (w.length >= 2) {
        final a = Stats.adg(Repo.d(w.first['weight_kg'])!, DateTime.parse(w.first['date'] as String), Repo.d(w.last['weight_kg'])!,
            DateTime.parse(w.last['date'] as String));
        if (a != null) adgs.add(a);
      }
    }
    adgN = adgs.length;
    adgMean = Stats.mean(adgs);
    adgSd = Stats.stdDev(adgs);
    if (mounted) setState(() {});
  }

  String _tag(int? id) => id == null ? '?' : '${all[id]?['tag'] ?? '#$id'}';

  Widget _tree(Map<String, dynamic>? n, int depth) {
    if (n == null) {
      return Padding(padding: EdgeInsets.only(left: depth * 14.0, right: depth * 14.0), child: const Text('— ?', style: TextStyle(color: Colors.grey)));
    }
    final id = n['id'] as int;
    final f = ped!.inbreeding(id);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: EdgeInsetsDirectional.only(start: depth * 14.0),
        child: Text(
            '${depth == 0 ? '' : '└ '}${_tag(id)} ${all[id]?['sex'] == 'M' ? '♂' : '♀'} ${breedNames[all[id]?['breed_id']] ?? ''}${f > 0 ? '  F=${(f * 100).toStringAsFixed(2)}%' : ''}',
            style: TextStyle(fontWeight: depth == 0 ? FontWeight.bold : FontWeight.normal)),
      ),
      if (n.containsKey('sire')) _tree(n['sire'] as Map<String, dynamic>?, depth + 1),
      if (n.containsKey('dam')) _tree(n['dam'] as Map<String, dynamic>?, depth + 1),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    if (ped == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final inbred = [
      for (final r in alive)
        if (ped!.inbreeding(r['id'] as int) > 0) (r, ped!.inbreeding(r['id'] as int))
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final does = alive.where((r) => r['sex'] == 'F').toList();
    final bucks = alive.where((r) => r['sex'] == 'M').toList();
    final h = double.tryParse(h2.text.replaceAll(',', '.'));
    final pr = (double.tryParse(retained.text) ?? 0) / 100;
    final g = int.tryParse(gens.text) ?? 0;
    final resp = (h == null || adgSd == null) ? null : QuantGen.response(retainedFraction: pr, heritability: h, phenotypicSd: adgSd!);

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('الوراثة والانتخاب والتهجين', 'Genetics, selection & crossing')),
          bottom: TabBar(isScrollable: true, tabs: [
            Tab(text: context.tr('شجرة العائلة', 'Family tree')),
            Tab(text: context.tr('القرابة', 'Inbreeding')),
            Tab(text: context.tr('الانتخاب', 'Selection')),
            Tab(text: context.tr('التهجين وخطة التحسين', 'Crosses & plan')),
          ]),
        ),
        body: TabBarView(children: [
          ListView(padding: const EdgeInsets.all(12), children: [
            DropdownButtonFormField<int>(
              value: focus,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.tr('اختر الأرنب', 'Select rabbit')),
              items: [for (final r in all.values) DropdownMenuItem(value: r['id'] as int, child: Text(rabbitLabel(r, ar)))],
              onChanged: (v) => setState(() => focus = v),
            ),
            const SizedBox(height: 12),
            if (focus != null) ...[
              Text('${context.tr('معامل زواج الأقارب', 'Inbreeding coefficient')} F = ${(ped!.inbreeding(focus!) * 100).toStringAsFixed(3)}%'),
              Text('${context.tr('اكتمال النسب (3 أجيال)', 'Pedigree completeness (3 gen)')}: ${(ped!.completeness(focus!) * 100).round()}%'),
              const SizedBox(height: 8),
              _tree(ped!.tree(focus, 4), 0),
              if (all[focus]?['sire_id'] != null && all[focus]?['dam_id'] != null) ...[
                const SizedBox(height: 8),
                Text('${context.tr('الأسلاف المشتركون للأبوين', 'Common ancestors of parents')}: '
                    '${ped!.commonAncestors(all[focus]!['sire_id'] as int, all[focus]!['dam_id'] as int).map(_tag).join(', ').ifEmpty('-')}'),
              ],
            ],
            InfoBanner(
                context.tr('الحساب مبني على النسب المسجل فقط. الآباء غير المسجلين يُعاملون كغير أقارب، لذا قد تكون القيمة الحقيقية أعلى.',
                    'Computed from recorded pedigree only. Unknown parents are treated as unrelated, so the true value may be higher.'),
                color: AppColors.grey),
          ]),
          ListView(children: [
            SectionTitle(context.tr('الحيوانات ذات معامل قرابة > 0', 'Animals with F > 0')),
            if (inbred.isEmpty) EmptyState(context.tr('لا توجد حيوانات ذات قرابة مسجلة', 'No inbred animals recorded')),
            for (final e in inbred)
              ListTile(
                  dense: true,
                  title: Text(rabbitLabel(e.$1, ar)),
                  trailing: Text('${(e.$2 * 100).toStringAsFixed(2)}%',
                      style: TextStyle(color: e.$2 > 0.0625 ? AppColors.danger : null, fontWeight: FontWeight.bold))),
            SectionTitle(context.tr('أفضل ذكر لكل أنثى (أقل قرابة)', 'Best buck per doe (lowest F)')),
            if (bucks.isEmpty || does.isEmpty) EmptyState(context.tr('يلزم وجود ذكور وإناث', 'Need does and bucks')),
            for (final d in does)
              Builder(builder: (_) {
                final opts = [for (final b in bucks) (b, ped!.offspringInbreeding(b['id'] as int, d['id'] as int))]..sort((a, b) => a.$2.compareTo(b.$2));
                if (opts.isEmpty) return const SizedBox.shrink();
                return ListTile(
                  dense: true,
                  title: Text('${d['tag']} ← ${opts.first.$1['tag']}'),
                  subtitle: Text(opts.take(3).map((o) => '${o.$1['tag']}: ${(o.$2 * 100).toStringAsFixed(2)}%').join('  •  ')),
                );
              }),
          ]),
          ListView(children: [
            InfoBanner(
                context.tr(
                    'التقييم مبني على السجلات الفعلية فقط. المعايير (قابلة للتعديل من المالك): الحد الأدنى ${crit.minLittersForEvaluation} بطون للتقييم، مفطوم/بطن ≥ ${crit.minWeanedPerLitter}، نفوق المواليد ≤ ${(crit.maxKitMortality * 100).round()}%، فشل متتالٍ < ${crit.maxConsecutiveFailed}. الاستبعاد اقتراح فقط.',
                    'Based on recorded data only. Criteria (owner-editable): min ${crit.minLittersForEvaluation} litters, weaned/litter ≥ ${crit.minWeanedPerLitter}, kit mortality ≤ ${(crit.maxKitMortality * 100).round()}%, consecutive failures < ${crit.maxConsecutiveFailed}. Culling is a suggestion only.'),
                color: AppColors.grey),
            if (advice.isEmpty) EmptyState(context.tr('لا توجد سجلات ولادة كافية', 'Not enough kindling records')),
            for (final a in advice)
              Card(
                child: ListTile(
                  leading: Icon(a.suggestCull ? Icons.remove_circle : Icons.star,
                      color: a.suggestCull ? AppColors.danger : (a.index >= 1 ? AppColors.ok : AppColors.grey)),
                  title: Text('${_tag(a.doeId)} — ${context.tr('المؤشر', 'Index')} ${a.index.toStringAsFixed(2)}'),
                  subtitle: Text([
                    '${context.tr('بطون', 'Litters')} ${perf[a.doeId]?.litters}',
                    '${context.tr('أحياء/بطن', 'Born alive/litter')} ${fmt(perf[a.doeId]?.avgBornAlive)}',
                    '${context.tr('مفطوم/بطن', 'Weaned/litter')} ${fmt(perf[a.doeId]?.avgWeaned)}',
                    '${context.tr('نفوق', 'Mortality')} ${fmt((perf[a.doeId]?.kitMortality ?? 0) * 100, digits: 0)}%',
                    if (perf[a.doeId]?.avgKindlingInterval != null) '${context.tr('الفاصل بين الولادات', 'Kindling interval')} ${fmt(perf[a.doeId]?.avgKindlingInterval, digits: 0)}',
                    if (a.reasons.isNotEmpty) a.reasons.join(', '),
                  ].join(' • ')),
                ),
              ),
          ]),
          ListView(padding: const EdgeInsets.all(12), children: [
            SectionTitle(context.tr('مقارنة نتائج التهجين (بيانات مسجلة)', 'Cross comparison (recorded data)')),
            if (crosses.isEmpty)
              EmptyState(context.tr('سجّل تلقيحات وولادات لسلالات مختلفة لتظهر المقارنة', 'Record matings and kindlings across breeds to compare'))
            else
              Table(border: TableBorder.all(color: Colors.grey.shade300), children: [
                TableRow(children: [
                  for (final h in [context.tr('الأب × الأم', 'Sire × Dam'), 'n', context.tr('أحياء/بطن', 'Alive/litter'), context.tr('وزن الفطام/رأس كغ', 'Wean wt/kit kg')])
                    Padding(padding: const EdgeInsets.all(4), child: Text(h, style: const TextStyle(fontWeight: FontWeight.bold)))
                ]),
                for (final r in crosses) TableRow(children: [for (final c in r) Padding(padding: const EdgeInsets.all(4), child: Text(c))]),
              ]),
            SectionTitle(context.tr('خطة تحسين وراثي متعددة الأجيال (توقع إحصائي)', 'Multi-generation improvement plan (statistical expectation)')),
            Text('${context.tr('الصفة', 'Trait')}: ${context.tr('الزيادة اليومية في الوزن (غ/يوم) للمفطوم/التسمين', 'ADG (g/day) of weaned/fattening')}'),
            Text('${context.tr('من السجلات', 'From records')}: n=$adgN, ${context.tr('المتوسط', 'mean')} ${fmt(adgMean)}, σ ${fmt(adgSd)}'),
            const SizedBox(height: 8),
            TextField(
              controller: h2,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                  labelText: context.tr('المكافئ الوراثي h² (0–1) من مرجع علمي لخطك الإنتاجي', 'Heritability h² (0–1) from a reference for your line'),
                  helperText: context.tr('لا يضع البرنامج قيمة افتراضية — أدخلها من مصدر موثق', 'No default — enter from a documented source')),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            TextField(
                controller: retained,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: context.tr('نسبة الحيوانات المحتفظ بها للتربية %', 'Fraction retained for breeding %')),
                onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            TextField(
                controller: gens,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: context.tr('عدد الأجيال', 'Generations')),
                onChanged: (_) => setState(() {})),
            const SizedBox(height: 8),
            if (resp == null)
              InfoBanner(context.tr('يلزم h² صحيح ونسبة احتفاظ بين 1 و99% وسجلات وزن لعدة حيوانات (≥2).', 'Need valid h², retained 1–99% and weight records for ≥2 animals.'))
            else ...[
              Text('${context.tr('شدة الانتخاب', 'Selection intensity')} i = ${QuantGen.intensity(pr).toStringAsFixed(3)}'),
              Text('${context.tr('الاستجابة المتوقعة لكل جيل', 'Expected response per generation')} R = i·h²·σ = ${resp.toStringAsFixed(2)} g/d'),
              for (var k = 1; k <= g && k <= 20; k++)
                Text('${context.tr('الجيل', 'Generation')} $k: ${fmt((adgMean ?? 0) + resp * k)} g/d'),
              InfoBanner(
                  context.tr('هذه توقعات إحصائية (معادلة المربي) وليست نتائج مسجلة. تفترض ثبات البيئة وعدم تراكم القرابة. التزم بحد القرابة عند اختيار الأزواج.',
                      'Statistical expectation (breeder\'s equation), not recorded results. Assumes stable environment and controlled inbreeding.'),
                  color: AppColors.warning),
            ],
          ]),
        ]),
      ),
    );
  }
}

extension _IfEmpty on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
