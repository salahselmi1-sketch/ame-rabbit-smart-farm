import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/breeding_calendar.dart';
import '../../engines/pedigree.dart';
import '../../services/notifications.dart';
import '../herd/herd_screen.dart';
import '../widgets/common.dart';

Future<ReproParams> loadRepro() async => ReproParams.fromMap(await Repo.i.settingsWithPrefix('repro.'));

Future<PedigreeEngine> loadPedigree(int farmId) async {
  final all = await Repo.i.query('rabbits', where: 'farm_id = ?', args: [farmId]);
  return PedigreeEngine([for (final r in all) PedigreeNode(r['id'] as int, r['sire_id'] as int?, r['dam_id'] as int?)]);
}

class BreedingScreen extends StatefulWidget {
  const BreedingScreen({super.key});
  @override
  State<BreedingScreen> createState() => _BreedingScreenState();
}

class _BreedingScreenState extends State<BreedingScreen> {
  List<DbRow> active = [], litters = [], history = [];
  Map<int, DbRow> rabbits = {};
  ReproParams params = const ReproParams();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    params = await loadRepro();
    final rs = await Repo.i.query('rabbits', where: 'farm_id = ?', args: [st.farmId]);
    rabbits = {for (final r in rs) r['id'] as int: r};
    active = await Repo.i.query('matings', where: "farm_id = ? AND status = 'active'", args: [st.farmId], orderBy: 'date');
    history = await Repo.i.query('matings', where: "farm_id = ? AND status != 'active'", args: [st.farmId], orderBy: 'date DESC', limit: 200);
    litters = await Repo.i.raw(
        'SELECT k.* FROM kindlings k JOIN rabbits r ON r.id = k.doe_id WHERE r.farm_id = ? AND k.weaning_date IS NULL ORDER BY k.date',
        [st.farmId]);
    if (mounted) setState(() {});
  }

  String _tag(Object? id) => id == null ? '-' : '${rabbits[id]?['tag'] ?? '#$id'}';

  Future<void> _palpation(DbRow m, bool positive) async {
    final id = m['id'] as int;
    await Repo.i.update('matings', id, {
      'palpation_result': positive ? 'positive' : 'negative',
      'status': positive ? 'active' : 'failed',
    });
    await Repo.i.update('rabbits', m['doe_id'] as int, {'production_status': positive ? 'pregnant' : 'breeding'});
    if (!positive) await Reminders.cancelFor('matings', id);
    _load();
  }

  Future<void> _kindling(DbRow m) async {
    final alive = TextEditingController(), dead = TextEditingController(text: '0'), wt = TextEditingController();
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('تسجيل الولادة', 'Record kindling')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: alive, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('المواليد الأحياء', 'Born alive'))),
            TextField(controller: dead, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('المواليد النافقة', 'Born dead'))),
            TextField(
                controller: wt,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: context.tr('الوزن الكلي للبطن عند الولادة (كغ) — اختياري', 'Total litter birth weight (kg) — optional'))),
            TextButton.icon(
                onPressed: () async {
                  final d = await showDatePicker(context: c, firstDate: DateTime(2010), lastDate: DateTime.now(), initialDate: date);
                  if (d != null) set(() => date = d);
                },
                icon: const Icon(Icons.calendar_month),
                label: Text(fmtDate(date))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final a = int.tryParse(alive.text);
    final d = int.tryParse(dead.text) ?? 0;
    if (a == null || a < 0 || a > 25 || d < 0 || d > 25) {
      toast(context, context.tr('قيم غير منطقية', 'Implausible values'), error: true);
      return;
    }
    final kid = await Repo.i.insert('kindlings', {
      'mating_id': m['id'],
      'doe_id': m['doe_id'],
      'date': Repo.dayIso(date),
      'born_alive': a,
      'born_dead': d,
      'birth_weight_total_kg': double.tryParse(wt.text.replaceAll(',', '.')),
    });
    await Repo.i.update('matings', m['id'] as int, {'status': 'kindled', 'palpation_result': 'positive'});
    await Repo.i.update('rabbits', m['doe_id'] as int, {'production_status': a > 0 ? 'lactating' : 'breeding'});
    await Reminders.cancelFor('matings', m['id'] as int);
    final cal = BreedingCalendar(params);
    if (!mounted) return;
    final doeTag = _tag(m['doe_id']);
    if (a > 0) {
      await Reminders.add(
          due: cal.weaningDate(date),
          type: 'weaning',
          title: context.tr('موعد فطام بطن الأنثى $doeTag', 'Weaning due — doe $doeTag'),
          refTable: 'kindlings',
          refId: kid);
    }
    if (!mounted) return;
    await Reminders.add(
        due: cal.earliestRebreed(date),
        type: 'rebreed',
        title: context.tr('أقرب موعد لإعادة تلقيح $doeTag (بعد تقييم حالتها)', 'Earliest re-breeding for $doeTag (after condition check)'),
        refTable: 'kindlings',
        refId: kid);
    _load();
  }

  Future<void> _wean(DbRow k) async {
    final count = TextEditingController(), wt = TextEditingController(), died = TextEditingController(text: '0');
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('تسجيل الفطام', 'Record weaning')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: died, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('نفوق قبل الفطام', 'Died before weaning'))),
            TextField(controller: count, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('عدد المفطومين', 'Weaned count'))),
            TextField(
                controller: wt,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: context.tr('الوزن الكلي عند الفطام (كغ)', 'Total weaning weight (kg)'))),
            TextButton.icon(
                onPressed: () async {
                  final d = await showDatePicker(context: c, firstDate: DateTime(2010), lastDate: DateTime.now(), initialDate: date);
                  if (d != null) set(() => date = d);
                },
                icon: const Icon(Icons.calendar_month),
                label: Text(fmtDate(date))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final n = int.tryParse(count.text);
    final dd = int.tryParse(died.text) ?? 0;
    if (n == null || n < 0) return;
    await Repo.i.update('kindlings', k['id'] as int, {
      'weaned_count': n,
      'died_pre_weaning': dd,
      'weaning_date': Repo.dayIso(date),
      'weaning_weight_total_kg': double.tryParse(wt.text.replaceAll(',', '.')),
    });
    await Repo.i.update('rabbits', k['doe_id'] as int, {'production_status': 'breeding'});
    await Reminders.cancelFor('kindlings', k['id'] as int);
    if (!mounted) return;
    if (n > 0 &&
        await confirm(context, context.tr('هل تريد تسجيل $n مفطوماً كأرانب في القطيع الآن؟', 'Register the $n weaned kits in the herd now?'))) {
      final m = k['mating_id'] == null ? null : await Repo.i.get('matings', k['mating_id'] as int);
      final doe = rabbits[k['doe_id']];
      if (!mounted) return;
      await Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => RabbitFormScreen(batch: true, defaults: {
                    'tag': '${doe?['tag'] ?? 'K'}-${(k['date'] as String).replaceAll('-', '').substring(2)}-',
                    'dam_id': k['doe_id'],
                    'sire_id': m?['buck_id'],
                    'birth_date': k['date'],
                    'breed_id': doe?['breed_id'],
                    'production_status': 'weaned',
                  })));
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final cal = BreedingCalendar(params);
    final today = dateOnly(DateTime.now());
    final events = <(DateTime, String, IconData)>[];
    for (final m in active) {
      final s = cal.fromMating(DateTime.parse(m['date'] as String));
      final doe = _tag(m['doe_id']);
      if (m['palpation_result'] == 'pending') {
        events.add((s.palpation, context.tr('فحص حمل $doe', 'Palpate $doe'), Icons.search));
      }
      events.add((s.nestBox, context.tr('تجهيز صندوق الولادة $doe', 'Nest box for $doe'), Icons.inventory));
      events.add((s.expectedKindling, context.tr('ولادة متوقعة $doe', 'Kindling due $doe'), Icons.child_care));
    }
    for (final k in litters) {
      events.add((cal.weaningDate(DateTime.parse(k['date'] as String)), context.tr('فطام بطن ${_tag(k['doe_id'])}', 'Wean litter of ${_tag(k['doe_id'])}'), Icons.call_split));
    }
    events.sort((a, b) => a.$1.compareTo(b.$1));
    final upcoming = events.where((e) => daysBetween(today, e.$1) >= -3 && daysBetween(today, e.$1) <= 30).toList();

    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('التزاوج والتكاثر', 'Breeding')),
          bottom: TabBar(isScrollable: true, tabs: [
            Tab(text: context.tr('التقويم', 'Calendar')),
            Tab(text: context.tr('تلقيحات نشطة', 'Active matings')),
            Tab(text: context.tr('بطون قبل الفطام', 'Litters')),
            Tab(text: context.tr('السجل', 'History')),
            Tab(text: context.tr('التلقيح الاصطناعي', 'Artificial insemination')),
          ]),
        ),
        floatingActionButton: st.canEdit
            ? FloatingActionButton.extended(
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const NewMatingScreen()));
                  _load();
                },
                icon: const Icon(Icons.favorite),
                label: Text(context.tr('تلقيح جديد', 'New mating')))
            : null,
        body: TabBarView(children: [
          ListView(children: [
            InfoBanner(
                context.tr(
                    'الإعدادات الحالية: الحمل ${params.gestationDays} يوماً، فحص الحمل اليوم ${params.palpationDay}، صندوق الولادة اليوم ${params.nestBoxDay}، الفطام بعمر ${params.weaningAgeDays} يوماً. يعدّلها المالك.',
                    'Current settings: gestation ${params.gestationDays} d, palpation day ${params.palpationDay}, nest box day ${params.nestBoxDay}, weaning at ${params.weaningAgeDays} d. Owner-editable.'),
                color: AppColors.grey),
            if (upcoming.isEmpty) EmptyState(context.tr('لا توجد مواعيد خلال 30 يوماً', 'No events in the next 30 days')),
            for (final e in upcoming)
              ListTile(
                leading: Icon(e.$3, color: daysBetween(today, e.$1) < 0 ? AppColors.danger : null),
                title: Text(e.$2),
                subtitle: Text('${fmtDate(e.$1)} (${daysBetween(today, e.$1)} ${context.tr('يوم', 'd')})'),
              ),
          ]),
          active.isEmpty
              ? EmptyState(context.tr('لا توجد تلقيحات نشطة', 'No active matings'))
              : ListView(children: [
                  for (final m in active)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${context.tr('الأنثى', 'Doe')} ${_tag(m['doe_id'])} × ${context.tr('الذكر', 'Buck')} ${_tag(m['buck_id'])}',
                              style: const TextStyle(fontWeight: FontWeight.bold)),
                          Text('${context.tr('التلقيح', 'Mated')}: ${m['date']} • ${context.tr('الطريقة', 'Method')}: ${m['method']} • F=${fmt(Repo.d(m['inbreeding_f']), digits: 4)}'),
                          Text('${context.tr('فحص الحمل', 'Palpation')}: ${m['palpation_date']} (${m['palpation_result']}) • ${context.tr('صندوق الولادة', 'Nest box')}: ${m['nestbox_date']}'),
                          Text('${context.tr('الولادة المتوقعة', 'Expected kindling')}: ${m['expected_kindling']}'),
                          if (m['override_reason'] != null)
                            Text('${context.tr('تجاوز مسجل', 'Logged override')}: ${m['override_reason']}', style: const TextStyle(color: AppColors.warning)),
                          if (st.canEdit)
                            Wrap(spacing: 6, children: [
                              if (m['palpation_result'] == 'pending') ...[
                                OutlinedButton(onPressed: () => _palpation(m, true), child: Text(context.tr('حامل ✓', 'Pregnant ✓'))),
                                OutlinedButton(onPressed: () => _palpation(m, false), child: Text(context.tr('غير حامل ✗', 'Not pregnant ✗'))),
                              ],
                              FilledButton(onPressed: () => _kindling(m), child: Text(context.tr('تسجيل ولادة', 'Record kindling'))),
                            ]),
                        ]),
                      ),
                    ),
                ]),
          litters.isEmpty
              ? EmptyState(context.tr('لا توجد بطون قبل الفطام', 'No litters before weaning'))
              : ListView(children: [
                  for (final k in litters)
                    Card(
                      child: ListTile(
                        title: Text('${context.tr('الأم', 'Doe')} ${_tag(k['doe_id'])} — ${k['date']}'),
                        subtitle: Text(
                            '${context.tr('أحياء', 'Alive')} ${k['born_alive']} • ${context.tr('نافقة', 'Dead')} ${k['born_dead']} • ${context.tr('العمر', 'Age')} ${daysBetween(DateTime.parse(k['date'] as String), today)} ${context.tr('يوم', 'd')} • ${context.tr('الفطام المتوقع', 'Weaning')} ${fmtDate(cal.weaningDate(DateTime.parse(k['date'] as String)))}'),
                        trailing: st.canEdit ? FilledButton(onPressed: () => _wean(k), child: Text(context.tr('فطام', 'Wean'))) : null,
                      ),
                    ),
                ]),
          ListView(children: [
            for (final m in history)
              ListTile(
                dense: true,
                leading: Icon(m['status'] == 'kindled' ? Icons.check_circle : Icons.cancel,
                    color: m['status'] == 'kindled' ? AppColors.ok : AppColors.danger),
                title: Text('${_tag(m['doe_id'])} × ${_tag(m['buck_id'])} — ${m['date']}'),
                subtitle: Text('${m['status']} • ${m['method']}'),
              ),
          ]),
          ListView(padding: const EdgeInsets.all(14), children: [
            InfoBanner(
                context.tr('قسم تعليمي. جمع السائل المنوي وتقييمه والتلقيح والحقن الهرموني لتحفيز الإباضة إجراءات تخصصية يجب أن تُنفذ بإشراف طبيب بيطري مؤهل ووفق القوانين المحلية.',
                    'Educational section. Semen collection, evaluation, insemination and hormonal ovulation induction are specialised procedures that must be performed under a qualified veterinarian and local regulation.'),
                color: AppColors.danger,
                icon: Icons.medical_information),
            Text(context.tr('المبادئ', 'Principles'), style: Theme.of(context).textTheme.titleMedium),
            Text(context.tr(
                '• الأرانب تبيض بالتحفيز (الإباضة تحدث بعد التزاوج وليس وفق دورة منتظمة) — Merck. لذلك يتطلب التلقيح الاصطناعي تحفيزاً للإباضة يحدده البيطري.\n'
                    '• يسمح التلقيح الاصطناعي بتنظيم الدورات الإنتاجية على شكل دفعات، ونشر الذكور ذوي القيمة الوراثية العالية، وتقليل عدد الذكور.\n'
                    '• يتطلب: تقييم السائل المنوي (الحركة، التركيز، التشوهات)، التخفيف والحفظ في درجات حرارة مضبوطة، ومعايير نظافة صارمة.\n'
                    '• التسجيل في التطبيق: اختر "تلقيح اصطناعي" كطريقة، وحدد الذكر مصدر السائل لضمان صحة النسب ومعامل القرابة.',
                '• Rabbits are induced ovulators (Merck), so AI requires vet-directed ovulation induction.\n'
                    '• AI enables batch management, wider use of superior bucks and fewer bucks.\n'
                    '• Requires semen evaluation (motility, concentration, morphology), extension and temperature-controlled storage, strict hygiene.\n'
                    '• In the app choose "AI" as method and select the semen-donor buck so pedigree and inbreeding stay correct.')),
          ]),
        ]),
      ),
    );
  }
}

class NewMatingScreen extends StatefulWidget {
  const NewMatingScreen({super.key});
  @override
  State<NewMatingScreen> createState() => _NewMatingScreenState();
}

class _NewMatingScreenState extends State<NewMatingScreen> {
  List<DbRow> does = [], bucks = [];
  int? doeId, buckId;
  String method = 'natural';
  DateTime date = DateTime.now();
  List<CompatibilityIssue>? issues;
  double? f;
  double? completeness;
  ReproParams params = const ReproParams();
  PedigreeEngine? ped;
  final notes = TextEditingController();
  List<(DbRow, double)> ranked = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    params = await loadRepro();
    ped = await loadPedigree(st.farmId);
    final all = await Repo.i.query('rabbits', where: "farm_id = ? AND $aliveWhere", args: [st.farmId], orderBy: 'tag');
    does = all.where((r) => r['sex'] == 'F').toList();
    bucks = all.where((r) => r['sex'] == 'M').toList();
    if (mounted) setState(() {});
  }

  Future<AnimalSnapshot> _snap(DbRow r) async {
    final id = r['id'] as int;
    final w = await Repo.i.query('weights', where: 'rabbit_id = ?', args: [id], orderBy: 'date DESC', limit: 1);
    final pregnant = await Repo.i.count('matings', where: "doe_id = ? AND status = 'active'", args: [id]) > 0;
    final lastK = await Repo.i.query('kindlings', where: 'doe_id = ?', args: [id], orderBy: 'date DESC', limit: 1);
    final since7 = Repo.dayIso(date.subtract(const Duration(days: 7)));
    final used = await Repo.i.count('matings', where: 'buck_id = ? AND date >= ?', args: [id, since7]);
    final recent = await Repo.i.query('matings',
        where: "(doe_id = ? OR buck_id = ?) AND status IN ('failed','kindled')", args: [id, id], orderBy: 'date DESC', limit: 10);
    var failed = 0;
    for (final m in recent) {
      if (m['status'] == 'failed') {
        failed++;
      } else {
        break;
      }
    }
    double? minW;
    if (r['breed_id'] != null) {
      final b = await Repo.i.get('breeds', r['breed_id'] as int);
      final factor = double.tryParse(await Repo.i.setting('repro.minWeightFractionOfAdult') ?? '');
      final adultMin = Repo.d(b?[r['sex'] == 'F' ? 'adult_female_min_kg' : 'adult_male_min_kg']);
      if (factor != null && adultMin != null) minW = adultMin * factor;
    }
    return AnimalSnapshot(
      id: id,
      sex: r['sex'] as String,
      status: r['status'] as String,
      birthDate: Repo.dt(r['birth_date']),
      weightKg: w.isEmpty ? null : Repo.d(w.first['weight_kg']),
      minBreedingWeightKg: minW,
      pregnant: pregnant,
      lastKindling: lastK.isEmpty ? null : Repo.dt(lastK.first['date']),
      matingsLast7Days: used,
      consecutiveFailed: failed,
    );
  }

  Future<void> _check() async {
    if (doeId == null || buckId == null || ped == null) return;
    final doe = does.firstWhere((r) => r['id'] == doeId);
    final buck = bucks.firstWhere((r) => r['id'] == buckId);
    f = ped!.offspringInbreeding(buckId!, doeId!);
    completeness = (ped!.completeness(doeId!) + ped!.completeness(buckId!)) / 2;
    issues = MatingChecker(params).check(
      doe: await _snap(doe),
      buck: await _snap(buck),
      offspringF: f!,
      pedigreeCompleteness: completeness!,
      date: date,
    );
    if (mounted) setState(() {});
  }

  void _rankBucks() {
    if (doeId == null || ped == null) return;
    ranked = [for (final b in bucks) (b, ped!.offspringInbreeding(b['id'] as int, doeId!))]..sort((a, b) => a.$2.compareTo(b.$2));
    setState(() {});
  }

  Future<void> _save() async {
    final st = context.read<AppState>();
    await _check();
    if (!mounted || issues == null) return;
    final blocks = issues!.where((i) => i.level == CheckLevel.block).toList();
    String? override;
    if (blocks.isNotEmpty) {
      if (!st.canManage) {
        toast(context, context.tr('يوجد مانع للتزاوج. يلزم المالك أو المدير لتسجيل تجاوز.', 'Blocking issue. Owner/manager must log an override.'), error: true);
        return;
      }
      override = await promptText(context, context.tr('تجاوز مانع للتزاوج — اكتب السبب (يُسجل بشكل دائم)', 'Override blocking issue — enter reason (permanently logged)'));
      if (override == null) return;
    }
    final s = BreedingCalendar(params).fromMating(date);
    final id = await Repo.i.insert('matings', {
      'farm_id': st.farmId,
      'doe_id': doeId,
      'buck_id': buckId,
      'date': Repo.dayIso(date),
      'method': method,
      'inbreeding_f': f,
      'palpation_date': Repo.dayIso(s.palpation),
      'palpation_result': 'pending',
      'nestbox_date': Repo.dayIso(s.nestBox),
      'expected_kindling': Repo.dayIso(s.expectedKindling),
      'status': 'active',
      'override_reason': override,
      'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
    });
    await Repo.i.update('rabbits', doeId!, {'production_status': 'breeding'});
    if (!mounted) return;
    final doeTag = does.firstWhere((r) => r['id'] == doeId)['tag'];
    await Reminders.add(due: s.palpation, type: 'palpation', title: context.tr('فحص حمل الأنثى $doeTag', 'Palpate doe $doeTag'), refTable: 'matings', refId: id);
    if (!mounted) return;
    await Reminders.add(due: s.nestBox, type: 'nestbox', title: context.tr('تجهيز صندوق الولادة للأنثى $doeTag', 'Place nest box for $doeTag'), refTable: 'matings', refId: id);
    if (!mounted) return;
    await Reminders.add(due: s.expectedKindling, type: 'kindling', title: context.tr('ولادة متوقعة للأنثى $doeTag', 'Kindling due for $doeTag'), refTable: 'matings', refId: id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = BreedingCalendar(params).fromMating(date);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('تلقيح جديد', 'New mating'))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        DropdownButtonFormField<int>(
          value: doeId,
          isExpanded: true,
          decoration: InputDecoration(labelText: context.tr('الأنثى', 'Doe')),
          items: [for (final r in does) DropdownMenuItem(value: r['id'] as int, child: Text('${r['tag']}'))],
          onChanged: (v) {
            doeId = v;
            issues = null;
            _rankBucks();
            _check();
          },
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<int>(
          value: buckId,
          isExpanded: true,
          decoration: InputDecoration(labelText: method == 'ai' ? context.tr('الذكر مصدر السائل المنوي', 'Semen donor buck') : context.tr('الذكر', 'Buck')),
          items: [for (final r in bucks) DropdownMenuItem(value: r['id'] as int, child: Text('${r['tag']}'))],
          onChanged: (v) {
            buckId = v;
            _check();
          },
        ),
        const SizedBox(height: 10),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'natural', label: Text(context.tr('طبيعي', 'Natural'))),
            ButtonSegment(value: 'ai', label: Text(context.tr('تلقيح اصطناعي', 'AI'))),
          ],
          selected: {method},
          onSelectionChanged: (v) => setState(() => method = v.first),
        ),
        ListTile(
          leading: const Icon(Icons.calendar_month),
          title: Text('${context.tr('تاريخ التلقيح', 'Mating date')}: ${fmtDate(date)}'),
          onTap: () async {
            final d = await showDatePicker(context: context, firstDate: DateTime(2010), lastDate: DateTime.now(), initialDate: date);
            if (d != null) {
              date = d;
              _check();
              setState(() {});
            }
          },
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('الجدول المحسوب', 'Computed schedule'), style: const TextStyle(fontWeight: FontWeight.bold)),
              Text('${context.tr('فحص الحمل', 'Palpation')}: ${fmtDate(s.palpation)}'),
              Text('${context.tr('صندوق الولادة', 'Nest box')}: ${fmtDate(s.nestBox)}'),
              Text('${context.tr('الولادة المتوقعة', 'Expected kindling')}: ${fmtDate(s.expectedKindling)} (${fmtDate(s.earliestKindling)} – ${fmtDate(s.latestKindling)})'),
            ]),
          ),
        ),
        if (f != null)
          Card(
            child: ListTile(
              leading: const Icon(Icons.account_tree),
              title: Text('${context.tr('معامل القرابة المتوقع للمواليد', 'Expected offspring inbreeding')} F = ${(f! * 100).toStringAsFixed(2)}%'),
              subtitle: Text('${context.tr('اكتمال النسب', 'Pedigree completeness')}: ${((completeness ?? 0) * 100).round()}% (3 ${context.tr('أجيال', 'generations')})'),
            ),
          ),
        if (issues != null) ...[
          if (issues!.isEmpty) InfoBanner(context.tr('لا توجد موانع مسجلة', 'No issues found'), color: AppColors.ok, icon: Icons.check_circle),
          for (final i in issues!)
            InfoBanner(context.isAr ? i.messageAr : i.messageEn,
                color: i.level == CheckLevel.block ? AppColors.danger : AppColors.warning,
                icon: i.level == CheckLevel.block ? Icons.block : Icons.warning_amber),
        ],
        if (ranked.isNotEmpty) ...[
          SectionTitle(context.tr('الذكور مرتبة حسب أقل قرابة مع الأنثى', 'Bucks ranked by lowest relatedness')),
          for (final e in ranked.take(5))
            ListTile(
              dense: true,
              title: Text('${e.$1['tag']}'),
              trailing: Text('F=${(e.$2 * 100).toStringAsFixed(2)}%'),
              onTap: () {
                buckId = e.$1['id'] as int;
                _check();
              },
            ),
        ],
        TextField(controller: notes, decoration: InputDecoration(labelText: context.tr('ملاحظات', 'Notes'))),
        const SizedBox(height: 16),
        FilledButton.icon(
            onPressed: doeId == null || buckId == null ? null : _save, icon: const Icon(Icons.save), label: Text(context.tr('حفظ التلقيح', 'Save mating'))),
      ]),
    );
  }
}
