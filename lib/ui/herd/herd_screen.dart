import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../engines/breeding_calendar.dart';
import '../../engines/stats.dart';
import '../../services/reports.dart';
import '../widgets/common.dart';

const aliveWhere = "status IN ('present','sick','isolated')";

String rabbitLabel(DbRow r, bool ar) =>
    '${r['tag']} (${Labels.of(Labels.sex, r['sex'] as String?, ar)})';

class HerdScreen extends StatefulWidget {
  const HerdScreen({super.key});
  @override
  State<HerdScreen> createState() => _HerdScreenState();
}

class _HerdScreenState extends State<HerdScreen> {
  List<DbRow> rows = [];
  Map<int, String> breeds = {};
  Map<int, String> cages = {};
  String status = 'alive';
  String? sex;
  String q = '';
  final Set<int> selected = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    final where = <String>['farm_id = ?'];
    final args = <Object?>[st.farmId];
    if (status == 'alive') {
      where.add(aliveWhere);
    } else if (status != 'all') {
      where.add('status = ?');
      args.add(status);
    }
    if (sex != null) {
      where.add('sex = ?');
      args.add(sex);
    }
    final r = await Repo.i.query('rabbits', where: where.join(' AND '), args: args, orderBy: 'tag');
    final b = await Repo.i.query('breeds');
    final c = await Repo.i.query('cages', where: 'farm_id = ?', args: [st.farmId]);
    if (!mounted) return;
    setState(() {
      rows = r;
      breeds = {for (final x in b) x['id'] as int: x['name_ar'] as String};
      cages = {for (final x in c) x['id'] as int: x['code'] as String};
      selected.clear();
    });
  }

  Future<void> _moveSelected() async {
    final st = context.read<AppState>();
    final c = await Repo.i.query('cages', where: 'farm_id = ?', args: [st.farmId], orderBy: 'code');
    if (!mounted) return;
    final cage = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(context.tr('نقل إلى قفص', 'Move to cage')),
        children: [
          for (final x in c)
            SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, x['id'] as int),
                child: Text('${x['code']} — ${Labels.of(Labels.section, x['section'] as String?, context.isAr)}')),
        ],
      ),
    );
    if (cage == null) return;
    final cap = (c.firstWhere((x) => x['id'] == cage)['capacity'] as int?) ?? 1;
    final inCage = await Repo.i.count('rabbits', where: 'cage_id = ? AND $aliveWhere', args: [cage]);
    if (inCage + selected.length > cap && mounted) {
      if (!await confirm(context,
          context.tr('سيتجاوز القفص سعته ($cap). هل تريد المتابعة؟', 'Cage will exceed capacity ($cap). Continue?'))) {
        return;
      }
    }
    for (final id in selected) {
      await Repo.i.update('rabbits', id, {'cage_id': cage});
    }
    _load();
  }

  Future<void> _statusSelected() async {
    final s = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text(context.tr('تغيير الحالة', 'Change status')), children: [
        for (final k in ['present', 'sick', 'isolated'])
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, k), child: Text(Labels.of(Labels.status, k, context.isAr))),
      ]),
    );
    if (s == null) return;
    for (final id in selected) {
      await Repo.i.update('rabbits', id, {'status': s});
    }
    _load();
  }

  Future<void> _printQr() async {
    final ar = context.isAr;
    final list = rows.where((r) => selected.isEmpty || selected.contains(r['id'])).toList();
    final cards = [
      for (final r in list)
        {
          'qr': 'AME-RSF:rabbit:${r['id']}:${r['tag']}',
          'title': '${r['tag']}',
          'lines': [
            '${ar ? 'الجنس' : 'Sex'}: ${Labels.of(Labels.sex, r['sex'] as String?, ar)}',
            '${ar ? 'السلالة' : 'Breed'}: ${breeds[r['breed_id']] ?? '-'}',
            '${ar ? 'الميلاد' : 'Born'}: ${r['birth_date'] ?? '-'}',
            '${ar ? 'القفص' : 'Cage'}: ${cages[r['cage_id']] ?? '-'}',
          ].join('\n'),
        }
    ];
    final f = await ReportService.qrCards(cards, rtl: ar);
    await Share.shareXFiles([XFile(f.path)], text: 'QR cards');
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    final st = context.watch<AppState>();
    final list = q.isEmpty
        ? rows
        : rows.where((r) => '${r['tag']} ${r['group_label'] ?? ''} ${cages[r['cage_id']] ?? ''}'.toLowerCase().contains(q.toLowerCase())).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(selected.isEmpty ? context.tr('القطيع', 'Herd') : '${selected.length} ${context.tr('محدد', 'selected')}'),
        actions: [
          if (selected.isNotEmpty && st.canEdit) ...[
            IconButton(tooltip: context.tr('نقل', 'Move'), icon: const Icon(Icons.drive_file_move), onPressed: _moveSelected),
            IconButton(tooltip: context.tr('الحالة', 'Status'), icon: const Icon(Icons.medical_services), onPressed: _statusSelected),
          ],
          IconButton(tooltip: context.tr('طباعة بطاقات QR', 'Print QR cards'), icon: const Icon(Icons.qr_code), onPressed: list.isEmpty ? null : _printQr),
          if (st.canEdit)
            IconButton(
                tooltip: context.tr('تسجيل جماعي', 'Batch add'),
                icon: const Icon(Icons.group_add),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const RabbitFormScreen(batch: true)));
                  _load();
                }),
        ],
      ),
      floatingActionButton: st.canEdit
          ? FloatingActionButton(
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const RabbitFormScreen()));
                _load();
              },
              child: const Icon(Icons.add))
          : null,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: TextField(
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: context.tr('بحث بالرقم/القفص/المجموعة', 'Search tag / cage / group')),
              onChanged: (v) => setState(() => q = v)),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            for (final s in ['alive', 'present', 'sick', 'isolated', 'sold', 'dead', 'all'])
              Padding(
                padding: const EdgeInsets.all(3),
                child: ChoiceChip(
                  label: Text(s == 'alive'
                      ? context.tr('الحية', 'Alive')
                      : s == 'all'
                          ? context.tr('الكل', 'All')
                          : Labels.of(Labels.status, s, ar)),
                  selected: status == s,
                  onSelected: (_) {
                    status = s;
                    _load();
                  },
                ),
              ),
            const SizedBox(width: 8),
            for (final s in ['F', 'M'])
              Padding(
                padding: const EdgeInsets.all(3),
                child: FilterChip(
                  label: Text(Labels.of(Labels.sex, s, ar)),
                  selected: sex == s,
                  onSelected: (v) {
                    sex = v ? s : null;
                    _load();
                  },
                ),
              ),
          ]),
        ),
        Expanded(
          child: list.isEmpty
              ? EmptyState(context.tr('لا توجد أرانب مسجلة. أضف أول أرنب بزر +', 'No rabbits recorded. Add one with +'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (c, i) {
                      final r = list[i];
                      final id = r['id'] as int;
                      final bd = Repo.dt(r['birth_date']);
                      final age = bd == null ? null : daysBetween(bd, DateTime.now());
                      return Card(
                        child: ListTile(
                          selected: selected.contains(id),
                          leading: CircleAvatar(
                            backgroundColor: r['sex'] == 'F' ? Colors.pink.shade100 : Colors.blue.shade100,
                            child: Icon(r['sex'] == 'F' ? Icons.female : Icons.male, color: Colors.black54),
                          ),
                          title: Text('${r['tag']}  ${breeds[r['breed_id']] ?? ''}'),
                          subtitle: Text([
                            Labels.of(Labels.status, r['status'] as String?, ar),
                            Labels.of(Labels.production, r['production_status'] as String?, ar),
                            if (age != null) '${ar ? 'العمر' : 'Age'} $age ${ar ? 'يوم' : 'd'}',
                            if (r['cage_id'] != null) '${ar ? 'قفص' : 'Cage'} ${cages[r['cage_id']] ?? ''}',
                          ].join(' • ')),
                          trailing: r['status'] == 'sick'
                              ? const Icon(Icons.sick, color: AppColors.danger)
                              : r['status'] == 'isolated'
                                  ? const Icon(Icons.block, color: AppColors.warning)
                                  : null,
                          onLongPress: () => setState(() => selected.contains(id) ? selected.remove(id) : selected.add(id)),
                          onTap: () async {
                            if (selected.isNotEmpty) {
                              setState(() => selected.contains(id) ? selected.remove(id) : selected.add(id));
                              return;
                            }
                            await Navigator.push(context, MaterialPageRoute(builder: (_) => RabbitDetailScreen(id: id)));
                            _load();
                          },
                        ),
                      );
                    },
                  ),
                ),
        ),
      ]),
    );
  }
}

class RabbitFormScreen extends StatefulWidget {
  final DbRow? row;
  final bool batch;
  final DbRow? defaults;
  const RabbitFormScreen({super.key, this.row, this.batch = false, this.defaults});
  @override
  State<RabbitFormScreen> createState() => _RabbitFormScreenState();
}

class _RabbitFormScreenState extends State<RabbitFormScreen> {
  final _f = GlobalKey<FormState>();
  final tag = TextEditingController();
  final group = TextEditingController();
  final cost = TextEditingController();
  final notes = TextEditingController();
  final count = TextEditingController(text: '10');
  final weight = TextEditingController();
  String sex = 'F';
  String status = 'present';
  String production = 'none';
  int? breedId, cageId, sireId, damId;
  DateTime? birth;
  String? photo;
  List<DbRow> breeds = [], cages = [], males = [], females = [];

  @override
  void initState() {
    super.initState();
    final r = {...?widget.defaults, ...?widget.row};
    tag.text = (r['tag'] as String?) ?? '';
    group.text = (r['group_label'] as String?) ?? '';
    cost.text = r['purchase_cost']?.toString() ?? '';
    notes.text = (r['notes'] as String?) ?? '';
    sex = (r['sex'] as String?) ?? 'F';
    status = (r['status'] as String?) ?? 'present';
    production = (r['production_status'] as String?) ?? 'none';
    breedId = r['breed_id'] as int?;
    cageId = r['cage_id'] as int?;
    sireId = r['sire_id'] as int?;
    damId = r['dam_id'] as int?;
    birth = Repo.dt(r['birth_date']);
    photo = r['photo_path'] as String?;
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    breeds = await Repo.i.query('breeds', orderBy: 'name_ar');
    cages = await Repo.i.query('cages', where: 'farm_id = ?', args: [st.farmId], orderBy: 'code');
    final all = await Repo.i.query('rabbits', where: 'farm_id = ?', args: [st.farmId], orderBy: 'tag');
    males = all.where((x) => x['sex'] == 'M' && x['id'] != widget.row?['id']).toList();
    females = all.where((x) => x['sex'] == 'F' && x['id'] != widget.row?['id']).toList();
    if (mounted) setState(() {});
  }

  Future<void> _photo(ImageSource src) async {
    final x = await ImagePicker().pickImage(source: src, maxWidth: 1600, imageQuality: 85);
    if (x == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final dest = p.join(dir.path, 'photos', 'rabbit_${DateTime.now().millisecondsSinceEpoch}.jpg');
    await Directory(p.dirname(dest)).create(recursive: true);
    await File(x.path).copy(dest);
    setState(() => photo = dest);
  }

  Future<void> _save() async {
    if (!_f.currentState!.validate()) return;
    final st = context.read<AppState>();
    if (sireId != null && damId != null && sireId == damId) return;
    if (birth != null && birth!.isAfter(DateTime.now())) {
      toast(context, context.tr('تاريخ الميلاد في المستقبل', 'Birth date is in the future'), error: true);
      return;
    }
    final base = <String, Object?>{
      'farm_id': st.farmId,
      'sex': sex,
      'breed_id': breedId,
      'birth_date': Repo.dayIso(birth),
      'cage_id': cageId,
      'sire_id': sireId,
      'dam_id': damId,
      'status': status,
      'production_status': production,
      'group_label': group.text.trim().isEmpty ? null : group.text.trim(),
      'purchase_cost': double.tryParse(cost.text.replaceAll(',', '.')),
      'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
      'photo_path': photo,
    };
    final w = double.tryParse(weight.text.replaceAll(',', '.'));
    if (widget.batch) {
      final n = int.parse(count.text);
      final prefix = tag.text.trim();
      final existing = await Repo.i.count('rabbits', where: 'farm_id = ? AND tag LIKE ?', args: [st.farmId, '$prefix%']);
      for (var i = 1; i <= n; i++) {
        final id = await Repo.i.insert('rabbits', {
          ...base,
          'tag': '$prefix${(existing + i).toString().padLeft(3, '0')}',
          'created_at': DateTime.now().toIso8601String(),
        });
        if (w != null) {
          await Repo.i.insert('weights', {'rabbit_id': id, 'date': Repo.dayIso(DateTime.now()), 'weight_kg': w});
        }
      }
    } else if (widget.row != null) {
      await Repo.i.update('rabbits', widget.row!['id'] as int, {...base, 'tag': tag.text.trim()});
    } else {
      final dup = await Repo.i.count('rabbits', where: 'farm_id = ? AND tag = ?', args: [st.farmId, tag.text.trim()]);
      if (dup > 0 && mounted) {
        toast(context, context.tr('الرقم التعريفي مستخدم', 'Tag already used'), error: true);
        return;
      }
      final id = await Repo.i.insert('rabbits', {...base, 'tag': tag.text.trim(), 'created_at': DateTime.now().toIso8601String()});
      if (w != null) {
        await Repo.i.insert('weights', {'rabbit_id': id, 'date': Repo.dayIso(DateTime.now()), 'weight_kg': w});
      }
    }
    if (mounted) Navigator.pop(context, true);
  }

  Widget _dd<T>(String label, T? value, List<DropdownMenuItem<T>> items, ValueChanged<T?> onChanged, {bool allowNull = true}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: DropdownButtonFormField<T>(
          value: items.any((i) => i.value == value) ? value : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [if (allowNull) DropdownMenuItem<T>(value: null, child: const Text('-')), ...items],
          onChanged: onChanged,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.batch
            ? context.tr('تسجيل جماعي', 'Batch registration')
            : widget.row == null
                ? context.tr('أرنب جديد', 'New rabbit')
                : '${context.tr('تعديل', 'Edit')} ${widget.row!['tag']}'),
        actions: [IconButton(onPressed: _save, icon: const Icon(Icons.save))],
      ),
      body: Form(
        key: _f,
        child: ListView(padding: const EdgeInsets.all(12), children: [
          if (widget.batch)
            InfoBanner(context.tr('سيتم إنشاء أرقام متسلسلة تبدأ بالبادئة المدخلة (مثال: B24- ← B24-001).',
                'Sequential tags will be generated from the prefix (e.g. B24- → B24-001).'),
                color: AppColors.grey),
          TextFormField(
            controller: tag,
            decoration: InputDecoration(labelText: widget.batch ? context.tr('بادئة الرقم *', 'Tag prefix *') : context.tr('الرقم التعريفي *', 'Tag / ID *')),
            validator: (v) => (v ?? '').trim().isEmpty ? context.tr('مطلوب', 'Required') : null,
          ),
          const SizedBox(height: 10),
          if (widget.batch) ...[
            TextFormField(
              controller: count,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: context.tr('العدد *', 'Count *')),
              validator: (v) {
                final n = int.tryParse(v ?? '');
                if (n == null || n < 1 || n > 500) return '1–500';
                return null;
              },
            ),
            const SizedBox(height: 10),
          ],
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'F', label: Text(Labels.of(Labels.sex, 'F', ar)), icon: const Icon(Icons.female)),
              ButtonSegment(value: 'M', label: Text(Labels.of(Labels.sex, 'M', ar)), icon: const Icon(Icons.male)),
            ],
            selected: {sex},
            onSelectionChanged: (s) => setState(() => sex = s.first),
          ),
          const SizedBox(height: 10),
          _dd<int>(context.tr('السلالة', 'Breed'), breedId,
              [for (final b in breeds) DropdownMenuItem(value: b['id'] as int, child: Text('${b['name_ar']}'))], (v) => setState(() => breedId = v)),
          InputDecorator(
            decoration: InputDecoration(labelText: context.tr('تاريخ الميلاد', 'Birth date')),
            child: Row(children: [
              Expanded(child: Text(birth == null ? '-' : '${fmtDate(birth)} (${daysBetween(birth!, DateTime.now())} ${ar ? 'يوم' : 'd'})')),
              IconButton(
                  icon: const Icon(Icons.calendar_month),
                  onPressed: () async {
                    final d = await showDatePicker(context: context, firstDate: DateTime(2010), lastDate: DateTime.now(), initialDate: birth ?? DateTime.now());
                    if (d != null) setState(() => birth = d);
                  }),
            ]),
          ),
          const SizedBox(height: 10),
          _dd<int>(context.tr('القفص', 'Cage'), cageId,
              [for (final c in cages) DropdownMenuItem(value: c['id'] as int, child: Text('${c['code']}'))], (v) => setState(() => cageId = v)),
          _dd<int>(context.tr('الأب', 'Sire'), sireId,
              [for (final m in males) DropdownMenuItem(value: m['id'] as int, child: Text('${m['tag']}'))], (v) => setState(() => sireId = v)),
          _dd<int>(context.tr('الأم', 'Dam'), damId,
              [for (final m in females) DropdownMenuItem(value: m['id'] as int, child: Text('${m['tag']}'))], (v) => setState(() => damId = v)),
          _dd<String>(context.tr('الحالة', 'Status'), status,
              [for (final e in ['present', 'sick', 'isolated']) DropdownMenuItem(value: e, child: Text(Labels.of(Labels.status, e, ar)))],
              (v) => setState(() => status = v ?? 'present'),
              allowNull: false),
          _dd<String>(context.tr('الحالة الإنتاجية', 'Production status'), production,
              [for (final e in Labels.production.keys) DropdownMenuItem(value: e, child: Text(Labels.of(Labels.production, e, ar)))],
              (v) => setState(() => production = v ?? 'none'),
              allowNull: false),
          TextFormField(controller: group, decoration: InputDecoration(labelText: context.tr('المجموعة/الدفعة', 'Group / batch'))),
          const SizedBox(height: 10),
          if (widget.row == null)
            TextFormField(
              controller: weight,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: context.tr('الوزن الحالي (كغ) — اختياري', 'Current weight (kg) — optional')),
              validator: (v) {
                if ((v ?? '').isEmpty) return null;
                final d = double.tryParse(v!.replaceAll(',', '.'));
                return d == null || d <= 0 || d > 15 ? context.tr('قيمة غير منطقية', 'Implausible value') : null;
              },
            ),
          const SizedBox(height: 10),
          TextFormField(
              controller: cost,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: context.tr('تكلفة الشراء', 'Purchase cost'))),
          const SizedBox(height: 10),
          TextFormField(controller: notes, maxLines: 3, decoration: InputDecoration(labelText: context.tr('ملاحظات', 'Notes'))),
          const SizedBox(height: 10),
          Row(children: [
            if (photo != null && File(photo!).existsSync())
              ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.file(File(photo!), width: 90, height: 90, fit: BoxFit.cover)),
            const SizedBox(width: 8),
            OutlinedButton.icon(onPressed: () => _photo(ImageSource.camera), icon: const Icon(Icons.camera_alt), label: Text(context.tr('تصوير', 'Camera'))),
            const SizedBox(width: 8),
            OutlinedButton.icon(onPressed: () => _photo(ImageSource.gallery), icon: const Icon(Icons.photo), label: Text(context.tr('معرض', 'Gallery'))),
          ]),
          const SizedBox(height: 16),
          FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: Text(context.tr('حفظ', 'Save'))),
        ]),
      ),
    );
  }
}

class RabbitDetailScreen extends StatefulWidget {
  final int id;
  const RabbitDetailScreen({super.key, required this.id});
  @override
  State<RabbitDetailScreen> createState() => _RabbitDetailScreenState();
}

class _RabbitDetailScreenState extends State<RabbitDetailScreen> {
  DbRow? r;
  DbRow? breed, cage, sire, dam;
  List<DbRow> weights = [], matings = [], kindlings = [], cases = [], treatments = [], vaccs = [], feed = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final x = await Repo.i.get('rabbits', widget.id);
    if (x == null) return;
    breed = x['breed_id'] == null ? null : await Repo.i.get('breeds', x['breed_id'] as int);
    cage = x['cage_id'] == null ? null : await Repo.i.get('cages', x['cage_id'] as int);
    sire = x['sire_id'] == null ? null : await Repo.i.get('rabbits', x['sire_id'] as int);
    dam = x['dam_id'] == null ? null : await Repo.i.get('rabbits', x['dam_id'] as int);
    weights = await Repo.i.query('weights', where: 'rabbit_id = ?', args: [widget.id], orderBy: 'date');
    matings = await Repo.i.query('matings', where: 'doe_id = ? OR buck_id = ?', args: [widget.id, widget.id], orderBy: 'date DESC');
    kindlings = await Repo.i.query('kindlings', where: 'doe_id = ?', args: [widget.id], orderBy: 'date DESC');
    cases = await Repo.i.query('health_cases', where: 'rabbit_id = ?', args: [widget.id], orderBy: 'date DESC');
    treatments = await Repo.i.query('treatments', where: 'rabbit_id = ?', args: [widget.id], orderBy: 'date_start DESC');
    vaccs = await Repo.i.query('vaccinations', where: 'rabbit_id = ?', args: [widget.id], orderBy: 'date DESC');
    feed = await Repo.i.query('feed_logs', where: 'target = ?', args: ['rabbit:${widget.id}'], orderBy: 'date DESC');
    if (mounted) setState(() => r = x);
  }

  Future<void> _addWeight() async {
    final ctl = TextEditingController();
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('تسجيل وزن', 'Record weight')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: ctl,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: context.tr('الوزن (كغ)', 'Weight (kg)'))),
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
    if (ok != true) return;
    final w = double.tryParse(ctl.text.replaceAll(',', '.'));
    if (w == null || w <= 0 || w > 15) {
      if (mounted) toast(context, context.tr('قيمة غير منطقية', 'Implausible value'), error: true);
      return;
    }
    await Repo.i.insert('weights', {'rabbit_id': widget.id, 'date': Repo.dayIso(date), 'weight_kg': w});
    _load();
  }

  Future<void> _exit() async {
    final st = context.read<AppState>();
    final ar = context.isAr;
    String kind = 'sold';
    String reason = 'sale';
    final price = TextEditingController();
    final kg = TextEditingController();
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(context.tr('خروج من القطيع', 'Exit from herd')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                value: kind,
                items: [
                  DropdownMenuItem(value: 'sold', child: Text(Labels.of(Labels.status, 'sold', ar))),
                  DropdownMenuItem(value: 'dead', child: Text(Labels.of(Labels.status, 'dead', ar))),
                ],
                onChanged: (v) => set(() {
                  kind = v!;
                  reason = kind == 'sold' ? 'sale' : 'disease';
                }),
              ),
              DropdownButtonFormField<String>(
                value: reason,
                items: kind == 'sold'
                    ? [
                        DropdownMenuItem(value: 'sale', child: Text(context.tr('بيع تسويق', 'Market sale'))),
                        DropdownMenuItem(value: 'breeding_sale', child: Text(context.tr('بيع للتربية', 'Sold for breeding'))),
                        DropdownMenuItem(value: 'culled', child: Text(context.tr('استبعاد', 'Culled'))),
                      ]
                    : [
                        DropdownMenuItem(value: 'sudden_death', child: Text(context.tr('نفوق مفاجئ', 'Sudden death'))),
                        DropdownMenuItem(value: 'disease', child: Text(context.tr('مرض', 'Disease'))),
                        DropdownMenuItem(value: 'heat', child: Text(context.tr('حرارة', 'Heat'))),
                        DropdownMenuItem(value: 'injury', child: Text(context.tr('إصابة', 'Injury'))),
                        DropdownMenuItem(value: 'unknown', child: Text(context.tr('غير معروف', 'Unknown'))),
                      ],
                onChanged: (v) => set(() => reason = v!),
              ),
              if (kind == 'sold') ...[
                TextField(
                    controller: price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: '${context.tr('سعر البيع', 'Sale price')} (${st.currency})')),
                TextField(
                    controller: kg,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: context.tr('الوزن الحي (كغ)', 'Live weight (kg)'))),
              ],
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
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('تأكيد', 'Confirm'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    // Drug withdrawal check before marketing
    if (kind == 'sold' && reason != 'breeding_sale') {
      final active = treatments.where((t) {
        final we = Repo.dt(t['withdrawal_end']);
        return we != null && we.isAfter(date);
      }).toList();
      if (active.isNotEmpty) {
        final why = await promptText(
            context,
            context.tr('تحذير: فترة سحب دواء لم تنتهِ (حتى ${active.first['withdrawal_end']}). لا يُنصح بالتسويق. اكتب سبب التجاوز ليُسجل:',
                'Warning: drug withdrawal not finished (until ${active.first['withdrawal_end']}). Enter override reason to log:'));
        if (why == null) return;
        await Repo.i.insert('audit_log', {
          'ts': DateTime.now().toIso8601String(),
          'user': Repo.i.currentUser,
          'action': 'withdrawal_override',
          'table_name': 'rabbits',
          'record_id': widget.id,
          'after_json': why,
        }, audit: false);
      }
    }
    final pr = double.tryParse(price.text.replaceAll(',', '.'));
    await Repo.i.update('rabbits', widget.id, {
      'status': kind,
      'exit_date': Repo.dayIso(date),
      'exit_reason': reason,
      'sale_price': pr,
    });
    if (kind == 'sold' && pr != null && pr > 0) {
      await Repo.i.insert('transactions', {
        'farm_id': st.farmId,
        'date': Repo.dayIso(date),
        'type': 'income',
        'category': reason == 'breeding_sale' ? 'sales_breeding' : 'sales_live',
        'amount': pr,
        'currency': st.currency,
        'description': '${context.tr('بيع أرنب', 'Rabbit sale')} ${r!['tag']}',
        'qty': 1,
        'kg': double.tryParse(kg.text.replaceAll(',', '.')),
        'paid': 1,
      });
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final x = r;
    final ar = context.isAr;
    final st = context.watch<AppState>();
    if (x == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final bd = Repo.dt(x['birth_date']);
    final age = bd == null ? null : daysBetween(bd, DateTime.now());
    final w = [for (final e in weights) Repo.d(e['weight_kg'])!];
    double? adg;
    if (weights.length >= 2) {
      adg = Stats.adg(w[w.length - 2], DateTime.parse(weights[weights.length - 2]['date'] as String), w.last,
          DateTime.parse(weights.last['date'] as String));
    }
    final feedCost = feed.fold<double>(0, (s, e) => s + (Repo.d(e['cost']) ?? 0));
    final medsCount = treatments.length;
    final alive = ['present', 'sick', 'isolated'].contains(x['status']);
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${x['tag']}'),
          actions: [
            if (st.canEdit)
              IconButton(
                  icon: const Icon(Icons.edit),
                  onPressed: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => RabbitFormScreen(row: x)));
                    _load();
                  }),
            if (st.canEdit && alive) IconButton(tooltip: context.tr('خروج (بيع/نفوق)', 'Exit (sale/death)'), icon: const Icon(Icons.logout), onPressed: _exit),
          ],
          bottom: TabBar(isScrollable: true, tabs: [
            Tab(text: context.tr('الهوية', 'Identity')),
            Tab(text: context.tr('الوزن', 'Weight')),
            Tab(text: context.tr('التكاثر', 'Breeding')),
            Tab(text: context.tr('الصحة', 'Health')),
          ]),
        ),
        body: TabBarView(children: [
          ListView(padding: const EdgeInsets.all(12), children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              QrImageView(data: 'AME-RSF:rabbit:${x['id']}:${x['tag']}', size: 120, backgroundColor: Colors.white),
              const SizedBox(width: 12),
              if (x['photo_path'] != null && File(x['photo_path'] as String).existsSync())
                Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.file(File(x['photo_path'] as String), height: 120, fit: BoxFit.cover))),
            ]),
            const SizedBox(height: 8),
            _kv(context.tr('الرقم التعريفي', 'Tag'), '${x['tag']}'),
            _kv(context.tr('الجنس', 'Sex'), Labels.of(Labels.sex, x['sex'] as String?, ar)),
            _kv(context.tr('السلالة', 'Breed'), '${breed?['name_ar'] ?? '-'}'),
            _kv(context.tr('تاريخ الميلاد', 'Birth date'), '${x['birth_date'] ?? '-'}'),
            _kv(context.tr('العمر', 'Age'), age == null ? '-' : '$age ${ar ? 'يوم' : 'days'} (${(age / 30.44).toStringAsFixed(1)} ${ar ? 'شهر' : 'mo'})'),
            _kv(context.tr('القفص', 'Cage'), '${cage?['code'] ?? '-'}'),
            _kv(context.tr('الأب', 'Sire'), '${sire?['tag'] ?? '-'}'),
            _kv(context.tr('الأم', 'Dam'), '${dam?['tag'] ?? '-'}'),
            _kv(context.tr('الحالة', 'Status'), Labels.of(Labels.status, x['status'] as String?, ar)),
            _kv(context.tr('الحالة الإنتاجية', 'Production status'), Labels.of(Labels.production, x['production_status'] as String?, ar)),
            _kv(context.tr('المجموعة', 'Group'), '${x['group_label'] ?? '-'}'),
            _kv(context.tr('تكلفة الشراء', 'Purchase cost'), fmt(Repo.d(x['purchase_cost']))),
            _kv(context.tr('تكلفة الأعلاف المسجلة لهذا الأرنب', 'Feed cost recorded for this rabbit'), fmt(feedCost)),
            _kv(context.tr('عدد العلاجات المسجلة', 'Treatments recorded'), '$medsCount'),
            if (x['exit_date'] != null) _kv(context.tr('تاريخ الخروج', 'Exit date'), '${x['exit_date']} • ${x['exit_reason'] ?? ''}'),
            _kv(context.tr('ملاحظات', 'Notes'), '${x['notes'] ?? '-'}'),
          ]),
          ListView(padding: const EdgeInsets.all(12), children: [
            Row(children: [
              Expanded(child: Text('${context.tr('الوزن الحالي', 'Current')}: ${w.isEmpty ? '-' : '${fmt(w.last, digits: 2)} kg'}   ADG: ${fmt(adg, digits: 0)} g/d')),
              if (st.canEdit) FilledButton.icon(onPressed: _addWeight, icon: const Icon(Icons.add), label: Text(context.tr('وزن', 'Weight'))),
            ]),
            const SizedBox(height: 8),
            SimpleChart(values: w, labels: [for (final e in weights) (e['date'] as String).substring(5)]),
            for (final e in weights.reversed)
              ListTile(
                dense: true,
                title: Text('${e['date']}  —  ${e['weight_kg']} kg'),
                trailing: st.canEdit
                    ? IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          await Repo.i.delete('weights', e['id'] as int);
                          _load();
                        })
                    : null,
              ),
          ]),
          ListView(children: [
            if (matings.isEmpty && kindlings.isEmpty) EmptyState(context.tr('لا يوجد سجل تكاثر', 'No breeding records')),
            for (final m in matings)
              ListTile(
                leading: const Icon(Icons.favorite_border),
                title: Text('${context.tr('تلقيح', 'Mating')} ${m['date']} — ${m['status']}'),
                subtitle: Text('${context.tr('فحص الحمل', 'Palpation')}: ${m['palpation_result']} • ${context.tr('الولادة المتوقعة', 'Due')}: ${m['expected_kindling'] ?? '-'} • F=${fmt(Repo.d(m['inbreeding_f']), digits: 4)}'),
              ),
            for (final k in kindlings)
              ListTile(
                leading: const Icon(Icons.child_care),
                title: Text('${context.tr('ولادة', 'Kindling')} ${k['date']}'),
                subtitle: Text(
                    '${context.tr('أحياء', 'Alive')} ${k['born_alive']} • ${context.tr('نافقة', 'Dead')} ${k['born_dead']} • ${context.tr('مفطوم', 'Weaned')} ${k['weaned_count'] ?? '-'}'),
              ),
          ]),
          ListView(children: [
            if (cases.isEmpty && treatments.isEmpty && vaccs.isEmpty) EmptyState(context.tr('لا يوجد سجل صحي', 'No health records')),
            for (final c in cases)
              ListTile(
                leading: const Icon(Icons.healing),
                title: Text('${c['date']} — ${c['diagnosis'] ?? c['suspected'] ?? '-'}'),
                subtitle: Text('${c['confirmed_by_vet'] == 1 ? context.tr('مؤكد من البيطري', 'Vet confirmed') : context.tr('غير مؤكد', 'Not confirmed')} • ${c['outcome'] ?? ''}'),
              ),
            for (final t in treatments)
              ListTile(
                leading: const Icon(Icons.medication),
                title: Text('${t['date_start']} — ${t['dose_text'] ?? ''}'),
                subtitle: Text('${context.tr('وصفة', 'Prescribed by')}: ${t['prescribed_by'] ?? '-'} • ${context.tr('نهاية السحب', 'Withdrawal end')}: ${t['withdrawal_end'] ?? '-'}'),
              ),
            for (final v in vaccs)
              ListTile(
                leading: const Icon(Icons.vaccines),
                title: Text('${v['date']} — ${context.tr('تحصين', 'Vaccination')}'),
                subtitle: Text('${context.tr('الجرعة التالية', 'Next due')}: ${v['next_due'] ?? '-'} • ${v['batch'] ?? ''}'),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 150, child: Text(k, style: const TextStyle(fontWeight: FontWeight.bold))),
          Expanded(child: Text(v)),
        ]),
      );
}
