import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/farm_design.dart';
import '../../engines/stats.dart';
import '../herd/herd_screen.dart';
import '../specs.dart';
import '../widgets/common.dart';
import '../widgets/entity.dart';

class DesignScreen extends StatelessWidget {
  const DesignScreen({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(
            title: Text(context.tr('تصميم المزرعة وهندستها', 'Farm design & engineering')),
            bottom: TabBar(isScrollable: true, tabs: [
              Tab(text: context.tr('حاسبة التصميم', 'Sizing')),
              Tab(text: context.tr('الطاقة والشمسية', 'Energy & solar')),
              Tab(text: context.tr('المخطط ثنائي الأبعاد', '2D layout')),
              Tab(text: context.tr('التنبؤ بالتوسع', 'Expansion forecast')),
            ]),
          ),
          body: const TabBarView(physics: NeverScrollableScrollPhysics(), children: [SizingTab(), EnergyTab(), LayoutTab(), ExpansionTab()]),
        ),
      );
}

class _NumField {
  final String key;
  final String ar, en;
  final String def;
  const _NumField(this.key, this.ar, this.en, this.def);
}

class SizingTab extends StatefulWidget {
  const SizingTab({super.key});
  @override
  State<SizingTab> createState() => _SizingTabState();
}

class _SizingTabState extends State<SizingTab> {
  static const fields = [
    _NumField('does', 'عدد الأمهات', 'Does', ''),
    _NumField('bucks', 'عدد الذكور', 'Bucks', ''),
    _NumField('litters', 'عدد البطون/أم/سنة (من سجلاتك)', 'Litters/doe/year (your records)', ''),
    _NumField('weaned', 'المفطوم/بطن (من سجلاتك)', 'Weaned/litter (your records)', ''),
    _NumField('fatDays', 'مدة التسمين من الفطام للتسويق (يوم)', 'Fattening days weaning→market', ''),
    _NumField('perCage', 'أرانب تسمين لكل قفص', 'Fatteners per cage', ''),
    _NumField('cageL', 'طول القفص (م)', 'Cage length (m)', ''),
    _NumField('cageW', 'عرض القفص (م)', 'Cage width (m)', ''),
    _NumField('tiers', 'عدد الطوابق', 'Tiers', '1'),
    _NumField('service', 'معامل الممرات والخدمات (× مساحة الأقفاص)', 'Aisle/service factor (× cage area)', '1.5'),
    _NumField('quar', 'نسبة أقفاص الحجر من أقفاص التربية', 'Quarantine fraction of breeding cages', '0.05'),
    _NumField('spare', 'نسبة الأقفاص الاحتياطية', 'Spare cage fraction', '0.10'),
    _NumField('height', 'ارتفاع المبنى (م)', 'Building height (m)', '3'),
    _NumField('ach', 'تغييرات الهواء/ساعة (ACH)', 'Air changes per hour', '10'),
    _NumField('ventKg', 'تهوية صيفية م³/ساعة لكل كغ وزن حي (اختياري)', 'Summer ventilation m³/h per kg LW (optional)', ''),
    _NumField('wBreeder', 'متوسط وزن الأمهات/الذكور (كغ)', 'Avg breeder weight (kg)', ''),
    _NumField('wFattener', 'متوسط وزن أرانب التسمين (كغ)', 'Avg fattener weight (kg)', ''),
    _NumField('waterB', 'ماء لكل أم/ذكر (لتر/يوم)', 'Water per breeder (L/day)', ''),
    _NumField('waterF', 'ماء لكل أرنب تسمين (لتر/يوم)', 'Water per fattener (L/day)', ''),
    _NumField('feedDay', 'استهلاك العلف للمزرعة (كغ/يوم)', 'Farm feed use (kg/day)', ''),
    _NumField('storeDays', 'أيام تخزين العلف', 'Feed storage days', '14'),
    _NumField('density', 'الكثافة الظاهرية للعلف (كغ/م³)', 'Feed bulk density (kg/m³)', ''),
  ];
  final Map<String, TextEditingController> c = {for (final f in fields) f.key: TextEditingController(text: f.def)};
  FarmDesignResult? res;
  String? err;

  double? _v(String k) => double.tryParse(c[k]!.text.replaceAll(',', '.'));

  void _run() {
    final req = ['does', 'bucks', 'litters', 'weaned', 'fatDays', 'perCage', 'cageL', 'cageW'];
    final missing = req.where((k) => _v(k) == null).toList();
    if (missing.isNotEmpty) {
      setState(() => err = context.tr('حقول مطلوبة ناقصة', 'Missing required fields'));
      return;
    }
    setState(() {
      err = null;
      res = FarmDesignEngine.run(FarmDesignInput(
        does: _v('does')!.round(),
        bucks: _v('bucks')!.round(),
        littersPerDoeYear: _v('litters')!,
        weanedPerLitter: _v('weaned')!,
        fatteningDays: _v('fatDays')!.round(),
        fattenersPerCage: _v('perCage')!.round(),
        cageLengthM: _v('cageL')!,
        cageWidthM: _v('cageW')!,
        tiers: (_v('tiers') ?? 1).round(),
        serviceAreaFactor: _v('service') ?? 1.5,
        quarantineFraction: _v('quar') ?? 0.05,
        spareFraction: _v('spare') ?? 0.1,
        roomHeightM: _v('height') ?? 3,
        airChangesPerHour: _v('ach') ?? 10,
        ventM3hPerKg: _v('ventKg') ?? 0,
        avgWeightBreederKg: _v('wBreeder') ?? 0,
        avgWeightFattenerKg: _v('wFattener') ?? 0,
        waterLPerBreederDay: _v('waterB') ?? 0,
        waterLPerFattenerDay: _v('waterF') ?? 0,
        feedKgPerDay: _v('feedDay') ?? 0,
        feedStorageDays: _v('storeDays') ?? 14,
        feedBulkDensityKgM3: _v('density') ?? 0,
      ));
    });
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final r = res;
    return ListView(padding: const EdgeInsets.all(12), children: [
      InfoBanner(
          context.tr('أدخل بيانات مزرعتك. المعاملات الافتراضية (الممرات، الاحتياطي، الحجر) افتراضات إدارية قابلة للتعديل. معدل 10–15 تغيير هواء/ساعة مذكور في دليل العناية بحيوانات المختبر.',
              'Enter your farm data. Default factors (aisles, spare, quarantine) are editable management assumptions. 10–15 ACH is cited by the Guide for laboratory animals.'),
          color: AppColors.grey),
      for (final f in fields)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(controller: c[f.key], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: ar ? f.ar : f.en)),
        ),
      if (err != null) InfoBanner(err!, color: AppColors.danger),
      FilledButton.icon(onPressed: _run, icon: const Icon(Icons.calculate), label: Text(context.tr('احسب', 'Calculate'))),
      if (r != null) ...[
        SectionTitle(context.tr('النتائج', 'Results')),
        for (final row in [
          [context.tr('أقفاص التربية (أمهات + ذكور)', 'Breeding cages (does + bucks)'), '${r.breedingCages}'],
          [context.tr('متوسط أرانب التسمين الموجودة', 'Average fatteners on hand'), fmt(r.avgFatteners, digits: 0)],
          [context.tr('أقفاص التسمين', 'Fattening cages'), '${r.fatteningCages}'],
          [context.tr('أقفاص الحجر الصحي', 'Quarantine cages'), '${r.quarantineCages}'],
          [context.tr('أقفاص احتياطية', 'Spare cages'), '${r.spareCages}'],
          [context.tr('إجمالي الأقفاص', 'Total cages'), '${r.totalCages}'],
          [context.tr('صناديق الولادة (1 لكل أم)', 'Nest boxes (1 per doe)'), '${r.nestBoxes}'],
          [context.tr('المعالف / المشارب (1 لكل قفص)', 'Feeders / drinkers (1 per cage)'), '${r.feeders} / ${r.drinkers}'],
          [context.tr('مساحة أرضية الأقفاص م²', 'Cage floor area m²'), fmt(r.cageFloorAreaM2)],
          [context.tr('مساحة المبنى م²', 'Building area m²'), fmt(r.buildingAreaM2)],
          [context.tr('حجم المبنى م³', 'Building volume m³'), fmt(r.roomVolumeM3, digits: 0)],
          [context.tr('التهوية (طريقة ACH) م³/ساعة', 'Ventilation (ACH) m³/h'), fmt(r.ventilationAchM3h, digits: 0)],
          [context.tr('التهوية (لكل كغ وزن حي) م³/ساعة', 'Ventilation (per kg LW) m³/h'), r.ventilationPerKgM3h > 0 ? fmt(r.ventilationPerKgM3h, digits: 0) : '-'],
          [context.tr('الوزن الحي الكلي كغ', 'Total live weight kg'), r.liveWeightKg > 0 ? fmt(r.liveWeightKg, digits: 0) : '-'],
          [context.tr('احتياج المياه لتر/يوم', 'Water need L/day'), r.waterLPerDay > 0 ? fmt(r.waterLPerDay, digits: 0) : '-'],
          [context.tr('حجم مخزن العلف م³', 'Feed storage m³'), r.feedStorageM3 > 0 ? fmt(r.feedStorageM3) : '-'],
        ])
          ListTile(dense: true, title: Text(row[0]), trailing: Text(row[1], style: const TextStyle(fontWeight: FontWeight.bold))),
        InfoBanner(
            context.tr('التبريد/التدفئة والإضاءة: احسبها مع مهندس بناءً على المناخ المحلي والعزل؛ التطبيق يعطي التهوية ومتطلبات الكهرباء في تبويب الطاقة.',
                'Cooling/heating and lighting depend on local climate and insulation — size with an engineer; see the Energy tab for electrical loads.'),
            color: AppColors.grey),
      ],
    ]);
  }
}

class EnergyTab extends StatefulWidget {
  const EnergyTab({super.key});
  @override
  State<EnergyTab> createState() => _EnergyTabState();
}

class _EnergyTabState extends State<EnergyTab> {
  List<DbRow> eq = [];
  final psh = TextEditingController();
  final pr = TextEditingController(text: '0.75');
  final aut = TextEditingController(text: '1');
  final dod = TextEditingController(text: '0.8');
  final tariff = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    eq = await Repo.i.query('equipment', where: 'farm_id = ?', args: [st.farmId]);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final list = [
      for (final e in eq)
        Equipment(e['name'] as String, Repo.d(e['watts']) ?? 0, Repo.d(e['hours_per_day']) ?? 0, (e['qty'] as int?) ?? 1, night: e['night'] == 1)
    ];
    final r = EnergyEngine.run(list,
        peakSunHours: double.tryParse(psh.text) ?? 0,
        performanceRatio: double.tryParse(pr.text) ?? 0.75,
        autonomyDays: double.tryParse(aut.text) ?? 1,
        depthOfDischarge: double.tryParse(dod.text) ?? 0.8);
    final t = double.tryParse(tariff.text);
    return ListView(padding: const EdgeInsets.all(12), children: [
      OutlinedButton.icon(
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => EntityListScreen(spec: Specs.equipment)));
            _load();
          },
          icon: const Icon(Icons.electrical_services),
          label: Text('${context.tr('إدارة المعدات', 'Manage equipment')} (${eq.length})')),
      ListTile(title: Text(context.tr('الاستهلاك اليومي', 'Daily consumption')), trailing: Text('${fmt(r.kwhPerDay, digits: 2)} kWh')),
      ListTile(title: Text(context.tr('الاستهلاك الشهري', 'Monthly consumption')), trailing: Text('${fmt(r.kwhPerMonth, digits: 1)} kWh')),
      ListTile(title: Text(context.tr('الاستهلاك الليلي', 'Night consumption')), trailing: Text('${fmt(r.nightKwh, digits: 2)} kWh')),
      TextField(controller: tariff, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('سعر الكيلوواط ساعة', 'Price per kWh')), onChanged: (_) => setState(() {})),
      if (t != null) ListTile(title: Text(context.tr('تكلفة الكهرباء الشهرية', 'Monthly electricity cost')), trailing: Text(fmt(r.kwhPerMonth * t, digits: 2))),
      SectionTitle(context.tr('الطاقة الشمسية', 'Solar PV')),
      TextField(
          controller: psh,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: context.tr('ساعات الذروة الشمسية لموقعك (ساعة/يوم)', 'Peak sun hours at your site (h/day)'), helperText: context.tr('من بيانات الإشعاع المحلية', 'From local irradiance data')),
          onChanged: (_) => setState(() {})),
      TextField(controller: pr, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('نسبة الأداء للنظام', 'System performance ratio')), onChanged: (_) => setState(() {})),
      TextField(controller: aut, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('أيام الاستقلالية للبطاريات', 'Battery autonomy days')), onChanged: (_) => setState(() {})),
      TextField(controller: dod, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('عمق التفريغ المسموح', 'Allowed depth of discharge')), onChanged: (_) => setState(() {})),
      ListTile(title: Text(context.tr('قدرة الألواح المطلوبة', 'Required PV size')), trailing: Text(r.pvKwp == null ? '-' : '${fmt(r.pvKwp, digits: 2)} kWp')),
      ListTile(title: Text(context.tr('سعة البطاريات (للأحمال الليلية)', 'Battery capacity (night loads)')), trailing: Text(r.batteryKwh == null ? '-' : '${fmt(r.batteryKwh, digits: 2)} kWh')),
      Text(context.tr('kWp = kWh يومي ÷ (ساعات الذروة × نسبة الأداء). البطارية = kWh الليلي × أيام الاستقلالية ÷ عمق التفريغ.', 'kWp = daily kWh ÷ (peak sun hours × PR). Battery = night kWh × autonomy ÷ DoD.'),
          style: const TextStyle(fontSize: 11)),
    ]);
  }
}

class LayoutTab extends StatefulWidget {
  const LayoutTab({super.key});
  @override
  State<LayoutTab> createState() => _LayoutTabState();
}

class _LayoutTabState extends State<LayoutTab> {
  double roomW = 20, roomL = 10;
  List<DbRow> items = [];
  final Map<int, Offset> pos = {};

  static const kinds = {
    'cages': ['بلوك أقفاص', 'Cage block', 0xFF2E7D32],
    'maternity': ['منطقة الأمهات', 'Maternity', 0xFFAD1457],
    'males': ['منطقة الذكور', 'Bucks', 0xFF1565C0],
    'fattening': ['منطقة التسمين', 'Fattening', 0xFF6A1B9A],
    'quarantine': ['الحجر الصحي', 'Quarantine', 0xFFC62828],
    'feed_store': ['مخزن العلف', 'Feed store', 0xFFEF6C00],
    'manure': ['تجميع المخلفات', 'Manure', 0xFF5D4037],
    'office': ['مكتب/خدمات', 'Office/services', 0xFF607D8B],
    'aisle': ['ممر', 'Aisle', 0xFF9E9E9E],
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    roomW = double.tryParse(await Repo.i.setting('layout.${st.farmId}.w') ?? '') ?? 20;
    roomL = double.tryParse(await Repo.i.setting('layout.${st.farmId}.l') ?? '') ?? 10;
    items = await Repo.i.query('layout_items', where: 'farm_id = ?', args: [st.farmId]);
    pos
      ..clear()
      ..addAll({for (final i in items) i['id'] as int: Offset(Repo.d(i['x']) ?? 0, Repo.d(i['y']) ?? 0)});
    if (mounted) setState(() {});
  }

  Future<void> _room() async {
    final st = context.read<AppState>();
    final w = TextEditingController(text: '$roomW'), l = TextEditingController(text: '$roomL');
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: Text(context.tr('أبعاد المكان (م)', 'Site dimensions (m)')),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: w, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('الطول', 'Length'))),
                TextField(controller: l, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('العرض', 'Width'))),
              ]),
              actions: [FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save')))],
            ));
    if (ok != true) return;
    final a = double.tryParse(w.text), b = double.tryParse(l.text);
    if (a == null || b == null || a <= 0 || b <= 0) return;
    await Repo.i.setSetting('layout.${st.farmId}.w', '$a');
    await Repo.i.setSetting('layout.${st.farmId}.l', '$b');
    _load();
  }

  Future<void> _addOrEdit([DbRow? row]) async {
    final st = context.read<AppState>();
    String kind = (row?['kind'] as String?) ?? 'cages';
    final label = TextEditingController(text: row?['label'] as String? ?? '');
    final w = TextEditingController(text: '${row?['w'] ?? 2}'), h = TextEditingController(text: '${row?['h'] ?? 1}');
    final r = await showDialog<String>(
        context: context,
        builder: (c) => StatefulBuilder(
            builder: (c, set) => AlertDialog(
                  title: Text(row == null ? context.tr('إضافة عنصر', 'Add element') : context.tr('تعديل عنصر', 'Edit element')),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    DropdownButtonFormField<String>(
                      value: kind,
                      items: [for (final e in kinds.entries) DropdownMenuItem(value: e.key, child: Text(context.isAr ? e.value[0] as String : e.value[1] as String))],
                      onChanged: (v) => set(() => kind = v!),
                    ),
                    TextField(controller: label, decoration: InputDecoration(labelText: context.tr('التسمية', 'Label'))),
                    TextField(controller: w, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('الطول (م)', 'Length (m)'))),
                    TextField(controller: h, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('العرض (م)', 'Width (m)'))),
                  ]),
                  actions: [
                    if (row != null) TextButton(onPressed: () => Navigator.pop(c, 'delete'), child: Text(context.tr('حذف', 'Delete'), style: const TextStyle(color: AppColors.danger))),
                    FilledButton(onPressed: () => Navigator.pop(c, 'save'), child: Text(context.tr('حفظ', 'Save'))),
                  ],
                )));
    if (r == null) return;
    if (r == 'delete') {
      await Repo.i.delete('layout_items', row!['id'] as int);
    } else {
      final ww = double.tryParse(w.text) ?? 1, hh = double.tryParse(h.text) ?? 1;
      await Repo.i.save('layout_items', {
        if (row != null) 'id': row['id'],
        'farm_id': st.farmId,
        'kind': kind,
        'label': label.text.trim(),
        'w': ww,
        'h': hh,
        'x': row?['x'] ?? 0.0,
        'y': row?['y'] ?? 0.0,
      });
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final used = items.fold<double>(0, (s, i) => s + (Repo.d(i['w']) ?? 0) * (Repo.d(i['h']) ?? 0));
    final total = roomW * roomL;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          Expanded(
              child: Text(
                  '${context.tr('المكان', 'Site')} ${fmt(roomW)}×${fmt(roomL)} م = ${fmt(total)} م² • ${context.tr('مستخدم', 'used')} ${fmt(used)} • ${context.tr('متبقٍ', 'free')} ${fmt(total - used)} م²',
                  style: TextStyle(color: used > total ? AppColors.danger : null))),
          IconButton(onPressed: _room, icon: const Icon(Icons.aspect_ratio)),
          IconButton(onPressed: () => _addOrEdit(), icon: const Icon(Icons.add_box)),
        ]),
      ),
      Expanded(
        child: LayoutBuilder(builder: (c, cons) {
          final scale = ((cons.maxWidth - 16) / roomW).clamp(1.0, 200.0).toDouble();
          final hPx = roomL * scale;
          return SingleChildScrollView(
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Container(
                margin: const EdgeInsets.all(8),
                width: roomW * scale,
                height: hPx,
                decoration: BoxDecoration(border: Border.all(color: AppColors.darkGreen, width: 2), color: AppColors.lightGreen.withOpacity(0.05)),
                child: Stack(children: [
                  for (final it in items)
                    Builder(builder: (_) {
                      final id = it['id'] as int;
                      final o = pos[id] ?? Offset.zero;
                      final w = (Repo.d(it['w']) ?? 1) * scale, h = (Repo.d(it['h']) ?? 1) * scale;
                      final k = kinds[it['kind']] ?? kinds['cages']!;
                      return Positioned(
                        left: o.dx * scale,
                        top: o.dy * scale,
                        child: GestureDetector(
                          onTap: () => _addOrEdit(it),
                          onPanUpdate: (d) => setState(() {
                            final nx = (o.dx + d.delta.dx / scale).clamp(0.0, (roomW - (Repo.d(it['w']) ?? 1)).clamp(0.0, roomW)).toDouble();
                            final ny = (o.dy + d.delta.dy / scale).clamp(0.0, (roomL - (Repo.d(it['h']) ?? 1)).clamp(0.0, roomL)).toDouble();
                            pos[id] = Offset(nx, ny);
                          }),
                          onPanEnd: (_) => Repo.i.update('layout_items', id, {'x': pos[id]!.dx, 'y': pos[id]!.dy}, audit: false),
                          child: Container(
                            width: w,
                            height: h,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: Color(k[2] as int).withOpacity(0.7), border: Border.all(color: Colors.white)),
                            child: Text(
                                '${(it['label'] as String?)?.isNotEmpty == true ? it['label'] : (context.isAr ? k[0] : k[1])}\n${fmt(Repo.d(it['w']))}×${fmt(Repo.d(it['h']))}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white, fontSize: 10)),
                          ),
                        ),
                      );
                    }),
                ]),
              ),
            ),
          );
        }),
      ),
      Padding(
          padding: const EdgeInsets.all(6),
          child: Text(context.tr('اسحب العناصر لتحريكها • اضغط للتعديل أو الحذف', 'Drag to move • tap to edit/delete'), style: const TextStyle(fontSize: 11))),
    ]);
  }
}

class ExpansionTab extends StatefulWidget {
  const ExpansionTab({super.key});
  @override
  State<ExpansionTab> createState() => _ExpansionTabState();
}

class _ExpansionTabState extends State<ExpansionTab> {
  int head = 0;
  double cap = 0;
  double? growth;
  int? days;
  int kits = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    head = await Repo.i.count('rabbits', where: 'farm_id = ? AND $aliveWhere', args: [st.farmId]);
    cap = await Repo.i.sum('cages', 'capacity', where: 'farm_id = ?', args: [st.farmId]);
    final k = await Repo.i.raw(
        'SELECT COALESCE(SUM(born_alive - died_pre_weaning + fostered_in - fostered_out),0) n FROM kindlings k JOIN rabbits d ON d.id = k.doe_id WHERE d.farm_id = ? AND k.weaning_date IS NULL',
        [st.farmId]);
    kits = ((k.first['n'] as num?) ?? 0).toInt();
    final since = Repo.dayIso(DateTime.now().subtract(const Duration(days: 60)));
    final born = await Repo.i.raw(
        'SELECT COALESCE(SUM(born_alive),0) n FROM kindlings k JOIN rabbits d ON d.id = k.doe_id WHERE d.farm_id = ? AND k.date >= ?', [st.farmId, since]);
    final exits = await Repo.i.count('rabbits', where: "farm_id = ? AND status IN ('sold','dead') AND exit_date >= ?", args: [st.farmId, since]);
    final hasHistory = await Repo.i.count('kindlings') > 0 || exits > 0;
    growth = hasHistory ? (((born.first['n'] as num?) ?? 0).toDouble() - exits) / 60 : null;
    days = growth == null || cap <= 0 ? null : ExpansionForecaster.daysUntilFull(head + kits, cap.round(), growth!);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(12), children: [
        ListTile(title: Text(context.tr('الأرانب الحالية', 'Current head')), trailing: Text('$head')),
        ListTile(title: Text(context.tr('مواليد قبل الفطام (ستحتاج أقفاصاً)', 'Kits before weaning (will need cages)')), trailing: Text('$kits')),
        ListTile(title: Text(context.tr('سعة الأقفاص المسجلة', 'Recorded cage capacity')), trailing: Text(fmt(cap, digits: 0))),
        ListTile(
            title: Text(context.tr('صافي النمو اليومي (آخر 60 يوماً: مواليد − خروج)', 'Net daily growth (60 d: births − exits)')),
            trailing: Text(growth == null ? '-' : fmt(growth, digits: 2))),
        ListTile(
          title: Text(context.tr('الأيام المتوقعة حتى امتلاء الأقفاص', 'Projected days until cages are full')),
          trailing: Text(days == null ? '-' : '$days', style: TextStyle(fontWeight: FontWeight.bold, color: (days ?? 999) < 30 ? AppColors.danger : null)),
        ),
        if (cap <= 0) InfoBanner(context.tr('سجّل الأقفاص وسعتها أولاً (القطيع → الأقفاص)', 'Register cages and capacities first')),
        OutlinedButton.icon(
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => EntityListScreen(spec: Specs.cages)));
              _load();
            },
            icon: const Icon(Icons.grid_view),
            label: Text(context.tr('إدارة الأقفاص', 'Manage cages'))),
        InfoBanner(context.tr('توقع خطي من السجلات الفعلية (افتراض استمرار المعدل الحالي) — يُنبَّه عند إشغال 90% (قابل للتعديل).',
            'Linear projection from records (assumes current rate continues) — alert at 90% occupancy (editable).'), color: AppColors.grey),
      ]);
}
