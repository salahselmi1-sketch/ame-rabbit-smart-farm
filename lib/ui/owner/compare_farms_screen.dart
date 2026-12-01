import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/business.dart';
import '../widgets/common.dart';

/// Side-by-side KPIs of all farms on this device (consultants, cooperatives,
/// owners with several sites). Only recorded data; "-" when not enough.
class CompareFarmsScreen extends StatefulWidget {
  const CompareFarmsScreen({super.key});
  @override
  State<CompareFarmsScreen> createState() => _CompareFarmsScreenState();
}

class _CompareFarmsScreenState extends State<CompareFarmsScreen> {
  List<FarmKpi> farms = [];
  Map<String, Map<String, int>> ranks = {};
  bool anonymous = false;
  bool loading = true;

  static const kpis = <String, List<String>>{
    'head': ['عدد الأرانب', 'Head count'],
    'mortality30': ['النفوق 30 يوماً %', 'Mortality 30 d %'],
    'kindlingRate': ['نجاح التلقيح %', 'Kindling rate %'],
    'bornAlive': ['المواليد الأحياء/بطن', 'Born alive / litter'],
    'weaningRate': ['نسبة الفطام %', 'Weaning rate %'],
    'incomePerHead': ['الإيراد/رأس (90 يوماً)', 'Income per head (90 d)'],
    'net90': ['الصافي 90 يوماً', 'Net 90 d'],
  };
  static const lowerBetter = {'mortality30'};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<double?> _one(String sql, List<Object?> args) async {
    final r = await Repo.i.raw(sql, args);
    final v = r.isEmpty ? null : r.first.values.first;
    return v is num ? v.toDouble() : null;
  }

  Future<void> _load() async {
    final out = <FarmKpi>[];
    final d30 = Repo.dayIso(DateTime.now().subtract(const Duration(days: 30)));
    final d90 = Repo.dayIso(DateTime.now().subtract(const Duration(days: 90)));
    for (final f in await Repo.i.query('farms', orderBy: 'id')) {
      final id = f['id'];
      final head = await Repo.i.count('rabbits', where: "farm_id = ? AND status IN ('present','sick','isolated')", args: [id]);
      final dead = await Repo.i.count('rabbits', where: "farm_id = ? AND status = 'dead' AND exit_date >= ?", args: [id, d30]);
      final decided = await _one("SELECT COUNT(*) FROM matings WHERE farm_id = ? AND palpation_result IN ('positive','negative')", [id]);
      final positive = await _one("SELECT COUNT(*) FROM matings WHERE farm_id = ? AND palpation_result = 'positive'", [id]);
      final born = await _one('SELECT AVG(k.born_alive) FROM kindlings k JOIN rabbits r ON r.id = k.doe_id WHERE r.farm_id = ?', [id]);
      final wean = await _one(
          'SELECT CAST(SUM(k.weaned_count) AS REAL) / NULLIF(SUM(k.born_alive), 0) FROM kindlings k JOIN rabbits r ON r.id = k.doe_id '
          'WHERE r.farm_id = ? AND k.weaned_count IS NOT NULL',
          [id]);
      final inc = await _one("SELECT SUM(amount) FROM transactions WHERE farm_id = ? AND type = 'income' AND date >= ?", [id, d90]);
      final exp = await _one("SELECT SUM(amount) FROM transactions WHERE farm_id = ? AND type = 'expense' AND date >= ?", [id, d90]);
      out.add(FarmKpi('${f['name']}', {
        'head': head.toDouble(),
        'mortality30': head + dead == 0 ? null : dead / (head + dead) * 100,
        'kindlingRate': (decided ?? 0) < 5 ? null : (positive ?? 0) / decided! * 100,
        'bornAlive': born,
        'weaningRate': wean == null ? null : wean * 100,
        'incomePerHead': head == 0 || inc == null ? null : inc / head,
        'net90': inc == null && exp == null ? null : (inc ?? 0) - (exp ?? 0),
      }));
    }
    farms = out;
    ranks = rankFarms(out, lowerBetter);
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('مقارنة المزارع', 'Compare farms')), actions: [
        IconButton(
            tooltip: context.tr('إخفاء الأسماء', 'Hide names'),
            icon: Icon(anonymous ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => anonymous = !anonymous)),
      ]),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : farms.length < 2
              ? EmptyState(context.tr('أضف مزرعتين على الأقل من لوحة المالك ← المزارع', 'Add at least two farms in Owner panel → Farms'))
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: [
                      DataColumn(label: Text(context.tr('المؤشر', 'KPI'))),
                      for (var i = 0; i < farms.length; i++) DataColumn(label: Text(anonymous ? '${context.tr('مزرعة', 'Farm')} ${String.fromCharCode(65 + i)}' : farms[i].farm)),
                    ],
                    rows: [
                      for (final k in kpis.entries)
                        DataRow(cells: [
                          DataCell(Text(ar ? k.value[0] : k.value[1])),
                          for (final f in farms)
                            DataCell(Text(
                              fmt(f.values[k.key]),
                              style: TextStyle(
                                  fontWeight: ranks[k.key]?[f.farm] == 1 ? FontWeight.bold : null,
                                  color: ranks[k.key]?[f.farm] == 1 ? AppColors.ok : null),
                            )),
                        ]),
                    ],
                  ),
                ),
    );
  }
}
