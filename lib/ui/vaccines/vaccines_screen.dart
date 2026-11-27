import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/breeding_calendar.dart';
import '../../services/notifications.dart';
import '../herd/herd_screen.dart';
import '../specs.dart';
import '../widgets/common.dart';
import '../widgets/entity.dart';

class VaccinesScreen extends StatefulWidget {
  const VaccinesScreen({super.key});
  @override
  State<VaccinesScreen> createState() => _VaccinesScreenState();
}

class _VaccinesScreenState extends State<VaccinesScreen> {
  List<DbRow> vaccs = [], treats = [], products = [], schedules = [], rabbits = [];
  List<(DbRow, DbRow)> due = []; // (rabbit, schedule)

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    products = await Repo.i.query('products', orderBy: 'name');
    schedules = await Repo.i.query('vaccine_schedules');
    rabbits = await Repo.i.query('rabbits', where: 'farm_id = ? AND $aliveWhere', args: [st.farmId], orderBy: 'tag');
    vaccs = await Repo.i.raw(
        'SELECT v.*, p.name pname, r.tag FROM vaccinations v LEFT JOIN products p ON p.id = v.product_id LEFT JOIN rabbits r ON r.id = v.rabbit_id ORDER BY v.date DESC LIMIT 200');
    treats = await Repo.i.raw(
        'SELECT t.*, p.name pname, r.tag FROM treatments t LEFT JOIN products p ON p.id = t.product_id LEFT JOIN rabbits r ON r.id = t.rabbit_id ORDER BY t.date_start DESC LIMIT 200');
    // rabbits that reached first-dose age without any vaccination with the scheduled product
    due = [];
    final today = DateTime.now();
    for (final s in schedules) {
      final age = s['first_dose_age_days'] as int?;
      final pid = s['product_id'] as int?;
      if (age == null || pid == null) continue;
      for (final r in rabbits) {
        final bd = Repo.dt(r['birth_date']);
        if (bd == null || daysBetween(bd, today) < age) continue;
        final has = await Repo.i.count('vaccinations', where: 'rabbit_id = ? AND product_id = ?', args: [r['id'], pid]);
        if (has == 0) due.add((r, s));
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _vaccinate({List<int>? rabbitIds, int? productId}) async {
    final st = context.read<AppState>();
    int? pid = productId;
    final group = TextEditingController();
    final by = TextEditingController(text: st.userName);
    final Set<int> chosen = {...?rabbitIds};
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('تسجيل تحصين', 'Record vaccination')),
          content: SizedBox(
            width: 400,
            child: ListView(shrinkWrap: true, children: [
              DropdownButtonFormField<int>(
                value: pid,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('اللقاح', 'Vaccine')),
                items: [for (final p in products.where((p) => p['type'] == 'vaccine')) DropdownMenuItem(value: p['id'] as int, child: Text('${p['name']} (${p['batch'] ?? '-'})'))],
                onChanged: (v) => set(() => pid = v),
              ),
              TextField(controller: group, decoration: InputDecoration(labelText: context.tr('مجموعة (للتحصين الجماعي دون أفراد)', 'Group (group vaccination without individuals)'))),
              TextField(controller: by, decoration: InputDecoration(labelText: context.tr('بواسطة', 'By'))),
              TextButton.icon(
                  onPressed: () async {
                    final d = await showDatePicker(context: c, firstDate: DateTime(2010), lastDate: DateTime.now(), initialDate: date);
                    if (d != null) set(() => date = d);
                  },
                  icon: const Icon(Icons.calendar_month),
                  label: Text(fmtDate(date))),
              Text(context.tr('الأرانب:', 'Rabbits:')),
              for (final r in rabbits)
                CheckboxListTile(
                  dense: true,
                  value: chosen.contains(r['id']),
                  title: Text('${r['tag']}'),
                  onChanged: (v) => set(() => v == true ? chosen.add(r['id'] as int) : chosen.remove(r['id'])),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true || pid == null) return;
    if (chosen.isEmpty && group.text.trim().isEmpty) return;
    final prod = products.firstWhere((p) => p['id'] == pid);
    final exp = Repo.dt(prod['expiry']);
    if (exp != null && exp.isBefore(date) && mounted) {
      if (!await confirm(context, context.tr('تحذير: اللقاح منتهي الصلاحية (${prod['expiry']}). متابعة التسجيل؟', 'Warning: vaccine expired (${prod['expiry']}). Continue?'))) return;
    }
    final sched = schedules.where((s) => s['product_id'] == pid).toList();
    final interval = sched.isEmpty ? null : sched.first['booster_interval_days'] as int?;
    final next = interval == null ? null : addDays(date, interval);
    final targets = chosen.isEmpty ? <int?>[null] : chosen.map<int?>((e) => e).toList();
    for (final rid in targets) {
      // close previous due date for the same target & product
      final prev = await Repo.i.query('vaccinations',
          where: rid == null ? 'group_label = ? AND product_id = ? AND next_due IS NOT NULL' : 'rabbit_id = ? AND product_id = ? AND next_due IS NOT NULL',
          args: [rid ?? group.text.trim(), pid]);
      for (final pv in prev) {
        await Repo.i.update('vaccinations', pv['id'] as int, {'next_due': null});
      }
      final id = await Repo.i.insert('vaccinations', {
        'rabbit_id': rid,
        'group_label': group.text.trim().isEmpty ? null : group.text.trim(),
        'product_id': pid,
        'date': Repo.dayIso(date),
        'batch': prod['batch'],
        'next_due': Repo.dayIso(next),
        'by_whom': by.text.trim(),
      });
      if (next != null && mounted) {
        await Reminders.add(
            due: next,
            type: 'vaccination',
            title: context.tr('جرعة معززة: ${prod['name']}', 'Booster due: ${prod['name']}'),
            body: rid == null ? group.text : rabbits.firstWhere((r) => r['id'] == rid)['tag'] as String,
            refTable: 'vaccinations',
            refId: id);
      }
    }
    final stock = Repo.d(prod['stock_qty']);
    if (stock != null) await Repo.i.update('products', pid!, {'stock_qty': stock - (chosen.isEmpty ? 1 : chosen.length)});
    _load();
  }

  Future<void> _treat() async {
    int? pid, rid;
    final dose = TextEditingController();
    final by = TextEditingController();
    final wd = TextEditingController();
    final group = TextEditingController();
    DateTime start = DateTime.now();
    DateTime? end;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('تسجيل علاج', 'Record treatment')),
          content: SizedBox(
            width: 400,
            child: ListView(shrinkWrap: true, children: [
              InfoBanner(context.tr('سجّل الدواء والجرعة كما وصفها الطبيب البيطري فقط.', 'Record drug and dose exactly as prescribed by the vet.'),
                  color: AppColors.danger),
              DropdownButtonFormField<int>(
                value: pid,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('الدواء', 'Medicine')),
                items: [for (final p in products.where((p) => p['type'] != 'vaccine')) DropdownMenuItem(value: p['id'] as int, child: Text('${p['name']}'))],
                onChanged: (v) => set(() {
                  pid = v;
                  final w = products.firstWhere((p) => p['id'] == v)['withdrawal_days'];
                  wd.text = w?.toString() ?? '';
                }),
              ),
              DropdownButtonFormField<int>(
                value: rid,
                isExpanded: true,
                decoration: InputDecoration(labelText: context.tr('الأرنب', 'Rabbit')),
                items: [
                  DropdownMenuItem<int>(value: null, child: Text(context.tr('مجموعة', 'Group'))),
                  for (final r in rabbits) DropdownMenuItem(value: r['id'] as int, child: Text('${r['tag']}')),
                ],
                onChanged: (v) => set(() => rid = v),
              ),
              if (rid == null) TextField(controller: group, decoration: InputDecoration(labelText: context.tr('اسم المجموعة', 'Group name'))),
              TextField(controller: dose, decoration: InputDecoration(labelText: context.tr('الجرعة والطريقة كما في الوصفة *', 'Dose & route as prescribed *'))),
              TextField(controller: by, decoration: InputDecoration(labelText: context.tr('الطبيب البيطري الواصف *', 'Prescribing vet *'))),
              TextField(controller: wd, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('فترة السحب (يوم)', 'Withdrawal (days)'))),
              TextButton.icon(
                  onPressed: () async {
                    final d = await showDatePicker(context: c, firstDate: DateTime(2010), lastDate: DateTime(2100), initialDate: start);
                    if (d != null) set(() => start = d);
                  },
                  icon: const Icon(Icons.play_arrow),
                  label: Text('${context.tr('البداية', 'Start')} ${fmtDate(start)}')),
              TextButton.icon(
                  onPressed: () async {
                    final d = await showDatePicker(context: c, firstDate: start, lastDate: DateTime(2100), initialDate: end ?? start);
                    if (d != null) set(() => end = d);
                  },
                  icon: const Icon(Icons.stop),
                  label: Text('${context.tr('النهاية', 'End')} ${fmtDate(end)}')),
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
    if (dose.text.trim().isEmpty || by.text.trim().isEmpty) {
      if (mounted) toast(context, context.tr('الجرعة واسم البيطري مطلوبان', 'Dose and vet are required'), error: true);
      return;
    }
    final w = int.tryParse(wd.text);
    final wEnd = w == null ? null : addDays(end ?? start, w);
    final id = await Repo.i.insert('treatments', {
      'rabbit_id': rid,
      'group_label': rid == null ? group.text.trim() : null,
      'product_id': pid,
      'date_start': Repo.dayIso(start),
      'date_end': Repo.dayIso(end),
      'dose_text': dose.text.trim(),
      'prescribed_by': by.text.trim(),
      'withdrawal_days': w,
      'withdrawal_end': Repo.dayIso(wEnd),
    });
    if (wEnd != null && mounted) {
      await Reminders.add(
          due: wEnd,
          type: 'withdrawal',
          title: context.tr('انتهاء فترة سحب الدواء', 'Drug withdrawal period ends'),
          body: rid == null ? group.text : rabbits.firstWhere((r) => r['id'] == rid)['tag'] as String,
          refTable: 'treatments',
          refId: id);
    }
    if (end != null && mounted) {
      await Reminders.add(due: end!, type: 'treatment', title: context.tr('نهاية العلاج — تقييم الحالة', 'End of treatment — evaluate'), refTable: 'treatments', refId: id);
    }
    if (pid != null) {
      final p = products.firstWhere((x) => x['id'] == pid);
      final s = Repo.d(p['stock_qty']);
      if (s != null) await Repo.i.update('products', pid!, {'stock_qty': s - 1});
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final today = DateTime.now();
    final activeW = treats.where((t) {
      final e = Repo.dt(t['withdrawal_end']);
      return e != null && e.isAfter(today);
    }).toList();
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('التحصينات والأدوية', 'Vaccines & medicines')),
          actions: [
            IconButton(
                tooltip: context.tr('المنتجات', 'Products'),
                icon: const Icon(Icons.inventory),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => EntityListScreen(spec: Specs.products)));
                  _load();
                }),
            IconButton(
                tooltip: context.tr('جداول التحصين', 'Schedules'),
                icon: const Icon(Icons.event_repeat),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => EntityListScreen(spec: Specs.schedules)));
                  _load();
                }),
          ],
          bottom: TabBar(isScrollable: true, tabs: [
            Tab(text: context.tr('المستحق', 'Due')),
            Tab(text: context.tr('التحصينات', 'Vaccinations')),
            Tab(text: context.tr('العلاجات', 'Treatments')),
            Tab(text: context.tr('فترات السحب', 'Withdrawal')),
          ]),
        ),
        body: TabBarView(children: [
          ListView(children: [
            InfoBanner(
                context.tr('جداول التحصين يحددها المالك حسب الدولة والمنتجات المتاحة وتعليمات الطبيب البيطري والشركة المصنعة. لا توجد جداول افتراضية.',
                    'Schedules are defined by the owner per country, available products, vet and manufacturer instructions. No default schedules.'),
                color: AppColors.grey),
            if (schedules.isEmpty) EmptyState(context.tr('أضف المنتجات ثم جداول التحصين', 'Add products then schedules')),
            if (due.isNotEmpty && st.canEdit)
              Padding(
                padding: const EdgeInsets.all(8),
                child: FilledButton(
                    onPressed: () => _vaccinate(rabbitIds: due.map((e) => e.$1['id'] as int).toSet().toList(), productId: due.first.$2['product_id'] as int?),
                    child: Text(context.tr('تحصين المستحقين (${due.length})', 'Vaccinate due (${due.length})'))),
              ),
            for (final d in due)
              ListTile(
                dense: true,
                leading: const Icon(Icons.schedule, color: AppColors.warning),
                title: Text('${d.$1['tag']} — ${d.$2['name']}'),
                subtitle: Text('${context.tr('الميلاد', 'Born')} ${d.$1['birth_date']} • ${context.tr('الجرعة الأولى بعمر', 'First dose at')} ${d.$2['first_dose_age_days']} ${context.tr('يوم', 'd')}'),
              ),
          ]),
          Scaffold(
            floatingActionButton: st.canEdit ? FloatingActionButton(heroTag: 'v', onPressed: () => _vaccinate(), child: const Icon(Icons.add)) : null,
            body: vaccs.isEmpty
                ? EmptyState(context.tr('لا توجد تحصينات مسجلة', 'No vaccinations'))
                : ListView(children: [
                    for (final v in vaccs)
                      ListTile(
                        leading: const Icon(Icons.vaccines),
                        title: Text('${v['date']} — ${v['pname'] ?? '-'}'),
                        subtitle: Text('${v['tag'] ?? v['group_label'] ?? '-'} • ${context.tr('تشغيلة', 'batch')} ${v['batch'] ?? '-'} • ${context.tr('التالية', 'next')} ${v['next_due'] ?? '-'}'),
                      ),
                  ]),
          ),
          Scaffold(
            floatingActionButton: st.canEdit ? FloatingActionButton(heroTag: 't', onPressed: _treat, child: const Icon(Icons.add)) : null,
            body: treats.isEmpty
                ? EmptyState(context.tr('لا توجد علاجات مسجلة', 'No treatments'))
                : ListView(children: [
                    for (final t in treats)
                      ListTile(
                        leading: const Icon(Icons.medication),
                        title: Text('${t['date_start']} — ${t['pname'] ?? '-'} — ${t['tag'] ?? t['group_label'] ?? ''}'),
                        subtitle: Text('${t['dose_text']} • ${context.tr('البيطري', 'Vet')}: ${t['prescribed_by']} • ${context.tr('نهاية السحب', 'Withdrawal end')}: ${t['withdrawal_end'] ?? '-'}'),
                      ),
                  ]),
          ),
          ListView(children: [
            if (activeW.isEmpty) EmptyState(context.tr('لا توجد فترات سحب سارية', 'No active withdrawal periods'), icon: Icons.check_circle),
            for (final t in activeW)
              ListTile(
                leading: const Icon(Icons.block, color: AppColors.danger),
                title: Text('${t['tag'] ?? t['group_label'] ?? '-'} — ${t['pname'] ?? ''}'),
                subtitle: Text('${context.tr('لا يُسوّق قبل', 'Do not market before')} ${t['withdrawal_end']}'),
              ),
          ]),
        ]),
      ),
    );
  }
}
