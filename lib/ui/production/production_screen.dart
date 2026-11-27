import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/stats.dart';
import '../widgets/common.dart';

class ProductionKpis {
  double? birthWeightPerKitG, weaningWeightPerKitKg, adgG, fcr, mortalityPct, fertilityPct, pregnancyPct, litterSize, weaningSuccessPct;
  double? daysToMarket;
  int matings = 0, kindlings = 0;
  List<String> months = [];
  List<double> litterByMonth = [], weanedByMonth = [];
  List<List<String>> cycles = [];
  int hotReadings = 0;

  static Future<ProductionKpis> load(int farmId, int days, double? marketKg) async {
    final k = ProductionKpis();
    final since = Repo.dayIso(DateTime.now().subtract(Duration(days: days)));
    final kd = await Repo.i.raw(
        'SELECT k.* FROM kindlings k JOIN rabbits d ON d.id = k.doe_id WHERE d.farm_id = ? AND k.date >= ? ORDER BY k.date', [farmId, since]);
    k.kindlings = kd.length;
    var bw = 0.0, bwN = 0, ww = 0.0, wwN = 0, alive = 0, weaned = 0, aliveForWeaned = 0;
    for (final r in kd) {
      final a = r['born_alive'] as int? ?? 0;
      alive += a;
      final b = Repo.d(r['birth_weight_total_kg']);
      if (b != null && a > 0) {
        bw += b * 1000;
        bwN += a;
      }
      final wn = r['weaned_count'] as int?;
      final wt = Repo.d(r['weaning_weight_total_kg']);
      if (wn != null) {
        weaned += wn;
        aliveForWeaned += a;
        if (wt != null && wn > 0) {
          ww += wt;
          wwN += wn;
        }
      }
    }
    k.birthWeightPerKitG = bwN > 0 ? bw / bwN : null;
    k.weaningWeightPerKitKg = wwN > 0 ? ww / wwN : null;
    k.litterSize = kd.isEmpty ? null : alive / kd.length;
    k.weaningSuccessPct = aliveForWeaned > 0 ? weaned / aliveForWeaned * 100 : null;
    final ms = await Repo.i.query('matings', where: "farm_id = ? AND date >= ? AND status IN ('kindled','failed')", args: [farmId, since]);
    k.matings = ms.length;
    final ok = ms.where((m) => m['status'] == 'kindled').length;
    k.fertilityPct = ms.isEmpty ? null : ok / ms.length * 100;
    final palp = await Repo.i.query('matings', where: "farm_id = ? AND date >= ? AND palpation_result IN ('positive','negative')", args: [farmId, since]);
    k.pregnancyPct = palp.isEmpty ? null : palp.where((m) => m['palpation_result'] == 'positive').length / palp.length * 100;
    // mortality in period
    final dead = await Repo.i.count('rabbits', where: "farm_id = ? AND status = 'dead' AND exit_date >= ?", args: [farmId, since]);
    final aliveNow = await Repo.i.count('rabbits', where: "farm_id = ? AND status IN ('present','sick','isolated')", args: [farmId]);
    k.mortalityPct = (aliveNow + dead) == 0 ? null : dead / (aliveNow + dead) * 100;
    // ADG & gain for growing animals
    final growing = await Repo.i.query('rabbits', where: "farm_id = ? AND production_status IN ('weaned','fattening')", args: [farmId]);
    final adgs = <double>[];
    final toMarket = <double>[];
    var gain = 0.0;
    for (final r in growing) {
      final w = await Repo.i.query('weights', where: 'rabbit_id = ? AND date >= ?', args: [r['id'], since], orderBy: 'date');
      if (w.length < 2) continue;
      final d0 = DateTime.parse(w.first['date'] as String), d1 = DateTime.parse(w.last['date'] as String);
      final w0 = Repo.d(w.first['weight_kg'])!, w1 = Repo.d(w.last['weight_kg'])!;
      final a = Stats.adg(w0, d0, w1, d1);
      if (a != null) adgs.add(a);
      gain += w1 - w0;
      if (marketKg != null && w1 < marketKg) {
        final dt = Stats.daysToTarget([for (final e in w) DateTime.parse(e['date'] as String)], [for (final e in w) Repo.d(e['weight_kg'])!], marketKg);
        if (dt != null && dt >= 0) toMarket.add(dt);
      }
    }
    k.adgG = Stats.mean(adgs);
    k.daysToMarket = Stats.mean(toMarket);
    final feed = await Repo.i.sum('feed_logs', 'quantity_kg', where: "farm_id = ? AND date >= ? AND (target LIKE 'group:%' OR target LIKE 'cage:%')", args: [farmId, since]);
    k.fcr = Stats.fcr(feed, gain);
    // by month
    final byM = <String, List<DbRow>>{};
    for (final r in kd) {
      byM.putIfAbsent((r['date'] as String).substring(0, 7), () => []).add(r);
    }
    k.months = byM.keys.toList()..sort();
    for (final m in k.months) {
      final l = byM[m]!;
      final a = l.fold<int>(0, (s, r) => s + (r['born_alive'] as int? ?? 0));
      final dd = l.fold<int>(0, (s, r) => s + (r['born_dead'] as int? ?? 0) + (r['died_pre_weaning'] as int? ?? 0));
      final wn = l.where((r) => r['weaned_count'] != null).toList();
      k.litterByMonth.add(a / l.length);
      k.weanedByMonth.add(wn.isEmpty ? 0.0 : wn.fold<int>(0, (s, r) => s + (r['weaned_count'] as int)) / wn.length);
      k.cycles.add([m, '${l.length}', (a / l.length).toStringAsFixed(1), wn.isEmpty ? '-' : (wn.fold<int>(0, (s, r) => s + (r['weaned_count'] as int)) / wn.length).toStringAsFixed(1), a + dd == 0 ? '-' : '${(dd / (a + dd) * 100).toStringAsFixed(0)}%']);
    }
    k.hotReadings = await Repo.i.count('env_readings', where: "farm_id = ? AND param = 'temp_c' AND value >= 28 AND ts >= ?", args: [farmId, since]);
    return k;
  }
}

class ProductionScreen extends StatefulWidget {
  const ProductionScreen({super.key});
  @override
  State<ProductionScreen> createState() => _ProductionScreenState();
}

class _ProductionScreenState extends State<ProductionScreen> {
  int days = 90;
  ProductionKpis? k;
  Map<String, double?> targets = {};

  static const targetKeys = {
    'adg': ['الزيادة اليومية غ', 'ADG g'],
    'fcr': ['معدل التحويل الغذائي', 'FCR'],
    'mortality': ['النفوق %', 'Mortality %'],
    'fertility': ['الخصوبة %', 'Fertility %'],
    'litter': ['المواليد الأحياء/بطن', 'Born alive/litter'],
    'weaning': ['نجاح الفطام %', 'Weaning success %'],
    'market_kg': ['وزن التسويق المستهدف كغ', 'Target market weight kg'],
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    final s = await Repo.i.settingsWithPrefix('prod.target.');
    targets = {for (final t in targetKeys.keys) t: double.tryParse(s['prod.target.$t'] ?? '')};
    final r = await ProductionKpis.load(st.farmId, days, targets['market_kg']);
    if (mounted) setState(() => k = r);
  }

  Future<void> _editTargets() async {
    final c = {for (final t in targetKeys.keys) t: TextEditingController(text: targets[t]?.toString() ?? '')};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('الأهداف الإنتاجية للمزرعة', 'Farm production targets')),
        content: SingleChildScrollView(
            child: Column(children: [
          for (final t in targetKeys.entries)
            TextField(controller: c[t.key], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.isAr ? t.value[0] : t.value[1])),
        ])),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(context.tr('حفظ', 'Save')))],
      ),
    );
    if (ok != true) return;
    for (final t in targetKeys.keys) {
      await Repo.i.setSetting('prod.target.$t', c[t]!.text.trim().isEmpty ? null : c[t]!.text.trim());
    }
    _load();
  }

  Widget _row(String label, double? actual, String? targetKey, {bool higherBetter = true, int digits = 1}) {
    final t = targetKey == null ? null : targets[targetKey];
    Color? color;
    if (actual != null && t != null) {
      final good = higherBetter ? actual >= t : actual <= t;
      color = good ? AppColors.ok : AppColors.danger;
    }
    return ListTile(
      dense: true,
      title: Text(label),
      subtitle: t == null ? null : Text('${context.tr('المستهدف', 'Target')}: ${fmt(t, digits: digits)}'),
      trailing: Text(fmt(actual, digits: digits), style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: 16)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final x = k;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الإنتاج والتسمين', 'Production & fattening')), actions: [
        IconButton(onPressed: _editTargets, icon: const Icon(Icons.flag), tooltip: context.tr('الأهداف', 'Targets')),
      ]),
      body: x == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: SegmentedButton<int>(
                  segments: const [ButtonSegment(value: 30, label: Text('30')), ButtonSegment(value: 90, label: Text('90')), ButtonSegment(value: 365, label: Text('365'))],
                  selected: {days},
                  onSelectionChanged: (v) {
                    days = v.first;
                    _load();
                  },
                ),
              ),
              Text('  ${context.tr('الفترة: آخر $days يوماً • ${x.kindlings} ولادة • ${x.matings} تلقيح منتهٍ', 'Period: last $days days • ${x.kindlings} kindlings • ${x.matings} completed matings')}'),
              _row(context.tr('وزن الميلاد/مولود (غ)', 'Birth weight/kit (g)'), x.birthWeightPerKitG, null, digits: 0),
              _row(context.tr('وزن الفطام/رأس (كغ)', 'Weaning weight/kit (kg)'), x.weaningWeightPerKitKg, null, digits: 3),
              _row(context.tr('الزيادة اليومية للمفطوم/التسمين (غ/يوم)', 'ADG weaned/fattening (g/d)'), x.adgG, 'adg', digits: 1),
              _row(context.tr('معدل التحويل الغذائي (علف المجموعات والأقفاص ÷ الزيادة)', 'FCR (group/cage feed ÷ gain)'), x.fcr, 'fcr', higherBetter: false, digits: 2),
              _row(context.tr('معدل النفوق %', 'Mortality %'), x.mortalityPct, 'mortality', higherBetter: false),
              _row(context.tr('نسبة الخصوبة (ولادة/تلقيح) %', 'Fertility (kindled/mated) %'), x.fertilityPct, 'fertility'),
              _row(context.tr('نسبة نجاح الحمل (فحص إيجابي) %', 'Pregnancy rate (positive palpation) %'), x.pregnancyPct, null),
              _row(context.tr('متوسط المواليد الأحياء/بطن', 'Avg born alive/litter'), x.litterSize, 'litter'),
              _row(context.tr('نسبة نجاح الفطام %', 'Weaning success %'), x.weaningSuccessPct, 'weaning'),
              _row(context.tr('الأيام المتوقعة للوصول لوزن التسويق (اتجاه خطي)', 'Projected days to market weight (linear trend)'), x.daysToMarket, null, digits: 0),
              if (targets['market_kg'] == null)
                InfoBanner(context.tr('حدد وزن التسويق المستهدف (زر العلم) لحساب العمر المتوقع للتسويق.', 'Set a target market weight (flag button) to project market age.'), color: AppColors.grey),
              SectionTitle(context.tr('أسباب محتملة لانخفاض الإنتاج (من البيانات)', 'Possible causes of low production (from data)')),
              ..._causes(x),
              SectionTitle(context.tr('المواليد الأحياء/بطن حسب الشهر', 'Born alive/litter by month')),
              Padding(padding: const EdgeInsets.all(8), child: SimpleChart(values: x.litterByMonth, labels: x.months.map((m) => m.substring(2)).toList(), bars: true)),
              SectionTitle(context.tr('مقارنة الدورات الإنتاجية', 'Production cycle comparison')),
              if (x.cycles.isEmpty)
                EmptyState(context.tr('لا توجد ولادات في الفترة', 'No kindlings in period'))
              else
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Table(border: TableBorder.all(color: Colors.grey.shade300), children: [
                    TableRow(children: [
                      for (final h in [context.tr('الشهر', 'Month'), context.tr('ولادات', 'Litters'), context.tr('أحياء/بطن', 'Alive/litter'), context.tr('مفطوم/بطن', 'Weaned/litter'), context.tr('نفوق', 'Mortality')])
                        Padding(padding: const EdgeInsets.all(4), child: Text(h, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                    ]),
                    for (final r in x.cycles) TableRow(children: [for (final c in r) Padding(padding: const EdgeInsets.all(4), child: Text(c, style: const TextStyle(fontSize: 12)))]),
                  ]),
                ),
              const SizedBox(height: 24),
            ]),
    );
  }

  List<Widget> _causes(ProductionKpis x) {
    final out = <Widget>[];
    void add(String s) => out.add(ListTile(dense: true, leading: const Icon(Icons.search, color: AppColors.warning), title: Text(s)));
    if (x.hotReadings > 0) {
      add(context.tr('${x.hotReadings} قراءة حرارة ≥ 28°م في الفترة — الحرارة تخفض الخصوبة والاستهلاك.', '${x.hotReadings} temperature readings ≥ 28°C — heat lowers fertility and intake.'));
    }
    final tf = targets['fertility'];
    if (x.fertilityPct != null && tf != null && x.fertilityPct! < tf) {
      add(context.tr('الخصوبة أقل من المستهدف — راجع أعمار الذكور واستخدامها والتغذية وتقرير الانتخاب.', 'Fertility below target — review buck age/use, nutrition and selection report.'));
    }
    final tw = targets['weaning'];
    if (x.weaningSuccessPct != null && tw != null && x.weaningSuccessPct! < tw) {
      add(context.tr('نجاح الفطام أقل من المستهدف — راجع صناديق الولادة والتهاب الضرع وأمراض ما حول الفطام.', 'Weaning success below target — review nest boxes, mastitis, peri-weaning enteritis.'));
    }
    final ta = targets['adg'];
    if (x.adgG != null && ta != null && x.adgG! < ta) {
      add(context.tr('النمو أقل من المستهدف — راجع التركيبة الغذائية والكوكسيديا والكثافة.', 'Growth below target — review formula, coccidiosis, density.'));
    }
    if (x.fcr == null) {
      add(context.tr('لا يمكن حساب معدل التحويل: سجّل العلف المقدم لمجموعات أو أقفاص التسمين (group:/cage:) مع أوزان دورية.',
          'FCR unavailable: record feed for fattening groups/cages (group:/cage:) plus regular weighings.'));
    }
    if (out.isEmpty) out.add(ListTile(dense: true, title: Text(context.tr('لا توجد مؤشرات سلبية في البيانات المتاحة', 'No negative indicators in available data'))));
    return out;
  }
}
