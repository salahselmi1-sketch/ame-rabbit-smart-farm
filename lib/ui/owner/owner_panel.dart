import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/app_info.dart';
import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/security.dart';
import '../../core/theme.dart';
import '../../engines/breeding_calendar.dart';
import '../../engines/inference.dart';
import '../../services/background.dart';
import '../../services/ai_provider.dart';
import '../../services/backup.dart';
import '../../services/update_check.dart';
import '../specs.dart';
import '../widgets/common.dart';
import '../widgets/entity.dart';
import '../vision/models_screen.dart';
import 'compare_farms_screen.dart';

class OwnerPanel extends StatelessWidget {
  const OwnerPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    if (!st.isOwner) {
      return Scaffold(appBar: AppBar(), body: EmptyState(context.tr('هذه اللوحة للمالك فقط', 'Owner only'), icon: Icons.lock));
    }
    void go(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    Widget tile(IconData i, String ar, String en, Widget w) =>
        ListTile(leading: Icon(i), title: Text(context.tr(ar, en)), trailing: const Icon(Icons.chevron_right), onTap: () => go(w));
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('لوحة تحكم المالك', 'Owner panel'))),
      body: ListView(children: [
        SectionTitle(context.tr('محرك الاستنتاج والمعادلات', 'Inference engine & equations')),
        tile(Icons.rule, 'قواعد الاستنتاج (تعديل/إضافة/تعطيل)', 'Inference rules (edit/add/disable)', const RulesScreen()),
        tile(Icons.functions, 'معاملات المعادلات والتنبيهات', 'Equation parameters & alert limits', const ParamsScreen()),
        SectionTitle(context.tr('البيانات العلمية', 'Scientific data')),
        tile(Icons.pets, 'السلالات', 'Breeds', EntityListScreen(spec: Specs.breeds)),
        tile(Icons.local_hospital, 'الأمراض', 'Diseases', EntityListScreen(spec: Specs.diseases)),
        tile(Icons.science, 'الاحتياجات الغذائية', 'Nutrient requirements', EntityListScreen(spec: Specs.requirements)),
        tile(Icons.grass, 'المواد الخام', 'Ingredients', EntityListScreen(spec: Specs.ingredients)),
        tile(Icons.tune, 'الحدود البيئية', 'Environmental limits', EntityListScreen(spec: Specs.thresholds)),
        tile(Icons.memory, 'نماذج الذكاء الاصطناعي', 'AI models',
            Scaffold(appBar: AppBar(title: Text(context.tr('نماذج الذكاء الاصطناعي', 'AI models'))), body: const ModelsPanel())),
        SectionTitle(context.tr('الإدارة', 'Administration')),
        tile(Icons.people, 'المستخدمون والصلاحيات', 'Users & permissions', const UsersScreen()),
        tile(Icons.agriculture, 'المزارع', 'Farms', const FarmsScreen()),
        tile(Icons.compare_arrows, 'مقارنة المزارع', 'Compare farms', const CompareFarmsScreen()),
        tile(Icons.toggle_on, 'تفعيل/تعطيل الوحدات', 'Enable/disable modules', const ModulesScreen()),
        tile(Icons.smart_toy, 'مزود الذكاء الاصطناعي ومفاتيح API', 'AI provider & API keys', const AiSettingsScreen()),
        tile(Icons.backup, 'النسخ الاحتياطي والتشفير والقفل', 'Backup, encryption & lock', const BackupScreen()),
        SectionTitle(context.tr('السجلات', 'Logs')),
        tile(Icons.bug_report, 'سجل الأخطاء', 'Error log', const LogScreen(table: 'error_log')),
        tile(Icons.history, 'سجل التعديلات والحذف', 'Audit log (edits & deletes)', const LogScreen(table: 'audit_log')),
        SectionTitle(context.tr('أخرى', 'Other')),
        tile(Icons.system_update, 'التحقق من التحديثات', 'Check for updates', const UpdateScreen()),
        ListTile(
          leading: const Icon(Icons.card_membership),
          title: Text(context.tr('الاشتراكات والتراخيص', 'Subscriptions & licences')),
          subtitle: Text(context.tr('الإصدار ${AppInfo.version} تطبيق محلي مملوك للمالك دون اشتراكات. تراخيص المكتبات المستخدمة:', 'v${AppInfo.version} is a locally owned app without subscriptions. Open-source licences:')),
          onTap: () => showLicensePage(context: context, applicationName: AppInfo.name, applicationVersion: AppInfo.version),
        ),
      ]),
    );
  }
}

class RulesScreen extends StatefulWidget {
  const RulesScreen({super.key});
  @override
  State<RulesScreen> createState() => _RulesScreenState();
}

class _RulesScreenState extends State<RulesScreen> {
  List<DbRow> rules = [];
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    rules = await Repo.i.query('rules', orderBy: 'id');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ar = context.isAr;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('قواعد الاستنتاج', 'Inference rules'))),
      floatingActionButton: FloatingActionButton(
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const RuleEditor()));
            _load();
          },
          child: const Icon(Icons.add)),
      body: ListView(children: [
        InfoBanner(
            context.tr('القواعد لا تتغير إلا بموافقة المالك. كل تعديل يرفع رقم الإصدار ويُسجل في سجل التعديلات.',
                'Rules change only with owner approval. Each edit increments the version and is audited.'),
            color: AppColors.grey),
        for (final r in rules)
          SwitchListTile(
            value: r['enabled'] == 1,
            title: Text('${ar ? r['name_ar'] : r['name_en']} (v${r['version']})'),
            subtitle: Text('${r['code']} • ${Labels.of(Labels.severity, r['severity'] as String?, ar)} • ${r['source'] ?? ''}', maxLines: 2),
            secondary: IconButton(
                icon: const Icon(Icons.edit),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => RuleEditor(row: r)));
                  _load();
                }),
            onChanged: (v) async {
              await Repo.i.update('rules', r['id'] as int, {'enabled': v ? 1 : 0, 'updated_at': DateTime.now().toIso8601String()});
              _load();
            },
          ),
      ]),
    );
  }
}

class RuleEditor extends StatefulWidget {
  final DbRow? row;
  const RuleEditor({super.key, this.row});
  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> {
  late final code = TextEditingController(text: widget.row?['code'] as String? ?? '');
  late final nameAr = TextEditingController(text: widget.row?['name_ar'] as String? ?? '');
  late final nameEn = TextEditingController(text: widget.row?['name_en'] as String? ?? '');
  late final source = TextEditingController(text: widget.row?['source'] as String? ?? '');
  late String severity = widget.row?['severity'] as String? ?? 'medium';
  late final body = TextEditingController(
      text: widget.row == null
          ? const JsonEncoder.withIndent('  ').convert({
              'conditions': [
                {'fact': 'temp_c', 'op': '>=', 'value': 30, 'weight': 2},
              ],
              'min_score': 0.6,
              'conclusion_ar': '',
              'conclusion_en': '',
              'actions_ar': [],
              'actions_en': [],
              'alternatives_ar': [],
              'alternatives_en': [],
              'urgent_vet': false,
            })
          : const JsonEncoder.withIndent('  ').convert(jsonDecode(widget.row!['body_json'] as String)));
  String? error;
  List<Hypothesis>? test;

  DbRow _row() => {
        'code': code.text.trim(),
        'name_ar': nameAr.text.trim(),
        'name_en': nameEn.text.trim(),
        'severity': severity,
        'source': source.text.trim(),
        'body_json': jsonEncode(jsonDecode(body.text)),
        'enabled': widget.row?['enabled'] ?? 1,
      };

  Rule? _validate() {
    try {
      final r = Rule.fromRow({..._row(), 'id': widget.row?['id']});
      final unknown = r.conditions.where((c) => !FactCatalog.facts.containsKey(c.fact)).map((c) => c.fact).toList();
      const ops = {'>', '>=', '<', '<=', '==', '!=', 'true', 'false', 'in', 'between'};
      final badOps = r.conditions.where((c) => !ops.contains(c.op)).map((c) => c.op).toList();
      if (r.code.isEmpty || r.nameAr.isEmpty) throw const FormatException('code / name_ar required');
      if (badOps.isNotEmpty) throw FormatException('unknown op: ${badOps.join(', ')}');
      setState(() => error = unknown.isEmpty ? null : '${context.tr('تنبيه: حقائق غير معروفة لن تُجمع تلقائياً', 'Warning: unknown facts (not auto-collected)')}: ${unknown.join(', ')}');
      return r;
    } catch (e) {
      setState(() => error = '$e');
      return null;
    }
  }

  Future<void> _save() async {
    if (_validate() == null) return;
    final ok = await confirm(context, context.tr('اعتماد تعديل القاعدة بشكل دائم؟', 'Approve this permanent rule change?'));
    if (!ok) return;
    final v = {..._row(), 'updated_at': DateTime.now().toIso8601String(), 'version': ((widget.row?['version'] as int?) ?? 0) + 1};
    if (widget.row == null) {
      await Repo.i.insert('rules', v);
    } else {
      await Repo.i.update('rules', widget.row!['id'] as int, v);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.row == null ? context.tr('قاعدة جديدة', 'New rule') : '${widget.row!['code']}'), actions: [
        IconButton(icon: const Icon(Icons.save), onPressed: _save),
      ]),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        TextField(controller: code, decoration: const InputDecoration(labelText: 'code *'), readOnly: widget.row != null),
        const SizedBox(height: 8),
        TextField(controller: nameAr, decoration: InputDecoration(labelText: context.tr('الاسم بالعربية *', 'Arabic name *'))),
        const SizedBox(height: 8),
        TextField(controller: nameEn, decoration: InputDecoration(labelText: context.tr('الاسم بالإنجليزية', 'English name'))),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: severity,
          items: [for (final s in Labels.severity.keys) DropdownMenuItem(value: s, child: Text(Labels.of(Labels.severity, s, context.isAr)))],
          onChanged: (v) => setState(() => severity = v!),
        ),
        const SizedBox(height: 8),
        TextField(controller: source, decoration: InputDecoration(labelText: context.tr('المصدر العلمي وتاريخه', 'Scientific source & date'))),
        const SizedBox(height: 8),
        TextField(
          controller: body,
          maxLines: 18,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: InputDecoration(labelText: context.tr('جسم القاعدة (JSON)', 'Rule body (JSON)')),
          textDirection: TextDirection.ltr,
        ),
        if (error != null) InfoBanner(error!, color: AppColors.danger),
        const SizedBox(height: 8),
        Row(children: [
          OutlinedButton(onPressed: _validate, child: Text(context.tr('تحقق', 'Validate'))),
          const SizedBox(width: 8),
          FilledButton(onPressed: _save, child: Text(context.tr('اعتماد وحفظ', 'Approve & save'))),
        ]),
        SectionTitle(context.tr('الحقائق المتاحة', 'Available facts')),
        for (final e in FactCatalog.facts.entries)
          Text('${e.key} (${e.value[0]}) — ${context.isAr ? e.value[1] : e.value[2]}', style: const TextStyle(fontSize: 11), textDirection: TextDirection.ltr),
        const SizedBox(height: 8),
        Text('ops: > >= < <= == != true false in between', style: const TextStyle(fontSize: 11), textDirection: TextDirection.ltr),
      ]),
    );
  }
}

class ParamsScreen extends StatefulWidget {
  const ParamsScreen({super.key});
  @override
  State<ParamsScreen> createState() => _ParamsScreenState();
}

class _ParamsScreenState extends State<ParamsScreen> {
  static const params = <String, List<String>>{
    'repro.gestationDays': ['مدة الحمل (يوم)', 'Gestation (days)', '31'],
    'repro.palpationDay': ['يوم فحص الحمل بعد التلقيح', 'Palpation day after mating', '12'],
    'repro.nestBoxDay': ['يوم وضع صندوق الولادة', 'Nest box day', '28'],
    'repro.weaningAgeDays': ['عمر الفطام (يوم)', 'Weaning age (days)', '35'],
    'repro.rebreedAfterKindlingDays': ['أقل فترة لإعادة التلقيح بعد الولادة (يوم)', 'Min days kindling→rebreed', '14'],
    'repro.minDoeAgeDays': ['أقل عمر لتلقيح الأنثى (يوم)', 'Min doe breeding age (days)', '135'],
    'repro.minBuckAgeDays': ['أقل عمر لاستخدام الذكر (يوم)', 'Min buck age (days)', '180'],
    'repro.maxOffspringInbreeding': ['أقصى معامل قرابة للمواليد (0–1)', 'Max offspring inbreeding (0–1)', '0.0625'],
    'repro.maxBuckMatingsPer7Days': ['أقصى تلقيحات للذكر/7 أيام', 'Max buck matings / 7 days', '4'],
    'repro.buckMaxAgeYears': ['عمر استبعاد الذكر (سنة)', 'Buck cull age (years)', '6'],
    'repro.failedMatingsBeforeReview': ['تلقيحات فاشلة قبل المراجعة', 'Failed matings before review', '3'],
    'repro.minWeightFractionOfAdult': ['نسبة وزن التلقيح من وزن البالغ (فارغ = غير مفعل)', 'Breeding weight as fraction of adult (empty = off)', ''],
    'alert.mortality7dPct': ['حد تنبيه النفوق خلال 7 أيام %', 'Mortality alert 7 d %', '5'],
    'alert.feedDaysMin': ['تنبيه عندما يكفي العلف أقل من (يوم)', 'Alert when feed lasts < days', '7'],
    'alert.capacityPct': ['تنبيه إشغال الأقفاص %', 'Cage occupancy alert %', '90'],
    'alert.expiryDays': ['التنبيه قبل انتهاء الصلاحية (يوم)', 'Expiry warning (days)', '30'],
    'select.minLitters': ['أقل عدد بطون لتقييم الأم', 'Min litters to evaluate doe', '3'],
    'select.minWeaned': ['أقل مفطوم/بطن مقبول', 'Min weaned/litter', '6'],
    'select.maxKitMortality': ['أقصى نفوق مواليد مقبول (0–1)', 'Max kit mortality (0–1)', '0.25'],
    'select.maxFailed': ['أقصى تلقيحات فاشلة متتالية', 'Max consecutive failures', '3'],
  };
  final Map<String, TextEditingController> c = {};

  @override
  void initState() {
    super.initState();
    for (final k in params.keys) {
      c[k] = TextEditingController();
    }
    () async {
      for (final k in params.keys) {
        c[k]!.text = await Repo.i.setting(k) ?? params[k]![2];
      }
      if (mounted) setState(() {});
    }();
  }

  Future<void> _save() async {
    for (final k in params.keys) {
      final v = c[k]!.text.trim();
      if (v.isNotEmpty && double.tryParse(v) == null) {
        toast(context, '${context.tr('قيمة غير صحيحة', 'Invalid value')}: $k', error: true);
        return;
      }
    }
    if (!await confirm(context, context.tr('اعتماد تعديل المعاملات؟', 'Approve parameter changes?'))) return;
    for (final k in params.keys) {
      final v = c[k]!.text.trim();
      await Repo.i.setSetting(k, v.isEmpty ? null : v);
    }
    if (mounted) toast(context, context.tr('تم الحفظ', 'Saved'));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('معاملات المعادلات', 'Equation parameters')), actions: [IconButton(onPressed: _save, icon: const Icon(Icons.save))]),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          InfoBanner(
              context.tr('مصادر القيم الافتراضية مذكورة في دليل الإدارة (Merck، PMC7150119، MSU، USU). القيم الإدارية الأخرى افتراضات قابلة للتعديل.',
                  'Default sources are listed in the admin guide (Merck, PMC7150119, MSU, USU). Other management values are editable assumptions.'),
              color: AppColors.grey),
          for (final e in params.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                  controller: c[e.key],
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: context.isAr ? e.value[0] : e.value[1], helperText: '${e.key} • default ${e.value[2].isEmpty ? '-' : e.value[2]}')),
            ),
          FilledButton(
              onPressed: () async {
                final d = const ReproParams().toMap();
                for (final k in d.keys) {
                  c[k]?.text = d[k]!;
                }
                setState(() {});
              },
              child: Text(context.tr('استعادة القيم الافتراضية للتكاثر', 'Reset reproduction defaults'))),
        ]),
      );
}

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});
  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  List<DbRow> users = [];
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    users = await Repo.i.query('users', orderBy: 'id');
    if (mounted) setState(() {});
  }

  Future<void> _edit([DbRow? u]) async {
    final name = TextEditingController(text: u?['name'] as String? ?? '');
    final pin = TextEditingController();
    String role = u?['role'] as String? ?? 'worker';
    bool active = (u?['active'] as int? ?? 1) == 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(u == null ? context.tr('مستخدم جديد', 'New user') : '${u['name']}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: InputDecoration(labelText: context.tr('الاسم', 'Name'))),
            DropdownButtonFormField<String>(
              value: role,
              items: [for (final r in Labels.roles.keys) DropdownMenuItem(value: r, child: Text(Labels.of(Labels.roles, r, context.isAr)))],
              onChanged: u?['role'] == 'owner' ? null : (v) => set(() => role = v!),
            ),
            TextField(
                controller: pin,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: u == null ? context.tr('رمز PIN (6+)', 'PIN (6+)') : context.tr('PIN جديد (اتركه فارغاً لعدم التغيير)', 'New PIN (blank = keep)'))),
            if (u != null && u['role'] != 'owner')
              SwitchListTile(value: active, onChanged: (v) => set(() => active = v), title: Text(context.tr('نشط', 'Active'))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    if ((u == null || pin.text.isNotEmpty) && pin.text.length < 6) {
      if (mounted) toast(context, context.tr('PIN من 6 أرقام على الأقل', 'PIN must be 6+ digits'), error: true);
      return;
    }
    final v = <String, Object?>{'name': name.text.trim(), 'role': role, 'active': active ? 1 : 0};
    if (pin.text.isNotEmpty) {
      final salt = Security.newSalt();
      v['salt'] = salt;
      v['pin_hash'] = Security.hashPin(pin.text, salt);
    }
    if (u == null) {
      v['created_at'] = DateTime.now().toIso8601String();
      await Repo.i.insert('users', v);
    } else {
      await Repo.i.update('users', u['id'] as int, v);
    }
    _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('المستخدمون والصلاحيات', 'Users & permissions'))),
        floatingActionButton: FloatingActionButton(onPressed: () => _edit(), child: const Icon(Icons.person_add)),
        body: ListView(children: [
          InfoBanner(
              context.tr(
                  'المالك: كل شيء. المدير: إدارة البيانات والتجاوزات. البيطري: تأكيد التشخيص والعلاجات. العامل: إدخال البيانات اليومية. المشاهد: قراءة فقط.',
                  'Owner: everything. Manager: data & overrides. Vet: confirm diagnoses & treatments. Worker: daily data entry. Viewer: read only.'),
              color: AppColors.grey),
          for (final u in users)
            ListTile(
              leading: Icon(u['active'] == 1 ? Icons.person : Icons.person_off),
              title: Text('${u['name']}'),
              subtitle: Text(Labels.of(Labels.roles, u['role'] as String?, context.isAr)),
              onTap: () => _edit(u),
            ),
        ]),
      );
}

class FarmsScreen extends StatefulWidget {
  const FarmsScreen({super.key});
  @override
  State<FarmsScreen> createState() => _FarmsScreenState();
}

class _FarmsScreenState extends State<FarmsScreen> {
  List<DbRow> farms = [];
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    farms = await Repo.i.query('farms', orderBy: 'id');
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    final name = await promptText(context, context.tr('اسم المزرعة الجديدة', 'New farm name'));
    if (name == null || !mounted) return;
    final st = context.read<AppState>();
    await Repo.i.insert('farms', {'name': name, 'currency': st.currency, 'created_at': DateTime.now().toIso8601String()});
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('المزارع', 'Farms'))),
      floatingActionButton: FloatingActionButton(onPressed: _add, child: const Icon(Icons.add)),
      body: ListView(children: [
        for (final f in farms)
          ListTile(
            leading: Icon(f['id'] == st.farmId ? Icons.radio_button_checked : Icons.radio_button_off),
            title: Text('${f['name']}'),
            subtitle: Text('${f['currency'] ?? ''} • ${f['location'] ?? ''}'),
            onTap: () async {
              await st.switchFarm(f['id'] as int);
              if (context.mounted) toast(context, context.tr('تم التبديل إلى ${f['name']}', 'Switched to ${f['name']}'));
            },
            trailing: IconButton(
              icon: const Icon(Icons.edit),
              onPressed: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => EntityFormScreen(
                              spec: EntitySpec(table: 'farms', titleAr: 'مزرعة', titleEn: 'Farm', titleField: 'name', fields: const [
                                FieldSpec('name', 'الاسم', 'Name', required: true),
                                FieldSpec('location', 'الموقع', 'Location'),
                                FieldSpec('currency', 'العملة', 'Currency', type: FType.choice, choices: Specs.currencies),
                                FieldSpec('notes', 'ملاحظات', 'Notes', type: FType.multiline),
                              ]),
                              row: f,
                            )));
                _load();
                st.load();
              },
            ),
          ),
      ]),
    );
  }
}

class ModulesScreen extends StatelessWidget {
  const ModulesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الوحدات', 'Modules'))),
      body: ListView(children: [
        const _BackgroundTile(),
        const Divider(),
        for (final e in Modules.all.entries)
          SwitchListTile(value: st.modules[e.key] != false, title: Text(context.isAr ? e.value[0] : e.value[1]), onChanged: (v) => st.setModule(e.key, v)),
      ]),
    );
  }
}

class _BackgroundTile extends StatefulWidget {
  const _BackgroundTile();
  @override
  State<_BackgroundTile> createState() => _BackgroundTileState();
}

class _BackgroundTileState extends State<_BackgroundTile> {
  bool on = false;
  String? last;

  @override
  void initState() {
    super.initState();
    () async {
      on = await BackgroundMonitor.enabled();
      last = await BackgroundMonitor.lastRun();
      if (mounted) setState(() {});
    }();
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      value: on,
      secondary: const Icon(Icons.radar),
      title: Text(context.tr('المراقبة في الخلفية', 'Background monitoring')),
      subtitle: Text(context.tr(
              'فحص السجلات والبيئة والمخزون كل 15 دقيقة تقريباً حتى والتطبيق مغلق، مع إشعارات. لا كاميرا ولا ميكروفون ولا إنترنت في الخلفية. ',
              'Re-checks records, environment and stock about every 15 min even when the app is closed, with notifications. No camera, microphone or network in the background. ') +
          (last == null ? '' : '${context.tr('آخر فحص', 'Last run')}: ${last!.replaceFirst('T', ' ').split('.').first}')),
      onChanged: (v) async {
        await BackgroundMonitor.setEnabled(v);
        setState(() => on = v);
      },
    );
  }
}

class AiSettingsScreen extends StatefulWidget {
  const AiSettingsScreen({super.key});
  @override
  State<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends State<AiSettingsScreen> {
  String provider = 'none';
  final base = TextEditingController(), model = TextEditingController(), key = TextEditingController();
  bool hasKey = false;
  String? result;

  @override
  void initState() {
    super.initState();
    () async {
      provider = await AiProvider.provider();
      base.text = await AiProvider.baseUrl();
      model.text = await AiProvider.model();
      hasKey = ((await Security.readSecret(AiProvider.keySecret)) ?? '').isNotEmpty;
      if (mounted) setState(() {});
    }();
  }

  Future<void> _save() async {
    await Repo.i.setSetting('ai.provider', provider);
    await Repo.i.setSetting('ai.base_url', base.text.trim());
    await Repo.i.setSetting('ai.model', model.text.trim());
    if (key.text.isNotEmpty) {
      await Security.saveSecret(AiProvider.keySecret, key.text.trim());
      key.clear();
      hasKey = true;
    }
    if (mounted) {
      toast(context, context.tr('تم الحفظ', 'Saved'));
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('مزود الذكاء الاصطناعي', 'AI provider'))),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          InfoBanner(
              context.tr('المفتاح يُخزن مشفراً في Android Keystore ولا يُضمَّن في ملف APK. لا تُرسل أي بيانات دون موافقة صريحة في كل مرة.',
                  'The key is stored encrypted in the Android Keystore and never bundled in the APK. No data is sent without explicit consent each time.'),
              color: AppColors.grey),
          DropdownButtonFormField<String>(
            value: provider,
            decoration: InputDecoration(labelText: context.tr('المزود', 'Provider')),
            items: [
              DropdownMenuItem(value: 'none', child: Text(context.tr('معطل (محلي فقط)', 'Disabled (offline only)'))),
              const DropdownMenuItem(value: 'anthropic', child: Text('Anthropic (Claude)')),
              DropdownMenuItem(value: 'openai_compatible', child: Text(context.tr('واجهة متوافقة مع OpenAI', 'OpenAI-compatible API'))),
            ],
            onChanged: (v) => setState(() => provider = v ?? 'none'),
          ),
          const SizedBox(height: 8),
          TextField(
              controller: base,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                  labelText: 'Base URL', helperText: context.tr('Anthropic: فارغ = الافتراضي. المتوافق: مثل https://host/v1', 'Anthropic: empty = default. Compatible: e.g. https://host/v1'))),
          const SizedBox(height: 8),
          TextField(controller: model, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: context.tr('اسم النموذج', 'Model name'))),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
                context.tr('لتحليل الصور ومقاطع الكاميرا اختر نموذجاً يدعم الصور (Vision).', 'For photo and camera-clip analysis choose a vision-capable model.'),
                style: const TextStyle(fontSize: 11)),
          ),
          const SizedBox(height: 8),
          TextField(
              controller: key,
              obscureText: true,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: hasKey ? context.tr('مفتاح API محفوظ — أدخل مفتاحاً جديداً لاستبداله', 'API key saved — enter a new one to replace') : 'API key')),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            FilledButton(onPressed: _save, child: Text(context.tr('حفظ', 'Save'))),
            OutlinedButton(
                onPressed: () async {
                  await _save();
                  try {
                    final r = await AiProvider.chat('Reply with OK.', [
                      {'role': 'user', 'content': 'ping'}
                    ]);
                    setState(() => result = '✓ $r');
                  } catch (e) {
                    setState(() => result = '✗ $e');
                  }
                },
                child: Text(context.tr('اختبار الاتصال', 'Test connection'))),
            if (hasKey)
              TextButton(
                  onPressed: () async {
                    await Security.deleteSecret(AiProvider.keySecret);
                    setState(() => hasKey = false);
                  },
                  child: Text(context.tr('حذف المفتاح', 'Delete key'), style: const TextStyle(color: AppColors.danger))),
          ]),
          if (result != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(result!)),
        ]),
      );
}

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});
  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool auto = false;
  String? autoLast;
  int lockMin = 5;

  @override
  void initState() {
    super.initState();
    () async {
      auto = await Repo.i.setting('backup.auto') == '1';
      autoLast = await Repo.i.setting('backup.auto_last');
      lockMin = int.tryParse(await Repo.i.setting('security.autolock_min') ?? '') ?? 5;
      if (mounted) setState(() {});
    }();
  }

  Future<String?> _newPassword() async {
    final a = TextEditingController(), b = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(context.tr('كلمة مرور النسخة', 'Backup password')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: a, obscureText: true, decoration: InputDecoration(labelText: context.tr('كلمة المرور (8 أحرف على الأقل)', 'Password (min 8 chars)'))),
          TextField(controller: b, obscureText: true, decoration: InputDecoration(labelText: context.tr('تأكيد', 'Confirm'))),
          const SizedBox(height: 8),
          Text(context.tr('لا يمكن استعادة النسخة دون كلمة المرور. احفظها في مكان آمن.', 'The backup cannot be restored without this password. Keep it safe.'),
              style: const TextStyle(fontSize: 12, color: AppColors.danger)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('موافق', 'OK'))),
        ],
      ),
    );
    if (ok != true) return null;
    if (a.text.length < 8 || a.text != b.text) {
      if (mounted) toast(context, context.tr('كلمتا المرور غير متطابقتين أو أقصر من 8', 'Passwords differ or are shorter than 8'), error: true);
      return null;
    }
    return a.text;
  }

  Future<void> _restore() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = res?.files.single.path;
    if (path == null || !mounted) return;
    if (!await confirm(context, context.tr('سيتم حذف كل البيانات الحالية واستبدالها. متابعة؟', 'All current data will be replaced. Continue?'))) return;
    String? pw;
    if (await BackupService.isEncryptedFile(File(path))) {
      if (!mounted) return;
      pw = await promptText(context, context.tr('كلمة مرور النسخة', 'Backup password'));
      if (pw == null) return;
    }
    if (!mounted) return;
    showDialog(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
    try {
      final n = await BackupService.restoreJson(File(path), password: pw);
      if (!mounted) return;
      Navigator.pop(context);
      await context.read<AppState>().load();
      if (!mounted) return;
      toast(context, context.tr('تمت الاستعادة: $n سجل. سجّل الدخول مجدداً.', 'Restored $n rows. Please sign in again.'));
      context.read<AppState>().logout();
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e, s) {
      await Repo.i.logError('restore', e, s);
      if (mounted) {
        Navigator.pop(context);
        toast(context, '$e', error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('النسخ الاحتياطي والأمان', 'Backup & security'))),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          ListTile(
            leading: const Icon(Icons.lock),
            title: Text(context.tr('تصدير نسخة مشفرة (موصى به)', 'Export encrypted backup (recommended)')),
            subtitle: Text(context.tr('AES-256-GCM بكلمة مرور. آمن للإرسال عبر واتساب أو التخزين السحابي (Google Drive وغيره).',
                'AES-256-GCM with a password. Safe to send by WhatsApp or keep in cloud storage (Google Drive, etc.).')),
            onTap: () async {
              final pw = await _newPassword();
              if (pw == null || !mounted) return;
              showDialog(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
              final f = await BackupService.exportEncrypted(pw);
              if (!mounted) return;
              Navigator.pop(context);
              await Share.shareXFiles([XFile(f.path)]);
            },
          ),
          ListTile(
            leading: const Icon(Icons.cloud_upload),
            title: Text(context.tr('تصدير نسخة غير مشفرة (JSON)', 'Export unencrypted backup (JSON)')),
            subtitle: Text(context.tr('للاستخدام مع أدوات أخرى. احفظها في مكان آمن.', 'For use with other tools. Keep it safe.')),
            onTap: () async {
              final f = await BackupService.exportJson();
              await Share.shareXFiles([XFile(f.path)]);
            },
          ),
          ListTile(
            leading: const Icon(Icons.storage),
            title: Text(context.tr('تصدير ملف قاعدة البيانات (SQLite)', 'Export database file (SQLite)')),
            onTap: () async {
              final f = await BackupService.copyDatabaseFile();
              await Share.shareXFiles([XFile(f.path)]);
            },
          ),
          ListTile(
            leading: const Icon(Icons.restore, color: AppColors.warning),
            title: Text(context.tr('استعادة من نسخة (مشفرة أو JSON)', 'Restore from backup (encrypted or JSON)')),
            subtitle: Text(context.tr('يستبدل كل البيانات الحالية', 'Replaces ALL current data')),
            onTap: _restore,
          ),
          const Divider(),
          SwitchListTile(
            secondary: const Icon(Icons.event_repeat),
            value: auto,
            title: Text(context.tr('نسخ احتياطي تلقائي أسبوعي (مشفر)', 'Weekly automatic backup (encrypted)')),
            subtitle: Text(context.tr(
                    'يُحفظ آخر 4 نسخ في مجلد التطبيق على الهاتف (Android/data/…/files/backups) ويُرفع إلى خادم المزرعة إن وُجد. ',
                    'Keeps the last 4 copies in the app folder (Android/data/…/files/backups) and uploads to the farm server if configured. ') +
                (autoLast == null ? '' : '${context.tr('آخر نسخة', 'Last')}: ${autoLast!.split('.').first.replaceFirst('T', ' ')}')),
            onChanged: (v) async {
              if (v) {
                final pw = await _newPassword();
                if (pw == null) return;
                await Security.saveSecret('backup.password', pw);
              }
              await Repo.i.setSetting('backup.auto', v ? '1' : '0');
              await BackupMonitorBridge.refresh();
              setState(() => auto = v);
            },
          ),
          ListTile(
            leading: const Icon(Icons.timer),
            title: Text(context.tr('القفل التلقائي بعد عدم الاستخدام', 'Auto-lock after inactivity')),
            subtitle: Text('$lockMin ${context.tr('دقيقة', 'min')} — ${context.tr('يطلب رمز PIN عند العودة للتطبيق', 'asks for the PIN when returning to the app')}'),
            trailing: DropdownButton<int>(
              value: lockMin,
              items: [for (final m in const [1, 5, 15, 60, 0]) DropdownMenuItem(value: m, child: Text(m == 0 ? context.tr('معطل', 'Off') : '$m'))],
              onChanged: (v) async {
                if (v == null) return;
                await Repo.i.setSetting('security.autolock_min', '$v');
                setState(() => lockMin = v);
              },
            ),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.delete_forever, color: AppColors.danger),
            title: Text(context.tr('حذف بيانات المزرعة التشغيلية', 'Delete operational farm data')),
            subtitle: Text(context.tr('يبقي المستخدمين والإعدادات والبيانات المرجعية وسجل التعديلات', 'Keeps users, settings, reference data and audit log')),
            onTap: () async {
              if (!await confirm(context, context.tr('هل صدّرت نسخة احتياطية؟ سيتم حذف الأرانب والسجلات نهائياً.', 'Did you export a backup? Animals and records will be deleted permanently.'))) return;
              if (!context.mounted) return;
              final word = await promptText(context, context.tr('اكتب DELETE للتأكيد', 'Type DELETE to confirm'));
              if (word != 'DELETE') return;
              await BackupService.wipeFarmData();
              if (context.mounted) toast(context, context.tr('تم الحذف', 'Deleted'));
            },
          ),
        ]),
      );
}

/// Keeps the background task registered when auto-backup changes.
class BackupMonitorBridge {
  static Future<void> refresh() => BackgroundMonitor.refresh();
}

class LogScreen extends StatelessWidget {
  final String table;
  const LogScreen({super.key, required this.table});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(table == 'error_log' ? context.tr('سجل الأخطاء', 'Error log') : context.tr('سجل التعديلات', 'Audit log'))),
        body: FutureBuilder<List<DbRow>>(
          future: Repo.i.query(table, orderBy: 'id DESC', limit: 500),
          builder: (c, s) {
            final rows = s.data ?? const [];
            if (rows.isEmpty) return EmptyState(context.tr('السجل فارغ', 'Log is empty'));
            return ListView.builder(
              itemCount: rows.length,
              itemBuilder: (c, i) {
                final r = rows[i];
                return table == 'error_log'
                    ? ExpansionTile(
                        title: Text('${r['ts']} • ${r['source']}', style: const TextStyle(fontSize: 12)),
                        subtitle: Text('${r['message']}', maxLines: 2),
                        children: [Padding(padding: const EdgeInsets.all(8), child: SelectableText('${r['stack'] ?? ''}', style: const TextStyle(fontSize: 10)))])
                    : ExpansionTile(
                        title: Text('${r['ts']} • ${r['user']} • ${r['action']} ${r['table_name'] ?? ''} #${r['record_id'] ?? ''}', style: const TextStyle(fontSize: 12)),
                        children: [
                          Padding(
                              padding: const EdgeInsets.all(8),
                              child: SelectableText('before: ${r['before_json'] ?? '-'}\nafter: ${r['after_json'] ?? '-'}', style: const TextStyle(fontSize: 10), textDirection: TextDirection.ltr)),
                        ],
                      );
              },
            );
          },
        ),
      );
}

class UpdateScreen extends StatefulWidget {
  const UpdateScreen({super.key});
  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> {
  final repo = TextEditingController();
  bool busy = false;
  String? message;
  UpdateInfo? info;

  @override
  void initState() {
    super.initState();
    () async {
      repo.text = await Repo.i.setting('update.repo') ?? '';
      if (mounted) setState(() {});
    }();
  }

  Future<void> _check() async {
    final ok = await confirm(
        context,
        context.tr('سيتصل التطبيق بـ api.github.com لقراءة آخر إصدار فقط، دون إرسال بيانات المزرعة. متابعة؟',
            'The app will contact api.github.com only to read the latest release; no farm data is sent. Continue?'));
    if (!ok) return;
    setState(() {
      busy = true;
      message = null;
      info = null;
    });
    try {
      await Repo.i.setSetting('update.repo', repo.text.trim());
      info = await UpdateCheck.check(repo.text.trim());
      message = info!.newer
          ? context.tr('يتوفر إصدار أحدث: ${info!.latest}', 'A newer version is available: ${info!.latest}')
          : context.tr('أنت تستخدم أحدث إصدار (${AppInfo.version}).', 'You are up to date (${AppInfo.version}).');
    } on FormatException {
      message = context.tr('اكتب المستودع بصيغة owner/repository', 'Use the form owner/repository');
    } catch (e) {
      message = '${context.tr('تعذر التحقق', 'Check failed')}: $e';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('التحقق من التحديثات', 'Check for updates'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('${context.tr('الإصدار الحالي', 'Current version')}: ${AppInfo.version}'),
        const SizedBox(height: 12),
        TextField(
            controller: repo,
            decoration: InputDecoration(
                labelText: context.tr('مستودع GitHub للإصدارات', 'GitHub releases repository'), hintText: 'owner/ame-rabbit-smart-farm')),
        const SizedBox(height: 12),
        FilledButton.icon(
            onPressed: busy ? null : _check,
            icon: busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.system_update),
            label: Text(context.tr('تحقق الآن', 'Check now'))),
        if (message != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(message!)),
        if (info?.newer == true && info?.url != null) ...[
          const SizedBox(height: 8),
          SelectableText(info!.url!),
          if (info!.notes.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(info!.notes)),
        ],
        const SizedBox(height: 16),
        InfoBanner(
            context.tr(
                'لا يُنزَّل أو يُثبَّت أي شيء تلقائياً. خذ نسخة احتياطية، ثم ثبّت ملف APK الموقّع بالمفتاح نفسه فوق النسخة الحالية لتبقى البيانات.',
                'Nothing is downloaded or installed automatically. Back up first, then install the APK signed with the same key over the current app to keep your data.'),
            color: AppColors.grey),
      ]),
    );
  }
}
